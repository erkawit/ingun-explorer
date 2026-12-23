import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:smb_connect/smb_connect.dart';

import 'net.dart';
import 'vfs.dart';

/// Windows shares and NAS boxes, up to SMB 2.1. Paths look like /share/folder.
class SmbVfs extends Vfs {
  SmbVfs(this.spec) : _dialer = Dialer(spec);
  final ConnSpec spec;
  final Dialer _dialer;
  Future<SmbConnect>? _pending;

  Future<SmbConnect> get _c => _pending ??= _open().catchError((Object e) {
        _pending = null;
        throw e;
      });

  Future<SmbConnect> _open() async {
    // Ask the proxy directly first so its error reaches the person.
    if (spec.proxy != ProxyKind.none) (await _dialer.connect(spec.host, spec.port)).destroy();
    final (host, port) = await _dialer.endpoint(spec.host, spec.port);
    try {
      return await SmbConnect.connectAuth(
        host: host,
        port: port,
        sourceAddress: spec.proxy == ProxyKind.none ? await sourceAddress(spec) : null,
        username: spec.user.isEmpty ? 'guest' : spec.user,
        password: spec.password,
        domain: spec.domain,
        // Signatures stop others on the network from changing files on the way.
        // A guest has no key to sign with.
        requireSigning: spec.user.isNotEmpty && !spec.oldServer,
        allowSmb1: spec.oldServer,
        onDisconnect: (_) => _pending = null,
      ).timeout(const Duration(seconds: 25));
    } on SocketException {
      rethrow;
    } on TimeoutException {
      rethrow;
    } catch (e) {
      if (e is SmbConnectException && !spec.oldServer && e.message.contains('SMB2')) {
        throw VfsException('This server is very old (SMB 1). Allow old servers in the settings of this connection', permanent: true);
      }
      throw VfsException('SMB sign-in failed: $e', permanent: true);
    }
  }

  Entry _entry(SmbFile f) => Entry(f.path, f.name, f.isDirectory(), f.isDirectory() ? 0 : f.size, f.lastModified,
      hidden: f.isHidden() || f.name.startsWith('.'));

  /// The shares that hold files; printers and pipes are left out.
  static Future<List<MsrpcShareInfo1>> _disks(SmbConnect c) async => [
        for (final s in await c.shares())
          if (s.type & 0xFFFF == 0 && !s.netName.contains('/') && s.netName.isNotEmpty) s
      ];

  /// The same with what the server's owner wrote about each.
  Future<List<(String name, String remark)>> disks() async =>
      [for (final s in await _disks(await _c)) (s.netName, s.remark?.trim() ?? '')];

  /// Whether this sign-in may look into a share. Asks for one unlikely name, so
  /// that a large folder is not sent for the answer.
  Future<bool> opens(String path) async {
    try {
      final c = await _c;
      await c.listFiles(await c.file('$path/'), 'ingun-explorer-probe');
      return true;
    } on SocketException {
      rethrow;
    } on TimeoutException {
      rethrow;
    } catch (_) {
      return false;
    }
  }

  static bool _isShare(String path) => path.split('/').where((s) => s.isNotEmpty).length < 2;

  @override
  Future<List<Entry>> list(String path) async {
    final c = await _c;
    if (path == '/' || path.isEmpty) {
      return [
        for (final s in await _disks(c)) Entry('/${s.netName}', s.netName, true, 0, 0, hidden: s.netName.endsWith(r'$')),
      ];
    }
    final f = await c.file(path.endsWith('/') ? path : '$path/');
    return [for (final e in await c.listFiles(f)) _entry(e)];
  }

  @override
  Future<Entry?> stat(String path) async {
    if (_isShare(path)) return Entry(path, path.replaceAll('/', ''), true, 0, 0);
    final f = await (await _c).file(path);
    return f.isExists ? _entry(f) : null;
  }

  @override
  Stream<List<int>> read(String path, {int start = 0}) async* {
    final c = await _c;
    final f = await c.file(path);
    if (!f.isExists) throw VfsException('File not found: $path', permanent: true);
    if (f.size <= start) return;
    final r = await c.open(f);
    try {
      await r.setPosition(start);
      var left = f.size - start;
      while (left > 0) {
        final n = left < 65535 ? left : 65535;
        final b = await r.read(n);
        left -= b.length;
        yield b;
      }
    } finally {
      await r.close();
    }
  }

  @override
  Future<void> write(String path, Stream<List<int>> data, {int start = 0, int? length}) async {
    final c = await _c;
    final f = await c.createFile(path);
    final w = await c.open(f, mode: FileMode.write);
    const max = 65000;
    var pos = 0;
    try {
      await for (final d in data) {
        final b = d is Uint8List ? d : Uint8List.fromList(d);
        for (var i = 0; i < b.length; i += max) {
          final n = b.length - i < max ? b.length - i : max;
          await w.setPosition(pos);
          await w.writeFrom(Uint8List.sublistView(b, i, i + n));
          pos += n;
        }
      }
    } finally {
      await w.close();
    }
  }

  @override
  bool get canResume => false;

  @override
  Future<void> mkdir(String path) async {
    if (_isShare(path)) return;
    final c = await _c;
    if ((await c.file(path)).isExists) return;
    await c.createFolder(path);
  }

  @override
  Future<void> rename(String from, String to) async {
    final c = await _c;
    await c.rename(await c.file(from), to);
  }

  @override
  Future<void> delete(Entry e) async {
    if (e.isDir) {
      for (final k in await list(e.path)) {
        await delete(k);
      }
    }
    final c = await _c;
    await c.delete(await c.file(e.path));
  }

  @override
  Future<void> close() async {
    final c = _pending;
    _pending = null;
    try {
      await (await c)?.close().timeout(const Duration(seconds: 3));
    } catch (_) {}
    _dialer.close();
  }
}
