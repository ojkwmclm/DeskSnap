import Foundation
import Carbon.HIToolbox

final class Fake:DesktopWindows {
    var items:[ManagedWindow]
    var clock:TimeInterval = 0
    var complete = [WindowKey:TimeInterval]()
    var delays = [WindowKey:TimeInterval]()
    var lateHide:WindowKey?
    var stalledPreflight = Set<WindowKey>()
    var denied = Set<WindowKey>()
    var gone = Set<WindowKey>()
    var unknown = Set<WindowKey>()
    var writes = [(WindowKey,Bool)]()
    var retained = Set<WindowKey>()
    var focus:WindowKey?
    init(_ count:Int = 8) {
        items = (0...count).map { i in
            ManagedWindow(key:WindowKey(pid:i < 5 ? 1 : 2,id:UInt32(i)),minimized:i == count)
        }
        focus = items[0].key
    }
    func snapshot(only pid:pid_t?)->[ManagedWindow] { items.filter { !gone.contains($0.key) } }
    func focusedWindow(for pid:pid_t)->WindowKey? { focus?.pid == pid ? focus : nil }
    func retainWindows(_ keys:Set<WindowKey>) { retained = keys }
    func inspect(_ keys:[WindowKey])->[WindowKey:Observation] {
        var result = [WindowKey:Observation]()
        for i in items.indices where keys.contains(items[i].key) {
            let k = items[i].key
            if let end = complete[k], end <= clock {
                items[i].minimized = false
                complete[k] = nil
            }
            result[k] = gone.contains(k) ? .gone : unknown.contains(k) ? .unknown :
                items[i].minimized ? .minimized : .visible
        }
        return result
    }
    func set(_ keys:[WindowKey],minimized:Bool)->[WindowKey:Outcome] {
        var result = [WindowKey:Outcome]()
        for key in keys {
            precondition(!gone.contains(key) && !unknown.contains(key))
            let i = items.firstIndex { $0.key == key }!
            if stalledPreflight.remove(key) != nil { result[key] = .notSubmitted; continue }
            guard !denied.contains(key) else { result[key] = .failed; continue }
            precondition(items[i].minimized != minimized)
            writes.append((key,minimized))
            if minimized && key == lateHide {
                result[key] = .uncertain
            } else if !minimized, let d = delays[key] {
                complete[key] = clock+d
                result[key] = key.id % 2 == 0 ? .pending : .uncertain
            } else {
                items[i].minimized = minimized
                result[key] = .confirmed
            }
        }
        return result
    }
}
final class Keys:DesktopKeyRegistry {
    var enabled = true
    var onEvent:((UInt32,Bool)->Bool)?
    func install(keyCode:UInt32,modifiers:UInt32,id:UInt32)->Bool {
        enabled && keyCode == UInt32(kVK_ANSI_D) && modifiers == UInt32(cmdKey)
    }
    func remove(id:UInt32) {}
}

@main enum Checks {
    static func main() {
        let k = Keys()
        var count = 0
        let hot = DesktopHotKey(registry:k) { count += 1 }
        precondition(hot.register(.commandD))
        for flag in [true,true,false,true,false] { precondition(k.onEvent?(1,flag) == true) }
        precondition(count == 2)
        for _ in 0..<500 { _ = k.onEvent?(1,true) }
        precondition(count == 3)
        hot.resync()
        _ = k.onEvent?(1,true)
        precondition(count == 4)
        hot.stop()
        k.enabled = false
        precondition(!hot.register(.commandD))
        k.enabled = true
        precondition(hot.register(.commandD) && k.onEvent?(1,true) == false)
        for n in 1...100 {
            let gate = IntentGate()
            precondition(gate.enqueue(front:1,time:0))
            let first = gate.next()!
            for i in 1..<n { precondition(!gate.enqueue(front:1,time:Double(i)*0.03)) }
            precondition(gate.valid(first,latest:true) == (n == 1))
            precondition((gate.next() != nil) == (n%2 == 0))
            precondition(gate.next() == nil)
            gate.invalidate()
            precondition(!gate.valid(first))
        }
        print("PASS hotkey hold, lost release resync, stale ID, conflict, intent parity 1...100, cancellation")
        let fake = Fake()
        let batch = WindowSwitch(fake,now:{fake.clock})
        func toggle()->WindowKey? { batch.toggle(front:1,unchanged:{true}) }
        let keys = fake.items.map(\.key)
        for _ in 0..<100 {
            _ = toggle()
            precondition(fake.items.allSatisfy(\.minimized) && batch.saved.count == 8)
            precondition(toggle() == keys[0] && batch.saved.isEmpty && fake.retained.isEmpty)
            precondition(fake.items.filter(\.minimized).count == 1)
        }
        fake.delays = Dictionary(uniqueKeysWithValues:keys.prefix(5).map { ($0,2.5) })
        _ = toggle()
        _ = toggle()
        precondition(batch.saved.count == 5 && batch.phase == .restoring)
        fake.clock = 3
        _ = toggle()
        precondition(batch.phase == .hidden && batch.saved.count == 8)
        fake.delays = [:]
        _ = toggle()
        precondition(batch.phase == .idle)
        print("PASS 100 cycles, protected sibling, 8 restored/3 confirmed, next press starts fresh")
        _ = toggle()
        for i in 0..<8 { fake.items[i].minimized = false }
        fake.items.append(ManagedWindow(key:WindowKey(pid:4,id:20),minimized:false))
        precondition(toggle() == nil && batch.phase == .idle && !fake.items.last!.minimized)
        _ = toggle()
        fake.items[0].minimized = false
        fake.gone.insert(keys[1])
        batch.forget(2)
        precondition(toggle() == nil && !fake.items[0].minimized && fake.items[1].minimized)
        precondition(fake.items[6].minimized && batch.saved.isEmpty)
        _ = toggle()
        batch.reset()
        precondition(batch.saved.isEmpty && fake.retained.isEmpty)
        print("PASS manual restore all/partial, intervening window, closed window, app exit, no substitute focus, Space reset")
        var seed:UInt64 = 12345
        func random()->UInt64 { seed = seed &* 6364136223846793005 &+ 1; return seed >> 32 }
        let times = [0.10,0.219,0.22,0.221,0.249,0.25,0.251,0.65,1.149,1.15,1.151,1.50,2.50]
        for _ in 0..<5000 {
            let os = Fake()
            let w = WindowSwitch(os,now:{os.clock})
            for key in keys.prefix(8) {
                if random()%11 == 0 { os.denied.insert(key) }
                if random()%2 == 0 { os.delays[key] = times[Int(random()%UInt64(times.count))] }
            }
            _ = w.toggle(front:1,unchanged:{true})
            let assigned = Set(keys.prefix(8)).subtracting(os.denied)
            precondition(os.retained == assigned)
            for key in assigned where random()%5 == 0 { os.unknown.insert(key) }
            _ = w.toggle(front:1,unchanged:{true})
            os.unknown = []
            os.clock = 0.15
            _ = w.reconcile()
            os.clock = 3.5
            _ = w.reconcile()
            precondition(w.phase == .idle && os.retained.isEmpty && os.items.last!.minimized)
            precondition(os.writes.count == 2*assigned.count && os.items.dropLast().allSatisfy { !$0.minimized })
        }
        let slow = Fake(1)
        slow.lateHide = keys[0]
        let late = WindowSwitch(slow,now:{slow.clock})
        late.wait = { slow.clock += $0 }
        _ = late.toggle(front:1,unchanged:{true})
        _ = late.toggle(front:1,unchanged:{true})
        precondition(late.phase == .restoring && slow.writes.count == 1)
        slow.clock += 0.25
        slow.items[0].minimized = true
        _ = late.reconcile()
        precondition(late.phase == .idle && slow.writes.count == 2 && !slow.items[0].minimized)
        print("PASS stale visible read after accepted minimize, one deferred restore")
        let delayed = Fake(5)
        delayed.lateHide = keys[0]

        let verified = WindowSwitch(delayed,now:{delayed.clock})
        verified.wait = { delay in
            delayed.unknown.insert(keys[0])
            delayed.clock += delay
            if delayed.clock >= 0.65 {
                delayed.unknown.removeAll()
                delayed.items[0].minimized = true
            }
        }
        _ = verified.toggle(front:1,unchanged:{true})
        precondition(verified.uncertain.isEmpty && delayed.writes.count == 5 && verified.saved.count == 5)
        _ = verified.toggle(front:1,unchanged:{true})
        precondition(verified.phase == .idle && delayed.writes.count == 10)
        print("PASS five-window batch with one delayed minimize and no repeat write")
        let transport = Fake(5)
        let retried = WindowSwitch(transport)
        retried.wait = { _ in }
        transport.stalledPreflight.insert(keys[1])
        _ = retried.toggle(front:1,unchanged:{true})
        precondition(retried.saved.count == 5 && transport.writes.count == 5)
        transport.stalledPreflight.insert(keys[0])
        precondition(retried.toggle(front:1,unchanged:{true}) == keys[0])
        precondition(retried.phase == .idle && transport.writes.count == 10)
        print("PASS preflight failure before both directions, exactly one write per window")
        let deferred = Fake(1)
        let recovery = WindowSwitch(deferred,now:{deferred.clock})
        _ = recovery.toggle(front:1,unchanged:{true})
        deferred.unknown.insert(keys[0])
        _ = recovery.toggle(front:1,unchanged:{true})
        deferred.unknown.removeAll()
        deferred.stalledPreflight.insert(keys[0])
        _ = recovery.reconcile()
        precondition(deferred.writes.count == 1 && recovery.phase == .restoring)
        precondition(recovery.reconcile() == keys[0])
        precondition(deferred.writes.count == 2 && recovery.phase == .idle)
        let interrupted = Fake(1)
        let cancelled = WindowSwitch(interrupted)
        var valid = true
        cancelled.active = { valid }
        cancelled.wait = { _ in valid = false }
        interrupted.stalledPreflight.insert(keys[0])
        _ = cancelled.toggle(front:1,unchanged:{true})
        precondition(cancelled.phase == .idle && interrupted.writes.isEmpty)
        precondition(interrupted.retained.isEmpty)
        print("PASS delayed identity after unknown observation, cancellation during retry")
        let stalled = Fake()
        let manager = WindowSwitch(stalled,now:{stalled.clock})
        _ = manager.toggle(front:1,unchanged:{true})
        stalled.unknown = Set(keys)
        _ = manager.toggle(front:1,unchanged:{true})
        stalled.clock = 5
        _ = manager.reconcile()
        precondition(manager.phase == .idle && manager.failures == 8 && stalled.writes.count == 8)
        print("PASS 5000 deterministic fault combinations, unknown read, pending/uncertain reply, timeout without duplicate writes")
    }
}
