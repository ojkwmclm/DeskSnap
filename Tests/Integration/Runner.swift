import AppKit
@main enum Runner {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DispatchQueue.global(qos:.userInitiated).async {
            do { try run(); exit(0) } catch { print("FAIL",error); exit(1) }
        }
        app.run()
    }
    static func run() throws {
        let args = CommandLine.arguments
        let pause = URL(fileURLWithPath:args[0]).deletingLastPathComponent().appendingPathComponent("PAUSE")
        if FileManager.default.fileExists(atPath:pause.path) { print("PAUSED before setup");return }
        let counts = args[1].split(separator:",").map { Int($0)! }
        let loops = Int(args[2])!
        let api = AXWindows()
        let controller = WindowSwitch(api)
        let dir = URL(fileURLWithPath:args[0]).deletingLastPathComponent()
        let programs = counts.map { _ in Process() }
        let files = programs.map { _ in dir.appendingPathComponent(UUID().uuidString) }
        defer {
            for p in programs where p.isRunning { p.terminate(); p.waitUntilExit() }
            for file in files { try? FileManager.default.removeItem(at:file) }
        }
        for (i,p) in programs.enumerated() {
            p.executableURL = dir.appendingPathComponent("Group")
            p.arguments = [String(counts[i]),files[i].path]
            try p.run()
            api.scope.insert(p.processIdentifier)
        }
        var sequence = counts.map { _ in 0 }
        let clock = { ProcessInfo.processInfo.systemUptime }
        func stable(_ hidden:Bool) throws {
            let end = clock()+5
            var matches = 0
            var last = [String]()
            while clock() < end {
                Thread.sleep(forTimeInterval:0.06)
                let values = files.map { (try? String(contentsOf:$0,encoding:.utf8))?.split(separator:" ") ?? [] }
                guard values.allSatisfy({ $0.count == 3 }),
                      values.indices.allSatisfy({ Int(values[$0][0])! > sequence[$0] }) else { continue }
                sequence = values.map { Int($0[0])! }
                last = values.map { String($0[1]) }
                if counts.indices.allSatisfy({ last[$0] == String(repeating:hidden ? "1":"0",count:counts[$0])+"1" }) {
                    matches += 1
                    if matches == 3 { return }
                } else { matches = 0 }
            }
            let current = api.inspect(controller.saved)
            print("FAIL window state",hidden,last,"saved",controller.saved.count,
                  "pending",controller.uncertain.count,"failures",controller.failures,
                  "AX visible",current.values.filter{$0 == .visible}.count,
                  "AX minimized",current.values.filter{$0 == .minimized}.count,
                  "AX unknown",current.values.filter{$0 == .unknown}.count,
                  "AX gone",current.values.filter{$0 == .gone}.count)
            throw CocoaError(.fileReadUnknown)
        }
        try stable(false)
        var expected = Set<WindowKey>()
        // Process activation and window creation are asynchronous. Wait for
        // the fixture to finish launching before the first measured press.
        for _ in 0..<10 {
            expected = Set(api.snapshot(only:nil).filter{!$0.minimized}.map(\.key))
            api.retainWindows([])
            if expected.count == counts.reduce(0,+) { break }
            Thread.sleep(forTimeInterval:0.15)
        }
        guard expected.count == counts.reduce(0,+) else {
            print("FAIL initial snapshot",expected.count)
            throw CocoaError(.fileReadUnknown)
        }
        for i in 1...loops {
            if FileManager.default.fileExists(atPath:pause.path) { print("PAUSED before cycle",i);return }
            let start = clock()
            _ = controller.toggle(front:nil,unchanged:{false})
            let mid = clock()
            if Set(controller.saved) != expected {
                print("unexpected batch size",controller.saved.count,"expected",expected.count,"failures",controller.failures,"unknown",controller.uncertain.count)
            }
            try stable(true)
            guard Set(controller.saved)==expected, controller.uncertain.isEmpty else {
                print("FAIL membership",controller.saved.count,controller.uncertain.count)
                throw CocoaError(.fileReadUnknown)
            }
            let restart = clock()
            _ = controller.toggle(front:nil,unchanged:{false})
            while controller.phase == .restoring {
                Thread.sleep(forTimeInterval:0.1)
                _ = controller.reconcile()
            }
            let end = clock()
            try stable(false)
            guard controller.phase == .idle, controller.saved.isEmpty, controller.failures == 0 else {
                print("FAIL batch",controller.failures)
                throw CocoaError(.fileReadUnknown)
            }
            print("PASS",args[1],i,Int(1000*(mid-start)),Int(1000*(end-restart)))
            fflush(stdout)
        }
    }
}
