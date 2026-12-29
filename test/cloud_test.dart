// Google Drive, OneDrive and Dropbox, played by a server in here that answers
// as their documentation says.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/cloud_vfs.dart';
import 'package:ingun_explorer/core/gdrive.dart';
import 'package:ingun_explorer/core/local_fs.dart';
import 'package:ingun_explorer/core/oauth.dart';
import 'package:ingun_explorer/core/transfer.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/cloud_text.dart';
import 'package:ingun_explorer/ui/dialogs.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class Item {
  Item(this.id, this.name, this.parent, this.data, {this.type = 'application/octet-stream', this.target});
  final String id;
  String name, parent;
  List<int>? data;
  String type;
  Item? target;
  bool get dir => data == null && target == null && type == 'folder';
}

class Fake {
  late HttpServer server;
  final items = <String, Item>{'root': Item('root', '', '', null, type: 'folder')};
  final sessions = <String, (Object?, BytesBuilder)>{};
  final log = <String>[];
  int _n = 0;

  /// Answers to give before the real ones.
  final first = <int>[];
  String refresh = 'lasting';
  int renewals = 0;
  final keys = <String>{};
  int pageSize = 2;

  Future<void> start() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((r) async {
      try {
        await handle(r);
      } catch (e, s) {
        log.add('FAULT $e $s');
        r.response.statusCode = 500;
      }
      await r.response.close().catchError((_) {});
    });
    CloudVfs.reroute = (u) => u.replace(scheme: 'http', host: '127.0.0.1', port: server.port, path: '/${u.host}${u.path}');
  }

  Item add(String name, String parent, List<int>? data, {String? type, Item? target}) {
    final x = Item('i${++_n}', name, parent, data, type: type ?? (data == null ? 'folder' : 'application/octet-stream'), target: target);
    return items[x.id] = x;
  }

  Iterable<Item> kids(String id) => items.values.where((x) => x.parent == id && x.id != 'root');
  Item? at(String path) {
    Item? x = items['root'];
    for (final s in path.split('/').where((s) => s.isNotEmpty)) {
      x = x == null ? null : kids(x.id).where((k) => k.name.toLowerCase() == s.toLowerCase()).firstOrNull;
    }
    return x;
  }

  void remove(Item x) {
    kids(x.id).toList().forEach(remove);
    items.remove(x.id);
  }

  Item put(String path, List<int> data) {
    final cut = path.lastIndexOf('/'), old = at(path);
    if (old != null) return old..data = data;
    return add(path.substring(cut + 1), at(path.substring(0, cut))!.id, data);
  }

  Future<void> handle(HttpRequest r) async {
    final host = r.uri.pathSegments.first, path = r.uri.path.substring(host.length + 1), q = r.uri.queryParameters;
    final body = (await r.fold(BytesBuilder(copy: false), (b, d) => b..add(d))).takeBytes();
    final key = r.headers.value('authorization');
    log.add('${r.method} $host${Uri.decodeComponent(path)}${key == null ? '' : ' key'}');
    void say(Object? j, [int status = 200]) => r.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(j));
    void contents(List<int> d) {
      final m = RegExp(r'bytes=(\d+)-').firstMatch(r.headers.value('range') ?? '');
      final from = m == null ? 0 : int.parse(m[1]!);
      if (m != null && from >= d.length) {
        r.response.statusCode = 416;
        return;
      }
      r.response
        ..statusCode = m == null ? 200 : 206
        ..add(d.sublist(from));
    }

    if (host == 'token.test') {
      final f = Uri(query: utf8.decode(body)).queryParameters;
      if (f['refresh_token'] != refresh) return say({'error': 'invalid_grant'}, 400);
      final k = 'short${++renewals}';
      keys.add(k);
      return say({'access_token': k, 'expires_in': 3600});
    }
    final open = host == 'files.test' || host == 'upload.test';
    if (open) {
      if (key != null) throw StateError('The key went to $host');
    } else if (!keys.contains(key?.replaceFirst('Bearer ', ''))) {
      return say({'error': {'code': 401, 'message': 'no'}}, 401);
    }
    if (first.isNotEmpty) {
      r.response.headers.set('retry-after', '0');
      return say({'error': {'code': 'busy', 'message': 'busy'}}, first.removeAt(0));
    }

    // ---- contents that Microsoft keeps elsewhere, and its large uploads
    if (host == 'files.test') return contents(items[path.substring(1)]!.data!);
    if (host == 'upload.test') {
      final id = path.substring(1), s = sessions[id]!;
      if (r.method == 'DELETE') {
        sessions.remove(id);
        r.response.statusCode = 204;
        return;
      }
      final m = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$').firstMatch(r.headers.value('content-range')!)!;
      final last = int.parse(m[2]!) + 1 == int.parse(m[3]!);
      if (int.parse(m[1]!) != s.$2.length || (!last && body.length % 327680 != 0)) return say({'error': {'code': 'invalidRange', 'message': ''}}, 416);
      s.$2.add(body);
      if (!last) return say({'nextExpectedRanges': ['${s.$2.length}-']}, 202);
      sessions.remove(id);
      put(s.$1! as String, s.$2.takeBytes());
      return say({}, 201);
    }

    if (host == 'graph.microsoft.com') {
      if (path == '/v1.0/me/drive') return say({'owner': {'user': {'email': 'me@example.com'}}});
      final m = RegExp(r'^/v1\.0/me/drive/root(?::(/.*?))?(?::?/(children|content|createUploadSession))?$').firstMatch(Uri.decodeComponent(path))!;
      final where = m[1] ?? '', x = at(where), what = m[2];
      Map<String, Object?> show(Item x) => {'id': x.id, 'name': x.name, 'lastModifiedDateTime': '2026-12-29T03:04:05Z', 'size': x.data?.length ?? 5, x.dir ? 'folder' : (x.type == 'notebook' ? 'package' : 'file'): <String, Object?>{}};
      Object? j() => jsonDecode(utf8.decode(body));
      if (what == 'createUploadSession') {
        final id = 's${++_n}';
        sessions[id] = (where, BytesBuilder());
        return say({'uploadUrl': 'https://upload.test/$id'});
      }
      if (what == 'content' && r.method == 'PUT') return say(show(put(where, body)), 201);
      if (x == null) return say({'error': {'code': 'itemNotFound', 'message': 'Not found'}}, 404);
      if (what == 'content') {
        r.response
          ..statusCode = 302
          ..headers.set('location', 'https://files.test/${x.id}');
        return;
      }
      if (what == 'children' && r.method == 'GET') {
        final all = kids(x.id).toList(), skip = int.parse(q['skip'] ?? '0');
        return say({'value': all.skip(skip).take(pageSize).map(show).toList(), if (all.length > skip + pageSize) '@odata.nextLink': 'https://graph.microsoft.com${r.uri.replace(path: path, queryParameters: {'skip': '${skip + pageSize}'})}'});
      }
      if (what == 'children') {
        final name = (j()! as Map)['name'] as String;
        if (kids(x.id).any((k) => k.name == name)) return say({'error': {'code': 'nameAlreadyExists', 'message': 'exists'}}, 409);
        return say(show(add(name, x.id, null)), 201);
      }
      if (r.method == 'DELETE') {
        remove(x);
        r.response.statusCode = 204;
        return;
      }
      if (r.method == 'PATCH') {
        final to = j()! as Map;
        x.name = to['name'] as String;
        if (to['parentReference'] case final Map<dynamic, dynamic> pr) x.parent = pr['id'] as String;
      }
      return say(show(x));
    }

    if (host.endsWith('dropboxapi.com')) {
      final arg = host.startsWith('content') ? r.headers.value('dropbox-api-arg')! : utf8.decode(body);
      if (host.startsWith('content') && arg.codeUnits.any((c) => c > 126)) throw StateError('Header with other letters');
      final j = arg.isEmpty ? const <String, dynamic>{} : jsonDecode(arg) as Map<String, dynamic>;
      Map<String, Object?> show(Item x) => {'.tag': x.dir ? 'folder' : 'file', 'name': x.name, 'client_modified': '2026-12-29T03:04:05Z', if (!x.dir) 'size': x.data!.length};
      void bad(String s) => say({'error_summary': '$s/..', 'error': <String, Object?>{}}, 409);
      final what = path.substring(3);
      switch (what) {
        case 'users/get_current_account':
          return say({'email': 'me@example.com'});
        case 'files/list_folder' || 'files/list_folder/continue':
          final (where, skip) = j['cursor'] == null ? (j['path'] as String, 0) : (jsonDecode(j['cursor'] as String) as List).let((l) => (l[0] as String, l[1] as int));
          if (where == '/') return say({'error_summary': 'path/malformed'}, 400);
          final x = at(where);
          if (x == null) return bad('path/not_found');
          final all = kids(x.id).toList();
          return say({'entries': all.skip(skip).take(pageSize).map(show).toList(), 'has_more': all.length > skip + pageSize, 'cursor': jsonEncode([where, skip + pageSize])});
        case 'files/get_metadata':
          final x = at(j['path'] as String);
          return x == null ? bad('path/not_found') : say(show(x));
        case 'files/download':
          return contents(at(j['path'] as String)!.data!);
        case 'files/upload':
          return say(show(put(j['path'] as String, body)));
        case 'files/upload_session/start':
          final id = 's${++_n}';
          sessions[id] = (null, BytesBuilder()..add(body));
          return say({'session_id': id});
        case 'files/upload_session/append_v2' || 'files/upload_session/finish':
          final c = j['cursor'] as Map<String, dynamic>, s = sessions[c['session_id']]!;
          if (c['offset'] != s.$2.length) return bad('incorrect_offset');
          s.$2.add(body);
          if (what.endsWith('append_v2')) return say(null);
          return say(show(put((j['commit'] as Map)['path'] as String, s.$2.takeBytes())));
        case 'files/create_folder_v2':
          final where = j['path'] as String, cut = where.lastIndexOf('/');
          if (at(where) != null) return bad('path/conflict/folder');
          return say({'metadata': show(add(where.substring(cut + 1), at(where.substring(0, cut))!.id, null))});
        case 'files/move_v2':
          final to = j['to_path'] as String, cut = to.lastIndexOf('/');
          if (at(to) != null) return bad('to/conflict/file');
          final x = at(j['from_path'] as String)!;
          x
            ..name = to.substring(cut + 1)
            ..parent = at(to.substring(0, cut))!.id;
          return say({'metadata': show(x)});
        case 'files/delete_v2':
          remove(at(j['path'] as String)!);
          return say(<String, Object?>{});
      }
      throw StateError(what);
    }

    // ---- Google
    const g = 'application/vnd.google-apps.';
    Map<String, Object?> show(Item x) => {
          'id': x.id, 'name': x.name, 'modifiedTime': '2026-12-29T03:04:05.000Z', //
          'mimeType': x.target != null ? '${g}shortcut' : (x.dir ? '${g}folder' : x.type),
          if (!x.type.startsWith(g) && x.data != null) 'size': '${x.data!.length}',
          if (x.target != null) 'shortcutDetails': {'targetId': x.target!.id, 'targetMimeType': x.target!.dir ? '${g}folder' : x.target!.type},
        };
    if (path == '/drive/v3/about') return say({'user': {'emailAddress': 'me@example.com'}});
    if (path == '/resume') {
      final s = sessions[q['id']]!, m = RegExp(r'^bytes (?:(\d+)-(\d+)|\*)/(\d+|\*)$').firstMatch(r.headers.value('content-range')!)!;
      if (m[1] != null && int.parse(m[1]!) != s.$2.length || (m[3] == '*' && body.length % 262144 != 0)) return say({}, 400);
      s.$2.add(body);
      if (m[3] == '*') {
        r.response
          ..statusCode = 308
          ..headers.set('range', 'bytes=0-${s.$2.length - 1}');
        return;
      }
      return say(show(_made(s.$1! as Map<String, dynamic>, s.$2.takeBytes())));
    }
    final id = path.split('/files').last.replaceFirst('/', '').split('/').first;
    if (path.startsWith('/upload/')) {
      if (q['uploadType'] == 'resumable') {
        final n = 's${++_n}';
        sessions[n] = ({...jsonDecode(utf8.decode(body)) as Map<String, dynamic>, if (id.isNotEmpty) 'id': id}, BytesBuilder());
        r.response.headers.set('location', 'https://www.googleapis.com/resume?id=$n');
        return;
      }
      final cut = r.headers.contentType!.parameters['boundary']!, text = latin1.decode(body), s = text.split('--$cut');
      final about = jsonDecode(utf8.decode(latin1.encode(s[1].split('\r\n\r\n')[1].trim()))) as Map<String, dynamic>;
      final from = s[2].indexOf('\r\n\r\n') + 4;
      return say(show(_made({...about, if (id.isNotEmpty) 'id': id}, latin1.encode(s[2].substring(from, s[2].length - 2)))));
    }
    if (id.isEmpty && r.method == 'GET') {
      final m = RegExp(r"^'((?:\\.|[^'\\])*)' in parents(?: and name = '((?:\\.|[^'\\])*)')? and trashed = false$").firstMatch(q['q']!)!;
      final name = m[2]?.replaceAllMapped(RegExp(r'\\(.)'), (x) => x[1]!);
      if (!items.containsKey(m[1])) return say({'error': {'code': 404, 'message': 'File not found', 'errors': [{'reason': 'notFound'}]}}, 404);
      final all = kids(m[1]!).where((x) => name == null || x.name.toLowerCase() == name.toLowerCase()).toList(), skip = int.parse(q['pageToken'] ?? '0');
      return say({'files': all.skip(skip).take(pageSize).map(show).toList(), if (all.length > skip + pageSize) 'nextPageToken': '${skip + pageSize}'});
    }
    if (id.isEmpty) return say(show(_made(jsonDecode(utf8.decode(body)) as Map<String, dynamic>, null)));
    final x = items[id];
    if (x == null) return say({'error': {'code': 404, 'message': 'File not found', 'errors': [{'reason': 'notFound'}]}}, 404);
    if (path.endsWith('/export')) return contents(utf8.encode('${q['mimeType']}'));
    if (r.method == 'PATCH') {
      final j = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      if (j['trashed'] == true) {
        remove(x);
      } else {
        x.name = j['name'] as String;
        if (q['addParents'] != null) x.parent = q['addParents']!;
      }
      return say(show(x));
    }
    if (x.type.startsWith(g)) return say({'error': {'code': 403, 'message': 'Only files with binary content', 'errors': [{'reason': 'fileNotDownloadable'}]}}, 403);
    return contents(x.data!);
  }

  Item _made(Map<String, dynamic> about, List<int>? data) {
    if (about['id'] case final String id) return items[id]!..data = data;
    final parent = (about['parents'] as List).single as String;
    return add(about['name'] as String, parent, data);
  }
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

Future<JobResult> job(List<Entry> src, ConnSpec? from, ConnSpec? to, String dest, {bool move = false, Conflict conflict = Conflict.keepBoth}) =>
    CopyEngine(JobSpec(sources: src, from: from, to: to, destDir: dest, move: move, conflict: conflict, parallel: 3), (_) {}).run();

CloudLogin login(ConnKind k, {int port = 0}) =>
    CloudLogin(k, k.name, id: 'app', authorize: 'https://sign.test/ask', token: 'https://token.test/', ask: const {'scope': 'files'}, port: port);

void main() {
  late Fake fake;
  late Directory tmp;
  var n = 0;
  final own = CloudLogin.all;
  setUp(() async {
    HttpOverrides.global = null;
    tmp = Directory.systemTemp.createTempSync('ingun');
    fake = Fake();
    await fake.start();
    CloudLogin.all = [for (final k in ConnKind.values) if (k.signsIn) login(k)];
    CloudKeys.reroute = CloudVfs.reroute;
    CloudVfs.piece = 1280 * 1024;
  });
  tearDown(() async {
    CloudLogin.all = own;
    CloudVfs.reroute = CloudKeys.reroute = null;
    await fake.server.close(force: true);
    expect(fake.log.where((l) => l.startsWith('FAULT')), isEmpty);
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps the settings file while a widget test still saves it.
    }
  });
  ConnSpec spec(ConnKind k) => ConnSpec(id: 'c${++n}', kind: k, password: 'lasting');

  for (final k in ConnKind.values.where((k) => k.signsIn)) {
    group(k.name, () {
      test('files go there and back', () async {
        final c = spec(k), v = Vfs.open(c);
        addTearDown(v.close);
        final t = Directory(p.join(tmp.path, 'src', "It's & รูป"))..createSync(recursive: true);
        Directory(p.join(t.path, 'ลึก', 'empty')).createSync(recursive: true);
        final r = Random(1);
        final sums = <String, Digest>{};
        for (final (name, size) in [('ก ข.txt', 11), ('zero', 0), ('big.bin', 3 * 1280 * 1024 + 7), ('even.bin', 2 * 1280 * 1024), ('ลึก/a #1%+.dat', 70000)]) {
          final b = Uint8List.fromList(List.generate(size, (_) => r.nextInt(256)));
          File(p.join(t.path, name)).writeAsBytesSync(b);
          sums[name] = sha256.convert(b);
        }
        final tree = (await LocalVfs().stat(t.path))!;
        expect((await job([tree], null, c, '/')).errors, isEmpty);
        expect((await job([tree], null, c, '/')).errors, isEmpty);
        expect((await v.list('/')).map((e) => e.name).toSet(), {"It's & รูป", "It's & รูป (2)"});
        expect((await job([tree], null, c, '/', conflict: Conflict.replace)).errors, isEmpty);
        // Nothing is left over, nor there twice.
        expect((await v.list("/It's & รูป")).map((e) => e.name).toList()..sort(), ['big.bin', 'even.bin', 'zero', 'ก ข.txt', 'ลึก']);

        final back = Directory(p.join(tmp.path, 'back'))..createSync();
        final there = (await v.list('/')).firstWhere((e) => e.name == tree.name);
        expect((await job([there], c, null, back.path)).errors, isEmpty);
        for (final e in sums.entries) {
          expect(sha256.convert(File(p.join(back.path, tree.name, e.key)).readAsBytesSync()), e.value, reason: e.key);
        }
        expect(Directory(p.join(back.path, tree.name, 'ลึก', 'empty')).existsSync(), isTrue);
        final tail = await v.read("/It's & รูป/big.bin", start: 1000000).fold<int>(0, (a, b) => a + b.length);
        expect(tail, 3 * 1280 * 1024 + 7 - 1000000);
        expect(await v.read("/It's & รูป/ก ข.txt", start: 11).fold<int>(0, (a, b) => a + b.length), 0);

        // Another folder and name at once.
        await v.rename("/It's & รูป/ลึก", '/ใหม่');
        expect((await v.stat('/ใหม่/a #1%+.dat'))!.size, 70000);
        expect(await v.stat("/It's & รูป/ลึก"), isNull);
        await v.mkdir('/ใหม่');
        await v.delete((await v.stat('/ใหม่'))!);
        expect(await v.stat('/ใหม่'), isNull);
        expect(await (v as CloudVfs).account(), 'me@example.com');
        // All workers shared the short keys.
        expect(fake.renewals, 1);
        expect(fake.sessions.length, k == ConnKind.onedrive ? 0 : anything);
      }, timeout: const Timeout(Duration(minutes: 1)));

      test('waits when the service is busy, and renews a key that ended early', () async {
        fake.add('a', 'root', [1]);
        final v = Vfs.open(spec(k));
        addTearDown(v.close);
        fake.first.addAll([429, 503]);
        expect(await v.list('/'), hasLength(1));
        fake.keys.clear();
        expect(await v.list('/'), hasLength(1));
        expect(fake.renewals, 2);
      });

      test('an access that was withdrawn asks for a new sign-in', () async {
        fake.refresh = 'other';
        final v = Vfs.open(spec(k));
        addTearDown(v.close);
        await expectLater(v.list('/'), throwsA(isA<VfsException>().having((e) => e.permanent, 'permanent', isTrue).having((e) => e.message, 'message', contains('again'))));
      });
    });
  }

  test('OneDrive: notebooks are left out', () async {
    fake.add('Notes', 'root', null, type: 'notebook');
    fake.add('a', 'root', [1]);
    final v = Vfs.open(spec(ConnKind.onedrive));
    addTearDown(v.close);
    expect((await v.list('/')).map((e) => e.name), ['a']);
  });

  group('Google', () {
    test('names twice, names with a slash, and its own documents', () async {
      final f = fake;
      f.add('same.txt', 'root', [1]);
      f.add('same.txt', 'root', [1, 2]);
      f.add('a/b', 'root', [1, 2, 3]);
      final doc = f.add('Plan', 'root', [0], type: 'application/vnd.google-apps.document');
      f.add('Form', 'root', [0], type: 'application/vnd.google-apps.form');
      final far = f.add('Shared', 'elsewhere', null), link = f.add('Link', 'root', null, type: 'shortcut', target: far);
      f.add('inside', far.id, [9]);
      final c = spec(ConnKind.google), v = Vfs.open(c) as GoogleVfs;
      addTearDown(v.close);
      final l = await v.list('/');
      expect(l.map((e) => e.name), ['same.txt', 'same (2).txt', 'a\u2215b', 'Plan.docx', 'Link']);
      // Found also by an object that has not listed the folder.
      final other = GoogleVfs(spec(ConnKind.google));
      addTearDown(other.close);
      expect(await other.read('/same (2).txt').expand((x) => x).toList(), [1, 2]);
      expect((await other.list('/Link')).single.name, 'inside');

      expect((await job([for (final e in l) if (!e.isDir) e], c, null, tmp.path)).errors, isEmpty);
      expect(File(p.join(tmp.path, 'Plan.docx')).readAsStringSync(), contains('wordprocessingml'));
      await v.rename('/Plan.docx', '/New.docx');
      expect(doc.name, 'New');
      await v.delete(l.last);
      expect((f.items[link.id], f.items[far.id]), (null, far));
    });

    test('a folder that was replaced elsewhere is found again', () async {
      final a = fake.add('A', 'root', null);
      fake.add('old', a.id, [1]);
      final v = Vfs.open(spec(ConnKind.google));
      addTearDown(v.close);
      expect((await v.list('/A')).single.name, 'old');
      fake.remove(a);
      final b = fake.add('A', 'root', null);
      fake.add('new', b.id, [1]);
      await expectLater(v.list('/A'), throwsA(isA<CloudException>()));
      expect((await v.list('/A')).single.name, 'new');
    });
  });

  group('sign-in', () {
    late HttpServer s;
    Map<String, String> form = {};
    setUp(() async {
      form = {};
      s = await HttpServer.bind('127.0.0.1', 0);
      s.listen((r) async {
        form = Uri(query: await utf8.decodeStream(r)).queryParameters;
        r.response.write(jsonEncode({'access_token': 'short', 'refresh_token': 'long', 'expires_in': 3600}));
        await r.response.close();
      });
      CloudKeys.reroute = (u) => Uri.parse('http://127.0.0.1:${s.port}/');
    });
    tearDown(() => s.close(force: true));
    Future<int> visit(Uri u) async {
      final h = HttpClient();
      final res = await (await h.getUrl(u)).close();
      await res.drain<void>();
      h.close();
      return res.statusCode;
    }

    test('only the answer to our own question counts', () async {
      final c = ConnSpec(id: 'x', kind: ConnKind.google);
      await CloudKeys.signIn(c, cancelled: Completer<void>().future, open: (url) async {
        final u = Uri.parse(url), q = u.queryParameters, back = Uri.parse(q['redirect_uri']!);
        expect((u.host, q['client_id'], q['code_challenge_method'], q['scope']), ('sign.test', 'app', 'S256', 'files'));
        expect(await visit(back.replace(queryParameters: {'code': 'evil', 'state': 'guess'})), 404);
        expect(await visit(back.replace(queryParameters: {'code': 'evil'})), 404);
        expect(await visit(back.replace(queryParameters: {'code': 'good', 'state': q['state']!})), 200);
        form['challenge'] = q['code_challenge']!;
      });
      expect(c.password, 'long');
      expect((form['code'], form['grant_type']), ('good', 'authorization_code'));
    });

    test('the proof that is sent fits the question', () async {
      late String challenge;
      await CloudKeys.signIn(ConnSpec(id: 'x', kind: ConnKind.dropbox), cancelled: Completer<void>().future, open: (url) async {
        final q = Uri.parse(url).queryParameters;
        challenge = q['code_challenge']!;
        await visit(Uri.parse(q['redirect_uri']!).replace(queryParameters: {'code': 'good', 'state': q['state']!}));
      });
      expect(base64Url.encode(sha256.convert(ascii.encode(form['code_verifier']!)).bytes).replaceAll('=', ''), challenge);
    });

    test('ends when it is refused or cancelled, and frees its port', () async {
      final stop = Completer<void>();
      final free = await ServerSocket.bind('127.0.0.1', 0);
      final port = free.port;
      await free.close();
      CloudLogin.all = [login(ConnKind.dropbox, port: port)];
      final c = ConnSpec(id: 'x', kind: ConnKind.dropbox);
      await expectLater(
          CloudKeys.signIn(c, cancelled: stop.future, open: (url) async {
            final q = Uri.parse(url).queryParameters;
            await visit(Uri.parse(q['redirect_uri']!).replace(queryParameters: {'error': 'access_denied', 'state': q['state']!}));
          }),
          throwsA(isA<SignInCancelled>()));
      await expectLater(CloudKeys.signIn(c, cancelled: stop.future, open: (_) async => stop.complete()), throwsA(isA<SignInCancelled>()));
      expect(c.password, '');
      await (await ServerSocket.bind('127.0.0.1', port)).close();
    });
  });

  testWidgets('the buttons are there only where the app is registered', (t) async {
    app = AppState(tmp.path)..language = 'en';
    app.workspaces.add(Workspace('IngUn', [app.freshTab()]));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async => null);
    addTearDown(t.view.reset);
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(900, 1600);
    late BuildContext at;
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Builder(builder: (c) => Text('${(at = c).hashCode}'))));
    CloudLogin.all = [login(ConnKind.google), CloudLogin.dropbox];
    showDialog<void>(context: at, builder: (_) => const ConnectionDialog(kind: ConnKind.dav)).ignore();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('google'), findsOneWidget);
    expect(find.text('Dropbox'), CloudLogin.dropbox.ready ? findsOneWidget : findsNothing);
    await t.tap(find.text(tr('cancel')));
    await t.pump(const Duration(seconds: 1));

    // A saved one asks for neither address nor password.
    showDialog<void>(context: at, builder: (_) => ConnectionDialog(edit: ConnSpec(id: 'g', kind: ConnKind.google, name: 'Drive', user: 'me@example.com', password: 'x'))).ignore();
    await t.pump(const Duration(seconds: 1));
    expect(find.text(tcl('again')), findsOneWidget);
    expect(find.textContaining('me@example.com'), findsOneWidget);
    expect(find.text(tr('password')), findsNothing);
    expect(find.text(tr('host')), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
