import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'local_fs.dart';
import 'net.dart';
import 'vfs.dart';

const _auth = 'x-ingun-auth';
const sessionHeader = 'x-ingun-session';

String certificateId(X509Certificate c) => sha256.convert(c.der).toString();

/// An encrypted socket to the one device that owns the expected certificate.
Future<SecureSocket> pinned(String host, int port, String fingerprint, {Duration timeout = const Duration(seconds: 15)}) async {
  final s = await SecureSocket.connect(host, port,
      timeout: timeout, context: SecurityContext(withTrustedRoots: false), onBadCertificate: (c) => certificateId(c) == fingerprint);
  final c = s.peerCertificate;
  if (c == null || certificateId(c) != fingerprint) {
    s.destroy();
    throw VfsException('This is not the expected device', permanent: true);
  }
  return s;
}

/// A pairing code in groups of four, the way people read and type it.
String groupedCode(String code) => [for (var i = 0; i < code.length; i += 4) code.substring(i, min(i + 4, code.length))].join(' ');

String _plainCode(String typed) => typed.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();

String _sign(String code, String method, String uri, String nonce, int time) =>
    Hmac(sha256, utf8.encode(code)).convert(utf8.encode('$method\n$uri\n$nonce\n$time')).toString();

/// Device-to-device sharing ("IP Transfer"): this device offers one folder to
/// others that know its address and pairing code. Requests are signed, so the
/// code itself never crosses the network; file contents are not encrypted.
class PeerServer {
  PeerServer({required this.root, required this.code, required this.deviceName, this.port = 42042, this.readOnly = false, this.onBytes, this.limit});
  String root;
  final String code;
  final String deviceName;
  int port;
  final bool readOnly;

  /// CloudShare: told about every piece that arrives, and the most to accept.
  final void Function(int)? onBytes;
  final int? limit;
  int _received = 0;
  HttpServer? _http;
  RawDatagramSocket? _udp;
  Timer? _beacon;
  final _seen = <String, int>{};
  final _fails = <String, (int, int)>{};

  bool get running => _http != null;

  /// Long enough that nobody can find it by trying, not even from a request
  /// they caught on the network.
  static String newCode() {
    const a = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    return List.generate(16, (_) => a[r.nextInt(a.length)]).join();
  }

  Future<void> start({bool announce = true}) async {
    final h = await HttpServer.bind(InternetAddress.anyIPv4, port);
    port = h.port;
    h.autoCompress = false;
    _http = h;
    h.listen((r) => unawaited(handle(r)), onError: (Object _) {});
    if (!announce) return;
    try {
      final u = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      u.broadcastEnabled = true;
      _udp = u;
      final msg = utf8.encode(jsonEncode({'app': 'ingun', 'name': deviceName, 'port': port}));
      void send() {
        try {
          u.send(msg, InternetAddress('255.255.255.255'), 42043);
        } catch (_) {}
      }

      send();
      _beacon = Timer.periodic(const Duration(seconds: 3), (_) => send());
    } catch (_) {
      // Discovery is a convenience; typing the address always works.
    }
  }

  Future<void> stop() async {
    _beacon?.cancel();
    _udp?.close();
    _udp = null;
    final h = _http;
    _http = null;
    await h?.close(force: true);
  }

  bool _allowed(HttpRequest r) {
    final ip = r.connectionInfo?.remoteAddress.address ?? '';
    final now = DateTime.now().millisecondsSinceEpoch;
    final (n, since) = _fails[ip] ?? (0, now);
    if (n >= 10 && now - since < 60000) return false;
    final parts = (r.headers.value(_auth) ?? '').split(':');
    var ok = false;
    if (parts.length == 3) {
      final t = int.tryParse(parts[1]) ?? 0;
      final want = _sign(code, r.method, r.uri.toString(), parts[0], t);
      var diff = want.length ^ parts[2].length;
      for (var i = 0; i < min(want.length, parts[2].length); i++) {
        diff |= want.codeUnitAt(i) ^ parts[2].codeUnitAt(i);
      }
      // Clocks differ between devices, so freshness comes from the nonce.
      ok = diff == 0 && !_seen.containsKey(parts[0]);
      if (ok) {
        _seen[parts[0]] = now;
        if (_seen.length > 200000) _seen.remove(_seen.keys.first);
      }
    }
    if (ok) {
      _fails.remove(ip);
    } else {
      _fails[ip] = now - since < 60000 ? (n + 1, since) : (1, now);
    }
    return ok;
  }

  /// Maps a request path into the shared folder; null when it would escape it.
  String? resolve(String remote) {
    final parts = remote.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.any((s) => s == '..' || s == '.' || s.contains('\\') || s.contains('\u0000') || (Platform.isWindows && s.contains(':')))) {
      return null;
    }
    final full = p.joinAll([root, ...parts]);
    // Links inside the folder must not lead outside it.
    var probe = full;
    while (FileSystemEntity.typeSync(probe) == FileSystemEntityType.notFound && probe != root) {
      final up = p.dirname(probe);
      if (up == probe) break;
      probe = up;
    }
    try {
      final real = File(probe).resolveSymbolicLinksSync(), base = Directory(root).resolveSymbolicLinksSync();
      if (real != base && !p.isWithin(base, real)) return null;
    } catch (_) {
      return null;
    }
    return full;
  }

  /// Answers one request. CloudShare calls this from its own server.
  Future<void> handle(HttpRequest r) async {
    final res = r.response;
    try {
      if (!_allowed(r)) {
        res.statusCode = 403;
        return;
      }
      final q = r.uri.queryParameters;
      final path = resolve(q['path'] ?? '/');
      if (path == null) {
        res.statusCode = 400;
        return;
      }
      final fs = LocalVfs();
      final write = r.method != 'GET';
      if (write && (readOnly || (path == root && r.uri.path != '/mkdir'))) {
        res.statusCode = 405;
        return;
      }
      switch ('${r.method} ${r.uri.path}') {
        case 'GET /list':
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode([
            for (final e in LocalVfs.listSync(path)) [e.name, e.isDir ? 1 : 0, e.size, e.modified, e.hidden ? 1 : 0]
          ]));
        case 'GET /stat':
          final e = await fs.stat(path);
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(e == null ? null : [e.name, e.isDir ? 1 : 0, e.size, e.modified, 0]));
        case 'GET /file':
          final start = int.tryParse(q['start'] ?? '0') ?? 0;
          final size = await File(path).length();
          res.contentLength = max(0, size - start);
          res.bufferOutput = false;
          await res.addStream(fs.read(path, start: start));
        case 'PUT /file':
          await fs.write(path, _count(r), start: int.tryParse(q['start'] ?? '0') ?? 0);
          if (r.contentLength >= 0) {
            final want = (int.tryParse(q['start'] ?? '0') ?? 0) + r.contentLength;
            if (await File(longPath(path)).length() != want) throw const FileSystemException('Incomplete upload');
          }
        case 'POST /mkdir':
          await fs.mkdir(path);
        case 'POST /rename':
          final to = resolve(q['to'] ?? '/');
          if (to == null || to == root) {
            res.statusCode = 400;
          } else if (await fs.stat(to) != null && q['replace'] != '1') {
            res.statusCode = 409;
          } else {
            await fs.rename(path, to);
          }
        case 'POST /delete':
          final e = await fs.stat(path);
          if (e != null) await fs.delete(e);
        default:
          res.statusCode = 404;
      }
    } on PathNotFoundException {
      _fail(res, 404, 'Not found');
    } catch (e) {
      // Where the folder lies is nobody else's business.
      _fail(res, 500, e is FileSystemException ? e.osError?.message ?? e.message : describeError(e));
    } finally {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  Stream<List<int>> _count(Stream<List<int>> data) => data.map((d) {
        _received += d.length;
        if (limit != null && _received > limit!) throw const FileSystemException('More data than announced');
        onBytes?.call(d.length);
        return d;
      });

  void _fail(HttpResponse res, int code, String msg) {
    try {
      res.statusCode = code;
      res.write(msg);
    } catch (_) {}
  }
}

class PeerFound {
  PeerFound(this.name, this.host, this.port);
  final String name, host;
  final int port;
}

/// Listens for other devices announcing themselves on the same network.
Stream<PeerFound> discoverPeers() {
  RawDatagramSocket? s;
  late StreamController<PeerFound> c;
  c = StreamController(onListen: () async {
    try {
      s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 42043, reuseAddress: true);
      s!.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final d = s!.receive();
        if (d == null) return;
        try {
          final j = jsonDecode(utf8.decode(d.data)) as Map<String, dynamic>;
          if (j['app'] == 'ingun') c.add(PeerFound('${j['name']}', d.address.address, j['port'] as int));
        } catch (_) {}
      });
    } catch (_) {}
  }, onCancel: () => s?.close());
  return c.stream;
}

class PeerVfs extends Vfs {
  PeerVfs(this.spec) : _dialer = Dialer(spec) {
    _http.connectionTimeout = const Duration(seconds: 15);
    _http.autoUncompress = false;
    // The dialer decides on proxies; environment variables must not.
    _http.findProxy = (_) => 'DIRECT';
    _http.connectionFactory = (uri, _, _) async {
      final f = spec.fingerprint.isEmpty ? _dialer.connect(spec.host, spec.port) : pinned(spec.host, spec.port, spec.fingerprint);
      return ConnectionTask.fromSocket(f, () => f.then((s) => s.destroy(), onError: (_) {}));
    };
  }
  final ConnSpec spec;
  final Dialer _dialer;
  final _http = HttpClient();
  final _rnd = Random.secure();

  Future<HttpClientRequest> _req(String method, String path, Map<String, String> q) async {
    // With a certificate, the socket above is already encrypted.
    final uri = Uri(scheme: 'http', host: spec.host, port: spec.port, path: path, queryParameters: q);
    final r = await _http.openUrl(method, uri);
    final nonce = base64Url.encode(List.generate(18, (_) => _rnd.nextInt(256)));
    final t = DateTime.now().millisecondsSinceEpoch;
    final rel = '${r.uri.path}?${r.uri.query}';
    final session = spec.fingerprint.isNotEmpty, code = session ? spec.password : _plainCode(spec.password);
    if (session) r.headers.set(sessionHeader, spec.user);
    r.headers.set(_auth, '$nonce:$t:${_sign(code, method, rel, nonce, t)}');
    return r;
  }

  Future<HttpClientResponse> _send(HttpClientRequest r) async {
    final res = await r.close();
    if (res.statusCode == 200) return res;
    final text = await utf8.decodeStream(res);
    throw VfsException(
        switch (res.statusCode) {
          403 => 'Wrong pairing code',
          404 => 'Not found',
          405 => 'The other device only allows downloads',
          409 => 'Already exists',
          _ => text.isEmpty ? 'HTTP ${res.statusCode}' : text,
        },
        permanent: res.statusCode < 500);
  }

  Future<dynamic> _json(String path, Map<String, String> q) async =>
      jsonDecode(await utf8.decodeStream(await _send(await _req('GET', path, q))));

  Entry _entry(String path, List<dynamic> j) =>
      Entry(path, j[0] as String, j[1] == 1, j[2] as int, j[3] as int, hidden: j[4] == 1);

  @override
  Future<List<Entry>> list(String path) async => [
        for (final j in await _json('/list', {'path': path}) as List) _entry(join(path, (j as List)[0] as String), j)
      ];

  @override
  Future<Entry?> stat(String path) async {
    final j = await _json('/stat', {'path': path});
    return j == null ? null : _entry(path, j as List);
  }

  @override
  Stream<List<int>> read(String path, {int start = 0}) async* {
    yield* await _send(await _req('GET', '/file', {'path': path, 'start': '$start'}));
  }

  @override
  Future<void> write(String path, Stream<List<int>> data, {int start = 0, int? length}) async {
    final r = await _req('PUT', '/file', {'path': path, 'start': '$start'});
    r.bufferOutput = false;
    if (length != null) r.contentLength = length;
    await r.addStream(data);
    await (await _send(r)).drain<void>();
  }

  Future<void> _post(String path, Map<String, String> q) async =>
      (await _send(await _req('POST', path, q))).drain<void>();

  @override
  Future<void> mkdir(String path) => _post('/mkdir', {'path': path});
  @override
  Future<void> rename(String from, String to) => _post('/rename', {'path': from, 'to': to});
  @override
  Future<void> delete(Entry e) => _post('/delete', {'path': e.path});
  @override
  Future<void> close() async {
    _http.close(force: true);
    _dialer.close();
  }
}

/// Addresses other devices can use to reach this one.
Future<List<String>> localAddresses() async => [
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
        for (final a in i.addresses) a.address
    ];

