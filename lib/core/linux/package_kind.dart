import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../native.dart';
import 'system.dart';

/// How this copy came to the computer, which decides how it is updated.
enum PackageKind {
  /// One file that runs by itself.
  appImage('.AppImage'),
  deb('.deb'),
  rpm('.rpm'),

  /// A folder, unpacked by the person.
  folder('.tar.gz');

  const PackageKind(this.ending);
  final String ending;
  bool get packaged => this == deb || this == rpm;

  static String get _folder => p.dirname(Platform.resolvedExecutable);
  static String? get _image => switch (Platform.environment['APPIMAGE']) { final String s when s.isNotEmpty && _folder.startsWith(Platform.environment['APPDIR'] ?? '\u0000') => s, _ => null };

  /// The packages say what they are in a file beside the app.
  static final PackageKind current = () {
    if (_image != null) return appImage;
    try {
      return File(p.join(_folder, 'package')).readAsStringSync().trim() == 'rpm' ? rpm : deb;
    } on FileSystemException {
      return folder;
    }
  }();

  /// 7-Zip, which our builds carry along; a copy built by hand may not.
  static String? get sevenZip {
    final f = p.join(_folder, '7zz');
    return File(f).existsSync() ? f : null;
  }

  static String get program => _image ?? Platform.resolvedExecutable;

  /// Such as IngUn-Explorer-x86_64.AppImage.
  static String get updateFile => 'IngUn-Explorer-${Abi.current() == Abi.linuxArm64 ? 'aarch64' : 'x86_64'}${current.ending}';

  /// Puts the downloaded [file] in the place of this copy and starts it. False
  /// if that did not work; this copy then goes on.
  static Future<bool> replaceWith(String file, String sha256) async {
    switch (current) {
      case appImage:
        if (!await replaceImage(file, program)) return false;
      case folder:
        if (!await replaceFolder(file, _folder)) return false;
      case deb || rpm:
        // The system asks for a password, then the helper checks the file again.
        final helper = p.join(_folder, 'install-update');
        if (Linux.which('pkexec') == null || !File(helper).existsSync()) {
          await Native.openFile(file);
          return false;
        }
        final r = await Process.run('pkexec', [helper, file, sha256]);
        debugPrint('${r.stdout}${r.stderr}');
        if (r.exitCode != 0) return false;
    }
    await Process.start(program, const [], mode: ProcessStartMode.detached);
    return true;
  }

  static Future<bool> replaceImage(String file, String at) async {
    // Beside the old one, so that taking its place is a single step.
    final fresh = File('$at.new');
    try {
      await File(file).copy(fresh.path);
      final r = await Process.run('chmod', ['755', fresh.path]);
      if (r.exitCode != 0) throw FileSystemException('${r.stderr}');
      await fresh.rename(at);
      return true;
    } on FileSystemException catch (e) {
      debugPrint('update: $e');
      if (fresh.existsSync()) fresh.deleteSync();
      return false;
    }
  }

  static Future<bool> replaceFolder(String file, String at) async {
    Directory? work;
    try {
      work = await Directory(p.dirname(at)).createTemp('.ingun');
      final r = await Process.run('tar', ['-xzf', file, '-C', work.path, '--no-same-owner']);
      final fresh = Directory(p.join(work.path, 'ingun-explorer'));
      if (r.exitCode != 0 || !File(p.join(fresh.path, 'ingun-explorer')).existsSync()) return false;
      final old = p.join(work.path, 'old');
      await Directory(at).rename(old);
      try {
        await fresh.rename(at);
      } on FileSystemException {
        await Directory(old).rename(at);
        rethrow;
      }
      return true;
    } on FileSystemException catch (e) {
      debugPrint('update: $e');
      return false;
    } finally {
      if (work != null && work.existsSync()) await work.delete(recursive: true);
    }
  }
}
