import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/lan_names.dart';
import 'package:ingun_explorer/core/lan_scan.dart';
import 'package:ingun_explorer/core/lan_system.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/ui/lan_scan.dart';
import 'package:ingun_explorer/ui/lan_text.dart';

/// One device that answers, one that only the system knows.
class _Fake extends LanSystem {
  const _Fake();
  @override
  Future<double?> ping(String ip) async => ip == '169.254.250.7' ? 3.2 : null;
  @override
  Future<Map<String, String>> neighbours() async => {
        '169.254.250.7': 'B8:27:EB:01:02:03',
        '169.254.250.9': 'DA:A1:19:00:00:01',
        // A router that answers for addresses nobody has.
        for (var i = 20; i < 30; i++) '169.254.250.$i': '00:11:22:33:44:55',
        '192.168.9.9': '00:11:22:33:44:66',
      };
  @override
  Future<List<String>> confirm(List<String> ips) async => ips;
}

Uint8List nameStatus({bool mac = true}) => Uint8List.fromList([
      0x49, 0x55, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0, 32, ...ascii.encode('CK${'A' * 30}'), 0, 0, 0x21, 0, 1, 0, 0, 0, 0, 0, 101, 3, //
      ...ascii.encode('WORKGROUP      '), 0, 0x84, 0,
      ...ascii.encode('PLAY-PC        '), 0, 4, 0,
      ...ascii.encode('PLAY-PC        '), 0x20, 4, 0,
      ...(mac ? [0xA4, 0xBB, 0x6D, 1, 2, 3] : [0, 0, 0, 0, 0, 0]),
    ]);

void main() {
  test('every language has every text and its placeholders', () {
    final en = lanStrings['en']!;
    for (final l in languageNames.keys) {
      expect(lanStrings[l]!.keys.toSet(), en.keys.toSet(), reason: l);
      for (final k in en.keys) {
        for (final m in ['{0}', '{1}']) {
          expect(lanStrings[l]![k]!.contains(m), en[k]!.contains(m), reason: '$l $k $m');
        }
      }
    }
  });

  test('ranges', () {
    expect(parseRange('192.168.1.1-254')!.length, 254);
    expect(parseRange('192.168.1.0/24'), parseRange(' 192.168.1.1 - 192.168.1.254 '));
    // Three numbers are enough.
    for (final short in ['192.168.1', '192.168.1.', '192.168.1.*']) {
      expect(parseRange(short), parseRange('192.168.1.1-254'), reason: short);
    }
    expect(parseRange('10.0.0.250-10.0.1.3'), ['10.0.0.250', '10.0.0.251', '10.0.0.252', '10.0.0.253', '10.0.0.254', '10.0.1.1', '10.0.1.2', '10.0.1.3']);
    expect(parseRange('192.168.1.9, 192.168.1.2-3, 192.168.1.3'), ['192.168.1.2', '192.168.1.3', '192.168.1.9']);
    expect(parseRange('172.16.4.0/22')!.length, 1016);
    for (final bad in ['', 'x', '192.168', '8.8.8', '192.168.300', '192.168.1.300', '192.168.1.9-2', '192.168.1.1-999', '10.0.0.0/8', '10.0.0.1-10.0.9.1', '172.32.0.1', '8.8.8.8', '192.168.0.0/16']) {
      expect(parseRange(bad), null, reason: bad);
    }
    // Some offices use public addresses inside.
    expect(parseRange('150.1.2.1-9', ['150.1.2.77'])!.length, 9);
    expect(parseRange('150.1.3.1-9', ['150.1.2.77']), null);
    expect(parseRange('10.0.0.0/22, 10.0.4.0/22'), null);
  });

  test('answers of other devices', () {
    expect(parseNameStatus(nameStatus()), (name: 'PLAY-PC', group: 'WORKGROUP', mac: 'A4:BB:6D:01:02:03'));
    expect(parseNameStatus(nameStatus(mac: false))!.mac, '');
    // Cut anywhere, nothing breaks.
    for (var i = 0; i < nameStatus().length; i++) {
      parseNameStatus(Uint8List.sublistView(nameStatus(), 0, i));
    }
    final q = reverseQuestion('192.168.1.20');
    final a = Uint8List.fromList([...q, 0xC0, 12, 0, 12, 0, 1, 0, 0, 0, 9, 0, 13, 5, ...ascii.encode('imacs'), 5, ...ascii.encode('local'), 0]);
    a[2] = 0x84;
    a[7] = 1;
    expect(parsePointer(a), 'imacs.local');
    for (var i = 0; i < a.length; i++) {
      parsePointer(Uint8List.sublistView(a, 0, i));
    }
    // A name that points to itself.
    a[q.length + 12] = 0xC0;
    a[q.length + 13] = q.length + 12;
    expect(parsePointer(a), null);
    final d = parseDescription('192.168.1.1', '<device><friendlyName>Tom &amp; Co</friendlyName><manufacturer>ASUS</manufacturer><modelName>RT-1</modelName><deviceList><friendlyName>x</friendlyName>');
    expect((d.name, d.maker, d.model), ('Tom & Co', 'ASUS', 'RT-1'));
    expect(clean('a\u202eb\n\tc'), 'a b c');
  });

  test('tables of the system', () {
    expect(parseArp('? (192.168.1.1) at a4:2b:b0:1:2:3 on en0 ifscope [ethernet]\n? (192.168.1.7) at (incomplete) on en0\n? (224.0.0.251) at 1:0:5e:0:0:fb on en0\n'),
        {'192.168.1.1': 'A4:2B:B0:01:02:03'});
    expect(parseProcArp('IP address HW type Flags HW address Mask Device\n10.0.0.1 0x1 0x2 aa:bb:cc:00:11:22 * eth0\n10.0.0.2 0x1 0x0 00:00:00:00:00:00 * eth0\n'), {'10.0.0.1': 'AA:BB:CC:00:11:22'});
  });

  test('makers', () {
    final m = parseMakers(File('assets/makers.gz').readAsBytesSync());
    expect(m.length, greaterThan(30000));
    expect(m['B827EB'], contains('Raspberry Pi'));
    expect(m['0003FF'], 'Microsoft');
  });

  test('sorting keeps empty texts last', () {
    LanDevice d(String ip, String name) => LanDevice(ip)..name = name;
    List<String> by(LanSort s, bool desc) => [for (final x in sortLan([d('10.0.0.10', 'b'), d('10.0.0.9', ''), d('10.0.0.2', 'a')], s, desc)) x.ip];
    expect(by(LanSort.ip, false), ['10.0.0.2', '10.0.0.9', '10.0.0.10']);
    expect(by(LanSort.name, false), ['10.0.0.2', '10.0.0.10', '10.0.0.9']);
    expect(by(LanSort.name, true), ['10.0.0.10', '10.0.0.2', '10.0.0.9']);
    // This device stays on top.
    for (final desc in [false, true]) {
      expect(sortLan([d('10.0.0.2', 'a'), d('10.0.0.9', '')..self = true, d('10.0.0.10', 'b')], LanSort.name, desc).first.ip, '10.0.0.9');
    }
  });

  test('names of the person\'s own follow the machine', () {
    LanDevice d(String ip, {String mac = '', String name = ''}) => LanDevice(ip)
      ..mac = mac
      ..name = name;
    const a = 'A4:BB:6D:00:00:20', b = 'A4:BB:6D:00:00:21';
    var n = LanNames()..set(d('10.0.0.5', mac: a, name: 'DESKTOP-1'), '  Somchai\n');
    // As after a restart.
    n = LanNames()..read(jsonDecode(jsonEncode(n.toJson())));
    expect(n.of(d('10.0.0.99', mac: a)), 'Somchai');
    expect(n.of(d('10.0.0.5', mac: b)), '');
    // Without a hardware address the IP has to do, unless someone else is there.
    n.set(d('10.0.0.7', name: 'PHONE'), 'Malee');
    expect(n.of(d('10.0.0.7')), 'Malee');
    expect(n.of(d('10.0.0.7', name: 'PHONE')), 'Malee');
    expect(n.of(d('10.0.0.7', name: 'PRINTER')), '');
    // Learning the hardware address later moves the name there.
    n.set(d('10.0.0.7', mac: b, name: 'PHONE'), 'Malee P.');
    expect(n.of(d('10.0.0.8', mac: b)), 'Malee P.');
    expect(n.of(d('10.0.0.7')), '');
    n
      ..set(d('10.0.0.8', mac: b), ' ')
      ..set(d('10.0.0.5', mac: a), '');
    expect(n.isEmpty, true);
    LanNames().read(['broken']);
  });

  test('a scan, with devices that hide', () async {
    final s = LanScan(system: const _Fake(), loadMakers: () => File('assets/makers.gz').readAsBytes());
    await s.start(parseRange('169.254.250.1-40')!);
    expect((s.running, s.finished, s.done), (false, true, 40));
    final l = sortLan(s.devices, LanSort.ip, false);
    expect([for (final d in l) d.ip], ['169.254.250.7', '169.254.250.9']);
    expect((l[0].answered, l[0].ms, l[0].maker), (true, 3.2, 'Raspberry Pi'));
    expect((l[1].answered, l[1].maker, l[1].madeUpMac), (false, '', true));
    s.heard('169.254.250.9', 'Phone', 'android');
    s.heard('10.9.9.9', 'Elsewhere', 'android');
    expect((l[1].answered, l[1].name, l[1].kind), (true, 'Phone', LanKind.phone));
    expect(s.devices.length, 2);
    s.dispose();
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('stopping leaves what was found', () async {
    final s = LanScan(system: const _Fake());
    final f = s.start(parseRange('169.254.250.1-250')!);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    s.stop();
    expect((s.running, s.finished), (false, true));
    await f;
    expect(s.running, false);
    s.dispose();
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('a real scan finds at least this device', () async {
    final ranges = await ownRanges();
    if (ranges.isEmpty) return markTestSkipped('no network here');
    final s = LanScan(loadMakers: () => File('assets/makers.gz').readAsBytes());
    final t = Stopwatch()..start();
    await s.start(parseRange(ranges.first)!, ownName: 'me');
    // Shows in the log what the real system calls bring.
    // ignore: avoid_print
    print('${ranges.first} in ${t.elapsedMilliseconds} ms: ${[for (final d in sortLan(s.devices, LanSort.ip, false).take(12)) '${d.ip} "${d.name}" ${d.mac} ${d.maker} ${d.ms} ${d.ports.toList()}'].join('; ')}');
    final me = s.devices.where((d) => d.self).single;
    expect((me.name, me.answered), ('me', true));
    if (Platform.isWindows || Platform.isMacOS) expect(me.mac, isNotEmpty);
    s.dispose();
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('the system pings and lists neighbours', () async {
    const s = LanSystem();
    expect(await s.ping('127.0.0.1'), isNotNull);
    // Kept for examples; nobody has it.
    expect(await s.ping('192.0.2.1'), null);
    final many = await Future.wait([for (var i = 0; i < 100; i++) s.ping('127.0.0.1')]);
    expect(many.nonNulls.length, 100);
    for (final e in (await s.neighbours()).entries) {
      expect(InternetAddress.tryParse(e.key), isNotNull);
      expect(e.value, matches(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$'));
    }
    if (Platform.isWindows) {
      final net = await NetworkInterface.list(type: InternetAddressType.IPv4);
      final own = net.first.addresses.first.address;
      final mac = await s.ownMac(own);
      printOnFailure('$own has $mac; ${await s.neighbours()}');
      expect(mac, matches(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$'));
      expect(await s.neighbours(), isNotEmpty);
      expect(await s.confirm([own]), [own]);
    }
  }, timeout: const Timeout(Duration(minutes: 1)));
}
