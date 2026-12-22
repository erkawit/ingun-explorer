import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:path/path.dart' as p;

import 'device_id.dart';
import 'peer.dart';
import 'radio.dart';
import 'transfer.dart' show partSuffix;
import 'vfs.dart';

/// Another device that can receive files now.
class NearbyDevice {
  NearbyDevice({required this.fingerprint, required this.name, required this.system, required this.port, required this.addresses, this.hosting = 0, this.radio});
  final String fingerprint, name;

  /// windows, macos, android or linux.
  final String system;
  final int port;
  List<String> addresses;

  /// How well it can open a temporary Wi-Fi network; 0 = not at all.
  final int hosting;

  /// How this system's Bluetooth names it, when found that way.
  String? radio;
  DateTime seen = DateTime.now();

  Map<String, Object?> toJson() =>
      {'app': 'ingun', 'v': 1, 'id': fingerprint, 'name': name, 'os': system, 'port': port, 'ips': addresses.take(6).toList(), 'host': hosting};

  static NearbyDevice? parse(Object? data) {
    if (data is! Map || data['app'] != 'ingun' || data['v'] != 1) return null;
    final id = data['id'], port = data['port'], name = data['name'], ips = data['ips'], host = data['host'];
    if (id is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(id) || port is! int || port < 1 || port > 65535 || name is! String) return null;
    return NearbyDevice(
      fingerprint: id,
      name: _clean(name, 60),
      system: '${data['os']}',
      port: port,
      addresses: _ips(ips),
      hosting: host is int ? host : 0,
    );
  }
}

List<String> _ips(Object? l) => [
      if (l is List)
        for (final a in l.take(8))
          if (InternetAddress.tryParse('$a') != null) '$a'
    ];

/// Text from another device, without control and direction characters.
String _clean(String s, int most) {
  final c = s.replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), '').characters.take(most).toString().trim();
  return c.isEmpty ? '?' : c;
}

String _random(int bytes) => base64Url.encode(List.generate(bytes, (_) => Random.secure().nextInt(256))).replaceAll('=', '');
String _hash(String s) => sha256.convert(utf8.encode(s)).toString();

/// Somebody wants to send files here. Answer with [accept] or [decline].
class Offer {
  Offer._(this._id, this._commit) : _nonce = _random(12);
  final String _id, _commit, _nonce;
  late final String from, system, first, code, _ticket;
  late final int count, bytes;
  bool _shown = false;
  bool? _yes;
  DateTime _heard = DateTime.now();
  final _gone = Completer<void>();

  /// Completes when the question no longer needs an answer.
  Future<void> get gone => _gone.future;
  TempNet? _net;
  bool _failed = false;

  void accept() => _answer(true);
  void decline() => _answer(false);
  void _answer(bool yes) {
    _yes ??= yes;
    if (!_gone.isCompleted) _gone.complete();
  }
}

/// Files arriving after an accepted offer.
class Incoming {
  Incoming._(this.offer, this.dir);
  final Offer offer;
  final Directory dir;
  int bytes = 0;
  bool done = false, failed = false;

  /// Where the files ended up.
  List<String> saved = [];
  late final PeerServer _server;
  Timer? _idle;
}

class Declined implements Exception {}

class Unreachable implements Exception {}

enum SendStep { asking, linking }

/// CloudShare: devices find each other, one offers files, the other accepts,
/// and the files travel over an encrypted link between the two.
///
/// Finding and asking work over Bluetooth or over a network both are on. When
/// they share no network, one opens a temporary Wi-Fi for the transfer.
///
/// Nobody types a password, because the receiver decides each time. The link
/// is tied to the certificate the receiver announced, and both screens show the
/// same four digits. The sender commits to its half of the digits before it
/// sees the other half, so someone in between cannot try until they match.
class NearbyService {
  NearbyService({required this.id, required this.name, required this.system, required this.folder, this.radio});
  final DeviceId id;
  final String name, system;
  final Radio? radio;

  /// Where received files go.
  final String Function() folder;

  void Function(Offer)? onOffer;
  void Function(Incoming)? onIncoming;
  void Function()? onChange;

  static const beaconPort = 42044;
  static const _quiet = Duration(minutes: 2);
  static const _patience = Duration(minutes: 1);

  HttpServer? _http;
  RawDatagramSocket? _ear;
  Timer? _beacon;
  bool _visible = true;
  RadioState radioState = RadioState.off;
  final _sessions = <String, Incoming>{};
  final devices = <String, NearbyDevice>{};
  Offer? _open;

  int get port => _http?.port ?? 0;
  bool get running => _http != null;

  Future<NearbyDevice> self() async =>
      NearbyDevice(fingerprint: id.fingerprint, name: name, system: system, port: port, addresses: await localAddresses(), hosting: radio?.hosting ?? 0);

  /// With [visible] off the device only looks for others.
  Future<void> start({bool beacon = true, bool visible = true, bool ask = false}) async {
    if (_http != null) return;
    _visible = visible;
    final h = await HttpServer.bindSecure(InternetAddress.anyIPv4, 0, id.context);
    h.autoCompress = false;
    _http = h;
    h.listen((r) => unawaited(_handle(r)), onError: (Object _) {});
    _beacon = Timer.periodic(const Duration(seconds: 2), (_) => _tick(beacon));
    if (beacon) await _listen();
    unawaited(_tick(beacon));
    final r = radio;
    if (r == null) return;
    r.onSeen = (x) => unawaited(_seen(x));
    r.onCall = _answer;
    r.onState = (s) {
      radioState = s;
      onChange?.call();
    };
    if (visible) await r.expose(_short(id.fingerprint), port);
    radioState = await r.start(visible: visible, ask: ask);
    onChange?.call();
  }

  /// Tries Bluetooth again, for example after the person was asked to allow it.
  Future<void> retryRadio() async {
    final r = radio;
    if (r == null || !running || radioState == RadioState.on) return;
    radioState = await r.start(visible: _visible, ask: true);
    onChange?.call();
  }

  static String _short(String fingerprint) => fingerprint.substring(0, 32);

  Future<void> _listen() async {
    try {
      final ear = await RawDatagramSocket.bind(InternetAddress.anyIPv4, beaconPort, reuseAddress: true, reusePort: Platform.isMacOS || Platform.isLinux);
      _ear = ear;
      ear.listen((e) {
        if (e != RawSocketEvent.read) return;
        final d = ear.receive();
        if (d == null) return;
        try {
          final n = NearbyDevice.parse(jsonDecode(utf8.decode(d.data)));
          if (n != null) found(n..addresses = {d.address.address, ...n.addresses}.toList());
        } on FormatException {
          // Someone else's traffic.
        }
      }, onError: (Object _) {});
    } on SocketException {
      // Another program holds the port; Bluetooth may still find devices.
    }
  }

  Future<void> _tick(bool beacon) async {
    if (beacon && _visible) await _announce();
    final o = _open;
    if (o != null && DateTime.now().difference(o._heard) > (o._yes == true ? _patience : const Duration(seconds: 12))) _close(o);
    final old = DateTime.now().subtract(const Duration(seconds: 14));
    final before = devices.length;
    devices.removeWhere((_, d) => d.seen.isBefore(old));
    if (devices.length != before) onChange?.call();
  }

  /// A PC can sit on several networks at once, and a broadcast leaves through
  /// only one of them, so each address sends its own.
  Future<void> _announce() async {
    final me = await self();
    final msg = utf8.encode(jsonEncode(me.toJson()));
    for (final a in me.addresses) {
      try {
        final s = await RawDatagramSocket.bind(a, 0);
        s.broadcastEnabled = true;
        s.send(msg, InternetAddress('255.255.255.255'), beaconPort);
        s.close();
      } catch (_) {}
    }
  }

  /// A device was heard, over the network or over Bluetooth.
  void found(NearbyDevice d) {
    if (d.fingerprint == id.fingerprint) return;
    final old = devices[d.fingerprint];
    if (old != null) {
      d.radio ??= old.radio;
      d.addresses = {...d.addresses, ...old.addresses}.take(8).toList();
    }
    devices[d.fingerprint] = d;
    if (old == null || old.name != d.name) onChange?.call();
  }

  final _asked = <String, DateTime>{};
  Future<void> _seen(String x) async {
    final known = devices.values.where((d) => d.radio == x).firstOrNull;
    if (known != null) {
      known.seen = DateTime.now();
      return;
    }
    final last = _asked[x], now = DateTime.now();
    if (last != null && now.difference(last) < const Duration(seconds: 8)) return;
    _asked.removeWhere((_, t) => now.difference(t) > const Duration(minutes: 1));
    _asked[x] = now;
    try {
      final d = NearbyDevice.parse(await radio!.call(x, {'do': 'info'}));
      if (d != null) found(d..radio = x);
    } catch (_) {
      // Moved away, or busy; it will be seen again.
    }
  }

  Future<void> stop() async {
    _beacon?.cancel();
    _ear?.close();
    _ear = null;
    if (_open != null) _close(_open!);
    final h = _http;
    _http = null;
    await radio?.stop();
    for (final k in _sessions.keys.toList()) {
      await _finish(k, complete: false);
    }
    await h?.close(force: true);
    devices.clear();
    radioState = RadioState.off;
  }

  // ---- sending

  /// The first of the device's addresses that answers, or null.
  static Future<String?> reach(NearbyDevice d, {Duration timeout = const Duration(seconds: 3)}) async {
    final won = Completer<String?>();
    unawaited(Future.wait([
      for (final a in d.addresses)
        pinned(a, d.port, d.fingerprint, timeout: timeout).then((s) {
          s.destroy();
          if (!won.isCompleted) won.complete(a);
        }, onError: (Object _) {}),
    ]).then((_) {
      if (!won.isCompleted) won.complete(null);
    }));
    return won.future;
  }

  /// Asks [d] to take the files. Returns the connection to send them through,
  /// or throws [Declined] or [Unreachable]. Call [finish] afterwards.
  Future<ConnSpec> offer(NearbyDevice d,
      {required int count, required String first, required int bytes, void Function(String code)? onCode, void Function(SendStep)? onStep, Future<void>? cancelled}) async {
    onStep?.call(SendStep.asking);
    var stopped = false;
    unawaited(cancelled?.then((_) => stopped = true));
    var address = await reach(d);
    if (address == null && d.radio == null) throw Unreachable();
    Future<Map<String, dynamic>> ask(Map<String, Object?> m) =>
        address != null ? _post(address, d.port, d.fingerprint, m) : radio!.call(d.radio!, m);

    final nonce = _random(12), ticket = _random(24), ticketHash = _hash(ticket);
    final hello = await ask({'do': 'hello', 'commit': _hash('$nonce$ticketHash')});
    final oid = hello['id'], other = hello['nonce'];
    if (oid is! String || other is! String) throw VfsException('The other device is busy', permanent: true);
    var linked = false;
    try {
      onCode?.call(checkCode(d.fingerprint, nonce, other, ticketHash));
      // Bluetooth messages must stay small.
      await ask({'do': 'offer', 'id': oid, 'nonce': nonce, 'ticket': ticketHash, 'name': _clean(name, 40), 'os': system, 'count': count, 'first': _clean(first, 60), 'bytes': bytes});
      final until = DateTime.now().add(_patience);
      Map<String, dynamic> r;
      while (true) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (stopped || DateTime.now().isAfter(until)) throw Declined();
        r = await ask({'do': 'status', 'id': oid});
        if (r['state'] == 'yes') break;
        if (r['state'] != 'waiting') throw Declined();
      }
      if (address == null) {
        onStep?.call(SendStep.linking);
        linked = true;
        address = await _link(d, oid, () => stopped);
        if (stopped) throw Declined();
        if (address == null) throw Unreachable();
      }
      final j = await _post(address.split('|').first, _portOf(address) ?? d.port, d.fingerprint, {'do': 'claim', 'id': oid, 'ticket': ticket});
      final session = j['session'], key = j['key'];
      if (session is! String || key is! String) throw Unreachable();
      return ConnSpec(
          id: 'near-$session',
          kind: ConnKind.peer,
          name: d.name,
          host: address.split('|').first,
          port: _portOf(address) ?? d.port,
          user: session,
          password: key,
          fingerprint: d.fingerprint);
    } catch (e) {
      unawaited(ask({'do': 'withdraw', 'id': oid}).then((_) {}, onError: (_) {}).whenComplete(() => linked ? radio?.leave() : null));
      if (stopped) throw Declined();
      rethrow;
    }
  }

  static int? _portOf(String address) => address.contains('|') ? int.parse(address.split('|').last) : null;

  /// Gets both devices onto one network. Whoever is better at it opens a
  /// temporary Wi-Fi and the other joins; two Macs have a direct link instead.
  Future<String?> _link(NearbyDevice d, String oid, bool Function() stopped) async {
    final r = radio!, x = d.radio!;
    if (r.hosting == 0 && d.hosting == 0) {
      final port = await r.tunnel(_short(d.fingerprint));
      return port == null ? null : '127.0.0.1|$port';
    }
    final here = r.hosting >= d.hosting;
    if (here) {
      final net = await r.host();
      if (net == null) return null;
      await r.call(x, {'do': 'join', 'id': oid, 'net': net.toJson()});
    } else {
      await r.call(x, {'do': 'host', 'id': oid});
    }
    var joined = here;
    final until = DateTime.now().add(_patience);
    while (!stopped() && DateTime.now().isBefore(until)) {
      try {
        final s = await r.call(x, {'do': 'status', 'id': oid});
        if (s['failed'] == true || s['state'] != 'yes') return null;
        if (!joined) {
          final net = TempNet.parse(s['net']);
          if (net != null) {
            if (!await r.join(net)) return null;
            joined = true;
          }
        }
        if (joined) {
          d.addresses = {..._ips(s['ips']), ...d.addresses}.take(8).toList();
          final a = await reach(d);
          if (a != null) return a;
        }
      } catch (_) {
        // Bluetooth stumbles while Wi-Fi starts on the same chip.
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }
    return null;
  }

  static Future<Map<String, dynamic>> _post(String host, int port, String fingerprint, Map<String, Object?> m) async {
    final http = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (_, _, _) async {
        final f = pinned(host, port, fingerprint);
        return ConnectionTask.fromSocket(f, () => f.then((s) => s.destroy(), onError: (_) {}));
      };
    try {
      // The socket is already encrypted, so to this client it is plain HTTP.
      final r = await http.postUrl(Uri(scheme: 'http', host: host, port: port, path: '/nearby'));
      final body = utf8.encode(jsonEncode(m));
      r.contentLength = body.length;
      r.add(body);
      final res = await r.close().timeout(const Duration(seconds: 15));
      final text = await utf8.decodeStream(res);
      if (res.statusCode != 200) throw VfsException('HTTP ${res.statusCode}');
      return jsonDecode(text) as Map<String, dynamic>;
    } finally {
      http.close(force: true);
    }
  }

  /// Tells the receiver that everything has arrived, or that no more will. A
  /// lost message is harmless: the receiver also ends after some silence.
  Future<void> finish(ConnSpec c, {required bool complete}) async {
    try {
      await _post(c.host, c.port, c.fingerprint, {'do': 'finish', 'session': c.user, 'key': c.password, 'complete': complete});
    } catch (_) {}
    await radio?.leave();
  }

  static String checkCode(String fingerprint, String nonce, String other, String ticketHash) {
    final h = sha256.convert(utf8.encode([fingerprint, nonce, other, ticketHash].join('\n'))).bytes;
    return (((h[0] << 24) | (h[1] << 16) | (h[2] << 8) | h[3]) % 10000).toString().padLeft(4, '0');
  }

  // ---- receiving

  Future<void> _handle(HttpRequest r) async {
    final s = _sessions[r.headers.value(sessionHeader)];
    if (s != null) {
      _rest(s);
      return s._server.handle(r);
    }
    final res = r.response;
    try {
      if (r.method != 'POST' || r.uri.path != '/nearby') {
        res.statusCode = 404;
      } else {
        final raw = BytesBuilder();
        await for (final d in r) {
          raw.add(d);
          if (raw.length > 8192) throw const FormatException();
        }
        final m = jsonDecode(utf8.decode(raw.takeBytes())) as Map<String, dynamic>;
        res.write(jsonEncode(await _answer(m, private: true)));
      }
    } catch (_) {
      try {
        res.statusCode = 400;
      } catch (_) {}
    } finally {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  /// Answers one message. [private] tells that it came over the encrypted
  /// link; Bluetooth messages can be overheard, so no secret goes that way.
  Future<Map<String, Object?>> _answer(Map<String, dynamic> m, {bool private = false}) async {
    if (!_visible || !running) return {};
    final o = _open != null && _open!._id == m['id'] ? _open : null;
    o?._heard = DateTime.now();
    switch (m['do']) {
      case 'info':
        return (await self()).toJson();
      case 'hello':
        if (_open != null || onOffer == null) return {};
        final n = _open = Offer._(_random(9), m['commit'] as String);
        return {'id': n._id, 'nonce': n._nonce};
      case 'offer' when o != null && !o._shown:
        final nonce = m['nonce'] as String, ticket = m['ticket'] as String;
        if (_hash('$nonce$ticket') != o._commit) {
          _close(o);
          return {};
        }
        o
          ..from = _clean(m['name'] as String, 40)
          ..system = '${m['os']}'
          ..first = _clean(m['first'] as String, 60)
          ..count = max(1, m['count'] as int)
          ..bytes = max(0, m['bytes'] as int)
          .._ticket = ticket
          ..code = checkCode(id.fingerprint, nonce, o._nonce, ticket)
          .._shown = true;
        onOffer!(o);
        return {'ok': true};
      case 'status' when o != null:
        if (o._yes == false) _close(o);
        return {
          'state': o._yes == null ? 'waiting' : o._yes! ? 'yes' : 'no',
          if (o._yes == true) ...{'failed': o._failed, 'net': ?o._net?.toJson(), if (_linking) 'ips': (await localAddresses()).take(6).toList()},
        };
      case 'join' when o != null && o._yes == true && !_linking:
        final net = TempNet.parse(m['net']);
        if (net == null || radio == null) return {};
        _linking = true;
        unawaited(radio!.join(net).then((ok) => o._failed = !ok, onError: (_) => o._failed = true));
        return {'ok': true};
      case 'host' when o != null && o._yes == true && !_linking && radio != null:
        _linking = true;
        unawaited(radio!.host().then((n) {
          o._net = n;
          o._failed = n == null;
        }, onError: (_) => o._failed = true));
        return {'ok': true};
      case 'withdraw' when o != null:
        _close(o);
        return {'ok': true};
      case 'claim' when private && o != null && o._yes == true && _hash(m['ticket'] as String) == o._ticket:
        _open = null;
        return _session(o);
      case 'finish' when private && _sessions[m['session']]?._server.code == m['key'] && m['key'] != null:
        await _finish(m['session'] as String, complete: m['complete'] == true);
        return {'ok': true};
    }
    return {};
  }

  /// A temporary network is up or coming up on this side, as the receiver.
  bool _linking = false;

  void _close(Offer o) {
    if (identical(_open, o)) _open = null;
    o._answer(false);
    _unlink();
  }

  void _unlink() {
    if (!_linking || _sessions.isNotEmpty) return;
    _linking = false;
    unawaited(radio?.leave());
  }

  Map<String, Object?> _session(Offer o) {
    final session = _random(24), dest = Directory(folder())..createSync(recursive: true);
    final s = Incoming._(o, dest.createTempSync('.ingun-'));
    s._server = PeerServer(
        root: s.dir.path,
        // Pairing codes compare in capitals.
        code: _random(24).toUpperCase(),
        deviceName: name,
        onBytes: (n) {
          s.bytes += n;
          _rest(s);
          onIncoming?.call(s);
        },
        // Files may grow a little between the offer and the sending, and a
        // broken transfer starts over.
        limit: o.bytes * 3 + (64 << 20));
    _sessions[session] = s;
    _rest(s);
    onIncoming?.call(s);
    return {'session': session, 'key': s._server.code};
  }

  /// Ends a transfer that has gone silent, keeping what arrived whole.
  void _rest(Incoming s) {
    s._idle?.cancel();
    s._idle = Timer(_quiet, () {
      final k = _sessions.entries.where((e) => identical(e.value, s)).firstOrNull?.key;
      if (k != null) unawaited(_finish(k, complete: false));
    });
  }

  Future<void> _finish(String key, {required bool complete}) async {
    final s = _sessions.remove(key);
    if (s == null) return;
    s._idle?.cancel();
    Timer(const Duration(seconds: 1), _unlink);
    final to = s.dir.parent.path;
    try {
      _dropPartials(s.dir);
      for (final e in s.dir.listSync(followLinks: false)) {
        s.saved.add(_place(e, to));
      }
      s.dir.deleteSync(recursive: true);
    } on FileSystemException {
      complete = false;
    }
    s.done = true;
    s.failed = !complete;
    onIncoming?.call(s);
  }

  static void _dropPartials(Directory d) {
    for (final e in d.listSync(recursive: true, followLinks: false)) {
      if (e is File && p.basename(e.path).endsWith(partSuffix)) e.deleteSync();
    }
  }

  static String _place(FileSystemEntity e, String dir) {
    final name = p.basename(e.path);
    final ext = e is Directory ? '' : p.extension(name), stem = name.substring(0, name.length - ext.length);
    var to = p.join(dir, name);
    for (var i = 2; FileSystemEntity.typeSync(to, followLinks: false) != FileSystemEntityType.notFound; i++) {
      to = p.join(dir, '$stem ($i)$ext');
    }
    return e.renameSync(to).path;
  }
}
