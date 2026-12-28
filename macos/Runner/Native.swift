import Cocoa
import CryptoKit
import FlutterMacOS
import PDFKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// The Mac half of lib/core/native.dart.
final class Native: NSObject, NSDraggingSource {
  static let shared = Native()
  private var channel: FlutterMethodChannel?
  private weak var view: NSView?

  /// Started from the disk image, or from the hidden read-only place where macOS
  /// runs apps that were downloaded and never moved. There it installs itself.
  static let isSetup: Bool = {
    if ProcessInfo.processInfo.environment["INGUN_SETUP"] == "1" { return true }
    let path = Bundle.main.bundlePath
    return path.hasPrefix("/Volumes/IngUn Explorer") || path.contains("/AppTranslocation/")
  }()

  func attach(_ controller: FlutterViewController) {
    view = controller.view
    let c = FlutterMethodChannel(name: "ingun/native", binaryMessenger: controller.engine.binaryMessenger)
    c.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    channel = c
    let target = DropView(frame: controller.view.bounds)
    target.autoresizingMask = [.width, .height]
    target.send = { [weak c] name, args in c?.invokeMethod(name, arguments: args) }
    target.registerForDraggedTypes([.fileURL])
    controller.view.addSubview(target)
    for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
      NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak c] _ in
        c?.invokeMethod("volumesChanged", arguments: nil)
      }
    }
  }

  func open(_ path: String) {
    (view?.window as? MainFlutterWindow)?.comeForward()
    channel?.invokeMethod("openPath", arguments: ["path": path])
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let a = call.arguments as? [String: Any] ?? [:]
    let path = a["path"] as? String ?? ""
    let paths = a["paths"] as? [String] ?? []
    switch call.method {
    case "volumes": result(volumes())
    case "eject": eject(path, result)
    case "open": result(NSWorkspace.shared.open(URL(fileURLWithPath: path)))
    case "appFor": result(Apps.appFor(path, a["app"] as? String ?? ""))
    case "appsFor": background(result) { Apps.appsFor(path) }
    case "openIn": Apps.open(path, a["app"] as? String ?? "") { result($0) }
    case "pickApp": Apps.pick(view?.window) { result($0) }
    case "openTrash":
      let trash = try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
      result(trash.map { NSWorkspace.shared.open($0) } ?? false)
    case "trash": moveToTrash(paths, result)
    case "vpnSettings":
      let new = URL(string: "x-apple.systempreferences:com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension")!
      let old = URL(string: "x-apple.systempreferences:com.apple.preference.network")!
      if #available(macOS 13, *) { result(NSWorkspace.shared.open(new)) } else { result(NSWorkspace.shared.open(old)) }
    case "getClipboard":
      let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
      result((urls ?? []).map { $0.path })
    case "setClipboard":
      NSPasteboard.general.clearContents()
      result(NSPasteboard.general.writeObjects(paths.map { NSURL(fileURLWithPath: $0) }))
    case "titleBar":
      view?.window?.appearance = NSAppearance(named: a["dark"] as? Bool == true ? .darkAqua : .aqua)
      result(nil)
    case "burners": background(result) { Disc.burners() }
    case "burnTargets": background(result) { Burn.targets() }
    case "burnFiles", "burnImage", "writeImage":
      let id = a["id"] as? String ?? "", erase = a["erase"] as? Bool == true, check = a["check"] as? Bool == true
      let what = call.method, name = a["name"] as? String ?? "", big = a["big"] as? Bool == true, device = a["device"] as? String ?? ""
      let layout = a["layout"] as? String ?? ""
      let report: (String, Double) -> Bool = { [weak self] phase, part in
        DispatchQueue.main.async { self?.channel?.invokeMethod("burnProgress", arguments: ["phase": phase, "part": part]) }
        return !Burn.stopped
      }
      Burn.stopped = false
      background(result) {
        switch what {
        case "burnFiles": return Burn.answer(Disc.burnFiles(paths, name: name, big: big, on: id, erase: erase, check: check, report: report))
        case "burnImage": return Burn.answer(Disc.burnImage(path, on: id, erase: erase, check: check, report: report))
        default: return Burn.answer(Burn.writeImage(path, layout: layout, device, id, check: check, report: report))
        }
      }
    case "burnCancel":
      Burn.stopped = true
      result(nil)
    case "isSetup": result(Native.isSetup)
    case "isDefault": result(DefaultApp.isOn)
    case "setDefault": DefaultApp.set(a["on"] as? Bool == true) { result($0) }
    case "dragWindow":
      result(nil)
      if let e = NSApp.currentEvent { view?.window?.performDrag(with: e) }
    case "deviceName": result(Host.current().localizedName ?? ProcessInfo.processInfo.hostName)
    case "thumb": thumbnail(path, a["size"] as? Int ?? 256, result)
    case "openApp": result(Share.open(a["app"] as? String ?? "", a["paths"] as? [String] ?? []))
    case "hasApp": result(Share.has(a["app"] as? String ?? ""))
    case "editFile": result(Share.open("editor", [path]))
    case "shareSheet": result(Share.sheet(paths, in: view))
    case "mailTo":
      result(Share.mail(paths, to: a["to"] as? [String] ?? [], subject: a["subject"] as? String ?? "", text: a["text"] as? String ?? ""))
    case "openUrl": result(Share.url(a["url"] as? String ?? ""))
    case "pdfPages": background(result) { Pdf.pages(path) }
    case "pdfPage":
      let page = a["page"] as? Int ?? 0, width = a["width"] as? Int ?? 800
      background(result) { Pdf.page(path, page, width).map { FlutterStandardTypedData(bytes: $0) } }
    case "startDrag":
      // Answer first; the drag then follows the mouse on its own.
      result(nil)
      startDrag(paths)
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

  // MARK: files

  private func volumes() -> [[String: Any]] {
    let keys: Set<URLResourceKey> = [
      .volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
      .volumeAvailableCapacityForImportantUsageKey, .volumeIsInternalKey, .volumeIsBrowsableKey,
      .volumeIsLocalKey, .volumeIsEjectableKey, .volumeURLForRemountingKey,
    ]
    let all = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
    return all.compactMap { url in
      guard let v = try? url.resourceValues(forKeys: keys), v.volumeIsBrowsable != false else { return nil }
      // The figure Finder shows counts space the system can clear by itself;
      // other disks report 0 there.
      let important = Int(v.volumeAvailableCapacityForImportantUsage ?? 0)
      return [
        "path": url.path,
        "label": v.volumeLocalizedName ?? url.lastPathComponent,
        "free": important > 0 ? important : v.volumeAvailableCapacity ?? 0,
        "total": v.volumeTotalCapacity ?? 0,
        "removable": url.path != "/" && v.volumeIsLocal != false && (v.volumeIsInternal != true || v.volumeIsEjectable == true),
        "network": v.volumeIsLocal == false,
        "disk": disk(url.path),
        "remote": v.volumeURLForRemounting.map { "\($0.host ?? "")\($0.path)" } ?? "",
      ]
    }
  }

  /// "disk4" for every volume on /dev/disk4s1, /dev/disk4s2 and so on.
  private func disk(_ path: String) -> String {
    var s = statfs()
    guard statfs(path, &s) == 0 else { return "" }
    let from = withUnsafeBytes(of: &s.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    guard let r = from.range(of: "^/dev/disk[0-9]+", options: .regularExpression) else { return "" }
    return String(from[r].dropFirst(5))
  }

  /// Unmounts a disk with all of its volumes and ejects it, or disconnects a
  /// server's folder.
  private func eject(_ path: String, _ result: @escaping FlutterResult) {
    FileManager.default.unmountVolume(at: URL(fileURLWithPath: path), options: [.allPartitionsAndEjectDisk, .withoutUI]) { error in
      DispatchQueue.main.async {
        guard let e = error as NSError? else { return result(["state": "ok"]) }
        let pid = e.userInfo[NSFileManagerUnmountDissentingProcessIdentifierErrorKey] as? Int
        let by = pid.flatMap { NSRunningApplication(processIdentifier: pid_t($0))?.localizedName }
        let busy = pid != nil || (e.domain == NSCocoaErrorDomain && e.code == NSFileManagerUnmountBusyError)
        result(["state": busy ? "busy" : "failed", "by": by ?? "", "why": e.localizedDescription])
      }
    }
  }

  private func moveToTrash(_ paths: [String], _ result: @escaping FlutterResult) {
    DispatchQueue.global(qos: .userInitiated).async {
      var out: [String] = []
      var failure: Error?
      for p in paths {
        var to: NSURL?
        do {
          try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: &to)
          out.append(to?.path ?? "")
        } catch {
          failure = error
          break
        }
      }
      DispatchQueue.main.async {
        if let e = failure {
          result(FlutterError(code: "trash", message: e.localizedDescription, details: out))
        } else {
          result(out)
        }
      }
    }
  }

  private func thumbnail(_ path: String, _ size: Int, _ result: @escaping FlutterResult) {
    let r = QLThumbnailGenerator.Request(
      fileAt: URL(fileURLWithPath: path), size: CGSize(width: size, height: size), scale: 1, representationTypes: .thumbnail)
    QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { rep, _ in
      let png = rep.flatMap { NSBitmapImageRep(cgImage: $0.cgImage).representation(using: .png, properties: [:]) }
      DispatchQueue.main.async { result(png.map { FlutterStandardTypedData(bytes: $0) }) }
    }
  }

  private func background(_ result: @escaping FlutterResult, _ work: @escaping () -> Any?) {
    DispatchQueue.global(qos: .userInitiated).async {
      let r = work()
      DispatchQueue.main.async { result(r) }
    }
  }

  // MARK: dragging out

  private func startDrag(_ paths: [String]) {
    guard let view = view, let window = view.window, NSEvent.pressedMouseButtons & 1 == 1, !paths.isEmpty else { return }
    let at = window.mouseLocationOutsideOfEventStream
    guard let event = NSEvent.mouseEvent(
      with: .leftMouseDragged, location: at, modifierFlags: NSEvent.modifierFlags, timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
    let p = view.convert(at, from: nil)
    let items = paths.enumerated().map { i, path -> NSDraggingItem in
      let item = NSDraggingItem(pasteboardWriter: NSURL(fileURLWithPath: path))
      let shift = CGFloat(min(i, 4) * 4)
      item.setDraggingFrame(NSRect(x: p.x - 16 + shift, y: p.y - 16 + shift, width: 32, height: 32), contents: NSWorkspace.shared.icon(forFile: path))
      return item
    }
    view.beginDraggingSession(with: items, event: event, source: self)
  }

  func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
    [.copy, .link, .generic]
  }

  func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
    // The drag swallowed the button release; Flutter must still hear of it.
    guard let view = view, let window = view.window, let up = NSEvent.mouseEvent(
      with: .leftMouseUp, location: window.convertPoint(fromScreen: point), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) else { return }
    window.contentViewController?.mouseUp(with: up)
  }

  // MARK: passwords

  /// A random key kept in the login keychain, readable by this app alone.
  private func secretKey() throws -> SymmetricKey {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.ingun.explorer",
      kSecAttrAccount as String: "connections",
    ]
    var found: CFTypeRef?
    let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { a, _ in a } as CFDictionary, &found)
    if status == errSecSuccess, let d = found as? Data { return SymmetricKey(data: d) }
    // Anything but "no such item" means the person refused; a new key would
    // lose the passwords saved with the old one.
    guard status == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    let key = SymmetricKey(size: .bits256)
    let data = key.withUnsafeBytes { Data($0) }
    let added = SecItemAdd(query.merging([kSecValueData as String: data]) { a, _ in a } as CFDictionary, nil)
    guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
    return key
  }
}

/// Lies over the app and hears only drags; mouse clicks pass on to Flutter.
final class DropView: NSView {
  var send: ((String, [String: Any]) -> Void)?

  // Control-click is a Mac's other way to right-click.
  private var asRight = false

  private func right(_ e: NSEvent, _ type: NSEvent.EventType) -> NSEvent? {
    NSEvent.mouseEvent(
      with: type, location: e.locationInWindow, modifierFlags: e.modifierFlags.subtracting(.control), timestamp: e.timestamp,
      windowNumber: e.windowNumber, context: nil, eventNumber: e.eventNumber, clickCount: e.clickCount, pressure: e.pressure)
  }

  override func mouseDown(with event: NSEvent) {
    asRight = event.modifierFlags.contains(.control)
    if asRight, let e = right(event, .rightMouseDown) { nextResponder?.rightMouseDown(with: e) } else { nextResponder?.mouseDown(with: event) }
  }

  override func mouseUp(with event: NSEvent) {
    if asRight, let e = right(event, .rightMouseUp) { nextResponder?.rightMouseUp(with: e) } else { nextResponder?.mouseUp(with: event) }
    asRight = false
  }

  private func place(_ info: NSDraggingInfo) -> [String: Any] {
    let p = convert(info.draggingLocation, from: nil)
    let scale = window?.backingScaleFactor ?? 1
    return ["x": p.x * scale, "y": (bounds.height - p.y) * scale]
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    send?("dragOver", place(sender))
    // Never "move": we move files ourselves, and the other app would then
    // delete the originals a second time.
    let allowed = sender.draggingSourceOperationMask
    return allowed.contains(.copy) ? .copy : (allowed.contains(.generic) ? .generic : .link)
  }

  override func draggingExited(_ sender: NSDraggingInfo?) { send?("dragLeave", [:]) }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    var a = place(sender)
    a["paths"] = (urls ?? []).map { $0.path }
    if NSEvent.modifierFlags.contains(.command) { a["move"] = true }
    if NSEvent.modifierFlags.contains(.option) { a["move"] = false }
    send?("dragDrop", a)
    return true
  }
}

/// Pages of a PDF for the preview. A file with a password gives nil.
enum Pdf {
  private static func open(_ path: String) -> PDFDocument? {
    guard let pdf = PDFDocument(url: URL(fileURLWithPath: path)), !pdf.isLocked else { return nil }
    return pdf
  }

  private static func size(_ page: PDFPage) -> CGSize {
    let s = page.bounds(for: .cropBox).size
    return page.rotation % 180 == 0 ? s : CGSize(width: s.height, height: s.width)
  }

  /// Width and height of every page, one after the other, in points.
  static func pages(_ path: String) -> [Double]? {
    guard let pdf = open(path) else { return nil }
    return (0..<pdf.pageCount).flatMap { i -> [Double] in
      let s = pdf.page(at: i).map(size) ?? CGSize(width: 595, height: 842)
      return [Double(s.width), Double(s.height)]
    }
  }

  static func page(_ path: String, _ index: Int, _ width: Int) -> Data? {
    guard let page = open(path)?.page(at: index) else { return nil }
    let s = size(page)
    guard s.width > 0, s.height > 0 else { return nil }
    let most: CGFloat = 16_000_000
    var scale = CGFloat(width) / s.width
    if s.width * s.height * scale * scale > most { scale = (most / (s.width * s.height)).squareRoot() }
    let w = max(1, Int(s.width * scale)), h = max(1, Int(s.height * scale))
    guard let c = CGContext(
      data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    c.setFillColor(CGColor(gray: 1, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.interpolationQuality = .high
    c.scaleBy(x: scale, y: scale)
    page.draw(with: .cropBox, to: c)
    return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
  }
}

/// Opening folders with this app instead of Finder. The desktop and Finder's
/// own windows always stay with Finder.
enum DefaultApp {
  private static let viewer = "NSFileViewer" as CFString
  private static var id: String { Bundle.main.bundleIdentifier ?? "com.ingun.explorer" }

  private static func viewing() -> String? {
    CFPreferencesCopyValue(viewer, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
  }

  static var isOn: Bool { viewing() == id }

  static func set(_ on: Bool, _ done: @escaping (Bool) -> Void) {
    // Which app shows a file when others say "Show in Finder".
    if on || isOn {
      CFPreferencesSetValue(viewer, on ? id as CFString : nil, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
      CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
    let ok = isOn == on
    // Which app opens a folder. macOS 26 keeps that for Finder and refuses, so
    // the answer does not matter; older versions may allow it.
    let ws = NSWorkspace.shared
    let ours = ws.urlForApplication(toOpen: .folder).flatMap { Bundle(url: $0)?.bundleIdentifier } == id
    guard on != ours, let app = on ? Bundle.main.bundleURL : ws.urlForApplication(withBundleIdentifier: "com.apple.finder") else { return done(ok) }
    ws.setDefaultApplication(at: app, toOpen: .folder) { _ in
      DispatchQueue.main.async { done(ok) }
    }
  }

  /// "Show in Finder" usually arrives as files to open, and from some apps as
  /// this event.
  static func listen() {
    NSAppleEventManager.shared().setEventHandler(
      Reveal.shared, andSelector: #selector(Reveal.reveal(_:reply:)), forEventClass: 0x6D69_7363 /* misc */, andEventID: 0x6D76_6973 /* mvis */)
  }

  private final class Reveal: NSObject {
    static let shared = Reveal()

    @objc func reveal(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
      guard let what = event.paramDescriptor(forKeyword: keyDirectObject) else { return }
      let items = what.descriptorType == typeAEList ? (1...max(1, what.numberOfItems)).compactMap { what.atIndex($0) } : [what]
      let paths = items.compactMap { $0.coerce(toDescriptorType: typeFileURL)?.fileURLValue?.path }
      for folder in Set(paths.map { ($0 as NSString).deletingLastPathComponent }) { Native.shared.open(folder) }
      NSApp.activate(ignoringOtherApps: true)
    }
  }
}
