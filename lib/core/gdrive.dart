import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'cloud_vfs.dart';
import 'vfs.dart';

class _Item {
  const _Item(this.id, this.self, this.type, this.size, this.modified);

  /// The file, and what stands for it in the folder: a shortcut leads elsewhere,
  /// but it is what gets renamed or deleted.
  final String id, self;
  final String type;
  final int size, modified;
  bool get isDir => type == _folder;
  static const _folder = 'application/vnd.google-apps.folder';
}

/// "My Drive" of Google Drive. Google knows files by number only: several in a
/// folder may share a name, and a name may hold a slash. Here every file gets a
/// path of its own.
class GoogleVfs extends CloudVfs {
  GoogleVfs(super.spec);
  static const _api = 'https://www.googleapis.com/drive/v3/files', _upload = 'https://www.googleapis.com/upload/drive/v3/files';
  static const _fields = 'id,name,mimeType,size,modifiedTime,shortcutDetails(targetId,targetMimeType)';

  /// Documents of Google itself have no contents; they are read as Office files.
  static const _office = {
    'application/vnd.google-apps.document': ('docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
    'application/vnd.google-apps.spreadsheet': ('xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
    'application/vnd.google-apps.presentation': ('pptx', 'application/vnd.openxmlformats-officedocument.presentationml.presentation'),
    'application/vnd.google-apps.drawing': ('png', 'image/png'),
  };

  /// What each path stands for, by connection: the workers of a transfer each
  /// have their own object but work in the same folders.
  static final _known = <String, Map<String, _Item>>{};
  Map<String, _Item> get _items => _known.putIfAbsent(spec.id, () => {'': const _Item('root', 'root', _Item._folder, 0, 0)});

  static String _key(String path) => CloudVfs.parts(path).map((s) => '/$s').join();
  static String _up(String key) => key.substring(0, key.lastIndexOf('/'));

  void _forget(String key) => _items.removeWhere((k, _) => k == key && k.isNotEmpty || k.startsWith('$key/'));

  static String _quote(String s) => "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'")}'";

  Future<List<Map<String, dynamic>>> _query(String q) async {
    final out = <Map<String, dynamic>>[];
    String? page;
    do {
      final j = await call('GET', '$_api?${Uri(queryParameters: {
            'q': '$q and trashed = false', 'fields': 'nextPageToken,files($_fields)', 'pageSize': '1000', 'orderBy': 'createdTime', //
            'supportsAllDrives': 'true', 'includeItemsFromAllDrives': 'true', 'pageToken': ?page,
          }).query}');
      out.addAll((j['files'] as List).cast<Map<String, dynamic>>());
      page = j['nextPageToken'] as String?;
    } while (page != null);
    return out;
  }

  static _Item _item(Map<String, dynamic> j) {
    final to = j['shortcutDetails'] as Map<String, dynamic>?;
    return _Item(to?['targetId'] as String? ?? j['id'] as String, j['id'] as String, to?['targetMimeType'] as String? ?? j['mimeType'] as String, int.tryParse('${j['size']}') ?? 0,
        CloudVfs.time(j['modifiedTime']));
  }

  static String _shown(Map<String, dynamic> j, _Item x) {
    var n = (j['name'] as String).replaceAll('/', '\u2215');
    if (n.isEmpty || n == '.' || n == '..') n = '_$n';
    final ext = _office[x.type]?.$1;
    return ext == null || n.toLowerCase().endsWith('.$ext') ? n : '$n.$ext';
  }

  Entry _entry(String path, String name, _Item x) => Entry(path, name, x.isDir, x.size, x.modified, hidden: name.startsWith('.'));

  @override
  Future<String> account() async =>
      '${((await call('GET', 'https://www.googleapis.com/drive/v3/about?fields=user(emailAddress)'))['user'] as Map<String, dynamic>?)?['emailAddress'] ?? ''}';

  @override
  Future<List<Entry>> list(String path) async {
    final key = _key(path), dir = await _find(key);
    if (dir == null) throw VfsException('Not found', permanent: true);
    final List<Map<String, dynamic>> files;
    try {
      files = await _query('${_quote(dir.id)} in parents');
    } on CloudException catch (e) {
      if (e.status == 404) _forget(key);
      rethrow;
    }
    final out = <Entry>[], now = <String, _Item>{};
    for (final j in files) {
      final x = _item(j), name = _shown(j, x);
      // Forms, sites and maps cannot be read as files at all.
      if (!x.isDir && x.type.startsWith('application/vnd.google-apps.') && !_office.containsKey(x.type)) continue;
      final dot = x.isDir ? -1 : name.lastIndexOf('.');
      var n = name;
      for (var i = 2; now.containsKey('$key/$n'); i++) {
        n = dot > 0 ? '${name.substring(0, dot)} ($i)${name.substring(dot)}' : '$name ($i)';
      }
      now['$key/$n'] = x;
      out.add(_entry(join(path.isEmpty ? '/' : path, n), n, x));
    }
    // What is gone or another file now must not be found under its old number.
    final gone = [for (final k in _items.keys) if (k.isNotEmpty && _up(k) == key && now[k]?.self != _items[k]!.self) k];
    gone.forEach(_forget);
    _items.addAll(now);
    return out;
  }

  /// A name that Google may not have as it is shown here.
  static final _changed = RegExp(r'\u2215| \(\d+\)(\.[^.]*)?$|\.(docx|xlsx|pptx|png)$|^_\.{0,2}$', caseSensitive: false);

  Future<_Item?> _find(String key) async {
    final got = _items[key];
    if (got != null) return got;
    final dir = await _find(_up(key));
    if (dir == null || !dir.isDir) return null;
    final name = key.substring(key.lastIndexOf('/') + 1);
    if (_changed.hasMatch(name)) {
      await list(_up(key));
      return _items[key];
    }
    for (final j in await _query('${_quote(dir.id)} in parents and name = ${_quote(name)}')) {
      final x = _item(j);
      // Google finds names in any case.
      if (_shown(j, x) == name) return _items[key] = x;
    }
    return null;
  }

  Future<_Item> _need(String path) async => await _find(_key(path)) ?? (throw VfsException('Not found', permanent: true));

  /// Whatever was moved or deleted elsewhere is looked for once more.
  Future<T> _on<T>(String path, Future<T> Function(_Item) f) async {
    final known = _items.containsKey(_key(path));
    try {
      return await f(await _need(path));
    } on CloudException catch (e) {
      if (e.status != 404) rethrow;
      _forget(_key(path));
      if (!known) rethrow;
      return f(await _need(path));
    }
  }

  @override
  Future<Entry?> stat(String path) async {
    final key = _key(path);
    if (key.isEmpty) return const Entry('/', '/', true, 0, 0);
    // Asked before something is replaced or found missing, so not from memory.
    if (!_changed.hasMatch(CloudVfs.nameOf(path))) _items.remove(key);
    final x = await _find(key);
    return x == null ? null : _entry(path, CloudVfs.nameOf(path), x);
  }

  @override
  Future<int?> sizeOf(Entry e) async => _office.containsKey((await _find(_key(e.path)))?.type) ? null : e.size;

  @override
  Stream<List<int>> read(String path, {int start = 0}) async* {
    yield* await _on(path, (x) async {
      final as = _office[x.type]?.$2;
      final url = as == null ? '$_api/${x.id}?alt=media&supportsAllDrives=true' : '$_api/${x.id}/export?mimeType=${Uri.encodeQueryComponent(as)}';
      return CloudVfs.rest(await ask('GET', url, headers: {if (start > 0) 'range': 'bytes=$start-'}, also: {if (start > 0) 416}), start);
    });
  }

  @override
  Future<void> write(String path, Stream<List<int>> data, {int start = 0, int? length}) async {
    final key = _key(path), old = await _find(key);
    if (old != null && (old.isDir || _office.containsKey(old.type))) throw VfsException('This cannot be replaced by a file', permanent: true);
    final about = old != null ? const <String, Object?>{} : {'name': CloudVfs.nameOf(path), 'parents': [(await _need(_up(key))).id]};
    final verb = old != null ? 'PATCH' : 'POST', at0 = old != null ? '$_upload/${old.id}' : _upload;
    String url(String how) => '$at0?uploadType=$how&supportsAllDrives=true&fields=$_fields';
    String? to;
    var at = 0;
    await for (final (Uint8List b, last) in CloudVfs.pieces(data, CloudVfs.piece)) {
      if (to == null && last && b.length <= 5 * 1000 * 1000) {
        const cut = 'ingun-7d1f0c2e9b';
        final body = BytesBuilder(copy: false)
          ..add(utf8.encode('--$cut\r\ncontent-type: application/json; charset=utf-8\r\n\r\n${jsonEncode(about)}\r\n--$cut\r\ncontent-type: application/octet-stream\r\n\r\n'))
          ..add(b)
          ..add(utf8.encode('\r\n--$cut--'));
        _items[key] = _item(await super.data(await ask(verb, url('multipart'), bytes: body.takeBytes(), headers: {'content-type': 'multipart/related; boundary=$cut'})));
        return;
      }
      if (to == null) {
        final r = await ask(verb, url('resumable'), json: about, headers: {'x-upload-content-type': 'application/octet-stream'});
        to = r.headers.value('location');
        await r.drain<void>();
        if (to == null) throw VfsException('Google Drive gave no address to send to');
      }
      final range = b.isEmpty ? 'bytes */$at' : 'bytes $at-${at + b.length - 1}/${last ? at + b.length : '*'}';
      final r = await ask('PUT', to, bytes: b, headers: {'content-range': range, 'content-type': 'application/octet-stream'}, also: const {308});
      at += b.length;
      if (last) {
        if (r.statusCode == 308) throw VfsException('Google Drive did not take the whole file');
        _items[key] = _item(await super.data(r));
      } else {
        await r.drain<void>();
        // It may keep less than it was sent.
        if (r.statusCode == 308 && r.headers.value('range') != 'bytes=0-${at - 1}') throw VfsException('Google Drive lost a part of the file');
      }
    }
  }

  @override
  Future<void> mkdir(String path) async {
    final key = _key(path);
    if ((await _find(key))?.isDir ?? false) return;
    final dir = await _need(_up(key));
    _items[key] = _item(await call('POST', '$_api?supportsAllDrives=true&fields=$_fields', json: {'name': CloudVfs.nameOf(path), 'mimeType': _Item._folder, 'parents': [dir.id]}));
  }

  @override
  Future<void> rename(String from, String to) async {
    final a = _key(from), b = _key(to);
    final x = await _need(from);
    // The ending that this app added to a Google document stays out of its name.
    var name = CloudVfs.nameOf(to);
    final ext = _office[x.type]?.$1;
    if (ext != null && name.toLowerCase().endsWith('.$ext')) name = name.substring(0, name.length - ext.length - 1);
    final q = {'supportsAllDrives': 'true', 'fields': _fields};
    if (_up(a) != _up(b)) {
      q['addParents'] = (await _need(_up(b))).id;
      q['removeParents'] = (await _need(_up(a))).id;
    }
    await call('PATCH', '$_api/${x.self}?${Uri(queryParameters: q).query}', json: {'name': name});
    _forget(a);
    _items[b] = x;
  }

  /// Goes to the trash of the drive.
  @override
  Future<void> delete(Entry e) async {
    final key = _key(e.path);
    await _on(e.path, (x) async => call('PATCH', '$_api/${x.self}?supportsAllDrives=true&fields=id', json: {'trashed': true}));
    _forget(key);
  }
}
