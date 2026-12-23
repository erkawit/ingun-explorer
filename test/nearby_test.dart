import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/device_id.dart';
import 'package:ingun_explorer/core/local_fs.dart';
import 'package:ingun_explorer/core/nearby.dart';
import 'package:ingun_explorer/core/peer.dart';
import 'package:ingun_explorer/core/radio.dart';
import 'package:ingun_explorer/core/transfer.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:path/path.dart' as p;

/// Two radios in one room. The "network" appears when one hosts and the other
/// joins: only then does the receiver give out an address that works.
class FakeRadio extends Radio {
  FakeRadio(this.hosting);
  @override
  final int hosting;
  late FakeRadio other;
  final log = <String>[];
  bool joinWorks = true;
  static bool up = false;
  @override
  Future<RadioState> start({required bool visible, required bool ask}) async => RadioState.on;
  @override
  Future<void> stop() async {}
  @override
  Future<Map<String, dynamic>> call(String radio, Map<String, Object?> message) async {
    log.add('${message['do']}');
    final bytes = utf8.encode(jsonEncode(message));
    expect(bytes.length, lessThan(480), reason: 'fits one Bluetooth message: $message');
    final answer = utf8.encode(jsonEncode(await other.onCall!(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>)));
    expect(answer.length, lessThan(480));
    return jsonDecode(utf8.decode(answer)) as Map<String, dynamic>;
  }

  @override
  Future<TempNet?> host() async {
    log.add('hosting');
    return TempNet('DIRECT-x', 'secret');
  }

  @override
  Future<bool> join(TempNet net) async {
    expect(net.password, other.net?.password ?? 'secret');
    expect(net.ssid, other.net?.ssid ?? 'DIRECT-x');
    log.add('joined');
    return up = joinWorks;
  }

  TempNet? net;
  @override
  Future<bool> open(TempNet n) async {
    net = n;
    return true;
  }

  @override
  Future<void> leave() async => log.add('left');
  @override
  Future<int?> tunnel(String name) async => null;
  @override
  Future<void> expose(String name, int port) async {}
}

void main() {
  late Directory t;
  late NearbyService a, b;
  late NearbyDevice target;
  setUp(() async {
    t = Directory.systemTemp.createTempSync('near');
    Directory('${t.path}/in').createSync();
    NearbyService make(String n) => NearbyService(id: DeviceId.create(), name: n, system: 'linux', folder: () => '${t.path}/in');
    a = make('A');
    b = make('B');
    await a.start(beacon: false);
    await b.start(beacon: false);
    target = (await b.self())..addresses = ['127.0.0.1'];
  });
  tearDown(() async {
    await a.stop();
    await b.stop();
    t.deleteSync(recursive: true);
  });

  test('the identity is kept', () async {
    final f = File('${t.path}/id/id.json');
    final x = await DeviceId.load(f), y = await DeviceId.load(f);
    expect(x.fingerprint, y.fingerprint);
    expect(DeviceId.create().fingerprint, isNot(x.fingerprint));
  });

  test('an accepted offer moves files and folders over', () async {
    final src = Directory('${t.path}/out')..createSync();
    File('${src.path}/รูป.bin').writeAsBytesSync(List.generate(3000000, (i) => i * 7 & 255));
    Directory('${src.path}/box/deep').createSync(recursive: true);
    File('${src.path}/box/deep/n.txt').writeAsStringSync('hello');
    File('${t.path}/in/รูป.bin').writeAsStringSync('already here');
    String? seen, shown;
    final done = Completer<Incoming>();
    b.onOffer = (o) {
      seen = o.code;
      expect(o.count, 2);
      o.accept();
    };
    b.onIncoming = (i) {
      if (i.done && !done.isCompleted) done.complete(i);
    };
    expect(await NearbyService.reach(target), '127.0.0.1');
    final c = await a.offer(target, count: 2, first: 'รูป.bin', bytes: 3000005, onCode: (x) => shown = x);
    expect(seen, shown);
    final vfs = LocalVfs();
    final job = TransferJob(JobSpec(sources: await vfs.list(src.path), from: null, to: c, destDir: '/', move: false), 'x');
    unawaited(job.run());
    final r = await job.done.future;
    expect(r.errors, isEmpty);
    await a.finish(c, complete: true);
    final i = await done.future;
    expect(i.failed, false);
    expect(File(p.join(t.path, 'in', 'รูป (2).bin')).readAsBytesSync(), File('${src.path}/รูป.bin').readAsBytesSync());
    expect(File('${t.path}/in/box/deep/n.txt').readAsStringSync(), 'hello');
    expect(Directory('${t.path}/in').listSync().length, 3);
    // The session is over.
    await expectLater(Vfs.open(c).list('/'), throwsA(anything));
  });

  test('a declined offer sends nothing', () async {
    b.onOffer = (o) => o.decline();
    await expectLater(a.offer(target, count: 1, first: 'x', bytes: 1), throwsA(isA<Declined>()));
    expect(Directory('${t.path}/in').listSync(), isEmpty);
  });

  test('withdrawing an offer closes the question', () async {
    final asked = Completer<Offer>(), stop = Completer<void>();
    b.onOffer = asked.complete;
    final f = expectLater(a.offer(target, count: 1, first: 'x', bytes: 1, cancelled: stop.future), throwsA(isA<Declined>()));
    final o = await asked.future;
    stop.complete();
    await f;
    await o.gone.timeout(const Duration(seconds: 5));
  });

  test('a device that says hello and stays silent does not block others', () async {
    final q = FakeRadio(0), r = FakeRadio(0);
    r.other = q;
    q.other = r;
    final y = NearbyService(id: DeviceId.create(), name: 'Y', system: 'macos', folder: () => '${t.path}/in', radio: q);
    await y.start(beacon: false);
    y.onOffer = (o) => o.decline();
    expect(await r.call('y', {'do': 'hello', 'commit': 'x'}), isNotEmpty);
    final d = (await y.self())..addresses = ['127.0.0.1'];
    await expectLater(a.offer(d, count: 1, first: 'x', bytes: 1), throwsA(isA<Declined>()));
    // Nor can it say hello without end.
    var answered = 0;
    for (var i = 0; i < 50; i++) {
      if ((await r.call('y', {'do': 'hello', 'commit': 'x'})).isNotEmpty) answered++;
    }
    expect(answered, lessThan(30));
    await y.stop();
  });

  test('a typed code brings a device without Bluetooth onto the phone\'s Wi-Fi', () async {
    final q = FakeRadio(2), r = FakeRadio(0);
    r.other = q;
    q.other = r;
    NearbyService make(String n, FakeRadio x) => NearbyService(id: DeviceId.create(), name: n, system: 'linux', folder: () => '${t.path}/in', radio: x);
    final phone = make('Phone', q), pc = make('PC', r);
    await phone.start(beacon: false);
    await pc.start(beacon: false);
    expect(await pc.joinRoom('1234'), isFalse);
    expect(r.log, isEmpty);
    expect(await phone.openRoom(), isTrue);
    final code = phone.room!;
    expect(code, matches(RegExp(r'^\d{8}$')));
    final joining = pc.joinRoom('${code.substring(0, 4)} ${code.substring(4)}');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    pc.found((await phone.self())..addresses = ['127.0.0.1']);
    expect(await joining, isTrue);
    // Several transfers go through one such network.
    phone.onOffer = (o) => o.accept();
    for (var i = 0; i < 2; i++) {
      await pc.finish(await pc.offer(pc.devices.values.single, count: 1, first: 'x', bytes: 1), complete: true);
    }
    expect([pc.room, phone.room], [code, code]);
    expect(r.log, ['joined']);
    await pc.closeRoom();
    expect(r.log, ['joined', 'left']);
    await phone.stop();
    await pc.stop();
  });

  test('announcing stays quiet', () async {
    final x = NearbyService(id: DeviceId.create(), name: 'X', system: 'linux', folder: () => '${t.path}/in');
    await x.start();
    final own = await x.self();
    // Its own announcement comes back to it, as from any other device.
    for (var i = 0; i < 5; i++) {
      x.heard(Datagram(utf8.encode(jsonEncode(own.toJson())), InternetAddress.loopbackIPv4, 1));
    }
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(x.devices, isEmpty);
    expect(x.announced, lessThan(5));
    await x.stop();
  });

  test('another certificate is refused', () async {
    final wrong = NearbyDevice(fingerprint: a.id.fingerprint, name: 'B', system: 'linux', port: b.port, addresses: ['127.0.0.1']);
    expect(await NearbyService.reach(wrong), isNull);
    await expectLater(pinned('127.0.0.1', b.port, a.id.fingerprint), throwsA(anything));
  });

  test('without a session there is no access', () async {
    final s = await pinned('127.0.0.1', b.port, b.id.fingerprint);
    s.write('GET /list?path=/ HTTP/1.1\r\nhost: x\r\nconnection: close\r\n\r\n');
    final text = String.fromCharCodes(await s.expand((d) => d).toList());
    expect(text, startsWith('HTTP/1.1 404'));
  });

  test('devices come from well-formed announcements only', () {
    final ok = target.toJson();
    expect(NearbyDevice.parse(ok)!.name, 'B');
    expect(NearbyDevice.parse({...ok, 'id': 'zz'}), isNull);
    expect(NearbyDevice.parse({...ok, 'port': 99999}), isNull);
    expect(NearbyDevice.parse({...ok, 'ips': ['x', '10.0.0.2']})!.addresses, ['10.0.0.2']);
    a.found(NearbyDevice.parse(a.id.fingerprint == target.fingerprint ? ok : ok)!);
    expect(a.devices.length, 1);
    a.found(NearbyDevice(fingerprint: a.id.fingerprint, name: 'me', system: 'linux', port: 1, addresses: []));
    expect(a.devices.length, 1);
  });

  for (final (mine, theirs, joins) in [(2, 0, 'receiver'), (0, 2, 'sender'), (1, 2, 'sender')]) {
    test('without a shared network the $joins joins ($mine, $theirs)', () async {
      FakeRadio.up = false;
      final ra = FakeRadio(mine), rb = FakeRadio(theirs);
      ra.other = rb;
      rb.other = ra;
      final x = NearbyService(id: DeviceId.create(), name: 'X' * 80, system: 'android', folder: () => '${t.path}/in', radio: ra);
      final y = NearbyService(id: DeviceId.create(), name: 'ย' * 40, system: 'windows', folder: () => '${t.path}/in', radio: rb);
      await x.start(beacon: false);
      await y.start(beacon: false);
      final d = NearbyDevice.parse((await y.self()).toJson()..['ips'] = ['127.0.0.9'])!
        ..radio = 'y'
        ..addresses = [];
      y.onOffer = (o) => o.accept();
      final steps = <SendStep>[];
      final c = await x.offer(d, count: 1, first: 'ก' * 200, bytes: 1, onStep: steps.add);
      expect(steps, [SendStep.asking, SendStep.linking]);
      expect((joins == 'sender' ? ra : rb).log, contains('joined'));
      expect((joins == 'sender' ? rb : ra).log, contains('hosting'));
      expect(await Vfs.open(c).list('/'), isEmpty);
      await x.finish(c, complete: true);
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      expect(ra.log.last, 'left');
      expect(rb.log.last, 'left');
      await x.stop();
      await y.stop();
    });
  }

  test('a network that cannot be joined is reported', () async {
    final ra = FakeRadio(2), rb = FakeRadio(0)..joinWorks = false;
    ra.other = rb;
    rb.other = ra;
    final x = NearbyService(id: DeviceId.create(), name: 'X', system: 'android', folder: () => '${t.path}/in', radio: ra);
    final y = NearbyService(id: DeviceId.create(), name: 'Y', system: 'macos', folder: () => '${t.path}/in', radio: rb);
    await x.start(beacon: false);
    await y.start(beacon: false);
    final d = (await y.self())
      ..radio = 'y'
      ..addresses = [];
    y.onOffer = (o) => o.accept();
    await expectLater(x.offer(d, count: 1, first: 'f', bytes: 1), throwsA(isA<Unreachable>()));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(ra.log.last, 'left');
    expect(rb.log.last, 'left');
    await x.stop();
    await y.stop();
  });

  test('secrets do not go over Bluetooth', () async {
    final r = FakeRadio(0), q = FakeRadio(0);
    r.other = q;
    q.other = r;
    final y = NearbyService(id: DeviceId.create(), name: 'Y', system: 'macos', folder: () => '${t.path}/in', radio: q);
    await y.start(beacon: false);
    y.onOffer = (o) => o.accept();
    String h(String s) => sha256.convert(utf8.encode(s)).toString();
    final hello = await r.call('y', {'do': 'hello', 'commit': h('n${h('t')}')});
    await r.call('y', {'do': 'offer', 'id': hello['id'], 'nonce': 'n', 'ticket': h('t'), 'name': 'x', 'os': 'x', 'count': 1, 'first': 'f', 'bytes': 1});
    expect(await r.call('y', {'do': 'claim', 'id': hello['id'], 'ticket': 't'}), isEmpty);
    await y.stop();
  });

  test('a question is answered only to local devices, and once a second', () async {
    final x = NearbyService(id: DeviceId.create(), name: 'X', system: 'windows', folder: () => '${t.path}/in');
    for (final far in ['8.8.8.8', '172.32.0.1', '127.0.0.1', '::1']) {
      expect(x.mayTell(InternetAddress(far)), false, reason: far);
    }
    final near = InternetAddress('192.168.1.5');
    expect(x.mayTell(near), true);
    expect(x.mayTell(near), false);
    expect(x.mayTell(InternetAddress('10.0.0.5')), true);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(x.mayTell(near), true);
    // However many senders are made up, the answers stay few.
    expect([for (var i = 0; i < 250; i++) x.mayTell(InternetAddress('10.1.1.$i'))].where((v) => v).length, lessThan(65));
  });

  test('a device that is asked announces itself', () async {
    final own = [for (final a in await localAddresses()) if (NearbyService(id: DeviceId.create(), name: '', system: '', folder: () => '').mayTell(InternetAddress(a))) a];
    if (own.isEmpty) return markTestSkipped('no local network here');
    // Two on one device can't share a port on every system, so this one asks by hand.
    final x = NearbyService(id: DeviceId.create(), name: 'X', system: 'windows', folder: () => '${t.path}/in');
    await x.start();
    final s = await RawDatagramSocket.bind(own.first, 0);
    final before = x.answered;
    s.send(utf8.encode('{"app":"ingun","ask":1}'), InternetAddress(own.first), NearbyService.beaconPort);
    s.send(utf8.encode('{"app":"ingun","ask":1}'), InternetAddress(own.first), NearbyService.beaconPort);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(x.answered - before, 1);
    s.close();
    await x.stop();
    final hidden = NearbyService(id: DeviceId.create(), name: 'H', system: 'windows', folder: () => '${t.path}/in');
    await hidden.start(visible: false);
    final q = await RawDatagramSocket.bind(own.first, 0);
    q.send(utf8.encode('{"app":"ingun","ask":1}'), InternetAddress(own.first), NearbyService.beaconPort);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(hidden.answered, 0);
    q.close();
    await hidden.stop();
  });

  test('without broadcasts it asks address by address', () async {
    final own = [for (final a in await localAddresses()) if (NearbyService(id: DeviceId.create(), name: '', system: '', folder: () => '').mayTell(InternetAddress(a))) a];
    if (own.isEmpty) return markTestSkipped('no local network here');
    final x = NearbyService(id: DeviceId.create(), name: 'X', system: 'ios', folder: () => '${t.path}/in', around: () async => [own.first]);
    await x.start();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    // Its own question came back to it, and it answered.
    expect(x.answered, 1);
    expect(x.devices, isEmpty);
    await x.stop();
  });
}
