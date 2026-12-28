import AppKit

// A separate process drives manual interventions while the main run loop
// processes AX notifications, as it does in the app.
@main enum Manual {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DispatchQueue.global().async {
            let ok = test()
            exit(ok ? 0:1)
        }
        app.run()
    }
    static func test()->Bool {
        let dir = URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent()
        let file = dir.appendingPathComponent(UUID().uuidString)
        let p = Process()
        p.executableURL = dir.appendingPathComponent("Group")
        p.arguments = ["3",file.path]
        do {try p.run()} catch {return false}
        defer {
            if p.isRunning { p.terminate();p.waitUntilExit() }
            try? FileManager.default.removeItem(at:file)
        }
        let os = AXWindows()
        os.scope = [p.processIdentifier]
        let controller = WindowSwitch(os)
        func toggle() { _ = controller.toggle(front:nil,unchanged:{false}) }
        func flags()->String {
            Thread.sleep(forTimeInterval:0.9)
            let row = (try? String(contentsOf:file,encoding:.utf8)) ?? ""
            return String(row.split(separator:" ").dropFirst().first ?? "")
        }
        guard (0..<6).contains(where:{ _ in flags() == "0001" }) else {print("FAIL initial");return false}
        toggle()
        guard flags() == "1111", let key = controller.saved.first,
              let element = os.retainedElement(key) else {print("FAIL first");return false}
        AXUIElementSetMessagingTimeout(element,1.15)
        func put(_ minimized:Bool) {
            _ = AXUIElementSetAttributeValue(element,kAXMinimizedAttribute as CFString,minimized as CFTypeRef)
        }
        put(false)
        let manual = flags()
        guard manual.filter({$0=="0"}).count == 1 else {print("FAIL manual");return false}
        put(true)
        guard flags() == "1111" else {print("FAIL manual hide");return false}
        toggle()
        let restored = flags()
        print("user restore then minimize",manual,restored)
        guard restored.last == "1", restored.filter({$0=="1"}).count == 2,
              controller.saved.isEmpty else {print("FAIL U03");return false}
        print("PASS U03")
        toggle()
        os.allowed = {false}
        controller.reset()
        guard flags() == "1111",controller.saved.isEmpty else {print("FAIL invalidate");return false}
        os.allowed = {true}
        toggle()
        guard flags() == "1111" else {print("FAIL stale write");return false}
        print("PASS invalidated batch")
        return true
    }
}
