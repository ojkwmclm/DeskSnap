import Foundation
import Carbon.HIToolbox
final class Fake: DesktopWindows {
    var items = [ManagedWindow]()
    var fail = false
    func snapshot(only pid:pid_t?) -> [ManagedWindow] { items }
    func focusedWindow(for pid:pid_t) -> WindowKey? { nil }
    func retainWindows(_ keys:Set<WindowKey>) {}
    func set(_ keys:[WindowKey], minimized:Bool) -> Set<WindowKey> {
        if fail { return [] }
        var done = Set<WindowKey>()
        for i in items.indices where keys.contains(items[i].key) && items[i].minimized != minimized {
            items[i].minimized = minimized
            done.insert(items[i].key)
        }
        return done
    }
    func restoreStack(_ keys:[WindowKey], unchanged:()->Bool) -> Set<WindowKey> {
        set(keys,minimized:false)
    }
}
final class Keys: DesktopKeyRegistry {
    var onEvent: ((UInt32,Bool)->Bool)?
    func install(keyCode: UInt32,modifiers: UInt32,id:UInt32) -> Bool {
        keyCode == UInt32(kVK_ANSI_D) && modifiers == UInt32(cmdKey)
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
    let os = Fake(), w = WindowSwitch(os)
    // Multiple workbooks can share a process. Restore only the visible pair.
    let excel = Fake(), batch = WindowSwitch(excel)
    excel.items = (1...3).map { ManagedWindow(key:WindowKey(pid:42,id:UInt32($0)),minimized:$0 == 3) }
    for _ in 0..<3 {
        precondition(batch.toggle(front:42,unchanged:{true}) == nil)
        precondition(excel.items.allSatisfy(\.minimized))
        precondition(batch.toggle(front:42,unchanged:{true}) == excel.items[0].key)
        precondition(excel.items.map(\.minimized) == [false,false,true])
    }
    print("PASS same-process window group and pre-minimized sibling")
    os.items = (1...3).map { ManagedWindow(key:WindowKey(pid:Int32($0),id:UInt32($0)),minimized:$0 == 3) }
    func toggle() -> WindowKey? { w.toggle(front:2,unchanged:{true}) }
    for _ in 0..<100 {
        precondition(toggle() == nil && os.items.allSatisfy(\.minimized))
        precondition(toggle()?.pid == 2 && os.items.map(\.minimized) == [false,false,true])
    }
    _ = toggle()
    os.fail = true
    precondition(toggle() == nil)
    os.fail = false
    w.forget(2)
    precondition(toggle()?.pid == 1 && os.items.map(\.minimized) == [false,true,true])
    _ = toggle()
    w.reset()
    precondition(toggle() == nil && os.items.allSatisfy(\.minimized))
    os.items[0].minimized = false
    os.items[1].minimized = false
    _ = toggle()
    let extra = ManagedWindow(key:WindowKey(pid:4,id:4),minimized:false)
    os.items.append(extra)
    guard toggle()?.pid == 2, os.items.map(\.minimized) == [false,false,true,false] else {
        print("FAIL second press replaced the saved group when a new window appeared")
        exit(1)
    }
    _ = toggle()
    os.items[0].minimized = false
    _ = toggle()
    precondition(os.items.map(\.minimized) == [false,false,true,false])
    _ = toggle()
    precondition(os.items.allSatisfy(\.minimized))
    print("PASS intervening window, manual partial restore and next cycle")
    print("PASS command-D, held key, 100 cycles, focus, pre-minimized, retry, exit, Space reset")
 }
}
