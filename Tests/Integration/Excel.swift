import AppKit
@_silgen_name("_AXUIElementGetWindow")
private func windowID(_ e:AXUIElement,_ id:inout CGWindowID)->AXError

// Integration-only adapter. Never infer test membership from title, order or PID alone.
final class WorkbookScope: DesktopWindows {
    let api = AXWindows()
    var ext = "xlsx"
    let nonce = UUID().uuidString
    var initial = Set<CGWindowID>()
    let app:NSRunningApplication
    let root:URL
    var keys = Set<WindowKey>()
    var known = [WindowKey:AXUIElement]()
    var discovered = 0
    var guardKey:WindowKey?
    init(_ excel:NSRunningApplication,_ directory:URL) {
        app = excel
        root = directory
        api.scope = [excel.processIdentifier]
        let ax = AXUIElementCreateApplication(excel.processIdentifier)
        for e in value(ax,"AXWindows") as? [AXUIElement] ?? [] {
            var id:CGWindowID = 0
            if windowID(e,&id) == .success {initial.insert(id)}
        }
    }
    func file(_ index:Int)->URL {
        let base = root.appendingPathComponent(String(format:"DeskSnap-QA-104-%02d",index))
        return ext == "folder" ? root.appendingPathComponent(nonce+"-"+String(index)) : base.appendingPathExtension(ext)
    }
    func value(_ window:AXUIElement,_ name:String)->CFTypeRef? {
        var result:CFTypeRef?
        guard AXUIElementCopyAttributeValue(window,name as CFString,&result) == .success else {return nil}
        return result
    }
    // Safari may omit AXDocument. Accept only an exact local fixture URL
    // from the visible web area. Never read page text or descend into it.
    func safariPath(_ window:AXUIElement)->String? {
        guard ext == "html", app.bundleIdentifier == "com.apple.Safari",
              value(window,"AXTitle") as? String == "DeskSnap QA" else {return nil}
        var left = 300
        func visit(_ node:AXUIElement,_ depth:Int)->String? {
            guard depth < 12, left > 0 else { return nil }
            left -= 1
            let role = value(node,"AXRole") as? String
            if role == "AXWebArea" {
                guard let url = value(node,"AXURL") as? URL, url.isFileURL,
                      url.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path
                      else { return nil }
                return url.standardizedFileURL.path
            }
            if role == "AXToolbar" || role == "AXTextField" { return nil }
            for child in value(node,"AXChildren") as? [AXUIElement] ?? [] {
                if let result = visit(child,depth+1) {return result}
            }
            return nil
        }
        return visit(window,0)
    }
    func identify(_ count:Int)->Bool {
        var found = [WindowKey:AXUIElement]()
        let target = Set((0...count).map { file($0).path })
        var matched = Set<String>()
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        guard let windows = value(ax,"AXWindows") as? [AXUIElement] else { return false }
        for window in windows {
            var id:CGWindowID = 0
            guard windowID(window,&id) == .success && id != 0 else { continue }
            let path:String
            if ext == "folder" {
                guard !initial.contains(id), let title = value(window,"AXTitle") as? String,
                      title.hasPrefix(nonce+"-"), !title.contains("/") else {continue}
                path = root.appendingPathComponent(title).path
            } else if ext == "html" && app.bundleIdentifier == "com.apple.Safari" {
                guard let candidate = safariPath(window) else {continue}
                path = candidate
            } else {
                guard let doc = value(window,"AXDocument") as? String,
                      let candidate = doc.hasPrefix("/") ? doc : URL(string:doc)?.path else {continue}
                path = candidate
            }
            guard target.contains((path as NSString).standardizingPath) else {continue}
            guard matched.insert((path as NSString).standardizingPath).inserted else {return false}
            let key = WindowKey(pid:app.processIdentifier,id:id)
            found[key] = window
            if (path as NSString).standardizingPath == file(0).path { guardKey = key }
        }
        guard matched == target, found.count == count+1, let guardKey, found[guardKey] != nil else { return false }
        known = found
        keys = Set(found.keys).subtracting([guardKey])
        return true
    }
    func snapshot(only pid:pid_t?)->[ManagedWindow] {
        // Use the production current-desktop route within the PID allowlist.
        let candidates = api.snapshot(only:nil).filter { keys.contains($0.key) }
        discovered = candidates.count
        return candidates
    }
    func focusedWindow(for pid:pid_t)->WindowKey? { api.focusedWindow(for:pid) }
    func set(_ ids:[WindowKey],minimized:Bool)->[WindowKey:Outcome] {
        precondition(Set(ids).isSubset(of:keys))
        return api.set(ids,minimized:minimized)
    }
    func inspect(_ ids:[WindowKey])->[WindowKey:Observation] { api.inspect(ids) }
    func retainWindows(_ ids:Set<WindowKey>) { api.retainWindows(ids) }
    func flags(_ hidden:Bool)->Bool {
        known.allSatisfy { key,window in
            var id:CGWindowID = 0
            return windowID(window,&id) == .success && key.id == id &&
                value(window,"AXMinimized") as? Bool == (hidden || key == guardKey)
        }
    }
}
#if !MIXED
@main enum ExcelTest {
    static func main() {

        let args = CommandLine.arguments
        let pause = URL(fileURLWithPath:args[0]).deletingLastPathComponent().appendingPathComponent("PAUSE")
        if FileManager.default.fileExists(atPath:pause.path) { print("PAUSED before setup");return }
        let ext = ProcessInfo.processInfo.environment["FIXTURE_EXT"] ?? "xlsx"
        let apps = ["xlsx":"com.microsoft.Excel","docx":"com.microsoft.Word","pptx":"com.microsoft.Powerpoint",
                    "txt":"com.apple.TextEdit","pdf":"com.apple.Preview","folder":"com.apple.finder",
                    "html":"com.apple.Safari","chrome":"com.google.Chrome"]
        guard let id = apps[ext], let excel = NSRunningApplication.runningApplications(withBundleIdentifier:id).first else { print("FAIL process",ext);exit(2) }
        let scope = WorkbookScope(excel,URL(fileURLWithPath:args[1]))
        scope.ext = ext == "chrome" ? "html" : ext
        let controller = WindowSwitch(scope)
        let clock = {ProcessInfo.processInfo.systemUptime}
        func fail(_ message:String)->Never {
            print("FAIL",message,"discovered",scope.discovered,"saved",controller.saved.count,"pending",controller.uncertain.count,"failed",controller.failures,"hidden",excel.isHidden,"trusted",AXIsProcessTrusted())
            if controller.phase == .hidden {
                let states = scope.inspect(Array(scope.keys))
                print("states",states.values.filter{$0 == .visible}.count,"visible",
                      states.values.filter{$0 == .unknown}.count,"unknown",
                      states.values.filter{$0 == .gone}.count,"gone")
            }
            fflush(stdout)
            if controller.phase == .hidden { _ = controller.toggle(front:nil,unchanged:{false}) }
            exit(1)
        }
        func stable(_ hidden:Bool)->Bool {
            let until = clock()+4
            var count = 0
            while clock() < until {
                Thread.sleep(forTimeInterval:0.08)
                count = scope.flags(hidden) ? count+1 : 0
                if count == 3 { return true }
            }
            return false
        }
        // Optionally isolate a smaller group when an earlier run has already
        // opened all 21 fixtures. Control only these exact fixture documents.
        if ProcessInfo.processInfo.environment["ALL_FIXTURES_OPEN"] == "1" && ext == "xlsx" {
            guard scope.identify(20) else {fail("expected 21 temporary workbooks")}
            let maxIndex = Int(args[2].split(separator:",")[0])!
            for (key,window) in scope.known {
                guard let doc = scope.value(window,"AXDocument") as? String,
                      let index = (0...20).first(where:{scope.file($0).path == doc || scope.file($0).absoluteString == doc}) else {fail("identity")}
                let hidden = key == scope.guardKey || index > maxIndex
                if scope.value(window,"AXMinimized") as? Bool != hidden {
                    AXUIElementSetMessagingTimeout(window,1.15)
                    _ = AXUIElementSetAttributeValue(window,kAXMinimizedAttribute as CFString,hidden as CFTypeRef)
                    Thread.sleep(forTimeInterval:0.8)
                    guard scope.value(window,"AXMinimized") as? Bool == hidden else {fail("fixture preparation")}
                }
            }
        }
        for pair in args.dropFirst(2) {
            if FileManager.default.fileExists(atPath:pause.path) { print("PAUSED before group");return }
            let fields = pair.split(separator:",")
            let n = Int(fields[0])!, loops = Int(fields[1])!
            guard n > 0 && n <= 20 && loops > 0 else {fail("arguments")}
            if !scope.identify(n) {
                for i in 0...n {
                    let file = scope.file(i)
                    if ext == "folder" && !FileManager.default.fileExists(atPath:file.path) {
                        do {try FileManager.default.createDirectory(at:file,withIntermediateDirectories:false)}
                        catch {fail("test folder")}
                    }
                    if !FileManager.default.fileExists(atPath:file.path) {fail("missing fixture")}
                    if !scope.identify(i) {
                        guard let bundle = excel.bundleURL else {fail("app URL")}
                        NSWorkspace.shared.open([file],withApplicationAt:bundle,configuration:NSWorkspace.OpenConfiguration(),completionHandler:nil)
                        for _ in 0..<50 {
                            Thread.sleep(forTimeInterval:0.2)
                            if scope.identify(i) {break}
                        }
                        guard scope.identify(i) else {fail("fixture match")}
                    }
                }
            }
            guard scope.identify(n), let protected = scope.guardKey, let element = scope.known[protected] else {fail("identity")}
            if scope.value(element,"AXMinimized") as? Bool == false {
                _ = AXUIElementSetAttributeValue(element,kAXMinimizedAttribute as CFString,kCFBooleanTrue)
            }
            guard stable(false) else {fail("initial")}
            for i in 1...loops {
                if FileManager.default.fileExists(atPath:pause.path) { print("PAUSED before cycle",i);return }
                let start = clock()
                _ = controller.toggle(front:excel.processIdentifier,unchanged:{false})
                let mid = clock()
                guard Set(controller.saved) == scope.keys, controller.uncertain.isEmpty, stable(true) else {fail("minimize")}
                let restart = clock()
                _ = controller.toggle(front:excel.processIdentifier,unchanged:{false})
                while controller.phase == .restoring {
                    Thread.sleep(forTimeInterval:0.1)
                    _ = controller.reconcile()
                }
                let end = clock()
                guard stable(false), controller.saved.isEmpty, controller.failures == 0 else {fail("restore")}
                print("PASS",ext,n,i,Int((mid-start)*1000),Int((end-restart)*1000))
                fflush(stdout)
            }
        }
    }
}
#endif
