import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    let size = NSSize(width: 1280, height: 800)
    let desk = NSScreen.main?.visibleFrame ?? NSRect(origin: .zero, size: size)
    let frame = NSSize(width: min(size.width, desk.width - 40), height: min(size.height, desk.height - 40))
    self.setFrame(NSRect(x: desk.midX - frame.width / 2, y: desk.midY - frame.height / 2, width: frame.width, height: frame.height), display: true)
    self.minSize = NSSize(width: 380, height: 420)
    self.title = "IngUn Explorer"
    if Native.isSetup { becomeInstaller(NSSize(width: 920, height: 580)) }

    RegisterGeneratedPlugins(registry: flutterViewController)
    Native.shared.attach(flutterViewController)
    Radio.shared.attach(flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  /// The installer's look: fixed size, with the content under the title bar.
  private func becomeInstaller(_ size: NSSize) {
    styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
    titlebarAppearsTransparent = true
    titleVisibility = .hidden
    minSize = size
    isRestorable = false
    setContentSize(size)
    center()
  }
}
