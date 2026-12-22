import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationWillFinishLaunching(_ notification: Notification) {
    DefaultApp.listen()
    super.applicationWillFinishLaunching(notification)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// Folders dropped on the Dock icon or opened with this app.
  override func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls where url.isFileURL { Native.shared.open(url.path) }
  }
}
