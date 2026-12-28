// No window titles or images are requested.
import AppKit
import os
import ApplicationServices

// Match AX windows to their window-server IDs so we do not touch other Spaces.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: inout CGWindowID) -> AXError

final class AXWindows: DesktopWindows {
    static let ignored = Set(["com.apple.dock", "com.apple.systemuiserver",
                              "com.apple.WindowManager", "com.apple.loginwindow", "com.dockminimize.app",
                              "org.guichuang.mac"])
    var allowed:()->Bool = { AXIsProcessTrusted() }
    var canFocus:()->Bool = { true }
    #if LOCAL_WINDOWS || FIXTURE
    var scope = Set<pid_t>()
    #endif
    private var watchers = [pid_t:WindowWatch]()
    private var owners = [pid_t:NSRunningApplication]()
    private var diagnostic = ProcessInfo.processInfo.environment["DESKSNAP_DIAGNOSTICS"] == "1"
    private let logger = Logger(subsystem:"local.desksnap.agent",category:"AX")
    private func trace(_ name:String, _ code:Int32, _ attempt:Int, _ element:AXUIElement) {
        #if FIXTURE
        if code < 0 && code != AXError.attributeUnsupported.rawValue && code != AXError.noValue.rawValue {
            print("AX",name,code,attempt)
        }
        #endif
        guard diagnostic else { return }
        let token = ObjectIdentifier(element).hashValue
        logger.debug("window=\(token,privacy:.public) op=\(name,privacy:.public) result=\(code) attempt=\(attempt)")
    }
    // Serialized by WindowSwitch. Do not rely on an app enumerating minimized windows.
    private var savedElements: [WindowKey:AXUIElement] = [:]
    func retainedElement(_ key:WindowKey) -> AXUIElement? { savedElements[key] }
    func retainWindows(_ keys: Set<WindowKey>) {
        let keep = Set(keys.map(\.pid))
        for pid in Array(watchers.keys) where !keep.contains(pid) {
            watchers.removeValue(forKey:pid)?.stop()
        }
        owners = owners.filter { keep.contains($0.key) }
        savedElements = savedElements.filter { keys.contains($0.key) }
    }

    func focusedWindow(for pid:pid_t) -> WindowKey? {
        applicationWindow(for:pid, attribute:kAXFocusedWindowAttribute)
    }

    private func applicationWindow(for pid:pid_t, attribute name:String) -> WindowKey? {
        guard eligible(pid) else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let value = attribute(app, name),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        var id: CGWindowID = 0
        guard _AXUIElementGetWindow(value as! AXUIElement, &id) == .success, id != 0 else { return nil }
        return WindowKey(pid:pid,id:id)
    }

    private func eligible(_ pid: pid_t) -> Bool {
        #if LOCAL_WINDOWS
        guard pid == getpid() else { return false }
        #else
        #if FIXTURE
        guard scope.contains(pid) else { return false }
        #endif
        guard pid != getpid() else { return false }
        #endif
        guard let app = NSRunningApplication(processIdentifier:pid),
              !app.isTerminated, !app.isHidden, app.activationPolicy == .regular else { return false }
        if let old = owners[pid], old.isTerminated || !old.isEqual(app) { return false }
        let bundle = app.bundleIdentifier ?? ""
        return !Self.ignored.contains(bundle)
    }

    private func read(_ e:AXUIElement,_ key:String, retries:Int = 2) -> (AXError,CFTypeRef?) {
        for attempt in 0...retries {
            guard allowed() else { return (.apiDisabled,nil) }
            var value:CFTypeRef?
            let error = AXUIElementCopyAttributeValue(e,key as CFString,&value)
            if error == .success { return (error,value) }
            trace(key,error.rawValue,attempt,e)
            if error != .cannotComplete || attempt == retries { return (error,nil) }
            Thread.sleep(forTimeInterval:0.05*Double(attempt+1))
        }
        return (.failure,nil)
    }
    private func attribute(_ e:AXUIElement,_ key:String) -> CFTypeRef? { read(e,key).1 }
    private func safeFlag(_ e:AXUIElement,_ key:String)->Bool {
        let (error,value) = read(e,key)
        return error == .attributeUnsupported || (error == .success && value as? Bool == false)
    }
    private func matches(_ e:AXUIElement,_ key:WindowKey)->Bool {
        var id:CGWindowID = 0
        var pid:pid_t = 0
        return allowed() && eligible(key.pid) && AXUIElementGetPid(e,&pid) == .success &&
            pid == key.pid && _AXUIElementGetWindow(e,&id) == .success && id == key.id
    }
    private func axWindowMap(for pid: pid_t) -> [CGWindowID: AXUIElement] {
        guard eligible(pid) else { return [:] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.30)
        var result: [CGWindowID: AXUIElement] = [:]
        for (key, element) in savedElements where key.pid == pid { result[key.id] = element }
        var list = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        if list.isEmpty && result.isEmpty && allowed() {
            Thread.sleep(forTimeInterval:0.05)
            list = attribute(app,kAXWindowsAttribute) as? [AXUIElement] ?? []
        }
        for window in list {
            AXUIElementSetMessagingTimeout(window, 0.30)
            var id: CGWindowID = 0
            for attempt in 0...2 {
                let result = _AXUIElementGetWindow(window,&id)
                if result == .success && id != 0 { break }
                trace("mapID",result.rawValue,attempt,window)
                id = 0
                guard allowed(), result == .cannotComplete || result == .success else { break }
                Thread.sleep(forTimeInterval:0.05*Double(attempt+1))
            }
            guard id != 0 else { continue }
            if result[id] == nil { result[id] = window }
        }
        return result
    }

    private static let stateNames = [
        kAXMinimizedAttribute, "AXFullScreen", kAXModalAttribute, kAXSubroleAttribute, "AXSheets"
    ] as CFArray

    private static func batchError(_ item:AnyObject)->AXError? {
        guard CFGetTypeID(item) == AXValueGetTypeID() else { return nil }
        let value = item as! AXValue
        var error = AXError.failure
        guard AXValueGetType(value) == .axError, AXValueGetValue(value,.axError,&error) else { return nil }
        return error
    }

    // Match safeFlag's unsupported-attribute policy without re-reading
    // all five attributes. A missing value or timeout still needs fallback.
    private static func batchFlag(_ item:AnyObject)->Bool? {
        if let flag = item as? Bool { return flag }
        return batchError(item) == .attributeUnsupported ? false : nil
    }

    // Read the common attributes in one round trip. Some applications only
    // implement single reads. Per-attribute AX errors are not Boolean false.
    private func state(_ window: AXUIElement, known: Bool) -> Bool? {
        guard allowed() else { return nil }
        var raw:CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(window,Self.stateNames,[],&raw)
        if status == .success, let values = raw as? [AnyObject], values.count == 5,
           let minimized = values[0] as? Bool,
           let fullscreen = Self.batchFlag(values[1]),
           let modal = Self.batchFlag(values[2]),
           let role = values[3] as? String {
            guard !fullscreen, !modal, supported(role,known:known,minimized:minimized) else { return nil }
            if let sheets = values[4] as? [AXUIElement] { return sheets.isEmpty ? minimized : nil }
            if let error = Self.batchError(values[4]),
               error == .attributeUnsupported || error == .noValue { return minimized }
        }
        if status == .invalidUIElement || status == .apiDisabled { return nil }
        let (sheetError,sheets) = read(window,"AXSheets")
        guard sheetError == .attributeUnsupported || sheetError == .noValue ||
                (sheets as? [AXUIElement])?.isEmpty == true else { return nil }
        guard let minimized = attribute(window,kAXMinimizedAttribute) as? Bool,
              safeFlag(window,"AXFullScreen"),safeFlag(window,kAXModalAttribute),
              let role = attribute(window,kAXSubroleAttribute) as? String,
              supported(role,known:known,minimized:minimized) else { return nil }
        return minimized
    }
    private func supported(_ role:String,known:Bool,minimized:Bool)->Bool {
        role == kAXStandardWindowSubrole || (known && minimized && role == kAXDialogSubrole)
    }

    private func parallel<Input,T>(_ inputs:[Input], work:(Input)->[T])->[T] {
        let lock = NSLock()
        var results = [T]()
        let limit = min(inputs.count,4)
        guard limit > 0 else { return [] }
        var next = 0
        DispatchQueue.concurrentPerform(iterations:limit) { _ in
            while self.allowed() {
                lock.lock()
                let index = next
                next += 1
                lock.unlock()
                guard index < inputs.count else { return }
                let items = work(inputs[index])
                lock.lock()
                results.append(contentsOf:items)
                lock.unlock()
            }
        }
        return results
    }

    func snapshot(only pid:pid_t?) -> [ManagedWindow] {
        // WindowServer can briefly publish an empty on-screen list while a
        // display is being reconfigured. Retry discovery only, never a write.
        let start = ProcessInfo.processInfo.systemUptime
        for delay in [0.0,0.08,0.16,0.32] {
            if delay > 0 { Thread.sleep(forTimeInterval:delay) }
            guard allowed(), Self.noInput(since:start) || delay == 0 else { break }
            let found = scan(only:pid)
            if !found.isEmpty { return found }
            if ProcessInfo.processInfo.systemUptime-start > 1.5 { break }
        }
        return []
    }
    private func scan(only pid: pid_t?) -> [ManagedWindow] {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String:Any]] else { return [] }
        var order: [WindowKey:Int] = [:]
        for (index,row) in rows.enumerated() {
            guard let owner = row[kCGWindowOwnerPID as String] as? pid_t, pid == nil || owner == pid,
                  row[kCGWindowLayer as String] as? Int == 0,
                  let id = row[kCGWindowNumber as String] as? CGWindowID,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
            order[WindowKey(pid:owner,id:id)] = index
        }
        let expectedByOwner = Dictionary(grouping:order.keys,by:\.pid)
        let pids = pid.map { [$0] } ?? expectedByOwner.keys.sorted {
            (expectedByOwner[$0]?.count ?? 0) > (expectedByOwner[$1]?.count ?? 0)
        }
        let found: [(ManagedWindow,AXUIElement)] = parallel(pids) { owner in
            guard self.eligible(owner) else { return [] }
            let expected = Set((expectedByOwner[owner] ?? []).map(\.id))
            var map = self.axWindowMap(for:owner)
            if !expected.isSubset(of:map.keys) && self.allowed() {
                Thread.sleep(forTimeInterval:0.12)
                map.merge(self.axWindowMap(for:owner)) { existing,_ in existing }
            }
            return map.compactMap { id, element -> (ManagedWindow,AXUIElement)? in
                let key = WindowKey(pid:owner,id:id)
                guard pid != nil || order[key] != nil,
                      let minimized = self.state(element,known:self.savedElements[key] != nil),
                      minimized || order[key] != nil else { return nil }
                return (ManagedWindow(key:key, minimized:minimized),element)
            }
        }
        if diagnostic {
            logger.debug("CG=\(order.count) processes=\(pids.count) eligible=\(found.count)")
        }
        for (item,element) in found {
            if savedElements[item.key] == nil {
                savedElements[item.key] = element
                owners[item.key.pid] = NSRunningApplication(processIdentifier:item.key.pid)
            }
        }
        return found.map { $0.0 }.sorted { (order[$0.key] ?? Int.max) < (order[$1.key] ?? Int.max) }
    }

    func inspect(_ keys:[WindowKey])->[WindowKey:Observation] {
        let groups = Dictionary(grouping:keys,by:\.pid)
        let pairs:[(WindowKey,Observation)] = parallel(Array(groups.keys)) { pid in
            // Bound a stalled process as a whole. Do not multiply the full
            // timeout by every remaining workbook from the same app.
            let deadline = ProcessInfo.processInfo.systemUptime + 1.15
            return (groups[pid] ?? []).map { key in
                guard self.allowed(), ProcessInfo.processInfo.systemUptime < deadline else { return (key,.unknown) }
                guard let window = self.savedElements[key], self.eligible(pid) else { return (key,.gone) }
                let (error,value) = self.read(window,kAXMinimizedAttribute,retries:1)
                if error == .invalidUIElement { return (key,.gone) }
                guard let minimized = value as? Bool else { return (key,.unknown) }
                if !minimized { return (key,.visible) }
                if self.watchers[pid]?.abandoned(window) == true { return (key,.gone) }
                return (key,.minimized)
            }
        }
        return Dictionary(uniqueKeysWithValues:pairs)
    }

    func set(_ keys:[WindowKey],minimized:Bool)->[WindowKey:Outcome] {
        let groups = Dictionary(grouping:keys,by:\.pid)
        if minimized {
            for pid in groups.keys where allowed() && watchers[pid] == nil {
                watchers[pid] = WindowWatch(pid:pid)
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + min(45,4+Double(keys.count)*1.5)
        let ownersBySize = groups.keys.sorted { (groups[$0]?.count ?? 0) > (groups[$1]?.count ?? 0) }
        let pairs:[(WindowKey,Outcome)] = parallel(ownersBySize) { pid in
            (groups[pid] ?? []).map { key in
                guard self.allowed(), ProcessInfo.processInfo.systemUptime < deadline,
                      let window = self.savedElements[key] else { return (key,.failed) }
                let start = ProcessInfo.processInfo.systemUptime
                let result = self.apply(window,key:key,minimized:minimized)
                if self.diagnostic {
                    let elapsed = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
                    self.logger.debug("elapsedMs=\(elapsed) result=\(result.rawValue)")
                }
                self.trace(minimized ? "minimize":"restore",Int32(result.rawValue),1,window)
                return (key,result)
            }
        }
        return Dictionary(uniqueKeysWithValues:pairs)
    }

    private func apply(_ window:AXUIElement,key:WindowKey,minimized:Bool)->Outcome {
        let attr = kAXMinimizedAttribute as CFString
        let deadline = ProcessInfo.processInfo.systemUptime+2.8
        defer { AXUIElementSetMessagingTimeout(window,0.30) }
        // All retries end before the first write. An unresponsive sibling
        // can temporarily block identity and settable checks as well as reads.
        for attempt in 0...2 {
            if attempt > 0 { Thread.sleep(forTimeInterval:0.08*Double(attempt)) }
            guard allowed() else { return .failed }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return .notSubmitted }
            if attempt > 0 { AXUIElementSetMessagingTimeout(window,0.65) }
            guard matches(window,key) else {
                trace("identity",-1,attempt,window)
                if attempt < 2 { continue }
                return .notSubmitted
            }
            guard let old = state(window,known:!minimized) else {
                trace("qualification",-1,attempt,window)
                if attempt < 2 { continue }
                return .failed
            }
            guard old != minimized else {
                trace("alreadyAtTarget",-1,attempt,window)
                return .excluded
            }
            var settable:DarwinBoolean = false
            let check = AXUIElementIsAttributeSettable(window,attr,&settable)
            if check == .success && settable.boolValue { break }
            trace("settable",check == .success ? -1:check.rawValue,attempt,window)
            if (check == .cannotComplete || check == .success) && attempt < 2 { continue }
            if check == .cannotComplete { return .notSubmitted }
            if minimized && (check == .success || check == .attributeUnsupported) { return .excluded }
            return .failed
        }
        if minimized { watchers[key.pid]?.track(window) }
        guard allowed(), eligible(key.pid), watchers[key.pid]?.abandoned(window) != true else {
            trace("lostOwnership",-1,0,window)
            return .excluded
        }
        guard ProcessInfo.processInfo.systemUptime < deadline else {
            trace("preflightTimeout",-1,0,window)
            return .notSubmitted
        }
        AXUIElementSetMessagingTimeout(window,1.15)
        #if FIXTURE
        let writeStart = ProcessInfo.processInfo.systemUptime
        #endif
        #if LOCAL_WINDOWS
        let error:AXError = DispatchQueue.main.sync {
            guard self.allowed() else { return .apiDisabled }
            return AXUIElementSetAttributeValue(window,attr,minimized as CFTypeRef)
        }
        #else
        let error = AXUIElementSetAttributeValue(window,attr,minimized as CFTypeRef)
        #endif
        #if FIXTURE
        if diagnostic {
            let elapsed = Int((ProcessInfo.processInfo.systemUptime-writeStart)*1000)
            print("AX_WRITE_MS",minimized ? "minimize":"restore",elapsed,error.rawValue)
        }
        #endif
        trace("AXWrite",error.rawValue,1,window)
        guard error == .success || error == .cannotComplete else { return .failed }
        // A timed out request may already be in the application's event queue.
        // Only poll here. Never replay a write just because its reply was lost.
        // Keep the animation-safe timeout, but leave long-tail readback
        // to the batch so slow windows do not each incur the full backoff.
        for pause in [0.0,0.05] {
            if pause > 0 { Thread.sleep(forTimeInterval:pause) }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard allowed(), remaining > 0 else { break }
            AXUIElementSetMessagingTimeout(window,Float(min(1.15,remaining)))
            let (status,value) = read(window,kAXMinimizedAttribute,retries:0)
            if status == .invalidUIElement { return .excluded }
            if value as? Bool == minimized { return .confirmed }
        }
        return error == .success ? .pending : .uncertain
    }

    static func noInput(since start:TimeInterval) -> Bool {
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        return [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]
            .allSatisfy { CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:$0) >= elapsed }
    }

    func correctFocus(_ key: WindowKey, window prepared: AXUIElement? = nil, since start: TimeInterval,
                              final: Bool) {
        guard eligible(key.pid), let app = NSRunningApplication(processIdentifier:key.pid),
              canFocus() && allowed() && Self.noInput(since:start) else { return }
        func inFront() -> Bool {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == key.pid
        }
        func needsCorrection() -> Bool {
            !inFront() || key.needsFocusCorrection(
                focused:focusedWindow(for:key.pid),
                main:applicationWindow(for:key.pid,attribute:kAXMainWindowAttribute),
                final:final)
        }
        // Leave the normal handoff from Dock alone, including the window list.
        guard needsCorrection(), canFocus() && allowed() && Self.noInput(since:start),
              let window = prepared ?? axWindowMap(for:key.pid)[key.id],
              canFocus() && allowed() && Self.noInput(since:start) else { return }
        guard matches(window,key), state(window,known:false) == false else { return }
        let appAX = AXUIElementCreateApplication(key.pid)
        AXUIElementSetMessagingTimeout(appAX,0.25)
        if !inFront() {
            DispatchQueue.main.sync {
                if canFocus() && allowed() && Self.noInput(since:start) { _ = app.activate(options:[]) }
            }
            guard canFocus() && allowed() && Self.noInput(since:start) else { return }
            if !inFront() && canFocus() && allowed() && Self.noInput(since:start) {
                AXUIElementSetAttributeValue(appAX,kAXFrontmostAttribute as CFString,kCFBooleanTrue)
            }
            guard needsCorrection() else { return }
        }
        guard canFocus() && allowed() && Self.noInput(since:start) else { return }
        AXUIElementSetAttributeValue(appAX,kAXFocusedWindowAttribute as CFString,window)
        guard needsCorrection() else { return }
        if attribute(window,kAXMainAttribute) as? Bool != true && canFocus() && allowed() && Self.noInput(since:start) {
            AXUIElementSetAttributeValue(window,kAXMainAttribute as CFString,kCFBooleanTrue)
            guard needsCorrection() else { return }
        }
        guard canFocus() && allowed() && Self.noInput(since:start) else { return }
        AXUIElementPerformAction(window,kAXRaiseAction as CFString)
    }

}
