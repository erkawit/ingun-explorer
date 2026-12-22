import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/share/accounts.dart';
import 'package:ingun_explorer/core/share/mail.dart';
import 'package:ingun_explorer/core/share/telegram.dart';
import 'package:ingun_explorer/core/share/zip_writer.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/core/zip.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/share.dart';
import 'package:ingun_explorer/ui/share_text.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// A mail server that knows one account and keeps what it is sent.
class FakeSmtp {
  FakeSmtp(this._s) {
    _s.listen((c) {
      c.write('220 test\r\n');
      var data = false, auth = 0;
      final got = StringBuffer();
      c.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen((l) {
        if (data) {
          if (l == '.') {
            data = false;
            message = got.toString();
            c.write('250 ok\r\n');
          } else {
            got.writeln(l.startsWith('.') ? l.substring(1) : l);
          }
          return;
        }
        final u = l.toUpperCase();
        if (u.startsWith('EHLO')) {
          c.write('250-test\r\n250 AUTH PLAIN LOGIN\r\n');
        } else if (u == 'AUTH LOGIN') {
          auth = 2;
          c.write('334 VXNlcm5hbWU6\r\n');
        } else if (auth == 2) {
          auth = 1;
          c.write('334 UGFzc3dvcmQ6\r\n');
        } else if (auth == 1) {
          auth = 0;
          c.write(l == base64.encode(utf8.encode('right')) ? '235 ok\r\n' : '535 5.7.8 no\r\n');
        } else if (u.startsWith('RCPT') && u.contains('NOBODY')) {
          c.write('550 No such person here\r\n');
        } else if (u == 'DATA') {
          data = true;
          c.write('354 go\r\n');
        } else if (u == 'QUIT') {
          c.write('221 bye\r\n');
          c.close();
        } else {
          if (u.startsWith('RCPT')) to.add(l);
          c.write('250 ok\r\n');
        }
      }, onError: (Object _) {});
    });
  }
  final ServerSocket _s;
  final to = <String>[];
  String message = '';
  int get port => _s.port;
  static Future<FakeSmtp> start() async => FakeSmtp(await ServerSocket.bind('127.0.0.1', 0));
}

/// Enough of the Bot API to send to, with the answers a test asks for.
class FakeTelegram {
  FakeTelegram(this._s) {
    _s.listen((q) async {
      final method = q.uri.pathSegments.last;
      final body = await q.fold<List<int>>([], (a, b) => a..addAll(b));
      calls.add((method, body));
      final r = replies[method]!(body);
      q.response.statusCode = r['ok'] == true ? 200 : r['error_code'] as int;
      q.response.write(jsonEncode(r));
      await q.response.close();
    });
  }
  final HttpServer _s;
  final calls = <(String, List<int>)>[];
  final replies = <String, Map<String, Object?> Function(List<int>)>{};
  TelegramApi get api => TelegramApi('12345:secret-token', base: 'http://127.0.0.1:${_s.port}');
  static Future<FakeTelegram> start() async {
    // The test binding answers every request itself unless told not to.
    HttpOverrides.global = null;
    return FakeTelegram(await HttpServer.bind('127.0.0.1', 0));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  setUp(() async => tmp = Directory((await Directory.systemTemp.createTemp('ingun')).resolveSymbolicLinksSync()));
  tearDown(() => tmp.deleteSync(recursive: true));
  File make(String name, List<int> bytes) => File(p.join(tmp.path, name))
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  group('zip', () {
    test('holds folders, Thai names, empty and large files, as other programs read them', () async {
      final noise = Random(1);
      final big = List.generate(3 << 20, (i) => i % 7 == 0 ? noise.nextInt(256) : 65);
      make('งาน/รายงาน.txt', utf8.encode('สวัสดี' * 1000));
      make('งาน/ย่อย/big.bin', big);
      make('งาน/empty.txt', []);
      make('photo.jpg', big.sublist(0, 1000));
      Directory(p.join(tmp.path, 'งาน/ว่าง')).createSync();
      final target = p.join(tmp.path, 'out.zip');
      final seen = <double>[];
      await zipFiles([p.join(tmp.path, 'งาน'), p.join(tmp.path, 'photo.jpg')], target, progress: seen.add);
      final z = Zip(File(target).readAsBytesSync());
      final names = {for (final n in z.names) utf8.decode(n.codeUnits): n};
      expect(names.keys, unorderedEquals(['งาน/', 'งาน/ว่าง/', 'งาน/ย่อย/', 'งาน/ย่อย/big.bin', 'งาน/empty.txt', 'งาน/รายงาน.txt', 'photo.jpg']));
      expect(z.read(names['งาน/ย่อย/big.bin']!), big);
      expect(utf8.decode(z.read(names['งาน/รายงาน.txt']!)!), 'สวัสดี' * 1000);
      expect(File(target).lengthSync(), lessThan(big.length));
      expect(seen.every((x) => x >= 0 && x <= 1), isTrue);
      if (Platform.isLinux || Platform.isMacOS) {
        final t = Process.runSync('unzip', ['-tq', target], stdoutEncoding: latin1);
        expect(t.exitCode, 0, reason: '${t.stdout}${t.stderr}');
        final py = Process.runSync('python3', ['-c', 'import sys,zipfile; z=zipfile.ZipFile(sys.argv[1]); assert z.testzip() is None; print(len(z.namelist()))', target]);
        expect('${py.stdout}'.trim(), '7', reason: '${py.stderr}');
      }
    });

    test('leaves nothing behind when cancelled or when a file is missing', () async {
      final big = make('big.bin', List.filled(200 << 20, 1));
      final target = p.join(tmp.path, 'out.zip');
      final cancel = CancelToken();
      await expectLater(zipFiles([big.path], target, cancel: cancel, progress: (_) => cancel.cancel()), throwsA(isA<ShareCancelled>()));
      await expectLater(zipFiles([p.join(tmp.path, 'none')], target), throwsA(isA<VfsException>()));
      expect(tmp.listSync().map((e) => p.basename(e.path)), ['big.bin']);
    });

    test('is named after what it holds and never replaces a file', () {
      make('a.b.pdf', [1]);
      Directory(p.join(tmp.path, 'v1.2')).createSync();
      expect(zipName([p.join(tmp.path, 'a.b.pdf')]), 'a.b.zip');
      expect(zipName([p.join(tmp.path, 'v1.2')]), 'v1.2.zip');
      make('x.zip', [1]);
      expect(p.basename(freePath(tmp.path, 'x.zip')), 'x (2).zip');
    });
  });

  group('telegram', () {
    test('sends the file unchanged with its Thai name', () async {
      final t = await FakeTelegram.start();
      t.replies['sendDocument'] = (_) => {'ok': true, 'result': <String, Object>{}};
      final bytes = List.generate(300000, (i) => i * 31 & 255);
      final f = make('ใบเสนอราคา "1".pdf', bytes);
      var sent = 0;
      await t.api.sendFile(TelegramChat(-7, 'x'), f.path, caption: 'ดูหน่อย', progress: (n) => sent = n);
      expect(sent, bytes.length);
      final body = latin1.decode(t.calls.single.$2);
      expect(body, contains('name="chat_id"\r\n\r\n-7\r\n'));
      expect(body, contains(latin1.decode(utf8.encode('filename="ใบเสนอราคา \'1\'.pdf"'))));
      expect(body, contains(latin1.decode(bytes)));
      expect(body, contains(latin1.decode(utf8.encode('ดูหน่อย'))));
    }, skip: Platform.isWindows ? 'Quotes are not allowed in names there' : false);

    test('waits when told to, and follows a group that moved', () async {
      final t = await FakeTelegram.start();
      final answers = [
        {'ok': false, 'error_code': 429, 'description': 'slow', 'parameters': {'retry_after': 1}},
        {'ok': false, 'error_code': 400, 'description': 'moved', 'parameters': {'migrate_to_chat_id': -1009}},
        {'ok': true, 'result': <String, Object>{}},
      ];
      t.replies['sendDocument'] = (_) => answers.removeAt(0);
      final chat = TelegramChat(5, 'x');
      await t.api.sendFile(chat, make('a.txt', [1, 2]).path);
      expect(chat.id, -1009);
      expect(latin1.decode(t.calls.last.$2), contains('-1009'));
    });

    test('lets in only who has the code', () async {
      final t = await FakeTelegram.start();
      Map<String, Object> said(int n, int id, String text) => {'update_id': n, 'message': {'text': text, 'chat': {'id': id, 'first_name': 'P$id'}}};
      var round = 0;
      t.replies['getUpdates'] = (_) => {
            'ok': true,
            'result': round++ == 0 ? [said(1, 1, '/start'), said(2, 2, '/start wrong')] : [said(3, 3, '/start good')],
          };
      final c = await t.api.waitForStart('good', CancelToken());
      expect((c.id, c.name), (3, 'P3'));
    });

    test('never shows the token in an error', () async {
      final t = await FakeTelegram.start();
      t.replies['getMe'] = (_) => {'ok': false, 'error_code': 401, 'description': 'Unauthorized'};
      Object? e;
      try {
        await t.api.me();
      } catch (x) {
        e = x;
      }
      expect(describeError(e!), 'Telegram: Unauthorized');
      final broken = await ServerSocket.bind('127.0.0.1', 0);
      broken.listen((s) => s.destroy());
      try {
        await TelegramApi('12345:secret-token', base: 'http://127.0.0.1:${broken.port}').me();
      } catch (x) {
        e = x;
      }
      expect('$e${describeError(e)}', isNot(contains('secret')));
    });
  });

  group('mail', () {
    MailAccount account(int port, String password) =>
        MailAccount(address: 'me@x.com', host: '127.0.0.1', port: port, security: MailSecurity.none, user: 'me@x.com', password: password);

    test('arrives with its attachment', () async {
      final s = await FakeSmtp.start();
      final f = make('รายงาน.pdf', List.generate(5000, (i) => i & 255));
      await sendMail(account(s.port, 'right'), to: ['a@x.com', 'b@x.com'], subject: 'ทดสอบ', text: 'สวัสดี', paths: [f.path]);
      expect(s.to.length, 2);
      final file = File(p.join(tmp.path, 'm.eml'))..writeAsStringSync(s.message);
      final body = s.message.replaceAll(RegExp(r'\s'), '');
      expect(body, contains(base64.encode(f.readAsBytesSync())));
      if (Platform.isLinux) {
        final r = Process.runSync('python3', ['-c', 'import sys,email,email.policy as q; m=email.message_from_file(open(sys.argv[1]),policy=q.default); print(m["subject"], [a.get_filename() for a in m.iter_attachments()])', file.path]);
        expect('${r.stdout}'.trim(), "ทดสอบ ['รายงาน.pdf']", reason: '${r.stderr}');
      }
    });

    test('says so when the password is wrong or the address unknown', () async {
      final s = await FakeSmtp.start();
      await expectLater(checkMail(account(s.port, 'wrong')), throwsA(isA<MailSignInError>()));
      await expectLater(sendMail(account(s.port, 'right'), to: ['nobody@x.com'], subject: '', text: '', paths: []),
          throwsA(isA<VfsException>().having((e) => e.message, 'message', contains('No such person'))));
    });

    test('refuses a server without encryption unless that was chosen', () async {
      final s = await FakeSmtp.start();
      await expectLater(
          checkMail(MailAccount(address: 'me@x.com', host: '127.0.0.1', port: s.port, security: MailSecurity.startTls, user: 'me@x.com', password: 'right')),
          throwsA(isA<VfsException>()));
    });

    test('reads address lists', () {
      expect(parseAddresses(' a@x.com; b@y.co.th, c@z.com '), ['a@x.com', 'b@y.co.th', 'c@z.com']);
      expect(parseAddresses('a@x.com, nope'), isNull);
      expect(parseAddresses(' '), isNull);
    });
  });

  test('accounts are saved without readable secrets, and read back', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async {
      final b = (c.arguments as Map)['data'] as Uint8List;
      return Uint8List.fromList([for (final x in b) x ^ 0x5A]);
    });
    final f = File(p.join(tmp.path, 'share.json'));
    final a = ShareAccounts(f);
    await a.load();
    await a.addMail(MailAccount.gmail('me@gmail.com', 'abcd efgh ijkl mnop'));
    await a.addChat('123456:TOKEN', 'my_bot', TelegramChat(9, 'แม่'));
    await a.addChat('123456:NEWTOKEN', 'my_bot', TelegramChat(10, 'พ่อ'));
    await a.wrote(['x@y.com']);
    if (!(Platform.isWindows || Platform.isMacOS)) return expect(a.kept, isFalse, reason: 'No system encryption here, so nothing secret is written');
    final text = f.readAsStringSync();
    expect(text, isNot(anyOf(contains('abcd'), contains('TOKEN'))));
    final b = ShareAccounts(f);
    await b.load();
    expect(b.mail.single.password, 'abcdefghijklmnop');
    expect((b.bots.single.token, b.bots.single.chats.length, b.recent.single), ('123456:NEWTOKEN', 2, 'x@y.com'));
  });

  test('every language has all the texts, with the same places to fill', () {
    final places = RegExp(r'\{\d\}');
    for (final MapEntry(key: lang, value: t) in shareStrings.entries) {
      expect(t.keys, shareStrings['en']!.keys, reason: lang);
      for (final k in t.keys) {
        expect({for (final m in places.allMatches(t[k]!)) m[0]}, {for (final m in places.allMatches(shareStrings['en']![k]!)) m[0]}, reason: '$lang $k');
      }
    }
  });

  // A layout that overflows is an error in tests, so opening is enough.
  testWidgets('windows fit a narrow phone in every language', (t) async {
    t.view
      ..physicalSize = const Size(360, 740)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    app = AppState(tmp.path);
    app.workspaces.add(Workspace('t', [app.freshTab()]));
    late BuildContext at;
    for (final lang in shareStrings.keys) {
      app.language = lang;
      await t.pumpWidget(MaterialApp(
          key: ValueKey(lang),
          theme: buildTheme(Brightness.light),
          home: Scaffold(body: Builder(builder: (c) {
            at = c;
            return ListView(children: [ShareBar(pane: app.pane), const ShareAccountsList()]);
          }))));
      expect(find.text(ts('compress')), findsOneWidget);
      connectTelegram(at).ignore();
      await t.pumpAndSettle();
      await t.tap(find.text(tr('connect')));
      await t.pumpAndSettle();
      expect(find.text(ts('badToken')), findsOneWidget);
      Navigator.pop(at);
      await t.pumpAndSettle();
      addMailAccount(at).ignore();
      await t.pumpAndSettle();
      await t.tap(find.text(ts('workMail')));
      await t.pumpAndSettle();
      await t.tap(find.text(tr('connect')));
      await t.pumpAndSettle();
     
      await t.tap(find.text('Outlook'));
      await t.pumpAndSettle();
      expect(find.text(ts('outlookHelp')), findsOneWidget);
      Navigator.pop(at);
      await t.pumpAndSettle();
    }
  });
}
