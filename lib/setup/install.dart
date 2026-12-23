import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../i18n.dart';

/// Puts the app where it belongs. The screen in setup_page.dart shows it.
abstract class Installer {
  /// Folder it goes to, or null where the person has no say.
  String? get folder;
  set folder(String? v) {}
  bool get hasOptions => false;
  bool shortcut = true, everyone = false;

  /// A copy is already there.
  bool get updating;

  /// Reports progress from 0 to 1, and throws with a readable reason.
  Future<void> run(void Function(double) progress);
  Future<void> launch();

  static Installer from(List<String> args) {
    if (Platform.isWindows) return WindowsInstaller(args);
    if (Platform.isMacOS) return MacInstaller();
    return PretendInstaller();
  }
}

/// The setup program unpacks the app, starts it with `--setup`, and is then
/// called again without a window to do the actual work (installer/ingun.iss).
class WindowsInstaller extends Installer {
  WindowsInstaller(List<String> args) {
    String of(String k) => args.firstWhere((a) => a.startsWith('--$k='), orElse: () => '--$k=').substring(k.length + 3);
    _setup = of('exe');
    _first = folder = of('dir');
    updating = of('old') == '1';
    everyone = of('all') == '1';
  }
  late final String _setup, _first;
  @override
  String? folder;
  @override
  late final bool updating;
  @override
  bool get hasOptions => true;

  @override
  Future<void> run(void Function(double) progress) async {
    final tmp = await Directory.systemTemp.createTemp('ingun-setup');
    final file = File(p.join(tmp.path, 'progress'));
    final log = File(p.join(tmp.path, 'log.txt'));
    final poll = Timer.periodic(const Duration(milliseconds: 80), (_) {
      try {
        final v = int.tryParse(file.readAsStringSync().trim());
        if (v != null) progress(v / 100);
      } on FileSystemException {
        // Not there yet, or being written.
      }
    });
    try {
      final proc = await Process.start(_setup, [
        '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/FORCECLOSEAPPLICATIONS', //
        everyone ? '/ALLUSERS' : '/CURRENTUSER',
        '/TASKS=${shortcut ? 'desktopicon' : ''}',
        if (folder != _first) '/DIR=$folder',
        '/PROGRESSFILE=${file.path}',
        '/LOG=${log.path}',
      ]);
      unawaited(proc.stdout.drain<void>());
      unawaited(proc.stderr.drain<void>());
      final code = await proc.exitCode;
      if (code != 0) throw Exception(_reason(log) ?? 'Setup code $code');
      final where = File('${file.path}.dir');
      if (where.existsSync()) folder = where.readAsStringSync().trim();
      progress(1);
    } finally {
      poll.cancel();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  static String? _reason(File log) {
    try {
      final l = log.readAsLinesSync().where((l) => l.contains('Error') || l.contains('error')).toList();
      return l.isEmpty ? null : l.last.replaceFirst(RegExp(r'^[\d\-:. ]+'), '');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> launch() async =>
      Process.start(p.join(folder!, 'IngUnExplorer.exe'), const [], workingDirectory: folder, mode: ProcessStartMode.detached);
}

class MacBlocked implements Exception {}

/// Copies the bundle it runs from, on the disk image, to Applications.
class MacInstaller extends Installer {
  static const _name = 'IngUn Explorer.app';
  final String _from = p.dirname(p.dirname(p.dirname(Platform.resolvedExecutable)));
  @override
  late String? folder = _target();
  @override
  late final bool updating = Directory(p.join(folder!, _name)).existsSync();

  /// People without administrator rights get their own Applications folder.
  static String _target() {
    try {
      Directory('/Applications').createTempSync('.ingun').deleteSync();
      return '/Applications';
    } on FileSystemException {
      return p.join(Platform.environment['HOME']!, 'Applications');
    }
  }

  static int _size(String dir) {
    var n = 0;
    try {
      for (final f in Directory(dir).listSync(recursive: true, followLinks: false)) {
        if (f is File) n += f.lengthSync();
      }
    } on FileSystemException {
      // Still being written.
    }
    return n;
  }

  @override
  Future<void> run(void Function(double) progress) async {
    final to = p.join(folder!, _name);
    Directory(folder!).createSync(recursive: true);
    final work = Directory(folder!).createTempSync('.ingun');
    final fresh = p.join(work.path, _name), old = p.join(work.path, 'old.app');
    final total = _size(_from);
    final poll = Timer.periodic(const Duration(milliseconds: 100), (_) => progress((_size(fresh) / total).clamp(0, 0.98)));
    try {
      // The person already let macOS open this copy, so the installed one does not ask again.
      final r = await Process.run('/usr/bin/ditto', ['--noqtn', _from, fresh]);
      if (r.exitCode != 0) throw Exception('${r.stderr}'.trim());
      final had = Directory(to).existsSync();
      try {
        if (had) Directory(to).renameSync(old);
        Directory(fresh).renameSync(to);
      } on FileSystemException {
        if (!Directory(to).existsSync() && Directory(old).existsSync()) Directory(old).renameSync(to);
        if (!had) rethrow;
        // The .pkg installs as the system, so replacing that copy takes a password.
        String q(String x) => "'${x.replaceAll("'", r"'\''")}'";
        final sh = '/bin/rm -rf ${q(to)} && /bin/mv ${q(fresh)} ${q(to)}';
        final r = await Process.run('/usr/bin/osascript', [
          '-e', 'on run argv', '-e', 'do shell script (item 1 of argv) with administrator privileges', '-e', 'end run', sh, //
        ]);
        if (r.exitCode != 0) throw '${r.stderr}'.contains('-128') ? Exception(tr('cancelled')) : MacBlocked();
      }
      progress(1);
    } finally {
      poll.cancel();
      try {
        work.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  // -n: this installer is the same app, and is still open.
  @override
  Future<void> launch() async => Process.run('/usr/bin/open', ['-n', p.join(folder!, _name)]);
}

/// Shows the screens during development on Linux.
class PretendInstaller extends Installer {
  @override
  String? folder = r'C:\Users\ingun\AppData\Local\Programs\IngUn Explorer';
  @override
  bool get hasOptions => true;
  @override
  bool get updating => false;
  @override
  Future<void> run(void Function(double) progress) async {
    for (var i = 0; i <= 100; i++) {
      progress(i / 100);
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    if (Platform.environment['INGUN_FAIL'] != null) throw Exception('Disk full');
  }

  @override
  Future<void> launch() async {}
}
