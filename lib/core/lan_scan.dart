import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'lan_system.dart';
import 'peer.dart';

/// The most addresses one scan covers: a /22.
const maxScan = 1024;

/// What a device can be used for, by the port that answers.
const lanPorts = {
  21: 'FTP', 22: 'SSH', 53: 'DNS', 80: 'HTTP', 139: 'SMB', 443: 'HTTPS', 445: 'SMB', 515: 'LPD', 554: 'RTSP', //
  3389: 'RDP', 5900: 'VNC', 8009: 'Cast', 8080: 'HTTP', 9100: 'JetDirect', 42042: 'IngUn', 62078: 'iOS',
};

/// Tried on every address. Even a refusal shows that somebody is there.
const _knock = [445, 443, 62078];

enum LanKind { router, printer, phone, computer, storage, tv, camera, other }

/// Where a name came from; later ones are what people call the device.
enum NameSource { none, dns, upnp, mdns, netbios, app }

class LanDevice {
  LanDevice(this.ip);
  final String ip;
  String name = '', mac = '', maker = '', model = '', workgroup = '';
  NameSource nameSource = NameSource.none;

  /// Answer time in milliseconds; null when it did not answer.
  double? ms;

  /// Whether it answered, rather than only being known to the network.
  bool answered = false;
  bool self = false;
  bool _pinged = false;
  final ports = SplayTreeSet<int>();

  /// Where IngUn Explorer shares files on it.
  int? peerPort;
  String _upnpType = '';

  /// Its system, as IngUn Explorer on it says.
  String system = '';

  bool get hasFiles => ports.contains(445) || ports.contains(139);

  /// Phones make up an address for each network, so it names no maker.
  bool get madeUpMac => mac.length > 1 && (int.parse(mac.substring(0, 2), radix: 16) & 2) != 0;

  void _named(String n, NameSource s) {
    n = clean(n);
    if (n.isEmpty || n == ip || s.index < nameSource.index) return;
    name = n;
    nameSource = s;
  }

  LanKind get kind {
    final about = '$name $maker $model'.toLowerCase();
    bool says(String words) => RegExp(words).hasMatch(about);
    if (system.isNotEmpty) return system == 'android' ? LanKind.phone : LanKind.computer;
    if (_upnpType.contains('InternetGateway') || (ports.contains(53) && (ports.contains(80) || ports.contains(443)))) return LanKind.router;
    if (ports.contains(9100) || ports.contains(515)) return LanKind.printer;
    if (says(r'synology|qnap|diskstation|\bnas\b')) return LanKind.storage;
    if (ports.contains(554) || says(r'hikvision|dahua|camera')) return LanKind.camera;
    if (ports.contains(8009) || _upnpType.contains('MediaRenderer') || says(r'\btv\b|bravia|chromecast')) return LanKind.tv;
    if (ports.contains(62078) || says(r'iphone|ipad|android|galaxy|redmi|\bpixel\b')) return LanKind.phone;
    if (hasFiles || ports.contains(3389) || ports.contains(5900) || ports.contains(22) || nameSource == NameSource.netbios) return LanKind.computer;
    return LanKind.other;
  }
}

/// Text sent by another device, made fit to show.
String clean(String s) {
  s = s.replaceAll(RegExp(r'[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.length > 60 ? '${s.substring(0, 60)}…' : s;
}

int ipNumber(String ip) => ip.split('.').fold(0, (n, p) => n << 8 | int.parse(p));
String ipText(int n) => '${n >> 24 & 255}.${n >> 16 & 255}.${n >> 8 & 255}.${n & 255}';

bool _private(int n) =>
    n >> 24 == 10 || n >> 20 == 0xAC1 || n >> 16 == 0xC0A8 || n >> 16 == 0xA9FE || n >> 22 == 0x191; // 100.64/10, used by some VPNs

/// Reads `192.168.1.1-254`, `10.0.0.5 - 10.0.1.20`, `192.168.1.0/24`, single
/// addresses, or `192.168.1` for 1 to 254, separated by commas. Null when it is no such text, covers more
/// than [maxScan], or leaves the local network ([own] addresses mark theirs).
List<String>? parseRange(String text, [List<String> own = const []]) {
  const one = r'(\d{1,3}(?:\.\d{1,3}){3})';
  final near = {for (final o in own) ipNumber(o) >> 8};
  final out = SplayTreeSet<int>();
  for (final part in text.split(RegExp(r'[,;\n]'))) {
    final t = part.replaceAll(' ', '').replaceFirstMapped(RegExp(r'^(\d{1,3}(?:\.\d{1,3}){2})(?:\.\*?)?$'), (m) => '${m[1]}.0/24');
    if (t.isEmpty) continue;
    final m = RegExp('^$one(?:/(\\d{1,2})|[-–](?:$one|(\\d{1,3})))?\$').firstMatch(t);
    if (m == null) return null;
    for (final x in [m[1]!, ?m[3]]) {
      if (x.split('.').any((p) => int.parse(p) > 255)) return null;
    }
    var from = ipNumber(m[1]!), to = from;
    if (m[2] != null) {
      final bits = int.parse(m[2]!);
      if (bits < 22 || bits > 32) return null;
      from &= ~((1 << (32 - bits)) - 1);
      to = from + (1 << (32 - bits)) - 1;
    } else if (m[3] != null) {
      to = ipNumber(m[3]!);
    } else if (m[4] != null) {
      if (int.parse(m[4]!) > 255) return null;
      to = from & ~255 | int.parse(m[4]!);
    }
    if (to < from || to - from >= maxScan) return null;
    for (var n = from; n <= to; n++) {
      if (!_private(n) && !near.contains(n >> 8)) return null;
      // Nearly always the network itself and its broadcast address.
      if (from != to && (n & 255 == 0 || n & 255 == 255)) continue;
      out.add(n);
    }
    if (out.length > maxScan) return null;
  }
  return out.isEmpty ? null : [for (final n in out) ipText(n)];
}

/// This device's networks as ranges, the likeliest first. Dart does not tell
/// how large they are; 254 addresses fit nearly every home and office.
Future<List<String>> ownRanges() async {
  int rank(String name) {
    final n = name.toLowerCase();
    // Mobile data belongs to the phone company.
    if (RegExp(r'^(rmnet|ccmni|pdp_ip|v4-rmnet|clat)').hasMatch(n)) return 9;
    if (RegExp(r'virtual|vethernet|vmware|vbox|docker|hyper-v|wsl|^br-|^veth|bridge|tun|tap|ppp|vpn|tailscale|zerotier|bluetooth').hasMatch(n)) return 2;
    return RegExp(r'wi-?fi|wlan|ethernet|^en|^eth').hasMatch(n) ? 0 : 1;
  }

  final all = [
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
      for (final a in i.addresses)
        if (!a.isLinkLocal && rank(i.name) < 9) (rank(i.name), a.address)
  ]..sort((a, b) => a.$1 - b.$1);
  return {for (final a in all) '${a.$2.substring(0, a.$2.lastIndexOf('.'))}.1-254'}.toList();
}

/// A queue with so many places at once, so a scan stays light.
class _Gate {
  _Gate(this._free);
  int _free;
  final _line = Queue<Completer<void>>();
  Future<T> run<T>(Future<T> Function() f) async {
    if (_free > 0) {
      _free--;
    } else {
      final c = Completer<void>();
      _line.add(c);
      await c.future;
    }
    try {
      return await f();
    } finally {
      _line.isEmpty ? _free++ : _line.removeFirst().complete();
    }
  }
}

/// Looks through a range of addresses for devices. It runs only when asked,
/// opens ordinary connections, and sends no sign-in anywhere.
class LanScan extends ChangeNotifier {
  LanScan({this.system = const LanSystem(), this.loadMakers});
  final LanSystem system;

  /// Brings the packed maker list; see tool/makers.py.
  final Future<Uint8List> Function()? loadMakers;

  final _devices = <String, LanDevice>{};
  Map<String, String>? _makers;
  int total = 0, done = 0;
  bool running = false;

  /// Set once a scan has ended or was stopped.
  bool finished = false;
  int _run = 0;
  Timer? _tick;
  // A Mac app may keep 256 files and connections open.
  final _sockets = _Gate(Platform.isMacOS ? 64 : 160);
  final _pings = _Gate(Platform.isWindows ? 128 : (Platform.isMacOS ? 32 : 64));

  Set<String> _wanted = {};

  /// IngUn Explorer on the device at [ip] told about itself.
  void heard(String ip, String name, String system) {
    if (!_wanted.contains(ip)) return;
    final d = _devices[ip] ??= LanDevice(ip);
    if (d.self || (d.system == system && d.name == clean(name) && d.answered)) return;
    d
      ..answered = true
      ..system = system
      .._named(name, NameSource.app);
    _changed();
  }

  List<LanDevice> get devices => _devices.values.toList();

  void _changed() => _tick ??= Timer(const Duration(milliseconds: 120), () {
        _tick = null;
        notifyListeners();
      });

  void stop() {
    if (!running) return;
    _run++;
    running = false;
    finished = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _run++;
    _tick?.cancel();
    super.dispose();
  }

  Future<void> start(List<String> ips, {String ownName = ''}) async {
    final run = ++_run;
    bool gone() => run != _run;
    _devices.clear();
    total = ips.length;
    done = 0;
    running = true;
    finished = false;
    notifyListeners();
    final asks = await _Asks.open();
    StreamSubscription<PeerFound>? peers;
    Timer? macs;
    try {
      final own = (await localAddresses()).toSet();
      if (gone()) return;
      final wanted = _wanted = ips.toSet();
      final looks = <Future<void>>[];
      LanDevice at(String ip) => _devices.putIfAbsent(ip, () => LanDevice(ip));

      for (final ip in ips.where(own.contains)) {
        final d = at(ip)
          ..self = true
          ..answered = true
          ..system = Platform.operatingSystem;
        d._named(ownName, NameSource.app);
      }
      // This device is known before anything else is looked for.
      notifyListeners();
      _makers ??= await _readMakers();
      if (gone()) return;
      for (final d in _devices.values.where((d) => d.self)) {
        looks.add(system.ownMac(d.ip).then((m) {
          if (!gone()) _mac(d, m);
        }));
      }
      peers = discoverPeers().listen((f) {
        if (gone() || !wanted.contains(f.host) || own.contains(f.host)) return;
        at(f.host)
          ..answered = true
          ..peerPort = f.port
          .._named(f.name, NameSource.app);
        _changed();
      });
      final upnp = asks.upnp(own, wanted);

      // Fills in hardware addresses while the rest is still being looked at.
      macs = Timer.periodic(const Duration(seconds: 2), (_) async {
        final seen = await system.neighbours();
        if (gone()) return;
        for (final d in _devices.values) {
          if (d.mac.isEmpty) _mac(d, seen[d.ip]);
        }
      });

      final left = Queue.of(ips);
      Future<void> worker() async {
        while (left.isNotEmpty && !gone()) {
          final ip = left.removeFirst();
          if (!own.contains(ip)) {
            // The first sign of life is enough to go on; a ping comes a little
            // later and tells the time better than a connection.
            final ping = _pings.run(() => system.ping(ip));
            final there = await _alive(ip, ping);
            if (gone()) return;
            if (there) {
              final d = at(ip)..answered = true;
              looks
                ..add(_look(d, asks, gone))
                ..add(ping.then((ms) {
                  if (gone() || ms == null) return;
                  d
                    ..ms = ms
                    .._pinged = true;
                  _changed();
                }));
            }
          }
          done++;
          _changed();
        }
      }

      await Future.wait([for (var i = 0; i < 64; i++) worker()]);
      if (gone()) return;

      // Looking for a device made the system ask the network for its hardware
      // address. A device that hides behind a firewall still gave that.
      final seen = await system.neighbours();
      final silent = <String, List<String>>{};
      seen.forEach((ip, mac) {
        if (!wanted.contains(ip) || own.contains(ip)) return;
        final d = _devices[ip];
        d == null ? (silent[mac] ??= []).add(ip) : _mac(d, mac);
      });
      // Some routers answer for every address.
      silent.removeWhere((_, l) => l.length > 3);
      final there = await system.confirm([for (final l in silent.values) ...l]);
      if (gone()) return;
      for (final ip in there) {
        final d = at(ip);
        _mac(d, seen[ip]!);
        looks.add(_names(d, asks, gone));
      }
      _changed();

      for (final u in await upnp) {
        if (gone()) return;
        final d = _devices[u.ip];
        if (d == null) continue;
        d
          .._upnpType += u.type
          ..model = clean(u.model)
          .._named(u.name, NameSource.upnp);
        if (d.maker.isEmpty) d.maker = clean(u.maker);
      }
      await Future.wait(looks);
    } finally {
      macs?.cancel();
      asks.close();
      unawaited(peers?.cancel());
      if (!gone()) {
        running = false;
        finished = true;
        notifyListeners();
      }
    }
  }

  Future<Map<String, String>> _readMakers() async {
    try {
      final b = await loadMakers?.call();
      return b == null ? {} : parseMakers(b);
    } catch (_) {
      return {};
    }
  }

  void _mac(LanDevice d, String? mac) {
    if (mac == null || mac.isEmpty) return;
    d.mac = mac;
    final m = d.madeUpMac ? null : _makers?[mac.replaceAll(':', '').substring(0, 6)];
    if (m != null) d.maker = m;
    _changed();
  }

  /// Whether anything answers, as soon as it does.
  Future<bool> _alive(String ip, Future<double?> ping) async {
    final first = Completer<bool>();
    void got(Object? answer) {
      if (answer != null && !first.isCompleted) first.complete(true);
    }

    final all = Future.wait([
      ping.then(got),
      for (final p in _knock) _connect(ip, p).then(got),
    ]);
    unawaited(all.then((_) {
      if (!first.isCompleted) first.complete(false);
    }));
    return first.future;
  }

  /// Whether [port] is open and how long the answer took; null for no answer.
  Future<(bool, double)?> _connect(String ip, int port, {int wait = 700}) => _sockets.run(() async {
        final t = Stopwatch()..start();
        try {
          final s = await Socket.connect(ip, port, timeout: Duration(milliseconds: wait));
          final ms = t.elapsedMicroseconds / 1000;
          s.destroy();
          return (true, ms);
        } on SocketException catch (e) {
          // Refused, on Linux and Android, Mac, and Windows.
          return const {111, 61, 10061, 1225}.contains(e.osError?.errorCode) ? (false, t.elapsedMicroseconds / 1000) : null;
        } catch (_) {
          return null;
        }
      });

  Future<void> _look(LanDevice d, _Asks asks, bool Function() gone) => Future.wait([_ports(d, gone), _names(d, asks, gone)]);

  Future<void> _ports(LanDevice d, bool Function() gone) => Future.wait([
        for (final p in lanPorts.keys)
          // More patience here: Wi-Fi devices doze.
          _connect(d.ip, p, wait: 1200).then((r) {
            if (gone() || r == null) return;
            if (!d._pinged) d.ms = min(d.ms ?? r.$2, r.$2);
            if (!r.$1) return;
            d.ports.add(p);
            if (p == 42042) d.peerPort ??= p;
            _changed();
          })
      ]);

  Future<void> _names(LanDevice d, _Asks asks, bool Function() gone) => Future.wait([
        asks.netbios(d.ip).then((r) {
          if (gone() || r == null) return;
          d
            ..workgroup = clean(r.group)
            .._named(r.name, NameSource.netbios);
          if (d.mac.isEmpty) _mac(d, r.mac);
          _changed();
        }),
        asks.mdns(d.ip).then((n) {
          if (gone() || n == null) return;
          d._named(_short(n), NameSource.mdns);
          _changed();
        }),
        () async {
          try {
            final n = (await InternetAddress(d.ip).reverse().timeout(const Duration(seconds: 4))).host;
            if (gone()) return;
            d._named(_short(n), NameSource.dns);
            _changed();
          } catch (_) {}
        }(),
      ]);

  static String _short(String host) => host.replaceFirst(RegExp(r'\.(local|lan|home|localdomain|home\.arpa)\.?$', caseSensitive: false), '');
}

/// Reads the list made by tool/makers.py into prefix → name.
Map<String, String> parseMakers(Uint8List packed) {
  final out = <String, String>{};
  for (final l in const LineSplitter().convert(utf8.decode(gzip.decode(packed)))) {
    final t = l.indexOf('\t');
    for (var i = t + 1; i + 6 <= l.length; i += 6) {
      out[l.substring(i, i + 6)] = l.substring(0, t);
    }
  }
  return out;
}

class UpnpInfo {
  UpnpInfo(this.ip, this.name, this.maker, this.model, this.type);
  final String ip, name, maker, model, type;
}

/// Questions that devices answer with their own name.
class _Asks {
  _Asks._(this._socket) {
    _socket?.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final d = _socket.receive();
      if (d != null) _waiting.remove((d.address.address, d.port))?.complete(d.data);
    }, onError: (_) {});
  }
  final RawDatagramSocket? _socket;
  final _waiting = <(String, int), Completer<Uint8List?>>{};

  static Future<_Asks> open() async {
    RawDatagramSocket? s;
    try {
      s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    } catch (_) {}
    return _Asks._(s);
  }

  void close() {
    _socket?.close();
    for (final c in _waiting.values) {
      c.complete(null);
    }
    _waiting.clear();
  }

  Future<Uint8List?> _ask(String ip, int port, List<int> q) async {
    final s = _socket;
    if (s == null) return null;
    final c = _waiting[(ip, port)] = Completer();
    for (var i = 0; i < 2 && !c.isCompleted; i++) {
      try {
        s.send(q, InternetAddress(ip), port);
      } catch (_) {}
      await Future.any([c.future, Future<void>.delayed(const Duration(milliseconds: 900))]);
    }
    if (!c.isCompleted) {
      _waiting.remove((ip, port));
      c.complete(null);
    }
    return c.future;
  }

  Future<({String name, String group, String mac})?> netbios(String ip) async {
    final r = await _ask(ip, 137, nameStatusQuestion);
    return r == null ? null : parseNameStatus(r);
  }

  /// Asks the device itself, so it works where Android blocks group messages.
  Future<String?> mdns(String ip) async {
    final r = await _ask(ip, 5353, reverseQuestion(ip));
    return r == null ? null : parsePointer(r);
  }

  /// Routers, televisions and storage boxes describe themselves in a small file.
  Future<List<UpnpInfo>> upnp(Set<String> own, Set<String> wanted) async {
    final found = <String, Uri>{};
    final sockets = <RawDatagramSocket>[];
    final group = InternetAddress('239.255.255.250');
    final q = ascii.encode('M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 2\r\nST: upnp:rootdevice\r\n\r\n');
    for (final a in own) {
      try {
        final s = await RawDatagramSocket.bind(a, 0);
        sockets.add(s);
        s.listen((ev) {
          if (ev != RawSocketEvent.read) return;
          final d = s.receive();
          if (d == null) return;
          final at = RegExp(r'^location:\s*(\S+)', caseSensitive: false, multiLine: true).firstMatch(latin1.decode(d.data))?[1];
          final u = at == null ? null : Uri.tryParse(at);
          // A device may describe only itself, not send us somewhere else.
          if (u != null && u.scheme == 'http' && u.host == d.address.address && wanted.contains(u.host)) found.putIfAbsent(u.host, () => u);
        }, onError: (_) {});
        s.send(q, group, 1900);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        s.send(q, group, 1900);
      } catch (_) {}
    }
    await Future<void>.delayed(const Duration(milliseconds: 2800));
    for (final s in sockets) {
      s.close();
    }
    final h = HttpClient()
      ..connectionTimeout = const Duration(seconds: 2)
      ..findProxy = (_) => 'DIRECT';
    Future<UpnpInfo?> read(Uri u) async {
      final r = await h.getUrl(u);
      r.followRedirects = false;
      final a = await r.close();
      final b = BytesBuilder();
      await for (final d in a) {
        b.add(d);
        if (b.length > 262144) return null;
      }
      return parseDescription(u.host, utf8.decode(b.takeBytes(), allowMalformed: true));
    }

    final all = await Future.wait([
      for (final u in found.values.take(64)) read(u).timeout(const Duration(seconds: 3)).then<UpnpInfo?>((x) => x, onError: (_) => null)
    ]);
    h.close(force: true);
    return all.nonNulls.toList();
  }
}

UpnpInfo parseDescription(String ip, String xml) {
  // The first of each belongs to the device; its parts come later.
  String tag(String t) {
    final m = RegExp('<$t>([^<]{1,300})</$t>').firstMatch(xml)?[1] ?? '';
    return m.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&apos;', "'").replaceAll('&#39;', "'").replaceAll('&amp;', '&');
  }

  return UpnpInfo(ip, tag('friendlyName'), tag('manufacturer'), tag('modelName'), tag('deviceType'));
}

/// NetBIOS: "tell me all your names".
final nameStatusQuestion = Uint8List.fromList([
  0x49, 0x55, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 32, ...ascii.encode('CK${'A' * 30}'), 0, 0, 0x21, 0, 1, //
]);

({String name, String group, String mac})? parseNameStatus(Uint8List b) {
  if (b.length < 57 || b[2] & 0x80 == 0) return null;
  final n = b[56];
  var at = 57, name = '', group = '';
  for (var i = 0; i < n && at + 18 <= b.length; i++, at += 18) {
    if (b[at + 15] != 0) continue;
    final text = String.fromCharCodes(b.sublist(at, at + 15)).trim();
    if (b[at + 16] & 0x80 != 0) {
      if (group.isEmpty) group = text;
    } else if (name.isEmpty) {
      name = text;
    }
  }
  var mac = '';
  // Samba sends zeros here.
  if (at + 6 <= b.length && b.sublist(at, at + 6).any((x) => x != 0)) mac = macText(b.sublist(at, at + 6));
  return name.isEmpty && mac.isEmpty ? null : (name: name, group: group, mac: mac);
}

String macText(List<int> b) => [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join(':').toUpperCase();

Uint8List reverseQuestion(String ip) {
  final b = BytesBuilder()..add([0x49, 0x55, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
  for (final l in [...ip.split('.').reversed, 'in-addr', 'arpa']) {
    b
      ..addByte(l.length)
      ..add(ascii.encode(l));
  }
  return (b..add([0, 0, 12, 0, 1])).takeBytes();
}

/// The first name a DNS answer points to.
String? parsePointer(Uint8List b) {
  // Follows a name, which may jump back to an earlier one; returns where it ends.
  (String, int) name(int at) {
    final parts = <String>[];
    int? end;
    for (var hops = 0; hops < 128; hops++) {
      final n = b[at];
      if (n == 0) return (parts.join('.'), end ?? at + 1);
      if (n >= 0xC0) {
        end ??= at + 2;
        at = (n & 63) << 8 | b[at + 1];
      } else {
        parts.add(utf8.decode(b.sublist(at + 1, at + 1 + n), allowMalformed: true));
        at += n + 1;
      }
    }
    throw const FormatException('endless name');
  }

  try {
    if (b[2] & 0x80 == 0) return null;
    var at = 12;
    for (var i = b[4] << 8 | b[5]; i > 0; i--) {
      at = name(at).$2 + 4;
    }
    for (var i = b[6] << 8 | b[7]; i > 0; i--) {
      at = name(at).$2;
      final type = b[at] << 8 | b[at + 1], size = b[at + 8] << 8 | b[at + 9];
      at += 10;
      if (type == 12) return name(at).$1;
      at += size;
    }
  } on RangeError {
    return null;
  } on FormatException {
    return null;
  }
  return null;
}

/// Whole or tenths of a millisecond, whichever says more.
String formatMs(double ms) => ms < 1 ? '<1 ms' : '${ms < 10 ? (ms * 10).round() / 10 : min(ms.round(), 9999)} ms';
