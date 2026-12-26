import CryptoKit
import Flutter
import MessageUI
import UIKit
import UniformTypeIdentifiers

/// The iPhone and iPad half of lib/core/native.dart.
///
/// An app sees only its own folder here, and folders the person chose for it:
/// in iCloud Drive, on a USB drive, or from another app.
final class Native: NSObject {
  static let shared = Native()
  private var channel: FlutterMethodChannel?
  private let folders = Folders()
  private var picking: FlutterResult?
  private var pings: OperationQueue = {
    let q = OperationQueue()
    q.maxConcurrentOperationCount = 32
    return q
  }()

  func attach(_ messenger: FlutterBinaryMessenger) {
    let c = FlutterMethodChannel(name: "ingun/native", binaryMessenger: messenger)
    c.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    channel = c
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let a = call.arguments as? [String: Any] ?? [:]
    let path = a["path"] as? String ?? ""
    let paths = a["paths"] as? [String] ?? []
    switch call.method {
    case "volumes": folders.run(result) { $0.volumes() }
    case "addFolder": pickFolder(result)
    case "eject":
      folders.run(result) {
        $0.forget(path)
        return ["state": "ok"]
      }
    case "open": result(open(path))
    case "shareSheet": result(share(paths))
    case "mailTo":
      result(mail(paths, a["to"] as? [String] ?? [], a["subject"] as? String ?? "", a["text"] as? String ?? ""))
    case "openUrl":
      guard let url = URL(string: a["url"] as? String ?? "") else { return result(false) }
      UIApplication.shared.open(url) { result($0) }
    case "thumb": Pages.thumbnail(path, a["size"] as? Int ?? 256) { result($0.map { FlutterStandardTypedData(bytes: $0) }) }
    case "pdfPages": background(result) { Pages.sizes(path) }
    case "pdfPage":
      let page = a["page"] as? Int ?? 0, width = a["width"] as? Int ?? 800
      background(result) { Pages.page(path, page, width).map { FlutterStandardTypedData(bytes: $0) } }
    case "appearance":
      let style: UIUserInterfaceStyle = a["style"] as? String == "dark" ? .dark : a["style"] as? String == "light" ? .light : .unspecified
      window?.overrideUserInterfaceStyle = style
      result(nil)
    case "service":
      keepAwake(a["text"] is String)
      result(nil)
    case "ping":
      let ip = a["ip"] as? String ?? ""
      pings.addOperation {
        let ms = Ping.once(ip, wait: 0.9)
        DispatchQueue.main.async { result(ms) }
      }
    case "deviceName": result(UIDevice.current.name)
    case "protect", "unprotect":
      guard let data = (a["data"] as? FlutterStandardTypedData)?.data else { return result(nil) }
      do {
        let key = try secretKey()
        let out = call.method == "protect"
          ? try AES.GCM.seal(data, using: key).combined!
          : try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
        result(FlutterStandardTypedData(bytes: out))
      } catch {
        result(FlutterError(code: "crypt", message: error.localizedDescription, details: nil))
      }
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func background(_ result: @escaping FlutterResult, _ work: @escaping () -> Any?) {
    DispatchQueue.global(qos: .userInitiated).async {
      let r = work()
      DispatchQueue.main.async { result(r) }
    }
  }

  // MARK: the system's own windows

  private var window: UIWindow? {
    let all = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
    return all.first { $0.isKeyWindow } ?? all.first
  }

  /// Shows [c] over whatever is open; false when nothing can be shown.
  private func show(_ c: UIViewController) -> Bool {
    guard var top = window?.rootViewController else { return false }
    while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
    // An iPad shows some of these as a bubble, which needs a place to point at.
    if let bubble = c.popoverPresentationController {
      bubble.sourceView = top.view
      bubble.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
      bubble.permittedArrowDirections = []
    }
    top.present(c, animated: true)
    return true
  }

  private func open(_ path: String) -> Bool {
    if let v = Viewer.of(URL(fileURLWithPath: path)) { return show(v) }
    return share([path])
  }

  private func share(_ paths: [String]) -> Bool {
    !paths.isEmpty && show(UIActivityViewController(activityItems: paths.map { URL(fileURLWithPath: $0) }, applicationActivities: nil))
  }

  private func mail(_ paths: [String], _ to: [String], _ subject: String, _ text: String) -> Bool {
    guard MFMailComposeViewController.canSendMail() else { return false }
    let m = MFMailComposeViewController()
    m.mailComposeDelegate = self
    m.setToRecipients(to)
    m.setSubject(subject)
    m.setMessageBody(text, isHTML: false)
    for p in paths {
      let url = URL(fileURLWithPath: p)
      guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
      let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
      m.addAttachmentData(d, mimeType: type, fileName: url.lastPathComponent)
    }
    return show(m)
  }

  private func pickFolder(_ result: @escaping FlutterResult) {
    picking?(nil)
    let c = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
    c.delegate = self
    picking = result
    if !show(c) {
      picking = nil
      result(nil)
    }
  }

  // MARK: long transfers

  private var extra = UIBackgroundTaskIdentifier.invalid

  /// While files move, the screen stays on. After a switch to another app iOS
  /// grants a short while more and then suspends this one.
  private func keepAwake(_ on: Bool) {
    UIApplication.shared.isIdleTimerDisabled = on
    if on && extra == .invalid {
      extra = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endExtra() }
    } else if !on {
      endExtra()
    }
  }

  private func endExtra() {
    guard extra != .invalid else { return }
    UIApplication.shared.endBackgroundTask(extra)
    extra = .invalid
  }

  // MARK: passwords

  /// A random key in this device's keychain, readable by this app alone.
  private func secretKey() throws -> SymmetricKey {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.ingun.explorer",
      kSecAttrAccount as String: "connections",
    ]
    var found: CFTypeRef?
    let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { a, _ in a } as CFDictionary, &found)
    if status == errSecSuccess, let d = found as? Data { return SymmetricKey(data: d) }
    // With any other trouble a new key would lose what the old one protects.
    guard status == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    let key = SymmetricKey(size: .bits256)
    let own: [String: Any] = [
      kSecValueData as String: key.withUnsafeBytes { Data($0) },
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let added = SecItemAdd(query.merging(own) { a, _ in a } as CFDictionary, nil)
    guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
    return key
  }
}

extension Native: UIDocumentPickerDelegate, MFMailComposeViewControllerDelegate {
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let result = picking else { return }
    picking = nil
    guard let url = urls.first else { return result(nil) }
    folders.run(result) { $0.add(url) }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    picking?(nil)
    picking = nil
  }

  func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
    controller.dismiss(animated: true)
  }
}

/// The app's own folder and the ones the person chose. The system hands out a
/// "bookmark" for each of those, which opens it again after a restart.
final class Folders {
  private static let key = "folders"
  private let queue = DispatchQueue(label: "ingun.folders", qos: .userInitiated)
  private var open: [Data: URL] = [:]

  private var saved: [Data] {
    get { UserDefaults.standard.array(forKey: Folders.key) as? [Data] ?? [] }
    set { UserDefaults.standard.set(newValue, forKey: Folders.key) }
  }

  /// Off the main thread, since a drive or iCloud can take a while to answer.
  func run(_ result: @escaping FlutterResult, _ work: @escaping (Folders) -> Any?) {
    queue.async {
      let r = work(self)
      DispatchQueue.main.async { result(r) }
    }
  }

  private static let own = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

  func volumes() -> [[String: Any]] {
    let v = try? Folders.own.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
    var out: [[String: Any]] = [[
      "path": Folders.own.path, "label": "IngUn Explorer", "removable": false,
      "free": Int(v?.volumeAvailableCapacityForImportantUsage ?? 0), "total": v?.volumeTotalCapacity ?? 0,
    ]]
    for b in saved {
      guard let url = reach(b) else { continue }
      out.append(["path": url.path, "label": Folders.name(url), "removable": false, "picked": true, "free": 0, "total": 0])
    }
    return out
  }

  private static func name(_ url: URL) -> String {
    (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? url.lastPathComponent
  }

  /// Opens a chosen folder, or returns nil while its drive is unplugged.
  private func reach(_ b: Data) -> URL? {
    if let u = open[b] {
      if FileManager.default.fileExists(atPath: u.path) { return u }
      // It may come back at another place, so it is looked up anew then.
      u.stopAccessingSecurityScopedResource()
      open[b] = nil
    }
    var stale = false
    guard let u = try? URL(resolvingBookmarkData: b, bookmarkDataIsStale: &stale), u.startAccessingSecurityScopedResource() else { return nil }
    guard FileManager.default.fileExists(atPath: u.path) else {
      u.stopAccessingSecurityScopedResource()
      return nil
    }
    var now = b
    if stale, let fresh = try? u.bookmarkData() {
      saved = saved.map { $0 == b ? fresh : $0 }
      now = fresh
    }
    open[now] = u
    return u
  }

  /// Keeps [url] for good and returns its path.
  func add(_ url: URL) -> String? {
    let path = url.standardizedFileURL.path, home = Folders.own.standardizedFileURL.path
    if path == home || path.hasPrefix(home + "/") { return url.path }
    if let old = open.values.first(where: { $0.standardizedFileURL.path == path }) { return old.path }
    guard url.startAccessingSecurityScopedResource() else { return nil }
    guard let b = try? url.bookmarkData() else {
      url.stopAccessingSecurityScopedResource()
      return nil
    }
    saved.append(b)
    open[b] = url
    return url.path
  }

  /// Takes a folder off the list. Its files stay.
  func forget(_ path: String) {
    for (b, u) in open where u.path == path {
      u.stopAccessingSecurityScopedResource()
      open[b] = nil
      saved.removeAll { $0 == b }
    }
  }
}

/// One echo request, on the kind of socket that needs no special rights.
enum Ping {
  /// Milliseconds until [ip] answers, or nil. Blocks for up to [wait] seconds.
  static func once(_ ip: String, wait: Double) -> Double? {
    var to = sockaddr_in()
    to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    to.sin_family = sa_family_t(AF_INET)
    guard inet_pton(AF_INET, ip, &to.sin_addr) == 1 else { return nil }
    let s = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
    guard s >= 0 else { return nil }
    defer { close(s) }
    let id = UInt16.random(in: 1...UInt16.max)
    // Type 8, code 0, checksum, number, sequence 1, and a few bytes to carry.
    var q: [UInt8] = [8, 0, 0, 0, UInt8(id >> 8), UInt8(id & 255), 0, 1] + [UInt8](repeating: 0x49, count: 24)
    var sum: UInt32 = 0
    for i in stride(from: 0, to: q.count, by: 2) { sum += UInt32(q[i]) << 8 | UInt32(q[i + 1]) }
    while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
    let check = ~UInt16(sum)
    q[2] = UInt8(check >> 8)
    q[3] = UInt8(check & 255)
    let start = DispatchTime.now().uptimeNanoseconds
    let sent = withUnsafePointer(to: &to) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(s, q, q.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard sent == q.count else { return nil }
    var b = [UInt8](repeating: 0, count: 512)
    while true {
      let gone = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
      let left = Int32(wait * 1000 - gone)
      var p = pollfd(fd: s, events: Int16(POLLIN), revents: 0)
      guard left > 0, poll(&p, 1, left) > 0 else { return nil }
      let n = recv(s, &b, b.count, 0)
      guard n > 0 else { return nil }
      // The answer comes with its IP header, whose length is in the first byte.
      let at = b[0] >> 4 == 4 ? Int(b[0] & 15) * 4 : 0
      if n >= at + 8, b[at] == 0, b[at + 4] == q[4], b[at + 5] == q[5] {
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
      }
    }
  }
}
