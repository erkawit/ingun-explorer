import 'dart:async';
import 'dart:typed_data';

import 'cloud_vfs.dart';
import 'vfs.dart';

/// OneDrive, personal or of an organisation, through Microsoft Graph.
class OneDriveVfs extends CloudVfs {
  OneDriveVfs(super.spec);
  static const _me = 'https://graph.microsoft.com/v1.0/me/drive';
  static const _fields = r'$select=name,size,folder,file,lastModifiedDateTime';

  /// The address of an item, or of something about it.
  static String _at(String path, [String what = '']) {
    final p = CloudVfs.parts(path);
    if (p.isEmpty) return '$_me/root${what.isEmpty ? '' : '/$what'}';
    return '$_me/root:/${p.map(Uri.encodeComponent).join('/')}${what.isEmpty ? '' : ':/$what'}';
  }

  static Entry? _entry(String path, Map<String, dynamic> j) {
    final name = j['name'] as String, dir = j['folder'] != null;
    // Notebooks are neither; they open in OneNote only.
    if (!dir && j['file'] == null) return null;
    return Entry(path, name, dir, dir ? 0 : (j['size'] as num? ?? 0).toInt(), CloudVfs.time(j['lastModifiedDateTime']), hidden: name.startsWith('.'));
  }

  @override
  Future<String> account() async {
    final o = (await call('GET', '$_me?\$select=owner'))['owner'] as Map<String, dynamic>?;
    final u = o?['user'] as Map<String, dynamic>?;
    return '${u?['email'] ?? u?['displayName'] ?? ''}';
  }

  @override
  Future<List<Entry>> list(String path) async {
    final out = <Entry>[];
    String? next = '${_at(path, 'children')}?\$top=1000&$_fields';
    while (next != null) {
      final j = await call('GET', next);
      for (final x in (j['value'] as List).cast<Map<String, dynamic>>()) {
        final e = _entry(join(path.isEmpty ? '/' : path, x['name'] as String), x);
        if (e != null) out.add(e);
      }
      next = j['@odata.nextLink'] as String?;
    }
    return out;
  }

  @override
  Future<Entry?> stat(String path) async {
    if (CloudVfs.parts(path).isEmpty) return const Entry('/', '/', true, 0, 0);
    try {
      return _entry(path, await call('GET', '${_at(path)}?$_fields'));
    } on CloudException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  @override
  Stream<List<int>> read(String path, {int start = 0}) async* {
    yield* CloudVfs.rest(await ask('GET', _at(path, 'content'), headers: {if (start > 0) 'range': 'bytes=$start-'}, also: {if (start > 0) 416}), start);
  }

  @override
  Future<void> write(String path, Stream<List<int>> data, {int start = 0, int? length}) async {
    String? to;
    var at = 0;
    try {
      await for (final (Uint8List b, last) in CloudVfs.pieces(data, CloudVfs.piece)) {
        if (at == 0 && last) {
          await (await ask('PUT', _at(path, 'content'), bytes: b, headers: {'content-type': 'application/octet-stream'})).drain<void>();
          return;
        }
        if (length == null) throw VfsException('The size of a large file must be known', permanent: true);
        to ??= (await call('POST', _at(path, 'createUploadSession'), json: {
          'item': {'@microsoft.graph.conflictBehavior': 'replace'}
        }))['uploadUrl'] as String;
        if (b.isNotEmpty) await (await ask('PUT', to, bare: true, bytes: b, headers: {'content-range': 'bytes $at-${at + b.length - 1}/$length'})).drain<void>();
        at += b.length;
        if (last) to = null;
      }
    } finally {
      // What was sent of an interrupted file would take up space for days.
      if (to != null) unawaited(ask('DELETE', to, bare: true).then((r) => r.drain<void>()).catchError((_) {}));
    }
  }

  @override
  Future<void> mkdir(String path) async {
    if (CloudVfs.parts(path).isEmpty) return;
    try {
      await call('POST', _at(parent(path), 'children'), json: {'name': CloudVfs.nameOf(path), 'folder': <String, Object?>{}, '@microsoft.graph.conflictBehavior': 'fail'});
    } on CloudException catch (e) {
      if (e.status != 409 || !((await stat(path))?.isDir ?? false)) rethrow;
    }
  }

  @override
  Future<void> rename(String from, String to) async {
    final dir = parent(to);
    await call('PATCH', _at(from), json: {
      'name': CloudVfs.nameOf(to),
      if (dir != parent(from)) 'parentReference': {'id': (await call('GET', '${_at(dir)}?\$select=id'))['id']},
    });
  }

  /// The service keeps it in its recycle bin.
  @override
  Future<void> delete(Entry e) async => (await ask('DELETE', _at(e.path))).drain<void>();
}
