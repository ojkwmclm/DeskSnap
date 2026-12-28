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

enum Outcome: Int, Equatable {
    case confirmed, pending, uncertain, excluded, failed, notSubmitted
}
enum Observation { case visible, minimized, gone, unknown }
protocol DesktopWindows {
    func snapshot(only pid: pid_t?) -> [ManagedWindow]
    func set(_ keys:[WindowKey], minimized:Bool) -> [WindowKey:Outcome]
    func inspect(_ keys:[WindowKey]) -> [WindowKey:Observation]
    func retainWindows(_ keys:Set<WindowKey>)
    func focusedWindow(for pid:pid_t) -> WindowKey?
}

// Main-thread input can invalidate in-flight worker actions without waiting for AX.
final class IntentGate {
    struct Ticket {
        let epoch:Int, sequence:Int
        let time:TimeInterval
        let front:pid_t?
    }
    private let lock = NSLock()
    private var epoch = 0, sequence = 0
    private var pending:Ticket?
    private var running = false
    func enqueue(front:pid_t?, time:TimeInterval) -> Bool {
        lock.lock(); defer { lock.unlock() }
        sequence &+= 1
        let ticket = Ticket(epoch:epoch,sequence:sequence,time:time,front:front)
        // Two outstanding inversions cancel. Never drop the first accepted press.
        if running {
            pending = pending == nil ? ticket : nil
            return false
        }
        running = true
        pending = ticket
        return true
    }
    func next() -> Ticket? {
        lock.lock(); defer { lock.unlock() }
        defer { pending = nil }
        if pending == nil { running = false }
        return pending
    }
    func invalidate() {
        lock.lock(); defer { lock.unlock() }
        epoch &+= 1
        pending = nil
    }
    func valid(_ ticket:Ticket, latest:Bool = false) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return ticket.epoch == epoch && (!latest || ticket.sequence == sequence)
    }
}

final class WindowSwitch {
    enum Phase { case idle, hidden, restoring }
    let os: DesktopWindows
    private(set) var phase:Phase = .idle
    private(set) var saved = [WindowKey]()
    private(set) var uncertain = Set<WindowKey>()
    private(set) var original:WindowKey?
    private(set) var batch = 0
    private(set) var failures = 0
    private var awaitingHide = Set<WindowKey>()
    private var unsent = Set<WindowKey>()
    private var preflightRetried = Set<WindowKey>()
    var active:()->Bool = { true }
    private var expires:TimeInterval = 0
    private var now:()->TimeInterval
    var failed: (Int)->Void = { _ in }
    var wait:(TimeInterval)->Void = { Thread.sleep(forTimeInterval:$0) }
    init(_ os:DesktopWindows, now:@escaping ()->TimeInterval = {ProcessInfo.processInfo.systemUptime}) {
        self.os = os
        self.now = now
    }
    func reset() {
        phase = .idle
        original = nil
        saved.removeAll()
        uncertain.removeAll()
        unsent.removeAll()
        preflightRetried.removeAll()
        awaitingHide.removeAll()
        os.retainWindows([])
    }
    func forget(_ pid:pid_t) {
        saved.removeAll { $0.pid == pid }
        if original?.pid == pid { original = nil }
        trim()
    }
    private func trim() {
        unsent.formIntersection(saved)
        preflightRetried.formIntersection(saved)
        awaitingHide.formIntersection(saved)
        uncertain.formIntersection(saved)
        if saved.isEmpty { reset() }
        else { os.retainWindows(Set(saved)) }
    }
    private func report(_ count:Int) {
        if count > 0 { failures += count; failed(count) }
    }
    // Retry preflight once even if the first inspection was inconclusive.
    // Never retry pending writes, including those with missing replies.
    private func recordRestore(_ keys:[WindowKey],_ outcomes:[WindowKey:Outcome]) {
        unsent.subtract(keys)
        awaitingHide.subtract(keys)
        for key in keys where outcomes[key] == .notSubmitted {
            if preflightRetried.insert(key).inserted { unsent.insert(key) }
        }
        saved.removeAll { outcomes[$0] == .confirmed || outcomes[$0] == .excluded }
    }
    // Only send a deferred restore if no write has yet been submitted.
    @discardableResult func reconcile() -> WindowKey? {
        guard phase == .restoring else { return nil }
        guard active() else { reset(); return nil }
        let states = os.inspect(saved)
        guard active() else { reset(); return nil }
        var target = original.flatMap { states[$0] == .visible && !unsent.contains($0) ? $0 : nil }
        if now() < expires {
            let ready = saved.reversed().filter { unsent.contains($0) && states[$0] == .minimized }
            if !ready.isEmpty {
                let result = os.set(ready,minimized:false)
                guard active() else { reset(); return nil }
                if let original, result[original] == .confirmed { target = original }
                recordRestore(ready,result)
            }
        }
        saved.removeAll {
            (states[$0] == .visible && !awaitingHide.contains($0)) || states[$0] == .gone
        }
        if now() >= expires && !saved.isEmpty {
            report(saved.count)
            reset()
        } else { trim() }
        return target
    }
    // A write can outlive its per-window readback deadline. Check only
    // outstanding keys after the other applications have finished, without
    // repeating the action. Keep unknowns distinct for the next inversion.
    private func confirmHides() {
        guard !uncertain.isEmpty else { return }
        let until = now()+3
        for pause in [0.0,0.05,0.1,0.2,0.35,0.5,0.6,0.7] {
            if !active() || uncertain.isEmpty || now()+pause >= until { break }
            if pause > 0 { wait(pause) }
            guard active() else { return }
            let result = os.inspect(Array(uncertain))
            uncertain = uncertain.filter { result[$0] != .minimized && result[$0] != .gone }
            saved.removeAll { result[$0] == .gone }
        }
    }
    func toggle(front:pid_t?, unchanged:()->Bool) -> WindowKey? {
        guard active() else { reset(); return nil }
        if phase == .restoring {
            // A late restore has already consumed its press. If settled, this
            // press must start a new batch, even when CG lagged the AX reply.
            _ = reconcile()
            if phase == .restoring || !active() { return nil }
        }
        if phase == .hidden {
            phase = .restoring
            let states = os.inspect(saved)
            // An accepted hide may not have taken effect yet. Do not lose
            // ownership on the first stale visible read after a rapid toggle.
            awaitingHide = Set(uncertain.filter { states[$0] != .minimized })
            unsent = awaitingHide.union(saved.filter { states[$0] == .unknown || states[$0] == nil })
            let keys = saved.reversed().filter { states[$0] == .minimized }
            let focus = original
            guard active() else { reset(); return nil }
            let results = os.set(keys,minimized:false)
            // A preflight timeout is safe to revisit once. An AX write with
            // an ambiguous reply must never enter this set.
            guard active() else { reset(); return nil }
            recordRestore(keys,results)
            saved.removeAll {
                states[$0] == .gone || (states[$0] == .visible && !awaitingHide.contains($0))
            }
            uncertain = Set(saved)
            expires = now()+4
            trim()
            let target = focus.flatMap { results[$0] == .confirmed ? $0 : nil }
            let late = reconcile()
            return unchanged() ? (target ?? late) : nil
        }
        batch &+= 1
        var visible = os.snapshot(only:nil).filter { !$0.minimized }.map(\.key)
        guard !visible.isEmpty else { reset(); return nil }
        original = front.flatMap(os.focusedWindow).flatMap { visible.contains($0) ? $0 : nil }
        if let original, let i = visible.firstIndex(of:original) {
            visible.insert(visible.remove(at:i),at:0)
        }
        guard active() else { reset(); return nil }
        var results = os.set(visible,minimized:true)
        let retry = visible.filter { results[$0] == .notSubmitted }
        if active() && !retry.isEmpty {
            wait(0.15)
            guard active() else { reset(); return nil }
            let observed = os.inspect(retry)
            let stillVisible = retry.filter { observed[$0] == .visible }
            guard active() else { reset(); return nil }
            if !stillVisible.isEmpty {
                results.merge(os.set(stillVisible,minimized:true)) { _,new in new }
            }
        }
        saved = visible.filter {
            switch results[$0] {
            case .confirmed: return true
            case .pending,.uncertain: uncertain.insert($0); return true
            default: return false
            }
        }
        confirmHides()
        guard active() else { reset(); return nil }
        report(visible.filter{ results[$0] == .failed || results[$0] == .notSubmitted }.count)
        if let original, !saved.contains(original) { self.original = nil }
        phase = .hidden
        trim()
        return nil
    }
}
