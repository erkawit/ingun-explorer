import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// The folder of a cloud drive whose own program is on this device. The program
/// signs in and keeps the files in step, so the folder opens like any other.
class CloudFolder {
  const CloudFolder(this.service, this.path, [this.account = '']);
  final String service, path;

  /// Tells several of one service apart.
  final String account;
  String get label => account.isEmpty ? service : '$service ($account)';
}

/// A cloud drive that is reached over WebDAV, and where.
class CloudService {
  const CloudService(this.name, this.address);
  final String name, address;
}

/// Addresses as the services publish them.
const cloudServices = [
  CloudService('Nextcloud', ''),
  CloudService('ownCloud', ''),
  CloudService('Koofr', 'https://app.koofr.net/dav/Koofr'),
  CloudService('pCloud (US)', 'https://webdav.pcloud.com'),
  CloudService('pCloud (EU)', 'https://ewebdav.pcloud.com'),
  CloudService('Yandex Disk', 'https://webdav.yandex.com'),
  CloudService('kDrive', 'https://connect.drive.infomaniak.com'),
  CloudService('HiDrive (Strato)', 'https://webdav.hidrive.strato.com'),
  CloudService('HiDrive (IONOS)', 'https://webdav.hidrive.ionos.com'),
  CloudService('Fastmail', 'https://myfiles.fastmail.com'),
];

/// Finds them from the notes that their programs keep. [drives] are the paths
/// and labels of the drives; [registry] reads a text from the Windows registry.
List<CloudFolder> findClouds({
  required String system,
  required Map<String, String> env,
  Iterable<(String, String)> drives = const [],
  String? Function(String key, String value)? registry,
}) {
  final out = <CloudFolder>[];
  final windows = system == 'windows', mac = system == 'macos';
  final home = env[windows ? 'USERPROFILE' : 'HOME'] ?? '';
  if (home.isEmpty || !(windows || mac || system == 'linux')) return out;

  void add(String service, String? path, [String account = '']) {
    if (path == null || path.isEmpty || !p.isAbsolute(path) || out.any((x) => p.equals(x.path, path))) return;
    try {
      if (Directory(path).existsSync()) out.add(CloudFolder(service, path, account));
    } catch (_) {}
  }

  String? read(String path) {
    try {
      final f = File(path);
      return f.existsSync() ? utf8.decode(f.readAsBytesSync(), allowMalformed: true) : null;
    } on FileSystemException {
      return null;
    }
  }

  if (windows) {
    // Its drive holds "My Drive" and "Shared drives", in the person's language.
    for (final (path, label) in drives) {
      if (label.contains('Google Drive')) add('Google Drive', path);
    }
    String? one(String account, String value) => registry?.call('Software\\Microsoft\\OneDrive\\Accounts\\$account', value);
    add('OneDrive', one('Personal', 'UserFolder') ?? env['OneDriveConsumer']);
    for (var i = 1; i <= 9; i++) {
      add('OneDrive', one('Business$i', 'UserFolder'), one('Business$i', 'DisplayName') ?? '');
    }
    add('OneDrive', env['OneDriveCommercial']);
    add('iCloud Drive', p.join(home, 'iCloudDrive'));
    add('Box', p.join(home, 'Box'));
  }
  if (mac) {
    // Each program that uses Apple's way has a folder here, "Service-Account".
    // Looking inside would make macOS ask for permission, so only names are read.
    final names = <String>[];
    try {
      for (final d in Directory(p.join(home, 'Library', 'CloudStorage')).listSync(followLinks: false)) {
        if (d is Directory) names.add(p.basename(d.path));
      }
    } on FileSystemException {
      // None is installed.
    }
    for (final n in names..sort()) {
      if (n.startsWith('.')) continue;
      final cut = n.indexOf('-');
      final service = cut < 0 ? n : n.substring(0, cut), account = cut < 0 ? '' : n.substring(cut + 1);
      add(service == 'GoogleDrive' ? 'Google Drive' : service, p.join(home, 'Library', 'CloudStorage', n), account == service || account == 'Personal' ? '' : account);
    }
    add('iCloud Drive', p.join(home, 'Library', 'Mobile Documents', 'com~apple~CloudDocs'));
  }

  for (final dir in windows ? [env['APPDATA'], env['LOCALAPPDATA']] : [home]) {
    if (dir == null) continue;
    final text = read(p.join(dir, windows ? 'Dropbox' : '.dropbox', 'info.json'));
    if (text == null) continue;
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      for (final (kind, account) in [('personal', ''), ('business', 'Business')]) {
        // A Mac lists the same folder above, under another path.
        if (j[kind] case {'path': final String path} when !mac || !out.any((x) => x.service == 'Dropbox')) add('Dropbox', path, account);
      }
    } on FormatException {
      // Being written, or of a later version.
    }
  }

  final cfg = read(switch (system) {
    'windows' => p.join(env['APPDATA'] ?? home, 'Nextcloud', 'nextcloud.cfg'),
    'macos' => p.join(home, 'Library', 'Preferences', 'Nextcloud', 'nextcloud.cfg'),
    _ => p.join(env['XDG_CONFIG_HOME'] ?? p.join(home, '.config'), 'Nextcloud', 'nextcloud.cfg'),
  });
  for (final m in RegExp(r'^\d+\\Folders\w*\\\d+\\localPath=(.*?)/?\r?$', multiLine: true).allMatches(cfg ?? '')) {
    final path = _unescape(m[1]!);
    add('Nextcloud', path, p.basename(path) == 'Nextcloud' ? '' : p.basename(path));
  }
  return out;
}

/// Qt writes letters beyond ASCII as \x and their number.
String _unescape(String s) {
  final t = s.length > 1 && s.startsWith('"') && s.endsWith('"') ? s.substring(1, s.length - 1) : s;
  return t.replaceAllMapped(RegExp(r'\\x([0-9a-fA-F]{1,4})|\\(.)'), (m) => m[1] != null ? String.fromCharCode(int.parse(m[1]!, radix: 16)) : m[2]!);
}
