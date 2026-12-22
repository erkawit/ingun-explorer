import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

/// Programs that open a kind of file. The id is the path of the program; an
/// empty one is whichever macOS itself would use.
enum Apps {
  private static func info(_ app: URL, _ id: String? = nil) -> [String: Any] {
    var name = FileManager.default.displayName(atPath: app.path)
    if name.hasSuffix(".app") { name.removeLast(4) }
    var out: [String: Any] = ["id": id ?? app.path, "name": name]
    if let png = icon(app) { out["icon"] = FlutterStandardTypedData(bytes: png) }
    return out
  }

  private static func icon(_ app: URL) -> Data? {
    let side = 64
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSWorkspace.shared.icon(forFile: app.path).draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
  }

  /// A file on a server is not here yet, so only its type can be asked about.
  private static func type(_ path: String) -> UTType? { UTType(filenameExtension: (path as NSString).pathExtension) }

  private static func usual(_ path: String) -> URL? {
    if FileManager.default.fileExists(atPath: path) { return NSWorkspace.shared.urlForApplication(toOpen: URL(fileURLWithPath: path)) }
    return type(path).flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
  }

  static func appFor(_ path: String, _ id: String) -> [String: Any]? {
    if id.isEmpty { return usual(path).map { info($0, "") } }
    return FileManager.default.fileExists(atPath: id) ? info(URL(fileURLWithPath: id)) : nil
  }

  static func appsFor(_ path: String) -> [[String: Any]] {
    let first = usual(path)
    let all = FileManager.default.fileExists(atPath: path)
      ? NSWorkspace.shared.urlsForApplications(toOpen: URL(fileURLWithPath: path))
      : type(path).map { NSWorkspace.shared.urlsForApplications(toOpen: $0) } ?? []
    // The same program can lie in more than one place.
    var seen = Set<String>()
    let key = { (u: URL) in Bundle(url: u)?.bundleIdentifier ?? u.path }
    if let first = first { seen.insert(key(first)) }
    if let own = Bundle.main.bundleIdentifier { seen.insert(own) }
    let rest = all.filter { seen.insert(key($0)).inserted }
    return (first.map { [info($0, "")] } ?? []) + rest.map { info($0) }
  }

  static func open(_ path: String, _ id: String, _ done: @escaping (Bool) -> Void) {
    guard !id.isEmpty, FileManager.default.fileExists(atPath: id) else { return done(false) }
    NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: URL(fileURLWithPath: id), configuration: NSWorkspace.OpenConfiguration()) { app, _ in
      DispatchQueue.main.async { done(app != nil) }
    }
  }

  static func pick(_ window: NSWindow?, _ done: @escaping ([String: Any]?) -> Void) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.application]
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    let answer = { (r: NSApplication.ModalResponse) in done(r == .OK ? panel.url.map { info($0) } : nil) }
    if let window = window { panel.beginSheetModal(for: window, completionHandler: answer) } else { panel.begin(completionHandler: answer) }
  }
}
