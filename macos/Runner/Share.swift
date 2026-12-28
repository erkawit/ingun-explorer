import Cocoa

/// Sends files on to other apps, which use the person's own account there.
enum Share {
  private static let apps = [
    "line": ["jp.naver.line.mac"],
    "telegram": ["ru.keepcoder.Telegram", "com.tdesktop.Telegram", "org.telegram.desktop"],
    "compress": ["com.ingun.compress"],
    "editor": ["com.ingunsofttech.texteditor"],
  ]

  static func has(_ app: String) -> Bool {
    (apps[app] ?? []).contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
  }

  /// Opens the app, with files if there are any.
  static func open(_ app: String, _ paths: [String] = []) -> Bool {
    for id in apps[app] ?? [] {
      if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
        let how = NSWorkspace.OpenConfiguration()
        if paths.isEmpty {
          NSWorkspace.shared.openApplication(at: url, configuration: how)
        } else {
          NSWorkspace.shared.open(paths.map { URL(fileURLWithPath: $0) }, withApplicationAt: url, configuration: how)
        }
        return true
      }
    }
    return false
  }

  static func sheet(_ paths: [String], in view: NSView?) -> Bool {
    guard let view = view, let window = view.window, !paths.isEmpty else { return false }
    let at = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
    let picker = NSSharingServicePicker(items: paths.map { URL(fileURLWithPath: $0) })
    picker.show(relativeTo: NSRect(x: at.x, y: at.y, width: 1, height: 1), of: view, preferredEdge: .minY)
    return true
  }

  static func mail(_ paths: [String], to: [String], subject: String, text: String) -> Bool {
    let items: [Any] = (text.isEmpty ? [] : [text]) + paths.map { URL(fileURLWithPath: $0) }
    guard let s = NSSharingService(named: .composeEmail), s.canPerform(withItems: items) else { return false }
    s.recipients = to
    s.subject = subject
    s.perform(withItems: items)
    return true
  }

  static func url(_ text: String) -> Bool {
    URL(string: text).map { NSWorkspace.shared.open($0) } ?? false
  }
}
