import AppKit
import UniformTypeIdentifiers
setbuf(stdout, nil)
func log(_ s: String) { let h = fopen("/tmp/f.log", "a")!; fputs(s + "\n", h); fclose(h) }
let a = CommandLine.arguments, ws = NSWorkspace.shared
func wait(_ t: Double) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
switch a.count > 1 ? a[1] : "" {
case "who":
  print("ut:", ws.urlForApplication(toOpen: .folder)?.path ?? "-", "dir:", ws.urlForApplication(toOpen: URL(fileURLWithPath: "/tmp/Box"))?.path ?? "-",
    "role:", LSCopyDefaultRoleHandlerForContentType("public.folder" as CFString, .all)?.takeRetainedValue() ?? "-" as CFString)
case "api":
  for t in [UTType.folder, UTType.directory] {
    ws.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: t) { e in print("api", t, e.map { "\($0 as NSError)" } ?? "ok") }
    wait(5)
  }
case "old":
  for r in [LSRolesMask.all, .viewer] { print("old", LSSetDefaultRoleHandlerForContentType("public.folder" as CFString, r, a[2] as CFString)) }
case "text": print("text:", ws.urlForApplication(toOpen: .plainText)?.path ?? "-")
case "root": print(ws.selectFile(nil, inFileViewerRootedAtPath: a[2])); wait(2)
case "reveal":
  ws.activateFileViewerSelecting([URL(fileURLWithPath: a[2])]); wait(2)
default:
  class D: NSObject, NSApplicationDelegate {
    func application(_ s: NSApplication, open u: [URL]) { log("open \(u)") }
    @objc func ev(_ e: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) { log("reveal \(e)") }
  }
  let d = D(), app = NSApplication.shared
  NSAppleEventManager.shared().setEventHandler(d, andSelector: #selector(D.ev(_:reply:)), forEventClass: 0x6D69_7363, andEventID: 0x6D76_6973)
  app.delegate = d; log("started"); app.run()
}
