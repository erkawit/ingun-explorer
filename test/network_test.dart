// Runs against real servers; start them with tool/servers/start.sh.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/dav.dart';
import 'package:ingun_explorer/core/drives.dart';
import 'package:ingun_explorer/core/local_fs.dart';
import 'package:ingun_explorer/core/peer.dart';
import 'package:ingun_explorer/core/transfer.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:path/path.dart' as p;

/// Minimal SOCKS5 (user/password) and HTTP CONNECT proxy.
Future<ServerSocket> proxy(List<String> log) async {
  final s = await ServerSocket.bind('127.0.0.1', 0);
  s.listen((c) async {
    final it = StreamIterator(c);
    await it.moveNext();
    var d = it.current;
    String host;
    int port;
    if (d[0] == 5) {
      c.add([5, 2]);
      await it.moveNext();
      final u = it.current;
      final ok = String.fromCharCodes(u.sublist(2, 2 + u[1])) == 'pu' && String.fromCharCodes(u.sublist(3 + u[1])) == 'pp';
      c.add([1, ok ? 0 : 1]);
      if (!ok) return c.close();
      await it.moveNext();
      d = it.current;
      host = String.fromCharCodes(d.sublist(5, 5 + d[4]));
      port = d[5 + d[4]] * 256 + d[6 + d[4]];
    } else {
      final m = RegExp(r'CONNECT (.+):(\d+)').firstMatch(String.fromCharCodes(d))!;
      host = m[1]!;
      port = int.parse(m[2]!);
    }
    log.add('$host:$port');
    final r = await Socket.connect(host, port);
    c.add(d[0] == 5 ? [5, 0, 0, 1, 0, 0, 0, 0, 0, 0] : 'HTTP/1.1 200 OK\r\n\r\n'.codeUnits);
    unawaited(r.addStream(() async* {
      while (await it.moveNext()) {
        yield it.current;
      }
    }()).then((_) => r.close()).catchError((_) {}));
    unawaited(c.addStream(r).then((_) => c.close()).catchError((_) {}));
  });
  return s;
}

ConnSpec ftp({TlsMode tls = TlsMode.none}) => ConnSpec(
    id: 'f${tls.name}', kind: ConnKind.ftp, host: '127.0.0.1', port: tls == TlsMode.none ? 2121 : 2123,
    user: tls == TlsMode.none ? 'ingun' : 'ftpu', password: 'secret', tls: tls, allowBadCert: true);
ConnSpec smb() =>
    ConnSpec(id: 's', kind: ConnKind.smb, host: '127.0.0.1', port: 4445, user: 'ingun', password: 'secret');

/// Apache, encrypted on 8443 and plain on 8081.
ConnSpec dav({bool plain = false}) => ConnSpec(
    id: 'd$plain', kind: ConnKind.dav, host: '127.0.0.1', port: plain ? 8081 : 8443, base: '/remote.php/webdav', user: 'ingun', password: 'secret',
    tls: plain ? TlsMode.none : TlsMode.implicit, allowBadCert: true);

Future<Digest> hash(String f) => sha256.bind(File(f).openRead()).first;

Future<JobResult> job(List<Entry> src, ConnSpec? from, ConnSpec? to, String dest,
        {bool move = false, Conflict conflict = Conflict.keepBoth}) =>
    CopyEngine(JobSpec(sources: src, from: from, to: to, destDir: dest, move: move, conflict: conflict, parallel: 3), (_) {}).run();

void main() {
  late Directory tmp;
  late Entry tree;
  late PeerServer server;
  final sums = <String, Digest>{};

  setUpAll(() async {
    HttpOverrides.global = null;
    tmp = await Directory.systemTemp.createTemp('ingun');
    final t = Directory(p.join(tmp.path, 'src', 'รูปภาพ & docs'));
    await Directory(p.join(t.path, 'ลึก ๆ', 'empty')).create(recursive: true);
    final r = Random(1);
    for (final (n, size) in [('ก ข.txt', 11), ('zero', 0), ('big.bin', 9 * 1024 * 1024 + 7), ('ลึก ๆ/a #1%.dat', 70000), ('ลึก ๆ/65535', 65535)]) {
      final f = File(p.join(t.path, n));
      await f.writeAsBytes(Uint8List.fromList(List.generate(size, (_) => r.nextInt(256))));
      sums[n] = await hash(f.path);
    }
    tree = (await LocalVfs().stat(t.path))!;
    await Directory(p.join(tmp.path, 'peer')).create();
    server = PeerServer(root: p.join(tmp.path, 'peer'), code: 'ABCD2345', deviceName: 't', port: 0);
    await server.start(announce: false);
  });
  tearDownAll(() async {
    await server.stop();
    await tmp.delete(recursive: true);
  });

  Future<void> roundTrip(ConnSpec c, String base) async {
    final v = Vfs.open(c);
    final dir = v.join(base, 'run${DateTime.now().microsecondsSinceEpoch}');
    await v.mkdir(dir);
    var r = await job([tree], null, c, dir);
    expect(r.errors, isEmpty);
    expect(r.clean, isTrue);
    // Sending again keeps both copies.
    r = await job([tree], null, c, dir);
    expect(r.errors, isEmpty);
    final names = (await v.list(dir)).map((e) => e.name).toSet();
    expect(names, {'รูปภาพ & docs', 'รูปภาพ & docs (2)'});
    // Replacing in place works on every server.
    r = await job([tree], null, c, dir, conflict: Conflict.replace);
    expect(r.errors, isEmpty);
    expect(r.clean, isFalse);

    final back = await Directory(p.join(tmp.path, 'back${c.id}${c.proxy.name}')).create();
    final remote = (await v.list(dir)).firstWhere((e) => e.name == tree.name);
    r = await job([remote], c, null, back.path);
    expect(r.errors, isEmpty);
    for (final e in sums.entries) {
      expect(await hash(p.join(back.path, tree.name, e.key)), e.value, reason: e.key);
    }
    expect(Directory(p.join(back.path, tree.name, 'ลึก ๆ', 'empty')).existsSync(), isTrue);

    // Resuming part way gives the same bytes.
    final big = (await v.list(remote.path)).firstWhere((e) => e.name == 'big.bin');
    final tail = await v.read(big.path, start: 5000001).fold<int>(0, (a, b) => a + b.length);
    expect(tail, big.size - 5000001);

    await v.rename(remote.path, v.join(dir, 'ใหม่'));
    expect(await v.stat(v.join(dir, 'ใหม่')), isNotNull);
    expect(await v.stat(remote.path), isNull);
    await v.delete(Entry(dir, 'x', true, 0, 0));
    expect(await v.stat(dir), isNull);
    await v.close();
  }

  test('FTP', () => roundTrip(ftp(), '/'));
  for (final port in [2123, 2124]) {
    test('FTPS on port $port', () => roundTrip(ftp(tls: TlsMode.explicit)..port = port, '/home/ftpu'),
        timeout: const Timeout(Duration(minutes: 2)));
  }
  test('FTPS refuses an unknown certificate', () async {
    final v = Vfs.open(ftp(tls: TlsMode.explicit)..allowBadCert = false);
    await expectLater(v.list('/'), throwsA(isA<HandshakeException>()));
  });
  for (final plain in [false, true]) {
    test('WebDAV${plain ? ' without encryption' : ''}', () => roundTrip(dav(plain: plain), '/'), timeout: const Timeout(Duration(minutes: 2)));
  }
  test('WebDAV refuses an unknown certificate and a wrong password', () async {
    final v = Vfs.open(dav()..allowBadCert = false);
    await expectLater(v.list('/'), throwsA(isA<HandshakeException>()));
    await expectLater(Vfs.open(dav()..password = 'no').list('/'), throwsA(isA<DavException>().having((e) => e.status, 'status', 401)));
  });
  test('WebDAV is found from the address of the website', () async {
    final c = dav()..base = '';
    await DavVfs.locate(c);
    expect(c.base, '/remote.php/webdav');
  });
  test('SMB', () async {
    final v = Vfs.open(smb());
    expect((await v.list('/')).map((e) => e.name), contains('share'));
    await v.close();
    await roundTrip(smb(), '/share');
  }, timeout: const Timeout(Duration(minutes: 2)));
  test('SMB answers changed on the way are noticed', () async {
    final s = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(s.close);
    void Function(Uint8List)? change;
    var changed = 0;
    s.listen((c) async {
      final r = await Socket.connect('127.0.0.1', 4445);
      c.listen(r.add, onDone: r.destroy, onError: (_) => r.destroy());
      r.listen((d) {
        if (change != null && d.length > 5000 && d[4] == 0xFE) {
          d = Uint8List.fromList(d);
          change(d);
          changed++;
        }
        c.add(d);
      }, onDone: c.destroy, onError: (_) => c.destroy());
    });
    final data = Uint8List(60000);
    for (final how in <void Function(Uint8List)?>[
      null,
      (d) => d[d.length - 100] ^= 1,
      // Claims not to be signed.
      (d) => d[20] &= ~8,
      // Claims to be a late answer.
      (d) => d[20] = (d[20] & ~8) | 2,
    ]) {
      change = null;
      final v = Vfs.open(smb()..port = s.port);
      await v.write('/share/signed', Stream.value(data));
      change = how;
      final got = v.read('/share/signed').fold<int>(0, (a, b) => a + b.length).timeout(const Duration(seconds: 8));
      how == null ? expect(await got, 60000) : await expectLater(got, throwsA(isNot(isA<TimeoutException>())));
      await v.close().catchError((_) {});
    }
    expect(changed, greaterThanOrEqualTo(3));
  }, timeout: const Timeout(Duration(minutes: 1)));
  test('SMB guests are welcome only when asked for', () async {
    Future<void> list(ConnSpec c) async {
      final v = Vfs.open(c);
      try {
        expect(await v.list('/share'), isA<List<Entry>>());
      } finally {
        await v.close().catchError((_) {});
      }
    }

    await list(smb()..user = ''..password = '');
    await list(smb()..oldServer = true);
    // The server turns a name it doesn't know into a guest.
    await expectLater(list(smb()..user = 'nobody-here'), throwsA(isA<VfsException>().having((e) => e.message, 'message', contains('guest'))));
    await list(smb()..user = 'nobody-here'..oldServer = true);
    await expectLater(list(smb()..password = 'no'), throwsA(isA<VfsException>()));
  });
  ConnSpec peer([String code = 'abcd2345']) =>
      ConnSpec(id: 'p', kind: ConnKind.peer, host: '127.0.0.1', port: server.port, password: code);
  test('IP transfer', () => roundTrip(peer(), '/'));

  group('what a server offers', () {
    Future<Map<String, bool?>> found(ConnSpec c, [String at = '/']) async {
      final v = Vfs.open(c);
      try {
        return {for (final d in await findDrives(v, at)) '${d.kind.name} ${d.name} ${d.note}'.trim(): await canOpen(v, d)};
      } finally {
        await v.close();
      }
    }

    test('SMB: shares with their remarks, and which of them open', () async {
      final l = await found(smb());
      expect(l.keys, ['share accounts Accounting only', 'share share', 'share รูปภาพ รูปถ่ายของครอบครัว', 'disk C:', 'disk D:', 'hidden backup\$']);
      expect(l.values, [false, true, true, true, false, true]);
      final guest = await found(smb()..user = ''..password = '');
      expect(guest['share share'], isTrue);
      expect(guest['disk C:'], isFalse);
      await expectLater(found(smb()..password = 'no'), throwsA(isA<VfsException>()));
    });

    test('SMB: a share opens directly, also one with a Thai name', () async {
      final v = Vfs.open(smb());
      await v.mkdir('/รูปภาพ/เที่ยวทะเล');
      expect([for (final d in await findDrives(v, '/รูปภาพ')) d.path], ['/รูปภาพ/เที่ยวทะเล']);
      expect((await v.list('/')).map((e) => e.name), isNot(contains('printer')));
      await v.close();
    });

    test('FTP: folders, and the one where the sign-in starts', () async {
      final v = Vfs.open(ftp());
      await v.mkdir('/ไดรฟ์ 1');
      await v.close();
      expect(await found(ftp()), containsPair('folder ไดรฟ์ 1', true));
      final own = await found(ftp(tls: TlsMode.explicit));
      expect(own.keys.first, 'home ftpu');
      expect(own.keys, contains('folder home'));
    });

    test('IP transfer: folders of the shared folder', () async {
      final v = Vfs.open(peer());
      await v.mkdir('/งาน');
      await v.close();
      expect(await found(peer()), containsPair('folder งาน', true));
    });
  });

  for (final kind in [ProxyKind.socks5, ProxyKind.http]) {
    test('through ${kind.name} proxy', () async {
      final log = <String>[];
      final s = await proxy(log);
      for (final (c, base) in [(ftp(), '/'), (ftp(tls: TlsMode.explicit), '/home/ftpu'), (smb(), '/share'), (peer(), '/')]) {
        c
          ..proxy = kind
          ..proxyHost = '127.0.0.1'
          ..proxyPort = s.port
          ..proxyUser = 'pu'
          ..proxyPassword = 'pp';
        log.clear();
        await roundTrip(c, base);
        expect(log, contains('127.0.0.1:${c.port}'));
      }
      await s.close();
    }, timeout: const Timeout(Duration(minutes: 3)));
  }

  test('chosen adapter is used, a missing one is an error', () async {
    final lo = (await NetworkInterface.list(includeLoopback: true)).firstWhere((i) => i.addresses.first.isLoopback).name;
    final v = Vfs.open(ftp()..interfaceName = lo);
    await v.list('/');
    await v.close();
    await expectLater(Vfs.open(ftp()..interfaceName = 'vpn9').list('/'), throwsA(isA<VfsException>()));
  });

  test('pairing codes are long and may be typed in groups', () async {
    expect(PeerServer.newCode(), hasLength(16));
    final v = Vfs.open(peer('abcd 23-45 '));
    expect(await v.list('/'), isA<List<Entry>>());
    await v.close();
  });

  test('peer rejects wrong codes, replays and escapes', () async {
    await expectLater(Vfs.open(peer('WRONG')).list('/'), throwsA(isA<VfsException>()));
    final h = HttpClient()..badCertificateCallback = (_, _, _) => true;
    expect((await (await h.getUrl(Uri.parse('https://127.0.0.1:${server.port}/list?path=/'))).close()).statusCode, 403);
    await File(p.join(tmp.path, 'secret')).writeAsString('x');
    await Link(p.join(server.root, 'out')).create(tmp.path);
    final v = Vfs.open(peer());
    for (final bad in ['/../secret', '/out/secret', '/a/../../secret']) {
      await expectLater(v.read(bad).drain<void>(), throwsA(anything), reason: bad);
      await expectLater(v.write(bad, Stream.value([1])), throwsA(anything), reason: bad);
    }
    expect(await File(p.join(tmp.path, 'secret')).readAsString(), 'x');
    await v.close();
  });

  test('server to server, and moving away', () async {
    final v = Vfs.open(ftp());
    final dir = '/mv${DateTime.now().microsecondsSinceEpoch}';
    await v.mkdir(dir);
    final src = await Directory(p.join(tmp.path, 'mv', 'd', 'e')).create(recursive: true);
    await File(p.join(src.path, 'f')).writeAsString('hi');
    final e = (await LocalVfs().stat(p.join(tmp.path, 'mv', 'd')))!;
    var r = await job([e], null, ftp(), dir, move: true);
    expect(r.errors, isEmpty);
    expect(Directory(e.path).existsSync(), isFalse);
    r = await job([(await v.list(dir)).single], ftp(), peer(), '/');
    expect(r.errors, isEmpty);
    expect(await File(p.join(server.root, 'd', 'e', 'f')).readAsString(), 'hi');
    await v.delete(Entry(dir, '', true, 0, 0));
    await v.close();
  });
}
