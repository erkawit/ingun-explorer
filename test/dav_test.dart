import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/clouds.dart';
import 'package:ingun_explorer/core/dav.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/cloud_text.dart';
import 'package:ingun_explorer/ui/dialogs.dart';
import 'package:ingun_explorer/ui/home.dart';
import 'package:ingun_explorer/ui/pin_text.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

String answer(List<(String, bool)> items) => '<?xml version="1.0"?><D:multistatus xmlns:D="DAV:">'
    '${[for (final (href, dir) in items) '<D:response><D:href>$href</D:href><D:propstat><D:prop><D:resourcetype>${dir ? '<D:collection/>' : ''}</D:resourcetype>${dir ? '' : '<D:getcontentlength>7</D:getcontentlength>'}<D:getlastmodified>Tue, 29 Dec 2026 03:04:05 GMT</D:getlastmodified></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat><D:propstat><D:prop><D:getcontentlength/></D:prop><D:status>HTTP/1.1 404 Not Found</D:status></D:propstat></D:response>'].join()}'
    '</D:multistatus>';

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ingun');
    app = AppState(tmp.path)..language = 'en';
    app.workspaces.add(Workspace('IngUn', [app.freshTab()]));
  });
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps the settings file while a widget test still saves it.
    }
  });

  test('every language has all the texts', () {
    expect(cloudStrings.keys, languageNames.keys);
    for (final l in cloudStrings.values) {
      expect(l.keys, cloudStrings['en']!.keys);
    }
  });

  group('addresses', () {
    ConnSpec spec() => ConnSpec(id: 'd', kind: ConnKind.dav);
    test('are read as people paste them, and written back', () {
      for (final (text, host, port, base, back) in [
        ('cloud.example.com', 'cloud.example.com', 443, '', 'https://cloud.example.com'),
        (' https://c.example.com/remote.php/dav/files/A%20B/ ', 'c.example.com', 443, '/remote.php/dav/files/A B', 'https://c.example.com/remote.php/dav/files/A B'),
        ('http://192.168.1.5:5005/', '192.168.1.5', 5005, '', 'http://192.168.1.5:5005'),
        ('davs://nas:5006/home', 'nas', 5006, '/home', 'https://nas:5006/home'),
      ]) {
        final c = spec();
        expect(readAddress(c, text), isTrue, reason: text);
        expect((c.host, c.port, c.base, addressOf(c)), (host, port, base, back));
      }
      for (final bad in ['', 'https://', 'ftp://nas', 'a b']) {
        expect(readAddress(spec(), bad), isFalse, reason: bad);
      }
    });
    test('are kept with the connection', () {
      final c = spec();
      readAddress(c, 'https://c.example.com/dav');
      final d = ConnSpec.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
      expect((d.kind, addressOf(d)), (ConnKind.dav, 'https://c.example.com/dav'));
    });
  });

  group('lists', () {
    List<String> names(String asked, List<(String, bool)> items) => [for (final e in DavVfs.parse(answer(items), asked, '/x', false)) e.path];
    test('leave the folder itself out', () {
      expect(names('/dav/x/', [('/dav/x/', true), ('/dav/x/a%20%25%23.txt', false), ('/dav/x/%E0%B8%81/', true)]), ['/x/a %#.txt', '/x/ก']);
      // Whole addresses, and a proxy that calls the folder something else.
      expect(names('/dav/x/', [('https://inside:8080/files/x/', true), ('https://inside:8080/files/x/x', false)]), ['/x/x']);
      expect(names('/dav/x/', [('/dav/x', true)]), isEmpty);
    });
    test('take no name that leads elsewhere', () {
      expect(names('/dav/x/', [('/dav/x/', true), ('/dav/x/..%2F..%2Fetc', false), ('/dav/x/%2E%2E', true)]), isEmpty);
    });
    test('know folders, sizes and times', () {
      final l = DavVfs.parse(answer([('/x/', true), ('/x/a.txt', false)]), '/x/', '/x', false);
      expect((l.single.size, l.single.isDir, l.single.modified), (7, false, DateTime.utc(2026, 12, 29, 3, 4, 5).millisecondsSinceEpoch));
      expect(DavVfs.parse(answer([('/x/', true)]), '/x', '/x', true).single.isDir, isTrue);
    });
  });

  group('server', () {
    late HttpServer s;
    late Future<void> Function(HttpRequest) handle;
    setUp(() async {
      HttpOverrides.global = null;
      s = await HttpServer.bind('127.0.0.1', 0);
      s.listen((r) async {
        await handle(r);
        await r.response.close();
      });
    });
    tearDown(() => s.close(force: true));
    ConnSpec spec() => ConnSpec(id: 'd', kind: ConnKind.dav, host: '127.0.0.1', port: s.port, user: 'me', password: 'pass:ก');

    test('the sign-in does not follow a server that sends it elsewhere', () async {
      var elsewhere = 0;
      final other = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => other.close(force: true));
      other.listen((r) {
        elsewhere++;
        r.response.close();
      });
      handle = (r) async => r.response
        ..statusCode = 302
        ..headers.set('location', 'http://127.0.0.1:${other.port}/');
      final v = DavVfs(spec());
      addTearDown(v.close);
      await expectLater(v.list('/'), throwsA(isA<DavException>()));
      await expectLater(v.read('/a').drain<void>(), throwsA(isA<DavException>()));
      expect(elsewhere, 0);
    });

    test('a server that ignores the range still gives the right rest', () async {
      handle = (r) async => r.response.add([for (var i = 0; i < 100; i++) i]);
      final v = DavVfs(spec());
      addTearDown(v.close);
      expect(await v.read('/a', start: 97).expand((x) => x).toList(), [97, 98, 99]);
    });

    test('folders that need their last slash are moved with it', () async {
      final moves = <String>[];
      handle = (r) async {
        await r.drain<void>();
        if (r.method == 'PROPFIND') {
          r.response
            ..statusCode = 207
            ..write(answer([('/a/', true)]));
          return;
        }
        moves.add('${r.uri.path} ${Uri.parse(r.headers.value('destination')!).path} ${r.headers.value('overwrite')}');
        r.response.statusCode = r.uri.path.endsWith('/') ? 201 : 409;
      };
      final v = DavVfs(spec());
      addTearDown(v.close);
      await v.rename('/a', '/b');
      expect(moves, ['/a /b F', '/a/ /b/ F']);
    });

    test('part of a folder that stays is an error', () async {
      handle = (r) async => r.response
        ..statusCode = 207
        ..write('<d:multistatus xmlns:d="DAV:"><d:response><d:href>/a/b</d:href><d:status>HTTP/1.1 423 Locked</d:status></d:response></d:multistatus>');
      final v = DavVfs(spec());
      addTearDown(v.close);
      await expectLater(v.delete(const Entry('/a', 'a', true, 0, 0)), throwsA(isA<DavException>().having((e) => e.permanent, 'permanent', isFalse)));
    });

    test('files are found below the website; a refused password is told', () async {
      handle = (r) async {
        await r.drain<void>();
        final ok = r.headers.value('authorization') == 'Basic ${base64.encode(utf8.encode('me:pass:ก'))}';
        if (r.uri.path != '/cloud/remote.php/webdav/') {
          r.response.statusCode = 405;
        } else if (!ok) {
          r.response
            ..statusCode = 401
            ..headers.set('www-authenticate', 'Basic realm="x"');
        } else {
          r.response
            ..statusCode = 207
            ..write(answer([(r.uri.path, true)]));
        }
      };
      final c = spec()..base = '/cloud';
      await DavVfs.locate(c);
      expect(c.base, '/cloud/remote.php/webdav');
      await expectLater(
          DavVfs.locate(spec()
            ..base = '/cloud'
            ..password = 'no'),
          throwsA(isA<DavException>().having((e) => e.message, 'message', contains('app password'))));
      final d = spec()..base = '/other';
      await expectLater(DavVfs.locate(d), throwsA(isA<DavException>()));
      expect(d.base, '/other');
    });
  });

  group('folders on this device', () {
    String dir(String name) => (Directory(p.joinAll([tmp.path, ...name.split('/')]))..createSync(recursive: true)).path;
    void file(String name, String text) => File(p.joinAll([tmp.path, ...name.split('/')]))
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    List<(String, String)> found(List<CloudFolder> l) => [for (final x in l) (x.label, x.path)];

    test('Windows', () {
      final one = dir('OneDrive'), work = dir('OneDrive - Contoso'), drop = dir('Dropbox'), g = dir('G'), i = dir('iCloudDrive');
      file('AppData/Local/Dropbox/info.json', jsonEncode({'personal': {'path': drop, 'host': 1}}));
      final l = findClouds(
          system: 'windows',
          env: {'USERPROFILE': tmp.path, 'APPDATA': p.join(tmp.path, 'none'), 'LOCALAPPDATA': p.join(tmp.path, 'AppData', 'Local'), 'OneDriveCommercial': work},
          drives: [(g, 'Google Drive (G:)'), (tmp.path, 'Data (D:)')],
          registry: (k, v) => {'Personal UserFolder': one, 'Business1 UserFolder': work, 'Business1 DisplayName': 'Contoso'}['${k.split('\\').last} $v']);
      expect(found(l), [('Google Drive', g), ('OneDrive', one), ('OneDrive (Contoso)', work), ('iCloud Drive', i), ('Dropbox', drop)]);
    });

    test('Mac', () {
      final g = dir('Library/CloudStorage/GoogleDrive-me@example.com'), o = dir('Library/CloudStorage/OneDrive-Personal'), b = dir('Library/CloudStorage/Box-Box'), d = dir('Library/CloudStorage/Dropbox');
      final i = dir('Library/Mobile Documents/com~apple~CloudDocs');
      file('.dropbox/info.json', jsonEncode({'personal': {'path': dir('Dropbox')}}));
      expect(found(findClouds(system: 'macos', env: {'HOME': tmp.path})),
          [('Box', b), ('Dropbox', d), ('Google Drive (me@example.com)', g), ('OneDrive', o), ('iCloud Drive', i)]);
    });

    test('Linux', () {
      final d = dir('Dropbox'), n = dir('เมฆ');
      file('.dropbox/info.json', jsonEncode({'personal': {'path': d}, 'business': {'path': p.join(tmp.path, 'gone')}}));
      final written = '${tmp.path.replaceAll('\\', '\\\\')}/\\xe40\\xe21\\xe06';
      file('.config/Nextcloud/nextcloud.cfg', '[Accounts]\n0\\Folders\\1\\localPath=$written/\n0\\url=https://x\n');
      expect(found(findClouds(system: 'linux', env: {'HOME': tmp.path})).map((x) => (x.$1, p.normalize(x.$2))), [('Dropbox', d), ('Nextcloud (เมฆ)', n)]);
      file('.dropbox/info.json', '{"perso');
      expect(findClouds(system: 'linux', env: {'HOME': tmp.path}), hasLength(1));
      expect(findClouds(system: 'android', env: {'HOME': tmp.path}), isEmpty);
    });
  });

  test('a changed password reaches pins and open folders', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async => null);
    app.searchServers = false;
    final c = ConnSpec(id: 'd', kind: ConnKind.dav, name: 'Cloud', host: 'c');
    app.connections.add(c);
    app.pin(c, ['/']);
    app.pane.conn = c;
    await app.saveConnection(ConnSpec.fromJson(c.toJson())..password = 'new');
    expect((app.pins.single.conn!.password, app.pane.conn!.password), ('new', 'new'));
  });

  testWidgets('cloud drives are shown, and one press pins them', (t) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async => c.method == 'hasStorageAccess' ? true : null);
    addTearDown(t.view.reset);
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1200, 1400);
    app
      ..clouds = [const CloudFolder('Google Drive', '/g')]
      ..connections.add(ConnSpec(id: 'd', kind: ConnKind.dav, name: 'My Nextcloud', host: 'c.example.com', tls: TlsMode.implicit));
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: const HomePage()));
    await t.pump(const Duration(seconds: 1));
    // In the sidebar and on the start page.
    expect(find.text('Google Drive'), findsNWidgets(2));
    expect(find.text('My Nextcloud'), findsNWidgets(2));
    await t.tap(find.byTooltip(tp('pin')).first);
    await t.tap(find.byTooltip(tp('pin')).last);
    await t.pump(const Duration(seconds: 1));
    expect([for (final x in app.pins) (x.conn?.id, x.path)], [(null, '/g'), ('d', '/')]);
    expect(find.text('Google Drive'), findsNWidgets(4));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('a service fills in its address, and saving pins it', (t) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async => null);
    app.searchServers = false;
    addTearDown(t.view.reset);
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(900, 1600);
    late BuildContext at;
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Builder(builder: (c) => Text('${(at = c).hashCode}'))));
    showDialog<void>(context: at, builder: (_) => const ConnectionDialog(kind: ConnKind.dav)).ignore();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text(tcl('other')));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Koofr').last);
    await t.pump(const Duration(seconds: 1));
    expect(find.text('https://app.koofr.net/dav/Koofr'), findsOneWidget);
    expect(find.text(tcl('plain')), findsNothing);
    await t.tap(find.text(tr('save')));
    await t.pump(const Duration(seconds: 1));
    final c = app.connections.single;
    expect((c.name, c.host, c.base, c.tls), ('Koofr', 'app.koofr.net', '/dav/Koofr', TlsMode.implicit));
    expect(app.isPinned(c, '/'), isTrue);

    showDialog<void>(context: at, builder: (_) => ConnectionDialog(edit: c)).ignore();
    await t.pump(const Duration(seconds: 1));
    await t.enterText(find.widgetWithText(TextFormField, 'https://app.koofr.net/dav/Koofr'), 'http://nas:5005');
    await t.pump(const Duration(seconds: 1));
    expect(find.text(tcl('plain')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
