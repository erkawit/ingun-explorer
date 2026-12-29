import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'net.dart';
import 'vfs.dart';

/// What a cloud drive needs so that people sign in at its own website. The app
/// never sees their password.
class CloudLogin {
  const CloudLogin(this.kind, this.name, {required this.id, this.secret = '', required this.authorize, required this.token, required this.ask, this.host = '127.0.0.1', this.port = 0, this.slash = false});
  final ConnKind kind;
  final String name;

  /// Under which the app is registered there; empty in builds without it.
  final String id;

  /// Google gives one to programs too, though it says that it is no secret.
  final String secret;
  final String authorize, token;

  /// Further questions of the address that asks for permission.
  final Map<String, String> ask;

  /// Where the browser comes back to on this device, as registered. Dropbox
  /// wants the port to be the same each time; 0 takes a free one.
  final String host;
  final int port;
  final bool slash;

  bool get ready => id.isNotEmpty;

  static const google = CloudLogin(ConnKind.google, 'Google Drive',
      id: String.fromEnvironment('GOOGLE_CLIENT_ID'),
      secret: String.fromEnvironment('GOOGLE_CLIENT_SECRET'),
      authorize: 'https://accounts.google.com/o/oauth2/v2/auth',
      token: 'https://oauth2.googleapis.com/token',
      ask: {'scope': 'https://www.googleapis.com/auth/drive', 'access_type': 'offline', 'prompt': 'consent select_account'});
  static const onedrive = CloudLogin(ConnKind.onedrive, 'OneDrive',
      id: String.fromEnvironment('MICROSOFT_CLIENT_ID'),
      authorize: 'https://login.microsoftonline.com/common/oauth2/v2.0/authorize',
      token: 'https://login.microsoftonline.com/common/oauth2/v2.0/token',
      ask: {'scope': 'Files.ReadWrite offline_access', 'prompt': 'select_account'},
      host: 'localhost');
  static const dropbox = CloudLogin(ConnKind.dropbox, 'Dropbox',
      id: String.fromEnvironment('DROPBOX_APP_KEY'),
      authorize: 'https://www.dropbox.com/oauth2/authorize',
      token: 'https://api.dropboxapi.com/oauth2/token',
      ask: {'token_access_type': 'offline', 'force_reapprove': 'true'},
      host: 'localhost',
      port: 47821,
      slash: true);

  /// Tests put their own here.
  static List<CloudLogin> all = const [google, onedrive, dropbox];
  static CloudLogin of(ConnKind k) => all.firstWhere((x) => x.kind == k);
}

class SignInCancelled implements Exception {}

/// The keys to a cloud drive: a lasting one that is saved like a password, and
/// short ones made from it, which are shared by all connections to the drive.
class CloudKeys {
  static final _short = <String, (String, DateTime, String)>{};
  static final _asking = <String, Future<String>>{};

  /// Takes the place of the services in tests.
  static Uri Function(Uri)? reroute;

  /// Some services replace the lasting key now and then.
  static void Function(String id, String key)? onNew;

  static const _expired = 'Sign in to this cloud drive again: open "Edit" in the menu of the connection';

  static Future<String> get(ConnSpec c, HttpClient http) {
    final s = _short[c.id];
    if (s != null && s.$3 == c.password && s.$2.isAfter(DateTime.now())) return Future.value(s.$1);
    return _asking[c.id] ??= _renew(c, http).whenComplete(() {
      // Not as the result: this would then wait for itself.
      _asking.remove(c.id);
    });
  }

  /// The service no longer takes this one.
  static void drop(ConnSpec c, String key) {
    if (_short[c.id]?.$1 == key) _short.remove(c.id);
  }

  static Future<String> _renew(ConnSpec c, HttpClient http) async {
    if (c.password.isEmpty) throw VfsException(_expired, permanent: true);
    final j = await _post(CloudLogin.of(c.kind), http, {'grant_type': 'refresh_token', 'refresh_token': c.password});
    final now = j['refresh_token'] as String? ?? '';
    if (now.isNotEmpty && now != c.password) {
      c.password = now;
      onNew?.call(c.id, now);
    }
    _keep(c, j);
    return j['access_token'] as String;
  }

  static void _keep(ConnSpec c, Map<String, dynamic> j) => _short[c.id] =
      (j['access_token'] as String, DateTime.now().add(Duration(seconds: max(30, ((j['expires_in'] as num?)?.toInt() ?? 3600) - 120))), c.password);

  static Future<Map<String, dynamic>> _post(CloudLogin l, HttpClient http, Map<String, String> form) async {
    final to = Uri.parse(l.token), r = await http.postUrl(reroute?.call(to) ?? to);
    r.followRedirects = false;
    final b = utf8.encode(Uri(queryParameters: {...form, 'client_id': l.id, if (l.secret.isNotEmpty) 'client_secret': l.secret}).query);
    r.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
    r.contentLength = b.length;
    r.add(b);
    final res = await r.close().timeout(const Duration(seconds: 30));
    final text = await utf8.decodeStream(res);
    Map<String, dynamic> j;
    try {
      j = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      j = const {};
    }
    if (res.statusCode == 200 && j['access_token'] is String) return j;
    if (j['error'] == 'invalid_grant' || j['error'] == 'interaction_required') throw VfsException(_expired, permanent: true);
    // Never the text itself: it may repeat what was sent.
    throw VfsException('${l.name} refused the sign-in (${j['error'] is String ? j['error'] : 'HTTP ${res.statusCode}'})', permanent: res.statusCode < 500 && res.statusCode != 429);
  }

  /// Has the person sign in with the browser, which [open] shows, and puts the
  /// lasting key into [c]. [page] is what the browser says at the end.
  static Future<void> signIn(ConnSpec c, {required Future<void> Function(String url) open, required Future<void> cancelled, String page = 'IngUn Explorer', Duration patience = const Duration(minutes: 10)}) async {
    final l = CloudLogin.of(c.kind);
    final rnd = Random.secure();
    String random(int n) => base64Url.encode(List.generate(n, (_) => rnd.nextInt(256))).replaceAll('=', '');
    final state = random(18), verifier = random(48);
    final doors = <HttpServer>[];
    final code = Completer<String>();
    code.future.ignore();
    try {
      try {
        doors.add(await HttpServer.bind(InternetAddress.loopbackIPv4, l.port));
      } on SocketException {
        throw VfsException('Another program uses port ${l.port}, which the sign-in needs', permanent: true);
      }
      final port = doors.first.port;
      // Browsers may take "localhost" for the newer kind of address.
      try {
        doors.add(await HttpServer.bind(InternetAddress.loopbackIPv6, port));
      } on SocketException {
        // This device has none.
      }
      for (final d in doors) {
        d.listen((r) async {
          final q = r.uri.queryParameters;
          // Anything on this device can knock here; only the answer to our own
          // question counts.
          final ours = r.method == 'GET' && r.uri.path == '/' && q['state'] == state;
          r.response.headers
            ..contentType = ContentType.html
            ..set('cache-control', 'no-store')
            ..set('referrer-policy', 'no-referrer');
          r.response
            ..statusCode = ours ? 200 : 404
            ..write(ours ? '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>IngUn Explorer</title><p style="font:18px system-ui;text-align:center;margin-top:30vh">${htmlEscape.convert(page)}' : '');
          try {
            await r.response.close();
          } catch (_) {}
          if (!ours || code.isCompleted) return;
          final got = q['code'] ?? '';
          got.isNotEmpty
              ? code.complete(got)
              : code.completeError(q['error'] == 'access_denied' ? SignInCancelled() : VfsException('${l.name} refused the sign-in (${q['error'] ?? 'no answer'})', permanent: true));
        }, onError: (Object _) {});
      }
      final back = 'http://${l.host}:$port${l.slash ? '/' : ''}';
      final challenge = base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
      await open(Uri.parse(l.authorize).replace(queryParameters: {
        'client_id': l.id,
        'response_type': 'code',
        'redirect_uri': back,
        'state': state,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
        ...l.ask,
      }).toString());
      final got = await Future.any([code.future, cancelled.then((_) => throw SignInCancelled())]).timeout(patience);
      final dialer = Dialer(c), http = dialedClient(c, dialer);
      try {
        final j = await _post(l, http, {'grant_type': 'authorization_code', 'code': got, 'redirect_uri': back, 'code_verifier': verifier});
        final key = j['refresh_token'] as String? ?? '';
        if (key.isEmpty) throw VfsException('${l.name} gave no lasting access', permanent: true);
        c.password = key;
        _keep(c, j);
      } finally {
        http.close(force: true);
        dialer.close();
      }
    } finally {
      // Lets the browser have its last page.
      for (final d in doors) {
        unawaited(d.close().catchError((_) {}));
      }
    }
  }
}
