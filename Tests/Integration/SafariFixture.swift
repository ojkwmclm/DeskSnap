import AppKit
@main enum SafariFixture {
 static func main() throws {
  let args=CommandLine.arguments
  guard args.count==4, args[1].hasPrefix("/"), let first=Int(args[2]),let end=Int(args[3]),
        first>=1, first<=end, end<=12,
        let app=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.Safari").first,
        let bundle=app.bundleURL else {print("Usage: SafariFixture /absolute/fixture/path first last");exit(2)}
  let s=WorkbookScope(app,URL(fileURLWithPath:args[1]))
  s.ext="html"
  let ax=AXUIElementCreateApplication(app.processIdentifier)
  func children(_ e:AXUIElement)->[AXUIElement] {s.value(e,"AXChildren") as? [AXUIElement] ?? []}
  func title(_ e:AXUIElement)->String {s.value(e,"AXTitle") as? String ?? ""}
  func active(_ i:Int)->Bool {
   guard let w=s.value(ax,"AXFocusedWindow"),CFGetTypeID(w)==AXUIElementGetTypeID() else {return false}
   return s.safariPath(w as! AXUIElement)==s.file(i).path
  }
  let pause=URL(fileURLWithPath:args[0]).deletingLastPathComponent().appendingPathComponent("PAUSE")
  guard !FileManager.default.fileExists(atPath:pause.path) else {print("PAUSED");return}
  for i in 0...end {
   let file=s.file(i)
   guard file.resolvingSymlinksInPath().path == file.path,
         try String(contentsOf:file,encoding:.utf8)=="<title>DeskSnap QA</title>DeskSnap QA"
         else {print("Unexpected fixture",i);exit(2)}
  }
  app.activate(options:[])
  Thread.sleep(forTimeInterval:0.5)
  for i in first...end {
   if FileManager.default.fileExists(atPath:pause.path) {print("PAUSED");return}
   if s.identify(i) {print("ready",i);continue}
   if !active(i) {
    if i>0,s.identify(i-1),let prev=s.known.values.first(where:{s.safariPath($0)==s.file(i-1).path}) {
      _=AXUIElementPerformAction(prev,kAXRaiseAction as CFString)
      Thread.sleep(forTimeInterval:0.3)
    }
    guard i>0, s.identify(i-1),active(i-1) else {print("STOP non-fixture front",i);exit(3)}
    NSWorkspace.shared.open([s.file(i)],withApplicationAt:bundle,configuration:NSWorkspace.OpenConfiguration(),completionHandler:nil)
    for _ in 0..<45 { Thread.sleep(forTimeInterval:0.15);if active(i) {break} }
   }
   if s.identify(i) {continue}
   guard active(i),let bar=s.value(ax,"AXMenuBar"),NSWorkspace.shared.frontmostApplication?.processIdentifier==app.processIdentifier else {print("FAIL active",i);exit(4)}
   let names=["将标签页移到新窗口","Move Tab to New Window"]
   var moved=false
   for parent in children(bar as! AXUIElement) where ["窗口","Window"].contains(title(parent)) {
    guard let menu=children(parent).first else {continue}
    _=AXUIElementPerformAction(parent,kAXPressAction as CFString)
    Thread.sleep(forTimeInterval:0.25)
    guard let item=children(menu).first(where:{names.contains(title($0))}),s.value(item,"AXEnabled") as? Bool == true,active(i) else {
      _=AXUIElementPerformAction(menu,kAXCancelAction as CFString);print("FAIL split disabled");exit(5)
    }
    moved=AXUIElementPerformAction(item,kAXPressAction as CFString) == .success
   }
   for _ in 0..<30 {Thread.sleep(forTimeInterval:0.12);if s.identify(i){break}}
   guard moved,s.identify(i) else {print("FAIL split",i,moved);exit(6)}
   print("independent",i+1);fflush(stdout)
  }
 }
}
