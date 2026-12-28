import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'linux/burn.dart';
import 'linux/system.dart';
import 'native.dart';
import 'usb_layout.dart';

/// A drive that writes CDs and DVDs, and the disc in it.
class Burner {
  Burner(this.id, this.name, this.disc, this.size, {this.blank = false, this.erasable = false});
  final String id, name;

  /// Such as "DVD+RW"; empty when there is nothing that can be written.
  final String disc;

  /// Bytes that fit on the whole disc.
  final int size;
  final bool blank, erasable;
}

/// A USB drive or memory card that an image may replace.
class BurnTarget {
  BurnTarget(this.device, this.id, this.name, this.size, {this.paths = const [], this.volumes = const []});
  final String device;

  /// Tells it from another drive that later gets the same [device].
  final String id;
  final String name;

  /// 0 = not known before writing (Android).
  final int size;

  /// Where its volumes are open, and what they are called.
  final List<String> paths, volumes;

  bool holds(String path) => paths.any((r) => p.equals(r, path) || p.isWithin(r, path));
}

enum BurnState {
  ok,
  cancelled,

  /// Something still uses the drive.
  busy,

  /// What was read back is not what was written.
  different,
  failed,
}

enum BurnPhase { prepare, erase, write, finish, check }

/// Something that is being written now. One at a time.
class BurnJob extends ChangeNotifier {
  BurnJob(this.title);
  final String title;
  BurnPhase phase = BurnPhase.prepare;
  double part = 0;
  bool stopping = false;

  /// Whether the disc or drive is no longer what it was.
  bool touched = false;

  void progress(BurnPhase to, double at) {
    phase = to;
    part = at;
    if (to != BurnPhase.prepare) touched = true;
    notifyListeners();
  }

  void cancel() {
    stopping = true;
    unawaited(Burn.cancel());
    notifyListeners();
  }
}

/// What an image file is good for.
class DiscImage {
  const DiscImage(this.size, {required this.disc, required this.drive, this.needs, this.problem});
  final int size;

  /// Set when its files go on a USB drive, instead of the image as it is: how
  /// large the drive has to be at least. See [UsbLayout].
  final int? needs;

  /// Why that cannot be done.
  final LayoutProblem? problem;

  /// Has the file system of a CD or DVD.
  final bool disc;

  /// Starts with a boot sector, which a USB drive needs.
  final bool drive;

  static bool named(String name) => const {'.iso', '.img'}.contains(p.extension(name).toLowerCase());

  static Future<DiscImage> look(String path) async {
    final f = await File(path).open();
    final int size;
    final bool disc, drive;
    try {
      size = await f.length();
      final head = await f.read(512);
      await f.setPosition(16 * 2048 + 1);
      final mark = String.fromCharCodes(await f.read(5));
      disc = mark == 'CD001' || mark == 'BEA01';
      drive = head.length == 512 && head[510] == 0x55 && head[511] == 0xAA;
    } finally {
      await f.close();
    }
    int? needs;
    LayoutProblem? problem;
    // One that starts from a USB drive as it is stays as it is.
    if (disc && !drive) {
      try {
        needs = await Isolate.run(() => UsbLayout.of(path)?.size);
      } on LayoutError catch (e) {
        problem = e.problem;
      } on FormatException {
        // A kind of disc that is not known here.
      }
    }
    return DiscImage(size, disc: size % 2048 == 0 && disc, drive: drive, needs: needs, problem: problem);
  }
}

/// Doorway to the system's half: windows/runner/burn.cpp and write_image.cpp,
/// macos/Runner/Disc.m and Burn.swift, linux/burn.dart, android/.../Burn.kt.
class Burn {
  /// Android has nothing that writes CDs and DVDs. Tests say yes.
  static bool discs = Platform.isWindows || Platform.isMacOS || Linux.on && LinuxBurn.discs;
  static bool get drives => Native.supported;

  static Future<List<Burner>> burners() async => [
        for (final m in await Native.list('burners'))
          Burner(m['id'] as String, m['name'] as String, m['disc'] as String, m['size'] as int, blank: m['blank'] as bool, erasable: m['erasable'] as bool)
      ];

  static Future<List<BurnTarget>> targets() async => [
        for (final m in await Native.list('burnTargets'))
          BurnTarget(m['device'] as String, m['id'] as String, m['name'] as String, m['size'] as int,
              paths: (m['paths'] as List?)?.cast<String>() ?? const [], volumes: (m['volumes'] as List?)?.cast<String>() ?? const [])
      ];

  static Future<void> cancel() => Native.burn('burnCancel', const {});

  /// Android asks the person whether this app may use the drive.
  static Future<bool> allow(BurnTarget t) async => !Platform.isAndroid || await Native.burnAllow(t.device);

  static Future<(BurnState, String)> files(BurnJob job, Burner b, List<String> paths, String name, {required bool big, required bool check}) =>
      _run(job, 'burnFiles', {'id': b.id, 'paths': paths, 'name': name, 'big': big, 'erase': !b.blank, 'check': check});

  static Future<(BurnState, String)> image(BurnJob job, Burner b, String path, {required bool check}) =>
      _run(job, 'burnImage', {'id': b.id, 'path': path, 'erase': !b.blank, 'check': check});

  /// [files]: put the files of the image on the drive, see [DiscImage.needs].
  static Future<(BurnState, String)> drive(BurnJob job, BurnTarget t, String path, {required bool check, bool files = false}) async {
    final args = {'id': t.id, 'device': t.device, 'path': path, 'check': check};
    if (!files) return _run(job, 'writeImage', args);
    final size = t.size > 0 ? t.size : await Native.burnSize(t.device, t.id) ?? 0;
    if (size <= 0) return (BurnState.failed, '');
    final tmp = await Directory.systemTemp.createTemp('ingun');
    try {
      final list = await Isolate.run(() => UsbLayout.of(path, drive: size)?.encode());
      if (list == null) return (BurnState.failed, '');
      final f = File(p.join(tmp.path, 'files.map'));
      await f.writeAsBytes(list, flush: true);
      if (job.stopping) return (BurnState.cancelled, '');
      return await _run(job, 'writeImage', {...args, 'layout': f.path});
    } finally {
      await tmp.delete(recursive: true);
    }
  }

  static Future<(BurnState, String)> _run(BurnJob job, String method, Map<String, Object?> args) async {
    final sub = Native.burnProgress.listen((a) => job.progress(BurnPhase.values.byName(a['phase'] as String), (a['part'] as num).toDouble()));
    try {
      final m = await Native.burn(method, args);
      return (m == null ? BurnState.failed : BurnState.values.byName(m['state'] as String), m?['why'] as String? ?? '');
    } finally {
      await sub.cancel();
    }
  }
}
