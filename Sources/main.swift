import AppKit
import ApplicationServices
import os

final class Agent: NSObject, NSApplicationDelegate {
    #if HOTKEY_QA && FIXTURE
    func testScope(_ ids:Set<pid_t>) { windows.scope = ids }
    func testStatus() -> (Bool,Int,Int,Int) {
        queue.sync { (controller.phase == .idle,controller.saved.count,controller.uncertain.count,controller.failures) }
    }
    #endif
    private let queue = DispatchQueue(label:"local.desksnap.windows",qos:.userInitiated)
    private let windows = AXWindows()
    private lazy var controller = WindowSwitch(windows)
    private lazy var key = DesktopHotKey { [weak self] in self?.toggle() }
    private let gate = IntentGate()
    private var focusElement:AXUIElement?
    private var focusOwner:NSRunningApplication?
    // Resizing the same display (including remote resolution negotiation)
    // does not move a batch to another Space. Hot-plug or replacement does.
    private var displayLayout = [UInt32]()
    private func layout() -> [UInt32] {
        NSScreen.screens.map { screen in
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return id?.uint32Value ?? 0
        }.sorted()
    }
    @objc private func screensChanged() {
        let current = layout()
        guard current.isEmpty || current.contains(0) || current != displayLayout else { return }
        #if HOTKEY_QA && FIXTURE
        print("display membership changed",displayLayout.count,current.count)
        #endif
        displayLayout = current
        reset()
    }
    private var postHideFront:pid_t?
    private var postHideTime:TimeInterval = 0
    private var focusAllowed = false
    private var permissionTimer: Timer?
    private let log = Logger(subsystem:"local.desksnap.agent",category:"startup")

    func applicationDidFinishLaunching(_ note: Notification) {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self,selector:#selector(spaceChanged),name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        center.addObserver(self,selector:#selector(exited(_:)),name:NSWorkspace.didTerminateApplicationNotification,object:nil)
        for event in [NSWorkspace.willSleepNotification,NSWorkspace.didWakeNotification,
                      NSWorkspace.sessionDidResignActiveNotification,NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self,selector:#selector(resync),name:event,object:nil)
        }
        displayLayout = layout()
        NotificationCenter.default.addObserver(self,selector:#selector(screensChanged),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
        controller.failed = { [weak self] count in
            self?.log.error("Partial batch: \(count) unresolved windows. Check Dock.")
        }
        #if HOTKEY_QA && FIXTURE
        DispatchQueue.main.async {
            guard AXIsProcessTrusted() else { exit(3) }
            self.register()
            if self.ready { HotkeyTrial.start(self) }
        }
        #else
        DispatchQueue.main.async { self.checkPermission() }
        #endif
    }

    private var prompt: NSAlert?
    private var ready = false

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        checkPermission()
        return false
    }

    private func checkPermission() {
        if AXIsProcessTrusted() {
            if prompt != nil { NSApp.abortModal(); return }
            permissionTimer?.invalidate()
            permissionTimer = nil
            register()
            return
        }
        if ready { reset(); key.stop(); ready = false }
        if let prompt {
            NSApp.activate(ignoringOtherApps:true)
            prompt.window.makeKeyAndOrderFront(nil)
            return
        }
        let alert = NSAlert()
        alert.messageText = "DeskSnap 需要辅助功能权限"
        alert.informativeText = "允许 DeskSnap 控制窗口后，才能用 ⌘D 显示桌面和恢复窗口。\n\n请在系统设置中允许 DeskSnap。若列表中没有它，请点「+」添加。授权后快捷键会自动生效。"
        alert.addButton(withTitle:"打开系统设置")
        alert.addButton(withTitle:"退出").keyEquivalent = "\u{1b}"
        prompt = alert
        if permissionTimer == nil {
            let timer = Timer(timeInterval:2,repeats:true) { [weak self] _ in
                if AXIsProcessTrusted() { self?.checkPermission() }
            }
            permissionTimer = timer
            RunLoop.main.add(timer,forMode:.common)
        }
        NSApp.activate(ignoringOtherApps:true)
        let response = alert.runModal()
        prompt = nil
        if AXIsProcessTrusted() { checkPermission(); return }
        guard response == .alertFirstButtonReturn else {
            permissionTimer?.invalidate()
            NSApp.terminate(nil)
            return
        }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        let settings = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        if !NSWorkspace.shared.open(settings) {
            NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/System Settings.app"))
        }
    }

    private func register() {
        guard !ready else { return }
        guard key.register(.commandD) else {
            log.error("Command-D unavailable. Close conflicting shortcut tools and reopen DeskSnap.")
            NSApp.terminate(nil)
            return
        }
        ready = true
        let timer = Timer(timeInterval:2,repeats:true) { [weak self] _ in
            if !AXIsProcessTrusted() {
                self?.permissionTimer?.invalidate()
                self?.permissionTimer = nil
                self?.checkPermission()
            }
        }
        permissionTimer = timer
        RunLoop.main.add(timer,forMode:.common)
    }
    @objc private func spaceChanged() {
        #if HOTKEY_QA && FIXTURE
        print("active Space changed")
        #endif
        reset()
    }
    @objc private func resync(_ event:Notification) {
        #if HOTKEY_QA && FIXTURE
        print("session event",event.name.rawValue)
        #endif
        key.resync()
        reset()
    }
    @objc private func reset() {
        #if HOTKEY_QA && FIXTURE
        print("environment invalidation",AXIsProcessTrusted())
        #endif
        gate.invalidate()
        queue.async {
            self.controller.reset()
            self.focusElement = nil
            self.focusOwner = nil
            self.focusAllowed = false
        }
    }
    @objc private func exited(_ note:Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let pid = app.processIdentifier
        queue.async { self.controller.forget(pid) }
    }
    private func toggle() {
        guard AXIsProcessTrusted() else { reset(); DispatchQueue.main.async { self.checkPermission() }; return }
        guard gate.enqueue(front:NSWorkspace.shared.frontmostApplication?.processIdentifier,
                           time:ProcessInfo.processInfo.systemUptime) else { return }
        queue.async {
            self.advance()
        }
    }
    private func advance() {
        guard let ticket = gate.next() else { return }
        run(ticket)
        // Yield to queued lifecycle changes before taking a newer intent.
        queue.async { self.advance() }
    }
    private func cancelled(_ ticket:IntentGate.Ticket) {
        let epochValid = gate.valid(ticket)
        let trusted = AXIsProcessTrusted()
        log.notice("Cancelled intent=\(ticket.sequence) environmentValid=\(epochValid) permission=\(trusted)")
        #if HOTKEY_QA && FIXTURE
        print("cancelled",ticket.sequence,epochValid,trusted)
        #endif
        controller.reset()
        focusElement = nil
        focusOwner = nil
        focusAllowed = false
    }
    private func run(_ t:IntentGate.Ticket) {
        windows.allowed = { [gate] in gate.valid(t) && AXIsProcessTrusted() }
        controller.active = windows.allowed
        guard windows.allowed() else { cancelled(t); return }
        // Do not consume another inversion while a restore reply is still
        // outstanding. The worker is serial; the main event loop stays live.
        while controller.phase == .restoring && windows.allowed() {
            _ = controller.reconcile()
            if controller.phase == .restoring { Thread.sleep(forTimeInterval:0.08) }
        }
        guard windows.allowed() else { cancelled(t); return }
        let sameFront = t.front == postHideFront
        let noPointer = [CGEventType.leftMouseDown,.otherMouseDown,.rightMouseDown,.scrollWheel].allSatisfy {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:$0) >=
                ProcessInfo.processInfo.systemUptime - postHideTime
        }
        let focus = focusAllowed && sameFront && noPointer
        windows.canFocus = { [gate] in focus && gate.valid(t,latest:true) && AXWindows.noInput(since:t.time) }
        let target = controller.toggle(front:t.front,unchanged:windows.canFocus)
        guard windows.allowed() else { cancelled(t); return }
        if controller.phase == .hidden {
            focusElement = controller.original.flatMap(windows.retainedElement)
            focusOwner = controller.original.flatMap { NSRunningApplication(processIdentifier:$0.pid) }
            postHideFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
            postHideTime = ProcessInfo.processInfo.systemUptime
            focusAllowed = gate.valid(t,latest:true) && AXWindows.noInput(since:t.time)
        }
        #if HOTKEY_QA && FIXTURE
        print("intent",t.sequence,"batch",controller.batch,"phase",controller.phase,"owner count",controller.saved.count,"failures",controller.failures)
        fflush(stdout)
        #endif
        log.debug("intent=\(t.sequence) batch=\(self.controller.batch) saved=\(self.controller.saved.count) pending=\(self.controller.uncertain.count)")
        settle(t,batch:controller.batch,target:target)
    }
    private func settle(_ t:IntentGate.Ticket,batch:Int,target:WindowKey?) {
        guard gate.valid(t), controller.batch == batch else { return }
        if controller.phase == .restoring {
            queue.asyncAfter(deadline:.now()+0.12) {
                guard self.gate.valid(t), self.controller.batch == batch,
                      self.controller.phase == .restoring else { return }
                let late = self.controller.reconcile()
                self.settle(t,batch:batch,target:target ?? late)
            }
        } else if controller.phase == .idle {
            let element = focusElement, owner = focusOwner
            focusElement = nil
            focusOwner = nil
            guard let target, let element, let owner, gate.valid(t,latest:true) else { return }
            queue.asyncAfter(deadline:.now()+0.16) {
                guard self.gate.valid(t,latest:true), self.controller.batch == batch else { return }
                guard !owner.isTerminated, owner.processIdentifier == target.pid else { return }
                self.windows.correctFocus(target,window:element,since:t.time,final:true)
            }
        }
    }
}
let app = NSApplication.shared
let delegate = Agent()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
