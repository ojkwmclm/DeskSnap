#if HOTKEY_QA && FIXTURE
import AppKit
import Carbon.HIToolbox

enum HotkeyTrial {
    static func start(_ agent:Agent) {
        DispatchQueue.global(qos:.userInitiated).async {
            do { try run(agent); exit(0) }
            catch { print("FAIL",error); exit(1) }
        }
    }
    static func run(_ agent:Agent) throws {
        let args = CommandLine.arguments
        let pause = URL(fileURLWithPath:args[0]).deletingLastPathComponent().appendingPathComponent("PAUSE")
        if FileManager.default.fileExists(atPath:pause.path) { print("PAUSED before setup");return }
        let counts = [5,3]
        let loops = Int(args[1])!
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
        }
        let ids = Set(programs.map(\.processIdentifier))
        let api = AXWindows()
        api.scope = ids
        DispatchQueue.main.sync {agent.testScope(ids)}
        var sequence = counts.map { _ in 0 }
        let clock = { ProcessInfo.processInfo.systemUptime }
        func stable(_ hidden:Bool) throws {
            let end = clock()+18
            var matches = 0
            var last = [String]()
            while clock() < end {
                Thread.sleep(forTimeInterval:0.08)
                let values = files.map { (try? String(contentsOf:$0,encoding:.utf8))?.split(separator:" ") ?? [] }
                guard values.allSatisfy({ $0.count == 3 }),
                      values.indices.allSatisfy({ Int(values[$0][0])! > sequence[$0] }) else { continue }
                sequence = values.map { Int($0[0])! }
                last = values.map {String($0[1])}
                if counts.indices.allSatisfy({ values[$0][1] == String(repeating:hidden ? "1":"0",count:counts[$0])+"1" }) {
                    matches += 1
                    if matches == 3 { return }
                } else { matches = 0 }
            }
            print("FAIL state",hidden,last,agent.testStatus())
            throw CocoaError(.fileReadUnknown)
        }
        try stable(false)
        Thread.sleep(forTimeInterval:0.6)
        for i in 1...loops {
            if FileManager.default.fileExists(atPath:pause.path) { print("PAUSED before cycle",i);return }
            let pid = programs[(i-1)%2].processIdentifier
            guard let front = NSRunningApplication(processIdentifier:pid) else {throw CocoaError(.fileReadUnknown)}
            DispatchQueue.main.sync { _ = front.activate(options:[]) }
            Thread.sleep(forTimeInterval:0.6)
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let focus = api.focusedWindow(for:pid) else {print("FAIL setup focus");throw CocoaError(.fileReadUnknown)}
            let start = clock()
            try send(ids)
            try stable(true)
            guard agent.testStatus() == (false,8,0,0) else {print("FAIL saved");throw CocoaError(.fileReadUnknown)}
            let mid = clock()
            try send(ids)
            try stable(false)
            let settleDeadline = clock()+5
            while !agent.testStatus().0 && clock() < settleDeadline {
                Thread.sleep(forTimeInterval:0.08)
            }
            Thread.sleep(forTimeInterval:0.55)
            guard agent.testStatus() == (true,0,0,0) else {print("FAIL saved after");throw CocoaError(.fileReadUnknown)}
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  api.focusedWindow(for:pid) == focus else {print("FAIL focus",i);throw CocoaError(.fileReadUnknown)}
            print("PASS shortcut",i,Int((mid-start)*1000),Int((clock()-mid)*1000))
            fflush(stdout)
        }
    }
    static func send(_ ids:Set<pid_t>) throws {
        #if GLOBAL_TRIAL
        try DispatchQueue.main.sync {
            let modifiers:CGEventFlags = [.maskCommand,.maskAlternate,.maskShift,.maskControl]
            let clear = CGEventSource.flagsState(.hidSystemState).intersection(modifiers).isEmpty &&
                CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty
            let trusted = CGPreflightPostEventAccess() && AXIsProcessTrusted()
            let foreground = ids.contains(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)
            guard clear, trusted, foreground,
                  let down = CGEvent(keyboardEventSource:nil,virtualKey:CGKeyCode(kVK_ANSI_D),keyDown:true),
                  let up = CGEvent(keyboardEventSource:nil,virtualKey:CGKeyCode(kVK_ANSI_D),keyDown:false)
            else {print("STOP fixtureFront",foreground,"modifiersClear",clear,"trusted",trusted); throw CocoaError(.userCancelled)}
            down.flags = .maskCommand
            up.flags = []
            down.post(tap:.cghidEventTap)
            up.post(tap:.cghidEventTap)
        }
        #else
        try DispatchQueue.main.sync {
            for kind in [kEventHotKeyPressed,kEventHotKeyReleased] {
                var event:EventRef?
                var key = EventHotKeyID(signature:0x444D5044,id:1)
                guard CreateEvent(nil,OSType(kEventClassKeyboard),UInt32(kind),GetCurrentEventTime(),0,&event) == noErr,
                      let event else {throw CocoaError(.fileWriteUnknown)}
                defer {ReleaseEvent(event)}
                guard SetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),MemoryLayout.size(ofValue:key),&key) == noErr,
                      SendEventToEventTarget(event,GetApplicationEventTarget()) == noErr else { throw CocoaError(.fileWriteUnknown) }
            }
        }
        #endif
    }
}
#endif
