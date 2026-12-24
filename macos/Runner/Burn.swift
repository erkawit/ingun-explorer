import Foundation

/// Writes an image over a whole USB drive or memory card. CDs and DVDs are in
/// Disc.m.
enum Burn {
  /// Set from the window while something is being written.
  private static let lock = NSLock()
  private static var stop = false
  static var stopped: Bool {
    get { lock.withLock { stop } }
    set { lock.withLock { stop = newValue } }
  }

  static func answer(_ r: String) -> [String: Any] {
    let known = ["ok", "busy", "cancelled", "different"].contains(r)
    return ["state": known ? r : "failed", "why": known ? "" : r]
  }

  // MARK: which drives

  private static func diskutil(_ args: [String]) -> (ok: Bool, out: Data) {
    let t = Process(), pipe = Pipe()
    t.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
    t.arguments = args
    t.standardOutput = pipe
    t.standardError = FileHandle.nullDevice
    guard (try? t.run()) != nil else { return (false, Data()) }
    let out = pipe.fileHandleForReading.readDataToEndOfFile()
    t.waitUntilExit()
    return (t.terminationStatus == 0, out)
  }

  private static func plist(_ args: [String]) -> [String: Any] {
    (try? PropertyListSerialization.propertyList(from: diskutil(args).out, format: nil)) as? [String: Any] ?? [:]
  }

  /// "disk4" of "disk4s2".
  private static func whole(_ id: String) -> String {
    id.range(of: "^disk[0-9]+", options: .regularExpression).map { String(id[$0]) } ?? id
  }

  /// USB sticks and disks and memory cards. `images`: disk images as well,
  /// which stand in for them in the tests.
  static func targets(images: Bool = false) -> [[String: Any]] {
    let all = plist(["list", "-plist"])["AllDisksAndPartitions"] as? [[String: Any]] ?? []
    // Where each disk's volumes are open. Those of APFS are listed as a disk of
    // their own, which names the real one.
    var names: [String: [String]] = [:], mounts: [String: [String]] = [:]
    for d in all {
      guard let id = d["DeviceIdentifier"] as? String else { continue }
      let stores = (d["APFSPhysicalStores"] as? [[String: Any]] ?? []).compactMap { $0["DeviceIdentifier"] as? String }
      let volumes = [d] + (d["Partitions"] as? [[String: Any]] ?? []) + (d["APFSVolumes"] as? [[String: Any]] ?? [])
      for real in Set(stores.isEmpty ? [id] : stores.map(whole)) {
        for v in volumes {
          if let m = v["MountPoint"] as? String, !m.isEmpty { mounts[real, default: []].append(m) }
          if let n = v["VolumeName"] as? String, !n.isEmpty, n != "EFI" { names[real, default: []].append(n) }
          for s in v["MountedSnapshots"] as? [[String: Any]] ?? [] {
            if let m = s["SnapshotMountPoint"] as? String { mounts[real, default: []].append(m) }
          }
        }
      }
    }
    return all.compactMap { d in
      guard let id = d["DeviceIdentifier"] as? String, d["APFSPhysicalStores"] == nil else { return nil }
      let i = plist(["info", "-plist", id])
      let virtual = i["BusProtocol"] as? String == "Disk Image" || i["VirtualOrPhysical"] as? String == "Virtual"
      let external = i["Internal"] as? Bool == false || i["RemovableMedia"] as? Bool == true
      let open = mounts[id] ?? []
      // Never the disk this Mac started from, even when that is a USB disk.
      let system = open.contains { $0 == "/" || $0.hasPrefix("/System/Volumes") }
      let size = i["TotalSize"] as? Int ?? i["Size"] as? Int ?? 0
      guard external, images || !virtual, !system, size > 0, i["WholeDisk"] as? Bool != false,
        i["WritableMedia"] as? Bool != false, i["OpticalDeviceType"] == nil
      else { return nil }
      let name = (i["MediaName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
      return [
        "device": id,
        // Another drive that gets the same number has another one of these.
        "id": "\(name)|\(size)|\(i["DeviceTreePath"] as? String ?? "")",
        "name": name, "size": size, "sector": i["DeviceBlockSize"] as? Int ?? 512, "paths": open, "volumes": names[id] ?? [],
      ]
    }
  }

  // MARK: writing

  /// What goes on the drive, from its first byte to its last: the image as it
  /// is, or pieces of it and of a list; see lib/core/usb_layout.dart.
  private final class Source {
    private struct Piece {
      let at: Int, length: Int, from: Int, kind: Int
    }
    private let image: Int32
    private var own: Int32 = -1
    private var pieces: [Piece] = []
    private(set) var size = 0

    /// Nil when the list is missing or makes no sense.
    init?(_ image: Int32, _ layout: String) {
      self.image = image
      let end = Int(lseek(image, 0, SEEK_END))
      if layout.isEmpty {
        pieces = [Piece(at: 0, length: end, from: 0, kind: 1)]
        size = end
        return
      }
      own = Darwin.open(layout, O_RDONLY)
      guard own >= 0 else { return nil }
      let last = Int(lseek(own, 0, SEEK_END))
      func numbers(_ n: Int, _ at: Int) -> [Int]? {
        var list = [Int](repeating: 0, count: n)
        return list.withUnsafeMutableBytes { Source.fill(own, $0.baseAddress!, n * 8, at) } ? list : nil
      }
      // "INGUNMAP"
      guard let head = numbers(3, 0), head[0] == 0x5041_4D4E_5547_4E49, (1...10_000_000).contains(head[1]),
        let list = numbers(head[1] * 3, 24)
      else { return nil }
      for i in stride(from: 0, to: list.count, by: 3) {
        let p = Piece(at: size, length: list[i], from: list[i + 1], kind: list[i + 2])
        let limit = p.kind == 1 ? end : last
        guard (0...2).contains(p.kind), p.length > 0, p.length <= Int.max - size,
          p.kind == 0 || (p.from >= 0 && p.from <= limit && p.length <= limit - p.from)
        else { return nil }
        pieces.append(p)
        size += p.length
      }
      guard size == head[2] else { return nil }
    }

    deinit { if own >= 0 { close(own) } }

    static func fill(_ fd: Int32, _ p: UnsafeMutableRawPointer, _ want: Int, _ at: Int) -> Bool {
      var n = 0
      while n < want {
        let r = pread(fd, p + n, want - n, off_t(at + n))
        if r <= 0 { return false }
        n += r
      }
      return true
    }

    func read(_ p: UnsafeMutableRawPointer, _ want: Int, _ at: Int) -> Bool {
      // The last piece that starts at or before `at`.
      var low = 0, high = pieces.count - 1
      while low < high {
        let mid = (low + high + 1) / 2
        if pieces[mid].at <= at { low = mid } else { high = mid - 1 }
      }
      var done = 0
      while done < want {
        let x = pieces[low], into = at + done - x.at, n = min(want - done, x.length - into)
        if x.kind == 0 {
          memset(p + done, 0, n)
        } else if !Source.fill(x.kind == 1 ? image : own, p + done, n, x.from + into) {
          return false
        }
        done += n
        low += 1
      }
      return true
    }
  }

  /// `layout`: the list of pieces, for an image whose files go on the drive.
  static func writeImage(_ path: String, layout: String = "", _ device: String, _ id: String, check: Bool, images: Bool = false,
                         open: (String) -> Int32 = { Disc.openDrive($0) }, report: (String, Double) -> Bool) -> String {
    let gone = "The drive is not there any more."
    let same = { targets(images: images).first { $0["device"] as? String == device && $0["id"] as? String == id } }
    guard let t = same(), let size = t["size"] as? Int else { return gone }
    let from = Darwin.open(path, O_RDONLY)
    guard from >= 0 else { return failure() }
    defer { close(from) }
    guard let source = Source(from, layout) else { return "The list of files could not be read." }
    // The list of partitions and the file system count in sectors of 512 bytes.
    guard layout.isEmpty || t["sector"] as? Int == 512 else { return String(cString: strerror(ENOTSUP)) }
    guard report("prepare", 0) else { return "cancelled" }
    // The image itself must not be on it.
    let image = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    guard !(t["paths"] as? [String] ?? []).contains(where: { image.hasPrefix($0 + "/") }) else { return gone }
    // macOS opens a drive for writing only while none of its volumes is in use.
    guard diskutil(["unmountDisk", device]).ok else { return "busy" }
    let to = open("/dev/r\(device)")
    guard to >= 0 else {
      _ = diskutil(["mountDisk", device])
      return "macOS did not open the drive for writing. That needs the password of an administrator."
    }
    defer { close(to) }
    // The password can take a while, and sticks can be swapped meanwhile.
    guard same() != nil else { return gone }
    let r = copy(source, to, size, check: check, report: report)
    // Otherwise macOS offers to erase a drive that it cannot read, such as one
    // for Linux.
    if r == "ok" { fsync(to); _ = diskutil(["eject", device]) }
    return r
  }

  private static func failure() -> String { String(cString: strerror(errno)) }

  private static func copy(_ from: Source, _ to: Int32, _ size: Int, check: Bool, report: (String, Double) -> Bool) -> String {
    let length = from.size
    guard length > 0 else { return "The image is empty." }
    guard length <= size else { return String(cString: strerror(ENOSPC)) }
    // Raw drives take whole sectors only.
    let chunk = 4 << 20, sector = 4096
    let a = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
    let b = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
    defer { a.deallocate(); b.deallocate() }
    func put(_ n: Int, _ at: Int) -> Bool {
      // The end of the drive may come before the end of a 4 KB block.
      let whole = min((n + sector - 1) / sector * sector, size - at)
      memset(a + n, 0, whole - n)
      var done = 0
      while done < whole {
        let r = pwrite(to, a + done, whole - done, off_t(at + done))
        if r <= 0 { return false }
        done += r
      }
      return true
    }
    // The start holds the list of partitions. It is cleared first and written
    // last, so a drive that was cut short is plainly empty.
    let head = min(chunk, length)
    memset(a, 0, chunk)
    guard put(head, 0) else { return failure() }
    var at = head
    while at < length {
      guard report("write", Double(at) / Double(length)) else { return "cancelled" }
      let n = min(chunk, length - at)
      guard from.read(a, n, at), put(n, at) else { return failure() }
      at += n
    }
    guard from.read(a, head, 0), put(head, 0) else { return failure() }
    if check {
      at = 0
      while at < length {
        guard report("check", Double(at) / Double(length)) else { return "cancelled" }
        let n = min(chunk, length - at)
        guard from.read(a, n, at), Source.fill(to, b, min((n + sector - 1) / sector * sector, size - at), at) else { return failure() }
        guard memcmp(a, b, n) == 0 else { return "different" }
        at += n
      }
    }
    _ = report(check ? "check" : "write", 1)
    return "ok"
  }
}
