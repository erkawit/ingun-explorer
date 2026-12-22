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

    RegisterGeneratedPlugins(registry: flutterViewController)
    Native.shared.attach(flutterViewController)

    super.awakeFromNib()
  }
}
