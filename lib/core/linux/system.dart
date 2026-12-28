import 'dart:ffi';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

/// What the parts for Linux share. They talk to the services that every
/// desktop there has, over D-Bus; windows, the clipboard and other programs are
/// in linux/runner/native.cc.
class Linux {
  /// Whether this is the app on Linux. Tests run there too, but stand in for
  /// the system themselves.
  static bool on = Platform.isLinux && !Platform.environment.containsKey('FLUTTER_TEST');

  static const id = 'com.ingun.explorer';

  static final _env = Platform.environment;
  static String get home => _env['HOME'] ?? '/';

  /// The folders of the XDG base directory specification.
  static String get dataHome => _dir('XDG_DATA_HOME', '.local/share');
  static String get configHome => _dir('XDG_CONFIG_HOME', '.config');
  static String get cacheHome => _dir('XDG_CACHE_HOME', '.cache');
  static String _dir(String name, String usual) {
    final v = _env[name] ?? '';
    return p.isAbsolute(v) ? v : p.join(home, usual);
  }

  static List<String> get dataDirs => [
        dataHome,
        for (final d in (_env['XDG_DATA_DIRS'] ?? '').isEmpty ? const ['/usr/local/share', '/usr/share'] : _env['XDG_DATA_DIRS']!.split(':'))
          if (p.isAbsolute(d)) d
      ];

  static DBusClient? _system, _session;
  static DBusClient get system => _system ??= DBusClient.system(introspectable: false);
  static DBusClient get session => _session ??= DBusClient.session(introspectable: false);

  static final uid = DynamicLibrary.process().lookupFunction<Uint32 Function(), int Function()>('getuid')();

  /// Where a program is that is started by its name; null if it is not installed.
  static String? which(String program) {
    for (final d in (_env['PATH'] ?? '/usr/bin:/bin').split(':')) {
      if (d.isEmpty) continue;
      final f = p.join(d, program);
      if (FileSystemEntity.isFileSync(f) && FileStat.statSync(f).mode & 0x49 != 0) return f;
    }
    return null;
  }

  /// Whether this person may write there.
  static bool writable(String path) => using((a) => _access(path.toNativeUtf8(allocator: a), 2) == 0);
  static final _access = DynamicLibrary.process().lookupFunction<Int32 Function(Pointer<Utf8>, Int32), int Function(Pointer<Utf8>, int)>('access');

  /// Desktop, Documents and so on, which are named in the person's language.
  static Map<String, String> folders() {
    const names = {
      'XDG_DESKTOP_DIR': ('desktop', 'Desktop'),
      'XDG_DOCUMENTS_DIR': ('documents', 'Documents'),
      'XDG_DOWNLOAD_DIR': ('downloads', 'Downloads'),
      'XDG_PICTURES_DIR': ('pictures', 'Pictures'),
      'XDG_MUSIC_DIR': ('music', 'Music'),
      'XDG_VIDEOS_DIR': ('videos', 'Videos'),
    };
    var set = const <String, String>{};
    try {
      set = parseUserDirs(File(p.join(configHome, 'user-dirs.dirs')).readAsStringSync(), home);
    } on FileSystemException {
      // Never written, as on small desktops.
    }
    return {
      'home': home,
      for (final MapEntry(:key, value: (name, usual)) in names.entries)
        // A folder that was switched off points at the home folder.
        if ((set[key] ?? p.join(home, usual)) case final d when !p.equals(d, home)) name: d
    };
  }

  /// `XDG_DOWNLOAD_DIR="$HOME/ดาวน์โหลด"`
  static Map<String, String> parseUserDirs(String text, String home) => {
        for (final m in RegExp(r'^\s*(XDG_\w+_DIR)="((?:[^"\\]|\\.)*)"', multiLine: true).allMatches(text))
          m[1]!: m[2]!.replaceFirst(RegExp(r'^\$HOME(?=/|$)'), home).replaceAllMapped(RegExp(r'\\(.)'), (x) => x[1]!)
      };
}

/// Something that the system has mounted.
class Mount {
  const Mount(this.path, this.type, this.source, {this.readOnly = false});
  final String path, type, source;
  final bool readOnly;

  static const _network = {'nfs', 'nfs4', 'cifs', 'smb3', 'smbfs', 'ncpfs', 'afs', 'ceph', 'glusterfs', '9p', 'fuse.sshfs', 'fuse.rclone', 'fuse.davfs', 'davfs', 'fuse.glusterfs', 'fuse.s3fs'};
  bool get network => _network.contains(type);

  static bool _under(String path, List<String> dirs) => dirs.any((d) => path == d || path.startsWith('$d/'));

  /// Where desktops and people put drives.
  bool get media => _under(path, const ['/media', '/run/media', '/mnt']) && path != '/mnt' && path != '/media';

  /// Whether it is a place for files of people, not a part of the system.
  bool get shown {
    if (path == '/') return true;
    final disk = source.startsWith('/dev/') || type == 'zfs' || type == 'bcachefs';
    if (!disk && !network) return false;
    if (media) return true;
    return type != 'squashfs' &&
        path != '/home' &&
        !_under(path, const ['/boot', '/efi', '/usr', '/var', '/opt', '/snap', '/nix', '/gnu', '/tmp', '/run', '/proc', '/sys', '/dev', '/etc', '/ostree', '/sysroot', '/root', '/srv', '/lib', '/.snapshots', '/swap', '/app']);
  }

  static List<Mount> all() {
    try {
      return parse(File('/proc/self/mountinfo').readAsStringSync());
    } on FileSystemException {
      return const [Mount('/', '', '')];
    }
  }

  /// See proc_pid_mountinfo(5). Of several at one place, only the last is seen.
  static List<Mount> parse(String text) {
    final out = <String, Mount>{};
    for (final line in text.split('\n')) {
      final halves = line.split(' - ');
      if (halves.length < 2) continue;
      final a = halves[0].split(' '), b = halves[1].split(' ');
      if (a.length < 6 || b.length < 2) continue;
      final path = _plain(a[4]);
      out.remove(path);
      out[path] = Mount(path, b[0], _plain(b[1]), readOnly: a[5].split(',').contains('ro'));
    }
    return out.values.toList();
  }

  /// Spaces and the like are written as \040. The rest is UTF-8 already.
  static String _plain(String s) => s.replaceAllMapped(RegExp(r'\\([0-7]{3})'), (m) => String.fromCharCode(int.parse(m[1]!, radix: 8)));

  /// The one that [path] is on.
  static Mount of(String path, [List<Mount>? mounts]) {
    var best = const Mount('/', '', '');
    for (final m in mounts ?? all()) {
      if ((m.path == '/' || path == m.path || path.startsWith('${m.path}/')) && m.path.length >= best.path.length) best = m;
    }
    return best;
  }
}

/// Free and total bytes there; zeros if it does not say.
(int free, int total) diskSpace(String path) => using((a) {
      // struct statvfs of 64-bit Linux: f_bsize, f_frsize, f_blocks, f_bfree, f_bavail, …
      final s = a<Uint64>(32);
      final r = DynamicLibrary.process()
          .lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Uint64>), int Function(Pointer<Utf8>, Pointer<Uint64>)>('statvfs')(path.toNativeUtf8(allocator: a), s);
      return r == 0 ? (s[4] * s[1], s[2] * s[1]) : (0, 0);
    });
