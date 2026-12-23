import CoreBluetooth
import Network
#if os(macOS)
import CoreWLAN
import FlutterMacOS
#else
import Flutter
import NetworkExtension
#endif

/// The Apple half of lib/core/radio.dart, for Mac, iPhone and iPad: finds
/// CloudShare devices with Bluetooth, carries short messages to them, joins a
/// temporary Wi-Fi network and links two Apple devices directly. Everything
/// runs on the main queue.
///
/// A message is written to `call` in pieces, each led by a byte telling whether
/// it is the first (1) and the last (2). The answer is then read from `answer`,
/// which is empty until the other side has one.
final class Radio: NSObject {
  static let shared = Radio()
  static let service = CBUUID(string: "6b1f0001-5c1a-4e0f-9d57-1e6a5f0c1d2e")
  static let call = CBUUID(string: "6b1f0002-5c1a-4e0f-9d57-1e6a5f0c1d2e")
  static let answer = CBUUID(string: "6b1f0003-5c1a-4e0f-9d57-1e6a5f0c1d2e")

  private var channel: FlutterMethodChannel?
  private var central: CBCentralManager?
  private var peripheral: CBPeripheralManager?
  private var visible = false
  private var starting: FlutterResult?

  private var near: [String: CBPeripheral] = [:]
  private var told: [String: Date] = [:]
  private var inbox: [UUID: Data] = [:]
  private var outbox: [UUID: Data] = [:]
  private var talk: Talk?
  private var hangUp: DispatchWorkItem?

  private let direct = DirectLink()

  func attach(_ messenger: FlutterBinaryMessenger) {
    let c = FlutterMethodChannel(name: "ingun/radio", binaryMessenger: messenger)
    c.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    channel = c
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let a = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "start":
      visible = a["visible"] as? Bool ?? false
      starting?(state())
      starting = nil
      if central == nil {
        // The answer follows when the system knows, perhaps after asking the person.
        starting = result
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
      } else {
        begin()
        result(state())
      }
      if visible && peripheral == nil {
        peripheral = CBPeripheralManager(delegate: self, queue: .main, options: [CBPeripheralManagerOptionShowPowerAlertKey: false])
      }
    case "stop":
      central?.stopScan()
      peripheral?.stopAdvertising()
      peripheral?.removeAllServices()
      peripheral = nil
      dropTalk()
      central = nil
      direct.stop()
      leave()
      result(nil)
    case "call":
      guard let p = near[a["radio"] as? String ?? ""], let data = (a["data"] as? FlutterStandardTypedData)?.data else {
        return result(FlutterError(code: "radio", message: "The device is no longer near", details: nil))
      }
      send(data, to: p, result)
    case "join": join(a["ssid"] as? String ?? "", a["pass"] as? String ?? "", result)
    case "host": result(nil)
    case "leave":
      direct.close()
      leave()
      result(nil)
    case "expose":
      direct.expose(a["name"] as? String ?? "", UInt16(a["port"] as? Int ?? 0))
      result(nil)
    case "tunnel": direct.open(a["name"] as? String ?? "") { result($0.map { Int($0) }) }
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func state() -> String {
    switch central?.state {
    case .poweredOn: return "on"
    case .unauthorized: return "denied"
    case .unsupported: return "missing"
    default: return "off"
    }
  }

  private func begin() {
    if let c = central, c.state == .poweredOn, !c.isScanning {
      c.scanForPeripherals(withServices: [Radio.service], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }
  }

  // MARK: asking others

  private func send(_ data: Data, to p: CBPeripheral, _ result: @escaping FlutterResult) {
    hangUp?.cancel()
    if let t = talk, t.peripheral.identifier == p.identifier, p.state == .connected, t.ready, !t.busy {
      t.send(data, result)
      return
    }
    dropTalk()
    let t = Talk(p)
    t.finished = { [weak self] in self?.restSoon() }
    talk = t
    t.send(data, result)
    central?.connect(p, options: nil)
  }

  /// Questions come in rows, so the link stays up for a little while.
  private func restSoon() {
    hangUp?.cancel()
    let w = DispatchWorkItem { [weak self] in self?.dropTalk() }
    hangUp = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
  }

  private func dropTalk() {
    guard let t = talk else { return }
    talk = nil
    t.fail("The link was closed")
    central?.cancelPeripheralConnection(t.peripheral)
  }

  // MARK: temporary Wi-Fi

#if os(macOS)
  private var joinedNetwork = false

  private func join(_ ssid: String, _ pass: String, _ result: @escaping FlutterResult) {
    guard let wifi = CWWiFiClient.shared().interface(), let device = wifi.interfaceName else { return result(false) }
    joinedNetwork = true
    DispatchQueue.global(qos: .userInitiated).async {
      var ok = false
      // The new network takes a few seconds to appear.
      for _ in 0..<5 where !ok {
        ok = Radio.setNetwork(device, ssid, pass)
        if !ok, let n = try? wifi.scanForNetworks(withSSID: Data(ssid.utf8)).first(where: { $0.ssid == ssid }) {
          ok = (try? wifi.associate(to: n, password: pass)) != nil
        }
        if !ok { Thread.sleep(forTimeInterval: 2) }
      }
      DispatchQueue.main.async { result(ok) }
    }
  }

  /// The system's own tool joins without asking for the Mac's location. It
  /// reports trouble in words, not in its exit code.
  private static func setNetwork(_ device: String, _ ssid: String, _ pass: String) -> Bool {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
    p.arguments = ["-setairportnetwork", device, ssid, pass]
    p.standardOutput = out
    p.standardError = out
    guard (try? p.run()) != nil else { return false }
    let said = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 && said.allSatisfy { $0 == 10 || $0 == 32 }
  }

  private func leave() {
    guard joinedNetwork else { return }
    joinedNetwork = false
    // Switching Wi-Fi off and on makes the Mac return to its usual network.
    DispatchQueue.global(qos: .userInitiated).async {
      guard let wifi = CWWiFiClient.shared().interface() else { return }
      try? wifi.setPower(false)
      Thread.sleep(forTimeInterval: 1)
      try? wifi.setPower(true)
    }
  }
#else
  private var joined: String?

  /// iOS asks the person first. The network is forgotten after the transfer.
  private func join(_ ssid: String, _ pass: String, _ result: @escaping FlutterResult) {
    let net = NEHotspotConfiguration(ssid: ssid, passphrase: pass, isWEP: false)
    net.joinOnce = true
    joined = ssid
    NEHotspotConfigurationManager.shared.apply(net) { error in
      let e = error as NSError?
      let ok = e == nil || (e?.domain == NEHotspotConfigurationErrorDomain && e?.code == NEHotspotConfigurationError.alreadyAssociated.rawValue)
      DispatchQueue.main.async { result(ok) }
    }
  }

  private func leave() {
    guard let ssid = joined else { return }
    joined = nil
    NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
  }
#endif
}

extension Radio: CBCentralManagerDelegate {
  func centralManagerDidUpdateState(_ c: CBCentralManager) {
    guard c === central, c.state != .unknown, c.state != .resetting else { return }
    begin()
    if let r = starting {
      starting = nil
      r(state())
    } else {
      channel?.invokeMethod("state", arguments: ["state": state()])
    }
  }

  func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
    let id = p.identifier.uuidString
    if let t = told[id], Date().timeIntervalSince(t) < 3 { return }
    if near.count > 200 {
      near = near.filter { $0.value.state != .disconnected }
      told = [:]
    }
    told[id] = Date()
    near[id] = p
    channel?.invokeMethod("seen", arguments: ["radio": id])
  }

  func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
    if talk?.peripheral === p { p.discoverServices([Radio.service]) }
  }

  func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
    if talk?.peripheral === p { dropTalk() }
  }

  func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
    if talk?.peripheral === p { dropTalk() }
  }
}

extension Radio: CBPeripheralManagerDelegate {
  func peripheralManagerDidUpdateState(_ p: CBPeripheralManager) {
    guard p.state == .poweredOn, visible else { return }
    let s = CBMutableService(type: Radio.service, primary: true)
    s.characteristics = [
      CBMutableCharacteristic(type: Radio.call, properties: .write, value: nil, permissions: .writeable),
      CBMutableCharacteristic(type: Radio.answer, properties: .read, value: nil, permissions: .readable),
    ]
    p.removeAllServices()
    p.add(s)
    if !p.isAdvertising { p.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [Radio.service]]) }
  }

  func peripheralManager(_ p: CBPeripheralManager, didReceiveRead r: CBATTRequest) {
    let a = outbox[r.central.identifier] ?? Data()
    guard r.offset <= a.count else { return p.respond(to: r, withResult: .invalidOffset) }
    r.value = a.subdata(in: r.offset..<a.count)
    p.respond(to: r, withResult: .success)
  }

  func peripheralManager(_ p: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
    guard let first = requests.first else { return }
    p.respond(to: first, withResult: .success)
    for r in requests {
      guard let v = r.value, let flags = v.first else { continue }
      let who = r.central.identifier
      if flags & 1 != 0 {
        outbox[who] = nil
        inbox[who] = Data()
      }
      guard let old = inbox[who], old.count + v.count <= 4096 else {
        inbox[who] = nil
        continue
      }
      let all = old + v.dropFirst()
      inbox[who] = all
      if flags & 2 == 0 { continue }
      inbox[who] = nil
      if outbox.count > 50 { outbox = [:] }
      channel?.invokeMethod("call", arguments: ["data": FlutterStandardTypedData(bytes: all)]) { [weak self] r in
        self?.outbox[who] = (r as? FlutterStandardTypedData)?.data ?? Data("{}".utf8)
      }
    }
  }
}

/// One link to a nearby device, and the message under way on it.
private final class Talk: NSObject, CBPeripheralDelegate {
  let peripheral: CBPeripheral
  var finished: (() -> Void)?
  private var callTo: CBCharacteristic?
  private var answerFrom: CBCharacteristic?
  private var rest = Data()
  private var first = true
  private var tries = 0
  private var result: FlutterResult?
  private var limit: DispatchWorkItem?

  var ready: Bool { callTo != nil && answerFrom != nil }
  var busy: Bool { result != nil }

  init(_ p: CBPeripheral) {
    peripheral = p
    super.init()
    p.delegate = self
  }

  func send(_ data: Data, _ r: @escaping FlutterResult) {
    result = r
    rest = data
    first = true
    tries = 0
    let w = DispatchWorkItem { [weak self] in self?.fail("No answer over Bluetooth") }
    limit = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 18, execute: w)
    if ready { next() }
  }

  func fail(_ why: String) { end(FlutterError(code: "radio", message: why, details: nil)) }

  private func end(_ value: Any?) {
    limit?.cancel()
    guard let r = result else { return }
    result = nil
    r(value)
    finished?()
  }

  private func next() {
    guard let c = callTo else { return }
    let size = min(peripheral.maximumWriteValueLength(for: .withoutResponse), 512) - 1
    let part = rest.prefix(size)
    rest = Data(rest.dropFirst(size))
    let flags: UInt8 = (first ? 1 : 0) | (rest.isEmpty ? 2 : 0)
    first = false
    peripheral.writeValue(Data([flags]) + part, for: c, type: .withResponse)
  }

  func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
    guard let s = p.services?.first(where: { $0.uuid == Radio.service }) else { return fail("Not a CloudShare device") }
    p.discoverCharacteristics([Radio.call, Radio.answer], for: s)
  }

  func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
    callTo = s.characteristics?.first { $0.uuid == Radio.call }
    answerFrom = s.characteristics?.first { $0.uuid == Radio.answer }
    if !ready { fail("Not a CloudShare device") } else if busy { next() }
  }

  func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
    if let e = error { return fail(e.localizedDescription) }
    if !rest.isEmpty { return next() }
    if let a = answerFrom { p.readValue(for: a) }
  }

  func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
    guard busy else { return }
    if let e = error { return fail(e.localizedDescription) }
    if let v = c.value, !v.isEmpty { return end(FlutterStandardTypedData(bytes: v)) }
    tries += 1
    if tries > 50 { return fail("The device gave no answer") }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
      if let self = self, self.busy { p.readValue(for: c) }
    }
  }
}

/// Two Apple devices without any network: Apple's peer-to-peer Wi-Fi, reached through
/// a local port on each side. The data inside is already encrypted.
private final class DirectLink {
  private static let type = "_ingunshare._tcp"
  private var entry: NWListener?
  private var exit: NWListener?
  private var name = ""
  private var port: UInt16 = 0

  private static func parameters() -> NWParameters {
    let p = NWParameters.tcp
    p.includePeerToPeer = true
    return p
  }

  func expose(_ name: String, _ port: UInt16) {
    entry?.cancel()
    entry = nil
    guard port > 0, let l = try? NWListener(using: DirectLink.parameters()), let to = NWEndpoint.Port(rawValue: port) else { return }
    l.service = NWListener.Service(name: name, type: DirectLink.type)
    l.newConnectionHandler = { c in
      DirectLink.pipe(c, NWConnection(host: "127.0.0.1", port: to, using: .tcp))
    }
    l.stateUpdateHandler = { _ in }
    l.start(queue: .main)
    entry = l
  }

  func open(_ name: String, _ done: @escaping (UInt16?) -> Void) {
    close()
    let p = NWParameters.tcp
    p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    guard let l = try? NWListener(using: p) else { return done(nil) }
    l.newConnectionHandler = { c in
      let far = NWEndpoint.service(name: name, type: DirectLink.type, domain: "local.", interface: nil)
      DirectLink.pipe(c, NWConnection(to: far, using: DirectLink.parameters()))
    }
    var told = false
    l.stateUpdateHandler = { s in
      if told { return }
      switch s {
      case .ready:
        told = true
        done(l.port?.rawValue)
      case .failed, .cancelled:
        told = true
        done(nil)
      default: break
      }
    }
    l.start(queue: .main)
    exit = l
  }

  func close() {
    exit?.cancel()
    exit = nil
  }

  func stop() {
    close()
    entry?.cancel()
    entry = nil
  }

  private static func pipe(_ a: NWConnection, _ b: NWConnection) {
    let queue = DispatchQueue(label: "ingun.direct")
    for c in [a, b] {
      c.stateUpdateHandler = { s in
        if case .failed = s {
          a.cancel()
          b.cancel()
        }
      }
      c.start(queue: queue)
    }
    copy(a, b)
    copy(b, a)
  }

  /// The next piece is read only after the last was taken, so memory stays flat.
  private static func copy(_ from: NWConnection, _ to: NWConnection) {
    from.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, end, error in
      if error != nil {
        from.cancel()
        to.cancel()
        return
      }
      to.send(content: data, contentContext: end ? .finalMessage : .defaultMessage, isComplete: end, completion: .contentProcessed { e in
        if e != nil {
          from.cancel()
          to.cancel()
        } else if !end {
          copy(from, to)
        }
      })
    }
  }
}
