import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'device_id.dart';
import 'peer.dart';
import 'transfer.dart' show partSuffix;
import 'vfs.dart';

/// Another device that can receive files now.
class NearbyDevice {
  NearbyDevice({required this.fingerprint, required this.name, required this.system, required this.port, required this.addresses, this.canHost = false, this.radio});
  final String fingerprint, name;

  /// windows, macos, android or linux.
  final String system;
  final int port;
  List<String> addresses;

  /// Can open a temporary Wi-Fi network by itself.
  final bool canHost;

  /// How the Bluetooth side of the system names it, when found that way.
  String? radio;
  DateTime seen = DateTime.now();

  Map<String, Object?> toJson() =>
      {'app': 'ingun-share', 'v': 1, 'id': fingerprint, 'name': name, 'os': system, 'port': port, 'ips': addresses, 'host': canHost};

  static NearbyDevice? parse(Object? data) {
    if (data is! Map || data['app'] != 'ingun-share' || data['v'] != 1) return null;
    final id = data['id'], port = data['port'], name = data['name'];
    if (id is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(id) || port is! int || port < 1 || port > 65535 || name is! String) return null;
    return NearbyDevice(
      fingerprint: id,
      name: name.isEmpty ? '?' : name.substring(0, min(name.length, 60)),
      system: '${data['os']}',
      port: port,
      addresses: [for (final a in (data['ips'] as List? ?? const []).take(12)) if (InternetAddress.tryParse('$a') != null) '$a'],
      canHost: data['host'] == true,
    );
  }
}

/// Somebody wants to send files here. Answer with [accept] or [decline].
class Offer {
  Offer._(this.from, this.system, this.count, this.first, this.bytes, this.code, this.nonce);
  final String from, system, first, code, nonce;
  final int count, bytes;
  final _answer = Completer<bool>();
  Future<void> get gone => _gone.future;
  final _gone = Completer<void>();
  void accept() => _answer.isCompleted ? null : _answer.complete(true);
  void decline() => _answer.isCompleted ? null : _answer.complete(false);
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

/// CloudShare: devices find each other, one offers files, the other accepts,
/// and the files travel over an encrypted link between the two.
///
/// Nobody needs a password, because the receiver decides each time. The link is
/// tied to the certificate that the receiver announced, and both screens show
/// the same four digits, which would differ if someone sat in between.
class NearbyService {
  NearbyService({required this.id, required this.name, required this.system, required this.folder, this.canHost = false});
  final DeviceId id;
  final String name, system;
  final bool canHost;

  /// Where received files go.
  final String Function() folder;

  void Function(Offer)? onOffer;
  void Function(Incoming)? onIncoming;
  void Function()? onChange;

  static const beaconPort = 42044;
  static const _quiet = Duration(minutes: 2);

  HttpServer? _http;
  RawDatagramSocket? _ear;
  Timer? _beacon;
  final _sessions = <String, Incoming>{};
  final devices = <String, NearbyDevice>{};
  Offer? _open;

  int get port => _http?.port ?? 0;
  bool get running => _http != null;

  Future<NearbyDevice> self() async => NearbyDevice(fingerprint: id.fingerprint, name: name, system: system, port: port, addresses: await localAddresses(), canHost: canHost);

  Future<void> start({bool beacon = true}) async {
    if (_http != null) return;
    final h = await HttpServer.bindSecure(InternetAddress.anyIPv4, 0, id.context);
    h.autoCompress = false;
    _http = h;
    h.listen((r) => unawaited(_handle(r)), onError: (Object _) {});
    if (!beacon) return;
    try {
      _ear = await RawDatagramSocket.bind(InternetAddress.anyIPv4, beaconPort, reuseAddress: true, reusePort: Platform.isMacOS || Platform.isLinux);
      _ear!.listen((e) {
        if (e != RawSocketEvent.read) return;
        final d = _ear?.receive();
        if (d == null) return;
        try {
          final n = NearbyDevice.parse(jsonDecode(utf8.decode(d.data)));
          if (n != null) found(n..addresses = {d.address.address, ...n.addresses}.toList());
        } on FormatException {
          // Someone else's traffic.
        }
      });
    } on SocketException {
      // Another program holds the port; Bluetooth may still find devices.
    }
    unawaited(_announce());
    _beacon = Timer.periodic(const Duration(seconds: 2), (_) => _announce());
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
    final old = DateTime.now().subtract(const Duration(seconds: 12));
    final before = devices.length;
    devices.removeWhere((_, d) => d.seen.isBefore(old));
    if (devices.length != before) onChange?.call();
  }

  /// A device was heard, over the network or over Bluetooth.
  void found(NearbyDevice d) {
    if (d.fingerprint == id.fingerprint) return;
    final old = devices[d.fingerprint];
    if (old != null) {
      d.radio ??= old.radio;
      d.addresses = {...d.addresses, ...old.addresses}.take(12).toList();
    }
    devices[d.fingerprint] = d;
    if (old == null || old.name != d.name) onChange?.call();
  }

  Future<void> stop() async {
    _beacon?.cancel();
    _ear?.close();
    _ear = null;
    final h = _http;
    _http = null;
    for (final k in _sessions.keys.toList()) {
      await _finish(k, complete: false);
    }
    await h?.close(force: true);
    devices.clear();
  }

  // ---- sending

  /// The first of the device's addresses that answers, or null.
  static Future<String?> reach(NearbyDevice d, {Duration timeout = const Duration(seconds: 3)}) async {
    final won = Completer<String?>();
    await Future.any([
      won.future,
      Future.wait([
        for (final a in d.addresses)
          pinned(a, d.port, d.fingerprint, timeout: timeout).then((s) {
            s.destroy();
            if (!won.isCompleted) won.complete(a);
          }, onError: (Object _) {}),
      ]),
    ]);
    if (!won.isCompleted) won.complete(null);
    return won.future;
  }

  /// Asks the device at [address] to take the files. Returns the connection to
  /// send them through, or throws [Declined].
  Future<ConnSpec> offer(NearbyDevice d, String address, {required int count, required String first, required int bytes, void Function(String code)? onCode, Future<void>? cancelled}) async {
    final nonce = base64Url.encode(List.generate(18, (_) => Random.secure().nextInt(256)));
    onCode?.call(checkCode(d.fingerprint, nonce));
    final http = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (_, _, _) async {
        final f = pinned(address, d.port, d.fingerprint);
        return ConnectionTask.fromSocket(f, () => f.then((s) => s.destroy(), onError: (_) {}));
      };
    var stopped = false;
    unawaited(cancelled?.then((_) {
      stopped = true;
      http.close(force: true);
      unawaited(_post(address, d.port, d.fingerprint, '/withdraw?nonce=${Uri.encodeQueryComponent(nonce)}', const {}));
    }));
    try {
      final r = await http.postUrl(Uri(scheme: 'http', host: address, port: d.port, path: '/offer'));
      r.headers.contentType = ContentType.json;
      r.add(utf8.encode(jsonEncode({'v': 1, 'name': name, 'os': system, 'count': count, 'first': first, 'bytes': bytes, 'nonce': nonce})));
      final res = await r.close();
      final text = await utf8.decodeStream(res);
      if (res.statusCode == 403) throw Declined();
      if (res.statusCode != 200) throw VfsException(text.isEmpty ? 'HTTP ${res.statusCode}' : text, permanent: true);
      final j = jsonDecode(text) as Map<String, dynamic>;
      return ConnSpec(
          id: 'near-${j['session']}', kind: ConnKind.peer, name: d.name, host: address, port: d.port, user: j['session'] as String, password: j['key'] as String, fingerprint: d.fingerprint);
    } catch (e) {
      if (stopped) throw Declined();
      rethrow;
    } finally {
      http.close();
    }
  }

  /// Tells the receiver that everything has arrived, or that no more will.
  Future<void> finish(ConnSpec c, {required bool complete}) =>
      _post(c.host, c.port, c.fingerprint, '/finish?complete=${complete ? 1 : 0}', {sessionHeader: c.user, 'x-ingun-key': c.password});

  /// A short notice. Losing one is harmless: the receiver also gives up by
  /// itself after a while.
  static Future<void> _post(String host, int port, String fingerprint, String path, Map<String, String> headers) async {
    try {
      final s = await pinned(host, port, fingerprint);
      s.write('POST $path HTTP/1.1\r\nhost: x\r\n${[for (final h in headers.entries) '${h.key}: ${h.value}\r\n'].join()}content-length: 0\r\nconnection: close\r\n\r\n');
      await s.flush();
      await s.drain<void>().timeout(const Duration(seconds: 20));
      s.destroy();
    } catch (_) {}
  }

  static String checkCode(String fingerprint, String nonce) {
    final h = sha256.convert(utf8.encode('$fingerprint\n$nonce')).bytes;
    return (((h[0] << 16) | (h[1] << 8) | h[2]) % 10000).toString().padLeft(4, '0');
  }

  // ---- receiving

  Future<void> _handle(HttpRequest r) async {
    final s = _sessions[r.headers.value(sessionHeader)];
    if (s != null && r.uri.path != '/finish') {
      _rest(s);
      return s._server.handle(r);
    }
    final res = r.response;
    try {
      switch ('${r.method} ${r.uri.path}') {
        case 'POST /offer':
          await _offered(r);
        case 'POST /finish' when s != null && r.headers.value('x-ingun-key') == s._server.code:
          await _finish(r.headers.value(sessionHeader)!, complete: r.uri.queryParameters['complete'] == '1');
        case 'POST /withdraw' when _open != null && r.uri.queryParameters['nonce'] == _open!.nonce:
          _open!.decline();
        default:
          res.statusCode = 404;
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

  Future<void> _offered(HttpRequest r) async {
    if (_open != null || onOffer == null) {
      r.response.statusCode = 503;
      r.response.write('The other device is busy');
      return;
    }
    Offer? mine;
    try {
      final raw = <int>[];
      await for (final d in r) {
        raw.addAll(d);
        if (raw.length > 8192) throw const FormatException();
      }
      final j = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
      String text(String k) => (j[k] as String).replaceAll(RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]'), '');
      final from = text('name'), first = text('first');
      final o = Offer._(from.substring(0, min(60, from.length)), '${j['os']}', max(1, j['count'] as int), first.substring(0, min(200, first.length)), max(0, j['bytes'] as int),
          checkCode(id.fingerprint, j['nonce'] as String), j['nonce'] as String);
      if (_open != null) {
        r.response.statusCode = 503;
        return;
      }
      _open = mine = o;
      onOffer!(o);
      final yes = await Future.any([
        o._answer.future,
        Future<bool>.delayed(const Duration(minutes: 1), () => false),
      ]);
      o.decline();
      if (!o._gone.isCompleted) o._gone.complete();
      if (!yes) {
        r.response.statusCode = 403;
        return;
      }
      String secret() => base64Url.encode(List.generate(24, (_) => Random.secure().nextInt(256)));
      final session = secret(), dest = Directory(folder())..createSync(recursive: true);
      final s = Incoming._(o, dest.createTempSync('.ingun-'));
      s._server = PeerServer(
          root: s.dir.path,
          code: secret().toUpperCase(),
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
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode({'session': session, 'key': s._server.code}));
    } finally {
      if (identical(_open, mine)) _open = null;
    }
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
