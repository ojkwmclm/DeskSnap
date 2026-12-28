import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let n = Int(CommandLine.arguments[1])!
let path = CommandLine.arguments[2]
let windows = (0...n).map { i -> NSWindow in
    let w = NSWindow(contentRect:NSRect(x:50+i*20,y:140+i*14,width:270,height:110),
                     styleMask:[.titled,.miniaturizable,.closable],backing:.buffered,defer:false)
    w.title = "DeskSnap QA \(n) · \(i)"
    w.orderFront(nil)
    return w
}
DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { windows[n].miniaturize(nil) }
var seq = 0
let parent = getppid()
Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { _ in
    if getppid() != parent { exit(0) }
    seq += 1
    let flags = windows.map { $0.isMiniaturized ? "1":"0" }.joined()
    let ids = windows.map { String($0.windowNumber) }.joined(separator:",")
    try! "\(seq) \(flags) \(ids)".write(toFile:path,atomically:true,encoding:.utf8)
}
app.run()
