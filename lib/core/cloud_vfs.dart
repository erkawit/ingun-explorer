import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'net.dart';
import 'oauth.dart';
import 'vfs.dart';

class CloudException extends VfsException {
  CloudException(this.status, this.reason, String message, {super.permanent}) : super(message);
  final int status;

  /// What the service calls the fault.
  final String reason;
}

/// What the cloud drives with a sign-in of their own have in common.
abstract class CloudVfs extends Vfs {
  CloudVfs(this.spec) : _dialer = Dialer(spec);
  final ConnSpec spec;
  final Dialer _dialer;
  late final _http = dialedClient(spec, _dialer);

  /// Takes the place of the services in tests.
  static Uri Function(Uri)? reroute;

  /// Pieces of a large file. All services take multiples of 1280 KB.
  static int piece = 8 * 1280 * 1024;

  /// Whose drive this is, to show it.
  Future<String> account();

  /// What a service calls a fault, and its explanation.
  static (String, String) _fault(String text) {
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      final e = j['error'];
      if (j['error_summary'] case final String s) return (s, s);
      if (e is Map<String, dynamic>) {
        final reason = ((e['errors'] as List?)?.firstOrNull as Map<String, dynamic>?)?['reason'] ?? e['code'];
        return ('$reason', '${e['message'] ?? reason}');
      }
    } catch (_) {
      // Not from the service itself, but from something on the way.
    }
    return ('', '');
  }

  /// Sends one request. [bare] ones carry their permission in the address, so
  /// the key is kept from them. [also] are answers that are no error here.
  Future<HttpClientResponse> ask(String method, String url, {Map<String, String> headers = const {}, Object? json, List<int>? bytes, bool bare = false, Set<int> also = const {}}) async {
    var uri = Uri.parse(url), renewed = false;
    final body = bytes ?? (json == null ? null : utf8.encode(jsonEncode(json)));
    for (var tries = 0;; tries++) {
      final key = bare ? '' : await CloudKeys.get(spec, _http);
      HttpClientResponse res;
      try {
        final r = await _http.openUrl(method, reroute?.call(uri) ?? uri);
        // Contents are often kept elsewhere; the key must not go along.
        r.followRedirects = false;
        if (key.isNotEmpty) r.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
        r.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (json != null) r.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
        headers.forEach(r.headers.set);
        if (body != null || method != 'GET') r.contentLength = body?.length ?? 0;
        if (body != null) r.add(body);
        res = await r.close().timeout(Duration(seconds: body != null && body.length > 1 << 20 ? 600 : 60));
      } on HttpException {
        // The server closed a connection that was kept for the next request.
        if (method != 'GET' || tries > 0) rethrow;
        continue;
      }
      final s = res.statusCode;
      if (s >= 200 && s < 300 || also.contains(s)) return res;
      if (const {301, 302, 303, 307, 308}.contains(s) && method == 'GET' && tries < 5) {
        final to = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>();
        if (to == null) throw VfsException('The server sent no address');
        uri = uri.resolve(to);
        if (uri.scheme != 'https') throw VfsException('The server leads to an address without encryption', permanent: true);
        bare = true;
        continue;
      }
      final (reason, text) = _fault(await utf8.decodeStream(res));
      if (s == 401 && !bare && !renewed) {
        renewed = true;
        CloudKeys.drop(spec, key);
        continue;
      }
      // Too much at once; the service says how long to wait.
      final busy = s == 429 || s == 503 || s == 403 && reason.toLowerCase().contains('ratelimitexceeded');
      if (busy && tries < 5) {
        final wait = int.tryParse(res.headers.value(HttpHeaders.retryAfterHeader) ?? '') ?? (1 << tries);
        if (wait <= 60) {
          await Future<void>.delayed(Duration(milliseconds: wait * 1000 + spec.id.hashCode % 400));
          continue;
        }
      }
      throw CloudException(s, reason, text.isEmpty ? 'HTTP $s' : text, permanent: !busy && s < 500 && s != 408);
    }
  }

  Future<Map<String, dynamic>> data(HttpClientResponse r) async {
    final text = await utf8.decodeStream(r.timeout(const Duration(seconds: 60)));
    // Dropbox says "null" where there is nothing to say.
    return text.isEmpty ? const {} : jsonDecode(text) as Map<String, dynamic>? ?? const {};
  }

  Future<Map<String, dynamic>> call(String method, String url, {Object? json}) async => data(await ask(method, url, json: json));

  /// The contents from [start] on, also from servers that send all of it.
  static Stream<List<int>> rest(HttpClientResponse res, int start) async* {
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

  /// Cuts [data] into pieces of the same size. The last, perhaps empty, is
  /// marked.
  static Stream<(Uint8List, bool)> pieces(Stream<List<int>> data, int size) async* {
    var b = BytesBuilder(copy: false);
    await for (final d in data) {
      var at = 0;
      while (at < d.length) {
        // Only once more follows is a full piece known not to be the last.
        if (b.length == size) {
          yield (b.takeBytes(), false);
          b = BytesBuilder(copy: false);
        }
        final n = d.length - at < size - b.length ? d.length - at : size - b.length;
        b.add(d.sublist(at, at + n));
        at += n;
      }
    }
    yield (b.takeBytes(), true);
  }

  static int time(Object? s) => s is String ? DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0 : 0;
  static List<String> parts(String path) => [for (final s in path.split('/')) if (s.isNotEmpty) s];
  static String nameOf(String path) => parts(path).lastOrNull ?? '/';

  /// An interrupted upload starts again.
  @override
  bool get canResume => false;

  @override
  Future<void> close() async {
    _http.close(force: true);
    _dialer.close();
  }
}
