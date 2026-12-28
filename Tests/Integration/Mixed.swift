#if MIXED
import AppKit

// The office and Finder fixtures come from the same private directory used
// by Excel.swift. Never let unrelated windows enter the target set.
final class MixedScope:DesktopWindows {
    let api = AXWindows()
    let groups:[WorkbookScope]
    let keys:Set<WindowKey>
    init(_ groups:[WorkbookScope]) {
        self.groups = groups
        keys = Set(groups.flatMap(\.keys))
        api.scope = Set(groups.map { $0.app.processIdentifier })
    }
    func snapshot(only pid:pid_t?)->[ManagedWindow] {
        api.snapshot(only:pid).filter{keys.contains($0.key)}
    }
    func set(_ ids:[WindowKey],minimized:Bool)->[WindowKey:Outcome] {
        precondition(Set(ids).isSubset(of:keys))
        return api.set(ids,minimized:minimized)
    }
    func inspect(_ ids:[WindowKey])->[WindowKey:Observation] { api.inspect(ids) }
    func retainWindows(_ keys:Set<WindowKey>) { api.retainWindows(keys) }
    func focusedWindow(for pid:pid_t)->WindowKey? { api.focusedWindow(for:pid) }
    func stable(_ hidden:Bool)->Bool {
        var n = 0
        for _ in 0..<45 {
            Thread.sleep(forTimeInterval:0.1)
            n = groups.allSatisfy{$0.flags(hidden)} ? n+1:0
            if n == 3 {return true}
        }
        return false
    }
}

@main enum Mixed {
    static func main() {
        let args = CommandLine.arguments
        let pause = URL(fileURLWithPath:args[0]).deletingLastPathComponent().appendingPathComponent("PAUSE")
        if FileManager.default.fileExists(atPath:pause.path) { print("PAUSED before setup");return }
        guard args.count == 4, ["folder","docx"].contains(args[3]),
              let excel = NSRunningApplication.runningApplications(withBundleIdentifier:"com.microsoft.Excel").first,
              let peer = NSRunningApplication.runningApplications(withBundleIdentifier:
                args[3] == "folder" ? "com.apple.finder":"com.microsoft.Word").first,
              let url = peer.bundleURL else { print("FAIL setup");exit(2) }
        let a = WorkbookScope(excel,URL(fileURLWithPath:args[1]))
        let b = WorkbookScope(peer,URL(fileURLWithPath:args[2]))
        b.ext = args[3]
        guard a.identify(5) && a.flags(false) else {print("FAIL workbook setup");exit(2)}
        for i in 0...3 {
            let file = b.file(i)
            if b.ext == "folder" {
                do {try FileManager.default.createDirectory(at:file,withIntermediateDirectories:false)}
                catch { print("FAIL folder setup");exit(2) }
            }
            if !b.identify(i) {
                NSWorkspace.shared.open([file],withApplicationAt:url,configuration:NSWorkspace.OpenConfiguration(),completionHandler:nil)
                for _ in 0..<50 {
                    Thread.sleep(forTimeInterval:0.2)
                    if b.identify(i) {break}
                }
            }
            guard b.identify(i) else { print("FAIL peer identity",i);exit(2) }
        }
        guard let key = b.guardKey, let protected = b.known[key] else {exit(2)}
        _ = AXUIElementSetAttributeValue(protected,kAXMinimizedAttribute as CFString,kCFBooleanTrue)
        let scope = MixedScope([a,b])
        let controller = WindowSwitch(scope)
        guard scope.keys.count==8 && scope.stable(false) else {print("FAIL initial");exit(2)}
        for i in 1...3 {
            if FileManager.default.fileExists(atPath:pause.path) { print("PAUSED before cycle",i);return }
            _ = controller.toggle(front:nil,unchanged:{false})
            let ok = Set(controller.saved)==scope.keys && controller.uncertain.isEmpty && scope.stable(true)
            if controller.phase == .hidden { _ = controller.toggle(front:nil,unchanged:{false}) }
            while controller.phase == .restoring {
                Thread.sleep(forTimeInterval:0.1)
                _ = controller.reconcile()
            }
            guard ok,scope.stable(false),controller.saved.isEmpty,controller.failures == 0 else {
                print("FAIL mixed",i);exit(1)
            }
            print("PASS mixed Excel",b.ext,i)
        }
    }
}
#endif
