import 'ftp.dart';
import 'natural.dart';
import 'smb.dart';
import 'vfs.dart';

enum DriveKind {
  /// A folder that the server shares under a name (SMB).
  share,

  /// A whole disk of a Windows computer, open to its administrators only.
  disk,

  /// Shared, but kept out of the usual lists by its owner.
  hidden,

  /// Where an FTP sign-in starts.
  home,
  folder,
}

/// A place on a server that a connection can open directly.
class Drive {
  const Drive(this.path, this.kind, {this.note = ''});
  final String path;
  final DriveKind kind;

  /// What the server's owner wrote about it.
  final String note;

  String get name => driveName(path);
}

/// C$ is how Windows shares the whole of drive C.
final _disk = RegExp(r'^([A-Za-z])\$$');

/// What people call the place at [path]; empty for the server itself.
String driveName(String path) {
  final parts = [for (final s in path.split('/')) if (s.isNotEmpty) s];
  if (parts.isEmpty) return '';
  final d = parts.length == 1 ? _disk.firstMatch(parts.first) : null;
  return d == null ? parts.last : '${d[1]!.toUpperCase()}:';
}

/// What there is to connect to in the folder [at] of a server: its shares at
/// the top of an SMB server, folders everywhere else.
Future<List<Drive>> findDrives(Vfs v, [String at = '/']) async {
  final top = at == '/' || at.isEmpty;
  final List<Drive> out;
  if (v is SmbVfs && top) {
    out = [
      for (final (name, note) in await v.disks())
        // Printer drivers and the Windows folder.
        if (!const {r'PRINT$', r'ADMIN$'}.contains(name.toUpperCase()))
          Drive('/$name', _disk.hasMatch(name) ? DriveKind.disk : (name.endsWith(r'$') ? DriveKind.hidden : DriveKind.share), note: note)
    ];
  } else {
    final home = v is FtpVfs && top ? await v.home() : '/';
    out = [
      if (home != '/') Drive(home, DriveKind.home),
      for (final e in await v.list(top ? '/' : at))
        if (e.isDir && !e.hidden && e.path != home) Drive(e.path, DriveKind.folder)
    ];
  }
  int rank(Drive d) => switch (d.kind) { DriveKind.home => 0, DriveKind.share || DriveKind.folder => 1, DriveKind.disk => 2, DriveKind.hidden => 3 };
  return out..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : naturalCompare(a.name, b.name));
}

/// Whether this sign-in may open [d]; null if the server gave no answer.
/// Only shares are asked: they are listed to people who may not open them.
Future<bool?> canOpen(Vfs v, Drive d) async {
  if (v is! SmbVfs || d.kind == DriveKind.folder) return true;
  try {
    return await v.opens(d.path).timeout(const Duration(seconds: 10));
  } catch (_) {
    return null;
  }
}

/// The name for a connection that now opens [path] instead of [before]. Names
/// that people typed stay as they are; [server] is what to call the server.
String connectionName(String name, String server, String before, String path) {
  final old = driveName(before), now = driveName(path);
  if (old.isNotEmpty && name.startsWith('$old (') && name.endsWith(')')) {
    final where = name.substring(old.length + 2, name.length - 1);
    return now.isEmpty ? where : '$now ($where)';
  }
  if (name.isNotEmpty && name != server || now.isEmpty) return name;
  return '$now ($server)';
}
