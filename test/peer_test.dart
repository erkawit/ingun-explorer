import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/device_id.dart';
import 'package:ingun_explorer/core/peer.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:path/path.dart' as p;

ConnSpec spec(int port, [String code = 'ABCD2345']) => ConnSpec(id: 'p', kind: ConnKind.peer, host: '127.0.0.1', port: port, password: code);

/// Passes bytes on both ways and keeps what the client sent.
Future<ServerSocket> relay(int to, BytesBuilder seen) async {
  final s = await ServerSocket.bind('127.0.0.1', 0);
  s.listen((c) async {
    final r = await Socket.connect('127.0.0.1', to);
    c.listen((d) {
      seen.add(d);
      r.add(d);
    }, onDone: r.destroy, onError: (_) => r.destroy());
    r.listen((d) {
      seen.add(d);
      c.add(d);
    }, onDone: c.destroy, onError: (_) => c.destroy());
  });
  return s;
}

void main() {
  late Directory tmp;
  late PeerServer server;
  setUp(() async {
    HttpOverrides.global = null;
    tmp = await Directory.systemTemp.createTemp('ingun');
    server = PeerServer(root: tmp.path, code: 'ABCD2345', deviceName: 't', port: 0);
    await server.start(announce: false);
  });
  tearDown(() async {
    await server.stop();
    try {
      await tmp.delete(recursive: true);
    } on FileSystemException {
      // Windows can still hold a file that was just written.
    }
  });

  test('nothing readable crosses the network', () async {
    final seen = BytesBuilder(), s = await relay(server.port, seen);
    addTearDown(s.close);
    final v = Vfs.open(spec(s.port));
    await v.write('/very-secret-name.txt', Stream.value('very secret text'.codeUnits), length: 16);
    expect(await v.read('/very-secret-name.txt').fold<int>(0, (a, b) => a + b.length), 16);
    await v.close();
    final all = String.fromCharCodes(seen.takeBytes());
    expect(all.length, greaterThan(500));
    for (final word in ['secret', 'ABCD', 'HTTP', 'hello', 'x-ingun']) {
      expect(all.contains(word), isFalse, reason: word);
    }
  });

  test('someone in between is found out before anything is sent', () async {
    // Decrypts with a certificate of its own and passes everything on, the
    // real device's answers included.
    final asked = <String>[];
    final fake = await HttpServer.bindSecure('127.0.0.1', 0, DeviceId.create().context);
    addTearDown(() => fake.close(force: true));
    final behind = HttpClient()..badCertificateCallback = (_, _, _) => true;
    addTearDown(() => behind.close(force: true));
    fake.listen((r) async {
      asked.add(r.uri.path);
      final up = await behind.openUrl(r.method, Uri.parse('https://127.0.0.1:${server.port}${r.uri}'));
      final res = await up.close();
      r.response.statusCode = res.statusCode;
      await r.response.addStream(res);
      await r.response.close();
    });
    final v = Vfs.open(spec(fake.port));
    await expectLater(v.write('/a.txt', Stream.value([1, 2, 3])), throwsA(isA<VfsException>()));
    await expectLater(v.list('/'), throwsA(isA<VfsException>()));
    expect(asked, ['/hello']);
    expect(File(p.join(tmp.path, 'a.txt')).existsSync(), isFalse);
    await v.close();
  });

  test('a wrong code is told, and an older version is not trusted', () async {
    final v = Vfs.open(spec(server.port, 'WRONG'));
    await expectLater(v.list('/'), throwsA(isA<VfsException>().having((e) => e.message, 'message', 'Wrong pairing code')));
    await v.close();
    final old = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => old.close(force: true));
    old.listen((r) => r.response.close());
    final w = Vfs.open(spec(old.port));
    await expectLater(w.list('/'), throwsA(isA<VfsException>().having((e) => e.message, 'message', contains('Update'))));
    await w.close();
  });

  test('unsigned requests and a stopped share are refused', () async {
    final h = HttpClient()..badCertificateCallback = (_, _, _) => true;
    addTearDown(() => h.close(force: true));
    for (final path in ['/list?path=/', '/hello']) {
      final res = await (await h.getUrl(Uri.parse('https://127.0.0.1:${server.port}$path'))).close();
      expect(res.statusCode, path == '/hello' ? 400 : 403);
    }
    final port = server.port;
    await server.stop();
    expect(server.running, isFalse);
    await expectLater(Socket.connect('127.0.0.1', port), throwsA(isA<SocketException>()));
    // The same port can be used again at once.
    await server.start(announce: false);
    expect(server.port, port);
  });

  test('many at once share one greeting; how fast', () async {
    final v = Vfs.open(spec(server.port));
    await Future.wait([for (var i = 0; i < 8; i++) v.mkdir('/d$i')]);
    expect(await v.list('/'), hasLength(8));
    final block = List.generate(1 << 16, (_) => Random().nextInt(256)), t = Stopwatch()..start();
    await v.write('/big', Stream.fromIterable([for (var i = 0; i < 3200; i++) block]), length: 3200 << 16);
    final up = t.elapsedMilliseconds;
    t.reset();
    await v.read('/big').drain<void>();
    // ignore: avoid_print
    print('200 MB: up $up ms, down ${t.elapsedMilliseconds} ms');
    await v.close();
  });
}
