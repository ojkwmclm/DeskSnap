import AppKit
import ApplicationServices
import os

final class Agent: NSObject, NSApplicationDelegate {
    private let queue = DispatchQueue(label:"local.desksnap.windows",qos:.userInitiated)
    private let windows = AXWindows()
    private lazy var controller = WindowSwitch(windows)
    private lazy var key = DesktopHotKey { [weak self] in self?.toggle() }
    private var generation = 0
    private var permissionTimer: Timer?
    private let log = Logger(subsystem:"local.desksnap.agent",category:"startup")

    func applicationDidFinishLaunching(_ note: Notification) {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self,selector:#selector(reset),name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        center.addObserver(self,selector:#selector(exited(_:)),name:NSWorkspace.didTerminateApplicationNotification,object:nil)
        DispatchQueue.main.async { self.checkPermission() }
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
        if ready { key.stop(); ready = false }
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
    }
    @objc private func reset() {
        queue.async { self.generation &+= 1; self.controller.reset() }
    }
    @objc private func exited(_ note:Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let pid = app.processIdentifier
        queue.async { self.controller.forget(pid) }
    }
    private func toggle() {
        guard AXIsProcessTrusted() else { DispatchQueue.main.async { self.checkPermission() }; return }
        let start = ProcessInfo.processInfo.systemUptime
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        queue.async {
            self.generation &+= 1
            let token = self.generation
            guard let target = self.controller.toggle(front:pid, unchanged:{ AXWindows.noInput(since:start) }) else { return }
            self.windows.correctFocus(target,since:start,final:false)
            self.queue.asyncAfter(deadline:.now() + .milliseconds(160)) {
                guard self.generation == token else { return }
                self.windows.correctFocus(target,since:start,final:true)
            }
        }
    }
}
let app = NSApplication.shared
let delegate = Agent()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
