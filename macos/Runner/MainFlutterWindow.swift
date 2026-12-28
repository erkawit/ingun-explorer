import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    // macOS would bring back the size from before a restart.
    self.isRestorable = false
    fill(NSScreen.main)
    self.minSize = NSSize(width: 380, height: 420)
    self.title = "IngUn Explorer"
    if Native.isSetup { becomeInstaller(NSSize(width: 920, height: 580)) }

    RegisterGeneratedPlugins(registry: flutterViewController)
    Native.shared.attach(flutterViewController)
    Radio.shared.attach(flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  /// All of the screen between the menu bar and the Dock.
  func fill(_ screen: NSScreen?) {
    setFrame(screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800), display: true)
  }

  /// For a folder that another program opens.
  func comeForward() {
    if Native.isSetup { return }
    if isMiniaturized { deminiaturize(nil) }
    if !styleMask.contains(.fullScreen) { fill(screen ?? NSScreen.main) }
  }

  /// The installer's look: fixed size, with the content under the title bar.
  private func becomeInstaller(_ size: NSSize) {
    styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
    titlebarAppearsTransparent = true
    titleVisibility = .hidden
    minSize = size
    setContentSize(size)
    center()
  }
}
