import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'net.dart';
import 'vfs.dart';

/// Cloud drives and NAS boxes that speak WebDAV (RFC 4918). Paths start at the
/// folder that the address of the connection leads to.
class DavVfs extends Vfs {
  DavVfs(this.spec) : _dialer = Dialer(spec) {
    _http.connectionTimeout = const Duration(seconds: 15);
    _http.autoUncompress = false;
    // The dialer decides on proxies; environment variables must not.
    _http.findProxy = (_) => 'DIRECT';
    _http.connectionFactory = (uri, _, _) async {
      final f = _socket();
      return ConnectionTask.fromSocket(f, () => f.then((s) => s.destroy(), onError: (_) {}));
    };
  }

  final ConnSpec spec;
  final Dialer _dialer;
  final _http = HttpClient();

  Future<Socket> _socket() async {
    final s = await _dialer.connect(spec.host, spec.port);
    if (spec.tls == TlsMode.none) return s;
    try {
      return await SecureSocket.secure(s, host: spec.host, onBadCertificate: (_) => spec.allowBadCert).timeout(const Duration(seconds: 15));
    } catch (_) {
      s.destroy();
      rethrow;
    }
  }

  /// Where Nextcloud, ownCloud and their relatives keep the files, below the
  /// address that people know.
  static const _usual = '/remote.php/webdav';

  /// Checks the address and sign-in of [spec]. When only the address of the
  /// website was given, [ConnSpec.base] is set to where the files are.
  static Future<void> locate(ConnSpec spec) async {
    Future<void> look() async {
      final v = DavVfs(spec);
      try {
        await v.list('/');
      } finally {
        await v.close();
      }
    }

    try {
      return await look();
    } on VfsException catch (e) {
      final given = spec.base;
      if (!e.permanent || given.contains('/remote.php/')) rethrow;
      spec.base = '$given$_usual';
      try {
        return await look();
      } on DavException catch (x) {
        // A refused sign-in proves that the files are here.
        if (x.status == 401) rethrow;
        spec.base = given;
      } catch (_) {
        spec.base = given;
      }
      rethrow;
    }
  }

  Uri _uri(String path, {bool dir = false}) {
    final parts = [for (final s in '${spec.base}/$path'.split('/')) if (s.isNotEmpty) Uri.encodeComponent(s)];
    // Servers redirect folders that are asked for without the last slash.
    final at = '/${parts.join('/')}${dir && parts.isNotEmpty ? '/' : ''}';
    return Uri.parse('${spec.tls == TlsMode.none ? 'http' : 'https'}://${spec.host.contains(':') ? '[${spec.host}]' : spec.host}:${spec.port}$at');
  }

  Future<HttpClientRequest> _open(String method, Uri uri, Map<String, String> headers) async {
    final r = await _http.openUrl(method, uri);
    // The sign-in must not follow the server to another address.
    r.followRedirects = false;
    if (spec.user.isNotEmpty) r.headers.set(HttpHeaders.authorizationHeader, 'Basic ${base64.encode(utf8.encode('${spec.user}:${spec.password}'))}');
    r.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    headers.forEach(r.headers.set);
    return r;
  }

  /// Sends a request without contents, or with a short one.
  Future<HttpClientResponse> _ask(String method, Uri uri, {Map<String, String> headers = const {}, String? body, Set<int> also = const {}}) async {
    for (var again = false;; again = true) {
      try {
        final r = await _open(method, uri, headers);
        if (body != null) {
          final b = utf8.encode(body);
          r.headers.contentType = ContentType('application', 'xml', charset: 'utf-8');
          r.contentLength = b.length;
          r.add(b);
        }
        return await _check(await r.close().timeout(const Duration(seconds: 60)), also);
      } on HttpException {
        // The server closed a connection that was kept for the next request.
        if (again || !const {'PROPFIND', 'GET'}.contains(method)) rethrow;
      }
    }
  }

  Future<HttpClientResponse> _check(HttpClientResponse res, [Set<int> also = const {}]) async {
    final s = res.statusCode;
    if (s >= 200 && s < 300 || also.contains(s)) return res;
    // Read to its end, so that the connection can be used again.
    unawaited(res.drain<void>().catchError((_) {}));
    throw DavException(s, switch (s) {
      >= 300 && < 400 => 'The server sends this address on to ${res.headers.value(HttpHeaders.locationHeader) ?? 'another one'}',
      401 when spec.user.isNotEmpty && !_basic(res) => 'This server asks for a kind of sign-in that the app does not know',
      401 => 'Wrong user name or password. Many cloud drives need an app password here',
      403 => 'No permission',
      404 => 'Not found',
      405 || 501 => 'This address does not offer WebDAV',
      409 => 'The folder does not exist',
      412 => 'Already exists',
      413 => 'The server does not take files of this size',
      423 => 'Locked by another program',
      429 => 'Too many requests, try again later',
      507 => 'No space left on the server',
      _ => 'HTTP $s ${res.reasonPhrase}'.trim(),
    });
  }

  static bool _basic(HttpClientResponse r) =>
      (r.headers[HttpHeaders.wwwAuthenticateHeader] ?? const []).any((h) => RegExp(r'(^|,)\s*basic\b', caseSensitive: false).hasMatch(h));

  static Future<void> _done(HttpClientResponse r) async {
    // A folder may be handled in part; the answer then names what was not.
    if (r.statusCode != 207) return r.drain<void>();
    final text = await _text(r);
    final bad = RegExp(r'HTTP/\S+ ([45]\d\d)').firstMatch(text);
    if (bad != null) throw DavException(int.parse(bad[1]!), 'The server refused a part of it (HTTP ${bad[1]})');
  }

  static Future<String> _text(HttpClientResponse r) async {
    final b = BytesBuilder(copy: false);
    await for (final d in r.timeout(const Duration(seconds: 60))) {
      b.add(d);
      if (b.length > 256 << 20) throw VfsException('The answer of the server is too long', permanent: true);
    }
    return utf8.decode(b.takeBytes(), allowMalformed: true);
  }

  static const _props = '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>';

  Future<List<Entry>> _find(String path, String depth) async {
    final uri = _uri(path, dir: depth == '1');
    final res = await _ask('PROPFIND', uri, headers: {'depth': depth}, body: _props);
    if (res.statusCode != 207) {
      await res.drain<void>();
      throw DavException(405, 'This address does not offer WebDAV');
    }
    final text = await _text(res);
    try {
      // Large folders are read outside the interface.
      return text.length < 200000 ? parse(text, uri.path, path, depth == '0') : await Isolate.run(_parsing(text, uri.path, path));
    } on XmlException {
      throw VfsException('The answer of the server is not WebDAV', permanent: true);
    }
  }

  // Apart, so that the isolate is not handed this object and its sockets.
  static List<Entry> Function() _parsing(String text, String asked, String path) => () => parse(text, asked, path, false);

  static List<String> _parts(String encoded) => [
        for (final s in encoded.split('/'))
          if (s.isNotEmpty) _decode(s)
      ];

  static String _decode(String s) {
    try {
      return Uri.decodeComponent(s);
    } catch (_) {
      return s;
    }
  }

  /// What an answer to PROPFIND lists for the folder [path], which was asked
  /// for as [asked]; with [self], that place itself.
  static List<Entry> parse(String text, String asked, String path, bool self) {
    final all = <(List<String>, bool, int, int)>[];
    Iterable<XmlElement> kids(XmlElement e, String name) => e.childElements.where((c) => c.name.local == name);
    for (final r in kids(XmlDocument.parse(text).rootElement, 'response')) {
      var href = kids(r, 'href').firstOrNull?.innerText.trim() ?? '';
      // Some servers answer with whole addresses.
      href = href.replaceFirst(RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*://[^/]*'), '');
      var dir = false, size = 0, time = 0;
      for (final s in kids(r, 'propstat')) {
        final status = kids(s, 'status').firstOrNull?.innerText ?? '200';
        if (!status.contains('200')) continue;
        for (final q in kids(s, 'prop').expand((x) => x.childElements)) {
          final v = q.innerText.trim();
          switch (q.name.local) {
            case 'resourcetype':
              dir = kids(q, 'collection').isNotEmpty;
            case 'getcontentlength':
              size = int.tryParse(v) ?? 0;
            case 'getlastmodified':
              try {
                time = HttpDate.parse(v).millisecondsSinceEpoch;
              } catch (_) {}
          }
        }
      }
      all.add((_parts(href), dir, dir ? 0 : size, time));
    }
    Entry entry(String at, String name, (List<String>, bool, int, int) x) => Entry(at, name, x.$2, x.$3, x.$4, hidden: name.startsWith('.'));
    if (self) return [if (all.isNotEmpty) entry(path, path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? '/', all.first)];

    // The folder itself is in the list too. Behind a proxy it may go by another
    // address than the one asked for, but it is always one level above the rest.
    final own = _parts(asked).join('/');
    var me = all.indexWhere((x) => x.$1.join('/') == own);
    if (me < 0 && all.isNotEmpty) {
      final top = all.map((x) => x.$1.length).reduce((a, b) => a < b ? a : b);
      if (all.where((x) => x.$1.length == top).length == 1) me = all.indexWhere((x) => x.$1.length == top);
    }
    final dir = path.endsWith('/') ? path : '$path/';
    return [
      for (var i = 0; i < all.length; i++)
        if (i != me && all[i].$1.isNotEmpty)
          if (all[i].$1.last case final n when !n.contains('/') && n != '.' && n != '..') entry('$dir$n', n, all[i])
    ];
  }

  @override
  Future<List<Entry>> list(String path) => _find(path.isEmpty ? '/' : path, '1');

  @override
  Future<Entry?> stat(String path) async {
    if (path == '/' || path.isEmpty) return const Entry('/', '/', true, 0, 0);
    try {
      return (await _find(path, '0')).firstOrNull;
    } on DavException catch (e) {
      if (e.status == 404) return null;
      // Some servers want folders asked for by their full name.
      if (e.status < 300 || e.status >= 400) rethrow;
      final name = path.split('/').last;
      return (await list(parent(path))).where((x) => x.name == name).firstOrNull;
    }
  }

  @override
  Stream<List<int>> read(String path, {int start = 0}) async* {
    // 416: there is nothing after [start].
    final res = await _ask('GET', _uri(path), headers: {if (start > 0) 'range': 'bytes=$start-'}, also: {if (start > 0) 416});
    if (res.statusCode == 416) {
      await res.drain<void>();
      return;
    }
    var skip = start > 0 && res.statusCode != 206 ? start : 0;
    await for (final d in res.timeout(const Duration(seconds: 60))) {
      if (skip >= d.length) {
        skip -= d.length;
      } else {
        yield skip == 0 ? d : d.sublist(skip);
        skip = 0;
      }
    }
  }

  /// WebDAV has no common way to continue a file.
  @override
  bool get canResume => false;

  @override
  Future<void> write(String path, Stream<List<int>> data, {int start = 0, int? length}) async {
    final r = await _open('PUT', _uri(path), {'content-type': 'application/octet-stream'});
    r.done.ignore();
    r.bufferOutput = false;
    if (length != null) r.contentLength = length;
    try {
      await r.addStream(data);
    } catch (e) {
      r.abort();
      rethrow;
    }
    // Large files are often stored elsewhere before the server answers.
    await _done(await _check(await r.close().timeout(const Duration(minutes: 10))));
  }

  @override
  Future<void> mkdir(String path) async {
    if (path == '/' || path.isEmpty) return;
    try {
      await _done(await _ask('MKCOL', _uri(path, dir: true)));
    } on DavException catch (e) {
      // What a server answers for a folder that is there differs.
      if (e.status == 401 || !((await stat(path))?.isDir ?? false)) rethrow;
    }
  }

  @override
  Future<void> rename(String from, String to) async {
    Future<void> move(bool dir) async =>
        _done(await _ask('MOVE', _uri(from, dir: dir), headers: {'destination': '${_uri(to, dir: dir)}', 'overwrite': 'F'}));
    try {
      await move(false);
    } on DavException catch (e) {
      if (!const {301, 302, 307, 308, 400, 409}.contains(e.status) || !((await stat(from))?.isDir ?? false)) rethrow;
      await move(true);
    }
  }

  @override
  Future<void> delete(Entry e) async => _done(await _ask('DELETE', _uri(e.path, dir: e.isDir)));

  @override
  Future<void> close() async {
    _http.close(force: true);
    _dialer.close();
  }
}

class DavException extends VfsException {
  /// Server faults and locks may pass; the rest stays as it is.
  DavException(this.status, String message) : super(message, permanent: status < 500 && !const {408, 423, 429}.contains(status) || status == 501 || status == 507);
  final int status;
}

/// Reads an address that a person typed or pasted into [c]. False if it is none.
bool readAddress(ConnSpec c, String text) {
  var t = text.trim();
  final scheme = RegExp(r'^([A-Za-z]+)://').firstMatch(t);
  final plain = switch (scheme?[1]!.toLowerCase()) { null || 'https' || 'webdavs' || 'davs' => false, 'http' || 'webdav' || 'dav' => true, _ => null };
  if (plain == null) return false;
  t = scheme == null ? t : t.substring(scheme.end);
  final u = Uri.tryParse('${plain ? 'http' : 'https'}://$t');
  if (u == null || u.host.isEmpty || RegExp(r'[\s%]').hasMatch(u.host)) return false;
  c
    ..host = u.host
    ..port = u.port
    ..tls = plain ? TlsMode.none : TlsMode.implicit
    ..base = [for (final s in u.path.split('/')) if (s.isNotEmpty) '/${DavVfs._decode(s)}'].join();
  return true;
}

/// The address of [c] as people write it.
String addressOf(ConnSpec c) {
  if (c.host.isEmpty) return '';
  final plain = c.tls == TlsMode.none;
  final host = c.host.contains(':') ? '[${c.host}]' : c.host;
  return '${plain ? 'http' : 'https'}://$host${c.port == (plain ? 80 : 443) ? '' : ':${c.port}'}${c.base}';
}
