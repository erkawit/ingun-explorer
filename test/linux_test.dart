import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/linux/burn.dart';
import 'package:ingun_explorer/core/linux/copy.dart';
import 'package:ingun_explorer/core/linux/desktop.dart';
import 'package:ingun_explorer/core/linux/drives.dart';
import 'package:ingun_explorer/core/linux/package_kind.dart';
import 'package:ingun_explorer/core/linux/radio.dart';
import 'package:ingun_explorer/core/linux/system.dart';
import 'package:ingun_explorer/core/linux/trash.dart';
import 'package:ingun_explorer/core/radio.dart';
import 'package:path/path.dart' as p;

/// Needs only the kernel; what needs a desktop's services is in
/// linux_services_test.dart.
void main() {
  late Directory tmp;
  setUp(() => tmp = Directory(Directory.systemTemp.createTempSync('ingun').resolveSymbolicLinksSync()));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('folders in the language of the person', () {
    final f = Linux.parseUserDirs('# x\nXDG_DOWNLOAD_DIR="\$HOME/ดาวน์โหลด"\nXDG_MUSIC_DIR="/data/my \\"music\\""\nXDG_DESKTOP_DIR="\$HOME/"\n', '/home/a');
    expect(f, {'XDG_DOWNLOAD_DIR': '/home/a/ดาวน์โหลด', 'XDG_MUSIC_DIR': '/data/my "music"', 'XDG_DESKTOP_DIR': '/home/a/'});
  });

  group('drives', () {
    final all = Mount.parse('''
22 28 0:21 / /proc rw,relatime - proc proc rw
28 1 254:0 / / rw,relatime - ext4 /dev/sda2 rw
29 28 8:1 / /boot/efi rw,relatime - vfat /dev/sda1 rw
30 28 7:1 / /snap/core/1 ro,nodev - squashfs /dev/loop1 ro
31 28 8:3 / /home rw - ext4 /dev/sda3 rw
32 28 8:17 / /run/media/a/My\\040Stick rw shared:5 - vfat /dev/sdb1 rw
33 28 8:33 / /data ro - ntfs3 /dev/sdc1 rw
34 28 0:50 / /home/a/nas rw - cifs //nas/photos rw
35 28 0:51 / /home/a/.cache/doc rw - fuse.portal portal rw
36 28 0:52 / /run/user/1000 rw - tmpfs tmpfs rw
37 28 0:60 / /mnt/old rw - ext4 /dev/sdd1 rw
38 37 0:61 / /mnt/old rw - nfs4 server:/export rw
''');
    test('leaves out the parts of the system', () {
      expect([for (final m in all) if (m.shown) m.path], ['/', '/run/media/a/My Stick', '/data', '/home/a/nas', '/mnt/old']);
      expect([for (final m in all) if (m.shown && m.network) m.source], ['//nas/photos', 'server:/export']);
      expect(all.firstWhere((m) => m.path == '/data').readOnly, isTrue);
    });
    test('knows the drive of a file', () {
      expect(Mount.of('/run/media/a/My Stick/x/y', all).source, '/dev/sdb1');
      expect(Mount.of('/run/media/a/My Sticky', all).path, '/');
      expect(Mount.of('/data', all).path, '/data');
    });
    test('names servers and phones of other file managers', () {
      final a = LinuxDrives.gvfsVolume('/run/user/1000/gvfs/smb-share:server=nas,share=my%20photos')!;
      expect((a.label, a.remote, a.network, a.removable), ('my photos (nas)', 'nas/my photos', true, false));
      final b = LinuxDrives.gvfsVolume('/run/user/1000/gvfs/mtp:host=Samsung_Galaxy')!;
      expect((b.label, b.network, b.removable), ('Samsung Galaxy', false, true));
    });
    test('tells how much space there is', () {
      final (free, total) = diskSpace('/');
      expect(total, greaterThan(1 << 20));
      expect(free, inInclusiveRange(0, total));
      expect(diskSpace('/not/there'), (0, 0));
    });
  });

  group('trash', () {
    late LinuxTrash trash;
    late Directory stick;
    setUp(() {
      stick = Directory(p.join(tmp.path, 'stick'))..createSync();
      trash = LinuxTrash(home: p.join(tmp.path, 'Trash'), mounts: [const Mount('/', 'ext4', '/dev/sda1'), Mount(stick.path, 'vfat', '/dev/sdb1')], uid: 1000);
      // Only there does the app look for bins of drives; this stands in for /media.
    });

    test('keeps files the way other desktops read them', () async {
      final f = File(p.join(tmp.path, 'รายงาน 100%.txt'))..writeAsStringSync('a');
      final t = (await trash.put([f.path])).single;
      expect(f.existsSync(), isFalse);
      final info = File(p.join(tmp.path, 'Trash', 'info', 'รายงาน 100%.txt.trashinfo')).readAsStringSync();
      expect(info, startsWith('[Trash Info]\nPath=/'));
      expect(info, contains('%20100%25.txt\nDeletionDate=20'));
      expect(info, isNot(contains('ร')));
      final l = await trash.list();
      expect(l.single.original, f.path);
      expect(l.single.stored, t.stored);
    });

    test('gives a second file of the same name another one, and takes links as they are', () async {
      final names = <String>{};
      for (var i = 0; i < 3; i++) {
        final f = File(p.join(tmp.path, 'a.txt'))..writeAsStringSync('$i');
        names.add(p.basename((await trash.put([f.path])).single.stored));
      }
      expect(names, {'a.txt', 'a.2.txt', 'a.3.txt'});
      Link(p.join(tmp.path, 'broken')).createSync('/not/there');
      final t = (await trash.put([p.join(tmp.path, 'broken')])).single;
      expect(FileSystemEntity.isLinkSync(t.stored), isTrue);
    });

    test('uses the bin of the drive that a file is on', () async {
      final f = File(p.join(stick.path, 'deep', 'b.txt'))..createSync(recursive: true);
      expect(trash.has(f.path), isTrue);
      final t = (await trash.put([f.path])).single;
      expect(t.stored, p.join(stick.path, '.Trash-1000', 'files', 'b.txt'));
      expect(File(t.info).readAsStringSync(), contains('\nPath=deep/b.txt\n'));
      final sealed = LinuxTrash(home: trash.home, mounts: [trash.mounts.first, Mount(stick.path, 'iso9660', '/dev/sr0', readOnly: true)], uid: 1000);
      expect(sealed.has(f.path), isFalse);
    });

    test('reads what others wrote', () {
      expect(LinuxTrash.read('[Trash Info]\nPath=/home/a/x%20y\nDeletionDate=2026-01-02T03:04:05\n'), ('/home/a/x y', DateTime(2026, 1, 2, 3, 4, 5)));
      expect(LinuxTrash.read('[Trash Info]\nPath=/bad%zz\n'), isNull);
      expect(LinuxTrash.read('nothing'), isNull);
    });
  });

  test('a copy keeps who may run it', () {
    final a = File(p.join(tmp.path, 'run.sh'))..writeAsStringSync('x' * 100);
    Process.runSync('chmod', ['750', a.path]);
    final b = p.join(tmp.path, 'b');
    if (!linuxClone(a.path, b)) {
      a.copySync(b);
      Process.runSync('chmod', ['600', b]);
      linuxCopyMode(a.path, b);
    }
    expect(FileStat.statSync(b).mode & 0x1FF, 0x1E8);
    expect(File(b).readAsStringSync(), 'x' * 100);
  });

  test('an image as it is, or in pieces', () async {
    final image = File(p.join(tmp.path, 'i'))..writeAsBytesSync(List.generate(1000, (i) => i % 251));
    final head = ByteData(24 + 3 * 24);
    head.buffer.asUint8List().setAll(0, 'INGUNMAP'.codeUnits);
    void put(int at, List<int> v) {
      for (final (i, x) in v.indexed) {
        head.setInt64(at + i * 8, x, Endian.little);
      }
    }

    put(8, [3, 30]);
    put(24, [10, 0, 0, 10, 500, 1, 10, 96, 2]);
    final list = File(p.join(tmp.path, 'l'))..writeAsBytesSync([...head.buffer.asUint8List(), ...'0123456789'.codeUnits]);
    final s = await ImageSource.open(image.path, list.path);
    final b = Uint8List(30);
    await s.read(b, 30, 0);
    expect(b, [...List.filled(10, 0), for (var i = 500; i < 510; i++) i % 251, ...'0123456789'.codeUnits]);
    await s.read(b, 4, 18);
    expect(b.take(4), [508 % 251, 509 % 251, 48, 49]);
    await s.close();
    put(8, [3, 31]);
    list.writeAsBytesSync(head.buffer.asUint8List());
    await expectLater(ImageSource.open(image.path, list.path), throwsFormatException);
  });

  test('understands what xorriso says', () {
    expect(LinuxBurn.progressOf('xorriso : UPDATE : Writing:       5120s   12.5%   fifo  90%  buf  50%    4.0xD '), ('write', 0.125));
    expect(LinuxBurn.progressOf('Track 01:   13 of   26 MB written (fifo 98%)'), ('write', 0.5));
    expect(LinuxBurn.progressOf('xorriso : UPDATE : Closing track/session. Working since 2 seconds'), ('finish', 0));
    expect(LinuxBurn.progressOf('xorriso : UPDATE : Blanking  ( 40.0% done in 12 seconds )'), ('erase', 0.4));
    expect(LinuxBurn.progressOf('Drive current: -outdev'), isNull);
    expect(LinuxBurn.discNames(['/a/x.txt', '/b/x.txt', '/b/y']), {'x.txt': '/a/x.txt', 'x (2).txt': '/b/x.txt', 'y': '/b/y'});
  });

  group('menu of programs', () {
    test('has the same entry with and without a package', () {
      expect(File('installer/linux/com.ingun.explorer.desktop').readAsStringSync(), LinuxDesktop.entry('ingun-explorer'));
    });

    test('quotes paths twice, as entries want it', () {
      expect(LinuxDesktop.quoted('/opt/a/b'), '/opt/a/b');
      expect(LinuxDesktop.quoted('/home/a/My Apps/100%.AppImage'), '"/home/a/My Apps/100%%.AppImage"');
      expect(LinuxDesktop.quoted(r'/a b/$x'), r'"/a b/\\$x"');
      expect(LinuxDesktop.split(r'a "b \"c" %u'), ['a', 'b "c', '%u']);
    });

    test('Show in folder goes back to the usual program once the app is gone', () {
      final app = File(p.join(tmp.path, "it's here"))..writeAsStringSync('#!/bin/sh\necho "ours \$1"\n');
      final s = LinuxDesktop.service(app.path, '/bin/echo usual');
      expect(s, contains('\nName=org.freedesktop.FileManager1\n'));
      // The words as D-Bus reads them.
      final words = LinuxDesktop.split(RegExp(r'^Exec=(.*)$', multiLine: true).firstMatch(s)![1]!);
      String run() => '${Process.runSync(words[0], words.sublist(1)).stdout}'.trim();
      expect(run(), 'usual');
      Process.runSync('chmod', ['755', app.path]);
      expect(run(), 'ours --show-items');
    });

    test('a thumbnail tells which version of the file it shows', () {
      List<int> chunk(String kind, List<int> d) => [...(ByteData(4)..setUint32(0, d.length)).buffer.asUint8List(), ...kind.codeUnits, ...d, 0, 0, 0, 0];
      final png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, ...chunk('IHDR', List.filled(13, 0)), ...chunk('tEXt', latin1.encode('Thumb::MTime\u00001700000000')), ...chunk('IDAT', [1])]);
      expect(LinuxDesktop.madeAt(png), 1700000000);
      expect(LinuxDesktop.madeAt(Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, ...chunk('IDAT', [1])])), isNull);
    });
  });

  group('updates', () {
    test('take the place of a single file', () async {
      final old = File(p.join(tmp.path, 'App.AppImage'))..writeAsStringSync('old'), fresh = File(p.join(tmp.path, 'new'))..writeAsStringSync('new');
      expect(await PackageKind.replaceImage(fresh.path, old.path), isTrue);
      expect(old.readAsStringSync(), 'new');
      expect(FileStat.statSync(old.path).mode & 0x1FF, 0x1ED);
    });

    test('take the place of a folder, or leave it alone', () async {
      final app = Directory(p.join(tmp.path, 'my app'))..createSync();
      File(p.join(app.path, 'ingun-explorer')).writeAsStringSync('old');
      final next = Directory(p.join(tmp.path, 'x', 'ingun-explorer'))..createSync(recursive: true);
      File(p.join(next.path, 'ingun-explorer')).writeAsStringSync('new');
      final tar = p.join(tmp.path, 'u.tar.gz');
      Process.runSync('tar', ['-czf', tar, '-C', p.join(tmp.path, 'x'), 'ingun-explorer']);
      final broken = File(p.join(tmp.path, 'broken.tar.gz'))..writeAsStringSync('no');
      expect(await PackageKind.replaceFolder(broken.path, app.path), isFalse);
      expect(File(p.join(app.path, 'ingun-explorer')).readAsStringSync(), 'old');
      expect(await PackageKind.replaceFolder(tar, app.path), isTrue);
      expect(File(p.join(app.path, 'ingun-explorer')).readAsStringSync(), 'new');
      expect(tmp.listSync().where((e) => p.basename(e.path).startsWith('.ingun')), isEmpty);
    });
  });

  test('two devices talk over Bluetooth', () async {
    // A stand-in for BlueZ on a bus of its own: what one side writes to the
    // device it found arrives at the service that the other side offers.
    final server = DBusServer();
    final address = await server.listenAddress(DBusAddress.unix(dir: tmp));
    final bluez = DBusClient(address), a = DBusClient(address), b = DBusClient(address);
    final radio = _BlueZ();
    await bluez.requestName('org.bluez');
    await bluez.registerObject(radio.root);
    await bluez.registerObject(radio.adapter);
    final host = LinuxRadio(bus: b, wifi: false), guest = LinuxRadio(bus: a, wifi: false);
    host.onCall = (m) async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      return {'heard': m['say'], 'long': 'y' * 900};
    };
    expect(await host.start(visible: true, ask: false), RadioState.on);
    expect(radio.advertised, isTrue);
    final seen = <String>[];
    guest.onSeen = seen.add;
    expect(await guest.start(visible: false, ask: false), RadioState.on);
    await radio.appear(bluez);
    for (var i = 0; i < 50 && seen.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(seen, ['/org/bluez/hci0/dev_1']);
    final long = 'สวัสดี ' * 60;
    final r = await guest.call(seen.single, {'say': long});
    expect(r['heard'], long);
    expect(r['long'], hasLength(900));
    expect(radio.pieces, greaterThan(5));
    expect((await guest.call(seen.single, {'say': ''}))['heard'], '');
    await guest.stop();
    await host.stop();
    for (final c in [a, b, bluez]) {
      await c.close();
    }
    await server.close();
  });
}

class _BlueZ {
  late final _Root root = _Root(this);
  late final _Node adapter = _Node('/org/bluez/hci0', 'org.bluez.Adapter1', {'Powered': const DBusBoolean(true)}, _adapter);
  late final _Node device = _Node('/org/bluez/hci0/dev_1', 'org.bluez.Device1', {
    'UUIDs': DBusArray.string(const ['6b1f0001-5c1a-4e0f-9d57-1e6a5f0c1d2e']),
    'RSSI': const DBusInt16(-50),
    'Connected': const DBusBoolean(false),
    'ServicesResolved': const DBusBoolean(false),
  }, (c) async {
    device.facts['Connected'] = device.facts['ServicesResolved'] = DBusBoolean(c.name == 'Connect');
    return DBusMethodSuccessResponse();
  });
  late final List<_Node> chars = [
    for (final (i, x) in ['call', 'answer'].indexed)
      _Node('/org/bluez/hci0/dev_1/service1/char$i', 'org.bluez.GattCharacteristic1',
          {'UUID': DBusString('6b1f000${i + 2}-5c1a-4e0f-9d57-1e6a5f0c1d2e'), 'MTU': const DBusUint16(185)}, (c) async {
        if (c.name == 'WriteValue') pieces++;
        // BlueZ adds who it was.
        final options = {...c.values.last.asStringVariantDict(), 'device': DBusObjectPath('/org/bluez/hci0/dev_2')};
        final r = await adapter.client!.callMethod(
            destination: _host, path: DBusObjectPath('$_app/service/$x'), interface: 'org.bluez.GattCharacteristic1', name: c.name, values: [...c.values.take(c.values.length - 1), DBusDict.stringVariant(options)]);
        return DBusMethodSuccessResponse(r.returnValues);
      })
  ];
  String? _host, _app;
  bool advertised = false;
  int pieces = 0;

  Future<void> appear(DBusClient c) async {
    for (final x in [device, ...chars]) {
      await c.registerObject(x);
    }
    await root.emitInterfacesAdded(device.path, device.interfacesAndProperties);
  }

  Future<DBusMethodResponse> _adapter(DBusMethodCall c) async {
    if (c.name == 'RegisterApplication') {
      _host = c.sender;
      _app = c.values.first.asObjectPath().value;
      final r = await adapter.client!.callMethod(destination: _host, path: DBusObjectPath(_app!), interface: 'org.freedesktop.DBus.ObjectManager', name: 'GetManagedObjects');
      expect('org.bluez.Gatt'.allMatches('${r.returnValues.first}'), hasLength(3));
    }
    if (c.name == 'RegisterAdvertisement') advertised = true;
    return DBusMethodSuccessResponse();
  }
}

class _Root extends DBusObject {
  _Root(this.all) : super(DBusObjectPath('/'), isObjectManager: true);
  final _BlueZ all;
}

class _Node extends DBusObject {
  _Node(String path, this.interface, this.facts, this.work) : super(DBusObjectPath(path));
  final String interface;
  final Map<String, DBusValue> facts;
  final Future<DBusMethodResponse> Function(DBusMethodCall) work;
  @override
  Map<String, Map<String, DBusValue>> get interfacesAndProperties => {interface: facts};
  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async => DBusGetAllPropertiesResponse(facts);
  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) => work(call);
}
