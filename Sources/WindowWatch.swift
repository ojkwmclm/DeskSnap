import AppKit
import ApplicationServices

// Each observer belongs to one process in one batch. Late callbacks cannot
// affect subsequent batches. A deminiaturize ends ownership even if the user
// minimizes the same window again before the next shortcut.
final class WindowWatch {
    private var observer:AXObserver?
    private let lock = NSLock()
    private var released = Set<AXUIElement>()
    init(pid:pid_t) {
        var value:AXObserver?
        guard AXObserverCreate(pid, { _,window,_,context in
            guard let context else { return }
            let watch = Unmanaged<WindowWatch>.fromOpaque(context).takeUnretainedValue()
            watch.lock.lock()
            watch.released.insert(window)
            watch.lock.unlock()
        }, &value) == .success, let value else { return }
        observer = value
        CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(value),.commonModes)
    }
    func track(_ window:AXUIElement) {
        guard let observer else { return }
        for name in [kAXWindowDeminiaturizedNotification,kAXUIElementDestroyedNotification] {
            AXObserverAddNotification(observer,window,name as CFString,Unmanaged.passUnretained(self).toOpaque())
        }
    }
    func abandoned(_ window:AXUIElement)->Bool {
        lock.lock(); defer { lock.unlock() }
        return released.contains(window)
    }
    func stop() {
        guard let observer else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
        // Keep the callback context alive through any callback already on main.
        DispatchQueue.main.async { withExtendedLifetime(self) {} }
    }
}
