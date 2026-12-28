import 'dart:io';

import 'package:path/path.dart' as p;

import '../trash.dart';
import 'system.dart';

/// The bin that all desktops on Linux share, as the FreeDesktop.org Trash
/// specification 1.0 describes it.
class LinuxTrash {
  /// [home]: the person's own bin.
  LinuxTrash({String? home, List<Mount>? mounts, int? uid})
      : home = home ?? p.join(Linux.dataHome, 'Trash'),
        mounts = mounts ?? Mount.all(),
        uid = uid ?? Linux.uid;
  final String home;
  final List<Mount> mounts;
  final int uid;

  /// What is on another drive than the home folder is binned on that drive.
  String? _binOf(String path, {bool make = false}) {
    // The folder itself can be a link to somewhere else.
    String real;
    try {
      real = p.join(Directory(p.dirname(path)).resolveSymbolicLinksSync(), p.basename(path));
    } on FileSystemException {
      real = path;
    }
    final top = Mount.of(real, mounts);
    if (top.path == Mount.of(home, mounts).path) return home;
    return top.readOnly ? null : _onDrive(top.path, make: make);
  }

  String? _onDrive(String top, {bool make = false}) {
    // One made by the administrator for everybody, if it is a safe one.
    final shared = p.join(top, '.Trash');
    final s = FileStat.statSync(shared);
    if (FileSystemEntity.typeSync(shared, followLinks: false) == FileSystemEntityType.directory && s.mode & 0x200 != 0 && Linux.writable(shared)) {
      return p.join(shared, '$uid');
    }
    final own = p.join(top, '.Trash-$uid');
    return switch (FileSystemEntity.typeSync(own, followLinks: false)) {
      FileSystemEntityType.directory => Linux.writable(own) ? own : null,
      FileSystemEntityType.notFound => Linux.writable(top) ? own : null,
      _ => null,
    };
  }

  /// Whether [path] is somewhere with a bin.
  bool has(String path) => _binOf(path) != null;

  Future<List<Trashed>> put(List<String> paths) async {
    final out = <Trashed>[];
    for (final path in paths) {
      final bin = _binOf(path);
      if (bin == null) throw FileSystemException('There is no trash on this drive', path);
      out.add(_put(path, bin));
    }
    return out;
  }

  Trashed _put(String path, String bin) {
    for (final d in ['files', 'info']) {
      final x = Directory(p.join(bin, d));
      if (x.existsSync()) continue;
      x.createSync(recursive: true);
      // Nobody else has to know what was thrown away.
      Process.runSync('chmod', ['700', bin, x.path]);
    }
    final now = DateTime.now(), name = p.basename(path);
    for (var i = 1;; i++) {
      final as = i == 1 ? name : '${p.basenameWithoutExtension(name)}.$i${p.extension(name)}';
      final info = File(p.join(bin, 'info', '$as.trashinfo')), stored = p.join(bin, 'files', as);
      try {
        // Whoever makes this file owns the name.
        info.createSync(exclusive: true);
      } on FileSystemException {
        if (info.existsSync() && i < 100000) continue;
        rethrow;
      }
      try {
        if (FileSystemEntity.typeSync(stored, followLinks: false) != FileSystemEntityType.notFound) {
          info.deleteSync();
          continue;
        }
        info.writeAsStringSync(write(bin == home ? path : p.relative(path, from: _topOf(bin)), now), flush: true);
        moveItem(path, stored);
      } catch (_) {
        if (info.existsSync()) info.deleteSync();
        rethrow;
      }
      return Trashed(path, stored, info.path, now.millisecondsSinceEpoch);
    }
  }

  String _topOf(String bin) => p.basename(bin) == '$uid' ? p.dirname(p.dirname(bin)) : p.dirname(bin);

  static String write(String path, DateTime when) =>
      '[Trash Info]\nPath=${path.split('/').map(Uri.encodeComponent).join('/')}\nDeletionDate=${when.toIso8601String().substring(0, 19)}\n';

  static (String, DateTime)? read(String text) {
    final path = RegExp(r'^Path=(.+)$', multiLine: true).firstMatch(text)?[1];
    if (path == null) return null;
    final when = RegExp(r'^DeletionDate=(.+)$', multiLine: true).firstMatch(text)?[1];
    try {
      return (Uri.decodeComponent(path.trim()), DateTime.tryParse(when?.trim() ?? '') ?? DateTime(1970));
    } on ArgumentError {
      return null;
    }
  }

  /// What is in the bins of all drives, the latest first.
  Future<List<Trashed>> list() async {
    final bins = {
      home,
      for (final m in mounts)
        if (m.shown && !m.network && m.path != '/') ...[p.join(m.path, '.Trash', '$uid'), p.join(m.path, '.Trash-$uid')]
    };
    final out = <Trashed>[];
    for (final bin in bins) {
      try {
        await for (final f in Directory(p.join(bin, 'info')).list(followLinks: false)) {
          if (f is! File || !f.path.endsWith('.trashinfo')) continue;
          final stored = p.join(bin, 'files', p.basenameWithoutExtension(f.path));
          if (FileSystemEntity.typeSync(stored, followLinks: false) == FileSystemEntityType.notFound) continue;
          try {
            final (path, at) = read(f.readAsStringSync()) ?? (null, null);
            if (path == null) continue;
            out.add(Trashed(p.isAbsolute(path) ? path : p.join(_topOf(bin), path), stored, f.path, at!.millisecondsSinceEpoch));
          } on FileSystemException {
            // Just being emptied by another program.
          }
        }
      } on FileSystemException {
        // Nothing was thrown away there yet.
      }
    }
    return out..sort((a, b) => b.when.compareTo(a.when));
  }
}

/// Renames a file, folder or link; a link is not followed.
void moveItem(String a, String b) {
  switch (FileSystemEntity.typeSync(a, followLinks: false)) {
    case FileSystemEntityType.directory:
      Directory(a).renameSync(b);
    case FileSystemEntityType.link:
      Link(a).renameSync(b);
    default:
      File(a).renameSync(b);
  }
}
