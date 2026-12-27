// Derived from DockMinimize 1.0.8's WindowManager snapshot logic. See ../LICENSE.
import Foundation

struct WindowKey: Hashable {
    let pid: pid_t
    let id: UInt32

    // Only used when this app is already in front. Some apps temporarily report
    // no focused window as the Dock animation hands off to the real window.
    func needsFocusCorrection(focused: WindowKey?, main: @autoclosure () -> WindowKey?,
                              final: Bool) -> Bool {
        if let focused { return focused != self }
        return final && main() != self
    }
}

struct ManagedWindow {
    let key: WindowKey
    var minimized: Bool
}

protocol DesktopWindows {
    // Ordered front to back. For a Dock click also include minimized windows.
    func snapshot(only pid: pid_t?) -> [ManagedWindow]
    func set(_ keys: [WindowKey], minimized: Bool) -> Set<WindowKey>
    // Keys arrive in front-to-back order. Keep the front window above the
    // others throughout the animation, even when one app owns multiple windows.
    func restoreStack(_ keys: [WindowKey], unchanged: () -> Bool) -> Set<WindowKey>
    func retainWindows(_ keys: Set<WindowKey>)
    func focusedWindow(for pid: pid_t) -> WindowKey?
}

// One caller per prepared window on the window worker pool. Slow peers must
// never hold the key window until the Dock animation completes.
final class RestoreLaunch {
    private let background = DispatchGroup()
    private let hasPeers: Bool

    init(count:Int) {
        hasPeers = count > 1
        if hasPeers { for _ in 1..<count { background.enter() } }
    }

    func begin(isTarget: Bool) {
        guard hasPeers else { return }
        guard isTarget else { background.leave(); return }
        _ = background.wait(timeout:.now() + .milliseconds(20))
        // A small offset lets Dock place A above the already starting animations.
        Thread.sleep(forTimeInterval:0.008)
    }
}

// Only windows minimized by our most recent press belong to the restore group.
final class WindowSwitch {
    let os: DesktopWindows
    private var saved = [WindowKey]()
    private var refused = Set<WindowKey>()
    private var retries = 0
    init(_ os: DesktopWindows) { self.os = os }
    func reset() {
        saved = []
        refused = []
        retries = 0
        os.retainWindows([])
    }
    func forget(_ pid: pid_t) {
        saved.removeAll { $0.pid == pid }
        refused = refused.filter { $0.pid != pid }
        os.retainWindows(Set(saved))
    }
    func toggle(front: pid_t?, unchanged: () -> Bool) -> WindowKey? {
        defer { os.retainWindows(Set(saved)) }
        var visible = os.snapshot(only:nil).filter { !$0.minimized }.map(\.key)
        if !saved.isEmpty && visible.allSatisfy(refused.contains) {
            let restored = os.restoreStack(saved, unchanged:unchanged)
            let target = saved.first(where:restored.contains)
            saved.removeAll(where:restored.contains)
            retries += 1
            if retries >= 3 { reset() }
            return target
        }
        guard !visible.isEmpty else { return nil }
        if let pid = front {
            let focus = os.focusedWindow(for:pid)
            if let index = visible.firstIndex(where: { $0 == focus }) ?? visible.firstIndex(where: { $0.pid == pid }) {
                let first = visible.remove(at:index)
                visible.insert(first,at:0)
            }
        }
        let changed = os.set(visible,minimized:true)
        saved = visible.filter(changed.contains)
        refused = Set(visible).subtracting(changed)
        retries = 0
        return nil
    }
}
