import Foundation

// Runs the app's own code for images on a disk image, which stands in for a
// USB stick: mac_burn IMAGE DISK FOLDER ISO LIST DISK2
@main
enum Check {
  static func expect(_ ok: Bool, _ what: String) {
    print(ok ? "ok   " : "FAIL ", what)
    if !ok { exit(1) }
  }

  static func main() {
    let image = CommandLine.arguments[1], disk = CommandLine.arguments[2]
    print("burners:", Disc.burners())
    print("the app offers:", Burn.targets())
    expect(!Burn.targets().contains { $0["device"] as? String == disk }, "the app does not offer a disk image")
    let all = Burn.targets(images: true)
    print("with images:", all)
    guard let t = all.first(where: { $0["device"] as? String == disk }) else { return expect(false, "the disk is found") }
    expect((t["volumes"] as? [String]) == ["STICK"], "its volume is named")
    let root = Set(Burn.targets(images: true).flatMap { $0["paths"] as? [String] ?? [] })
    expect(!root.contains("/"), "the system disk is not offered")
    let id = t["id"] as! String
    func write(_ id: String, _ stop: Bool = false) -> (String, String) {
      var phases = ""
      let r = Burn.writeImage(image, disk, id, check: true, images: true, open: { Darwin.open($0, O_RDWR) }) { phase, part in
        if phases.last != phase.first { phases.append(phase.first!) }
        return !stop || part < 0.3
      }
      return (r, phases)
    }
    expect(write("another").0 != "ok", "another drive with the same number is refused")
    expect(Burn.writeImage(image, disk, id, check: true, images: true, open: { _ in -1 }) { _, _ in true }.contains("password"), "a refused password says so")
    expect(FileManager.default.fileExists(atPath: "/Volumes/STICK"), "the volume is back after that")
    let stopped = write(id, true)
    expect(stopped == ("cancelled", "pw"), "it stops while writing: \(stopped)")
    let r = write(id)
    print(r)
    expect(r == ("ok", "pwc"), "it is written and checked")
    // The files of an installation image. The disk was ejected, so this is
    // another one of the same size.
    let iso = CommandLine.arguments[4], list = CommandLine.arguments[5], other = CommandLine.arguments[6]
    guard let o = Burn.targets(images: true).first(where: { $0["device"] as? String == other }) else { return expect(false, "the second disk is found") }
    func layout(_ list: String) -> String {
      Burn.writeImage(iso, layout: list, other, o["id"] as! String, check: true, images: true, open: { Darwin.open($0, O_RDWR) }) { _, _ in true }
    }
    expect(layout(image) != "ok", "something else is not taken for a list")
    let done = layout(list)
    expect(done == "ok", "its files are written and checked: \(done)")
    let files = [CommandLine.arguments[3]]
    for big in [false, true] {
      let blocks = Disc.blocks(of: Disc.track(withFiles: files, name: "งาน", big: big))
      print("blocks:", blocks)
      expect(blocks > 1400, "the contents of a disc have a size")
    }
  }
}
