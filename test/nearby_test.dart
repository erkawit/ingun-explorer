import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/device_id.dart';
import 'package:ingun_explorer/core/local_fs.dart';
import 'package:ingun_explorer/core/nearby.dart';
import 'package:ingun_explorer/core/peer.dart';
import 'package:ingun_explorer/core/transfer.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:path/path.dart' as p;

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
    final c = await a.offer(target, '127.0.0.1', count: 2, first: 'รูป.bin', bytes: 3000005, onCode: (x) => shown = x);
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
    await expectLater(a.offer(target, '127.0.0.1', count: 1, first: 'x', bytes: 1), throwsA(isA<Declined>()));
    expect(Directory('${t.path}/in').listSync(), isEmpty);
  });

  test('withdrawing an offer closes the question', () async {
    final asked = Completer<Offer>(), stop = Completer<void>();
    b.onOffer = asked.complete;
    final f = expectLater(a.offer(target, '127.0.0.1', count: 1, first: 'x', bytes: 1, cancelled: stop.future), throwsA(isA<Declined>()));
    final o = await asked.future;
    stop.complete();
    await f;
    await o.gone.timeout(const Duration(seconds: 5));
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
}
