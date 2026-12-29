import 'dart:async';
import 'dart:io';

import 'dav.dart';
import 'dropbox.dart';
import 'ftp.dart';
import 'gdrive.dart';
import 'local_fs.dart';
import 'onedrive.dart';
import 'peer.dart';
import 'smb.dart';

/// One file or folder, whatever storage it lives on.
class Entry {
  const Entry(this.path, this.name, this.isDir, this.size, this.modified, {this.hidden = false});
  final String path;
  final String name;
  final bool isDir;
  final int size;

  /// Milliseconds since the epoch, 0 when unknown.
  final int modified;
  final bool hidden;

  String get ext {
    if (isDir) return '';
    final i = name.lastIndexOf('.');
    return i <= 0 ? '' : name.substring(i + 1).toLowerCase();
  }
}

class VfsException implements Exception {
  VfsException(this.message, {this.permanent = false});
  final String message;

  /// A retry cannot help (wrong password, no permission, file missing).
  final bool permanent;
  @override
  String toString() => message;
}

/// Everything the app needs from a storage. Implementations must stream:
/// file contents never sit in memory as a whole.
abstract class Vfs {
  Future<List<Entry>> list(String path);
  Future<Entry?> stat(String path);
  Stream<List<int>> read(String path, {int start = 0});

  /// Writes [data] to [path]. With [start] > 0 the data continues a file
  /// that already holds [start] bytes.
  Future<void> write(String path, Stream<List<int>> data, {int start = 0, int? length});
  Future<void> mkdir(String path);
  Future<void> rename(String from, String to);
  Future<void> delete(Entry e);
  Future<void> close() async {}

  bool get canResume => true;

  /// How many bytes [read] gives; null where nobody knows before the end.
  Future<int?> sizeOf(Entry e) async => e.size;

  String join(String dir, String name) => dir.endsWith('/') ? '$dir$name' : '$dir/$name';
  String parent(String path) {
    final i = path.lastIndexOf('/');
    return i <= 0 ? '/' : path.substring(0, i);
  }

  static Vfs open(ConnSpec? spec) {
    if (spec == null) return LocalVfs();
    return switch (spec.kind) {
      ConnKind.ftp => FtpVfs(spec),
      ConnKind.smb => SmbVfs(spec),
      ConnKind.peer => PeerVfs(spec),
      ConnKind.dav => DavVfs(spec),
      ConnKind.google => GoogleVfs(spec),
      ConnKind.onedrive => OneDriveVfs(spec),
      ConnKind.dropbox => DropboxVfs(spec),
    };
  }
}

enum ConnKind {
  ftp,
  smb,
  peer,
  dav,
  google,
  onedrive,
  dropbox;

  /// People sign in at the website of the service. The password of the
  /// connection is then the key that the service gave to the app.
  bool get signsIn => this == google || this == onedrive || this == dropbox;
  bool get cloud => this == dav || signsIn;
}

enum ProxyKind { none, socks5, http }

enum TlsMode { none, explicit, implicit }

/// A saved connection. Plain data, so it can cross into the transfer isolate.
class ConnSpec {
  ConnSpec({
    required this.id,
    required this.kind,
    this.name = '',
    this.host = '',
    int? port,
    this.user = '',
    this.password = '',
    this.domain = '',
    this.startPath = '/',
    this.base = '',
    this.tls = TlsMode.none,
    this.allowBadCert = false,
    this.oldServer = false,
    this.proxy = ProxyKind.none,
    this.proxyHost = '',
    this.proxyPort = 1080,
    this.proxyUser = '',
    this.proxyPassword = '',
    this.interfaceName = '',
    this.fingerprint = '',
  }) : port = port ?? defaultPort(kind);

  final String id;
  ConnKind kind;
  String name, host, user, password, domain, startPath;

  /// WebDAV: the folder on the server that all paths start from, such as
  /// /remote.php/webdav.
  String base;
  int port;
  TlsMode tls;
  bool allowBadCert;

  /// SMB: also accept SMB 1 and connections without signatures.
  bool oldServer;
  ProxyKind proxy;
  String proxyHost, proxyUser, proxyPassword;
  int proxyPort;

  /// Network adapter to send through (for example a VPN); empty = system choice.
  String interfaceName;

  /// CloudShare: the certificate the other device must show. Not saved.
  final String fingerprint;

  String get label => name.isNotEmpty ? name : host;

  static int defaultPort(ConnKind k) =>
      switch (k) { ConnKind.ftp => 21, ConnKind.smb => 445, ConnKind.peer => 42042, _ => 443 };

  /// Secrets are left out; the caller stores them encrypted.
  Map<String, Object?> toJson() => {
        'id': id, 'kind': kind.name, 'name': name, 'host': host, 'port': port, 'user': user,
        'domain': domain, 'startPath': startPath, 'base': base, 'tls': tls.name, 'allowBadCert': allowBadCert, 'oldServer': oldServer,
        'proxy': proxy.name, 'proxyHost': proxyHost, 'proxyPort': proxyPort, 'proxyUser': proxyUser,
        'interface': interfaceName,
      };

  static ConnSpec fromJson(Map<String, dynamic> j) => ConnSpec(
        id: j['id'] as String,
        kind: ConnKind.values.byName(j['kind'] as String),
        name: j['name'] as String? ?? '',
        host: j['host'] as String? ?? '',
        port: j['port'] as int?,
        user: j['user'] as String? ?? '',
        domain: j['domain'] as String? ?? '',
        startPath: j['startPath'] as String? ?? '/',
        base: j['base'] as String? ?? '',
        tls: TlsMode.values.byName(j['tls'] as String? ?? 'none'),
        allowBadCert: j['allowBadCert'] as bool? ?? false,
        oldServer: j['oldServer'] as bool? ?? false,
        proxy: ProxyKind.values.byName(j['proxy'] as String? ?? 'none'),
        proxyHost: j['proxyHost'] as String? ?? '',
        proxyPort: j['proxyPort'] as int? ?? 1080,
        proxyUser: j['proxyUser'] as String? ?? '',
        interfaceName: j['interface'] as String? ?? '',
      );
}

/// Whether local names that differ only in case mean the same file.
final bool caseless = Platform.isWindows || Platform.isMacOS;

/// Turns low level errors into something short enough to show.
String describeError(Object e) {
  if (e is VfsException) return e.message;
  if (e is FileSystemException) return '${e.osError?.message ?? e.message}${e.path == null ? '' : ' (${e.path})'}';
  if (e is SocketException) return e.osError?.message ?? e.message;
  if (e is TimeoutException) return 'Timed out';
  return e.toString();
}
