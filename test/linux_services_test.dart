import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/linux/burn.dart';
import 'package:ingun_explorer/core/linux/drives.dart';
import 'package:ingun_explorer/core/linux/secrets.dart';
import 'package:ingun_explorer/core/linux/system.dart';
import 'package:ingun_explorer/core/linux/trash.dart';
import 'package:ingun_explorer/core/native.dart';
import 'package:path/path.dart' as p;

/// Against the services of a real desktop, as root: UDisks, a keyring and
/// xorriso. tool/ci/linux_services.sh starts them.
void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ingun');
    LinuxBurn.images = true;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String run(String program, List<String> args) {
    final r = Process.runSync(program, args);
    expect(r.exitCode, 0, reason: '$program $args: ${r.stdout}${r.stderr}');
    return '${r.stdout}'.trim();
  }

  Future<T?> until<T>(Future<T?> Function() look) async {
    for (var i = 0; i < 60; i++) {
      if (await look() case final T x) return x;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return null;
  }

  File some(String name, int size) {
    final r = Random(size), f = File(p.join(tmp.path, name))..createSync(recursive: true);
    f.writeAsBytesSync(Uint8List.fromList(List.generate(size, (_) => r.nextInt(256))));
    return f;
  }

  /// An image file that stands in for a stick.
  String attach(int mb) {
    final f = File(p.join(tmp.path, 'stick$mb.img'))..openSync(mode: FileMode.write).truncateSync(mb << 20);
    final loop = run('losetup', ['--show', '-f', f.path]);
    addTearDown(() => Process.runSync('losetup', ['-d', loop]));
    return loop;
  }

  test('a drive comes, holds a bin, is in use, and is ejected', () async {
    final loop = attach(40);
    run('mkfs.ext4', ['-q', '-L', 'STICK', loop]);
    var changes = 0;
    final watch = LinuxDrives.watch(() => changes++);
    addTearDown(watch.cancel);
    run('udevadm', ['trigger', '--settle', loop]);
    final at = RegExp(r' at (.+?)\.?$').firstMatch(run('udisksctl', ['mount', '-b', loop]))![1]!;
    final v = (await LinuxDrives.volumes()).firstWhere((v) => v.path == at);
    expect((v.label, v.removable, v.network), ('STICK', true, false));
    expect(v.total, greaterThan(30 << 20));
    expect((await LinuxDrives.volumes()).first.path, '/');

    expect(await until(() async => changes > 0 ? true : null), isTrue);

    final f = File(p.join(at, 'a.txt'))..writeAsStringSync('a');
    final trash = LinuxTrash();
    expect(trash.has(f.path), isTrue);
    final t = (await trash.put([f.path])).single;
    expect(p.isWithin(at, t.stored), isTrue);
    expect((await trash.list()).map((x) => x.original), contains(f.path));

    final user = await Process.start('sleep', ['30'], workingDirectory: at);
    var r = await LinuxDrives.eject(v);
    expect((r.state, r.by), (EjectState.busy, 'sleep'));
    user.kill();
    await user.exitCode;
    r = await LinuxDrives.eject(v);
    expect(r.state, EjectState.ok, reason: r.why);
    expect((await LinuxDrives.volumes()).where((v) => v.path == at), isEmpty);
    expect(await until(() async => changes > 1 ? true : null), isTrue);
  });

  test('an image takes the place of a whole drive', () async {
    final loop = attach(48);
    run('mkfs.ext4', ['-q', '-L', 'OLD', loop]);
    final image = some('image.img', (20 << 20) + 1234);
    final t = (await until(() async => (await LinuxBurn.targets()).where((t) => t['device'] == loop && t['size'] == 48 << 20).firstOrNull))!;
    final phases = <String>{};
    Future<String> write(String path, {String id = ''}) =>
        LinuxBurn.writeImage(path, '', loop, id.isEmpty ? t['id']! as String : id, check: true, report: (a, b) => phases.add(a));
    expect(await write(image.path), 'ok');
    expect(phases, {'prepare', 'write', 'finish', 'check'});
    run('cmp', ['-n', '${image.lengthSync()}', image.path, loop]);
    expect(await write(image.path, id: 'another'), contains('not there'));
    expect(await write(some('large.img', 50 << 20).path), contains('space'));

    // Not while something uses it.
    run('mkfs.ext4', ['-q', '-F', '-L', 'BUSY', loop]);
    final at = RegExp(r' at (.+?)\.?$').firstMatch(run('udisksctl', ['mount', '-b', loop]))![1]!;
    final open = await Process.start('sleep', ['30'], workingDirectory: at);
    expect(await write(image.path), 'busy');
    open.kill();
    await open.exitCode;
    expect(await write(image.path), 'ok');
  });

  test('the disk of this system is no drive to write on', () async {
    final all = await LinuxBurn.targets(), ours = LinuxBurn.systemDisks();
    expect(all.where((t) => ours.contains(p.basename(t['device']! as String))), isEmpty);
  });

  test('discs with files, and from an image', () async {
    final disc = File(p.join(tmp.path, 'disc'))..createSync();
    final a = some('รูปภาพ/deep/ทดสอบ.bin', 3000000), b = some('b.txt', 100);
    final phases = <String>{};
    expect(
        await LinuxBurn.burnFiles([p.join(tmp.path, 'รูปภาพ'), b.path], 'แผ่นของฉันที่ชื่อยาวมาก', disc.path, erase: false, check: true, report: (x, _) => phases.add(x)), 'ok');
    expect(phases, containsAll(['prepare', 'check']));
    final at = p.join(tmp.path, 'out');
    run('xorriso', ['-osirrox', 'on', '-indev', 'stdio:${disc.path}', '-extract', '/', at]);
    run('cmp', [a.path, p.join(at, 'รูปภาพ', 'deep', 'ทดสอบ.bin')]);
    run('cmp', [b.path, p.join(at, 'b.txt')]);

    final other = File(p.join(tmp.path, 'other'))..createSync();
    expect(await LinuxBurn.burnImage(disc.path, other.path, erase: false, check: true, report: (_, _) {}), 'ok');
    run('cmp', ['-n', '${disc.lengthSync()}', disc.path, other.path]);
    expect(await LinuxBurn.burnFiles(['/not/there'], 'x', other.path, erase: true, check: true, report: (_, _) {}), isNot('ok'));
  });

  test('the keyring keeps the key', () async {
    final secret = utf8.encode('รหัสผ่าน 123');
    final sealed = (await LinuxSecrets().seal(secret))!;
    expect(latin1.decode(sealed), isNot(contains('123')));
    expect(await LinuxSecrets().open(sealed), secret);
    sealed[sealed.length - 1] ^= 1;
    expect(await LinuxSecrets().open(sealed), isNull);
    expect(Linux.uid, 0);
  });
}
