#if LOCAL_WINDOWS
import AppKit
@main enum LocalWindows {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let windows = (0..<3).map { i -> NSWindow in
            let w = NSWindow(contentRect:NSRect(x:60+i*36,y:160+i*36,width:320,height:128),
                             styleMask:[.titled,.miniaturizable,.closable],backing:.buffered,defer:false)
            w.title = "DeskSnap test \(i+1)"
            w.orderFront(nil)
            return w
        }
        let pid = getpid()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {
            windows[2].miniaturize(nil)
            DispatchQueue.global().async {
                let api = AXWindows()
                api.allowed = { true }
                let controller = WindowSwitch(api)
                func expect(_ flags:[Bool]) {
                    for _ in 0..<60 {
                        Thread.sleep(forTimeInterval:0.05)
                        if DispatchQueue.main.sync(execute:{windows.map(\.isMiniaturized) == flags}) {
                            print("PASS",flags)
                            Thread.sleep(forTimeInterval:0.45)
                            return
                        }
                    }
                    print("FAIL expected",flags,"observed",DispatchQueue.main.sync {windows.map(\.isMiniaturized)})
                    exit(1)
                }
                expect([false,false,true])
                for cycle in 0..<2 {
                    print("visible",api.snapshot(only:nil).count)
                    _ = controller.toggle(front:pid,unchanged:{false})
                    expect([true,true,true])
                    if cycle == 1 {
                        DispatchQueue.main.sync { windows[0].deminiaturize(nil) }
                        expect([false,true,true])
                    }
                    _ = controller.toggle(front:pid,unchanged:{false})
                    expect([false,false,true])
                }
                exit(0)
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+25) { exit(2) }
        app.run()
    }
}
#endif
