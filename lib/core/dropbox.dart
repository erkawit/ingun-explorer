import 'dart:async';
import 'dart:convert';

import 'cloud_vfs.dart';
import 'vfs.dart';

class DropboxVfs extends CloudVfs {
  DropboxVfs(super.spec);
  static const _api = 'https://api.dropboxapi.com/2', _content = 'https://content.dropboxapi.com/2';

  /// The top has no name.
  static String _p(String path) => CloudVfs.parts(path).map((s) => '/$s').join();

  Future<Map<String, dynamic>> _do(String what, Object? args) => call('POST', '$_api/$what', json: args);

  /// Headers take plain letters only.
  static String _arg(Object j) =>
      jsonEncode(j).replaceAllMapped(RegExp(r'[^\x20-\x7e]'), (m) => m[0]!.codeUnits.map((c) => '\\u${c.toRadixString(16).padLeft(4, '0')}').join());

  static Entry _entry(String path, Map<String, dynamic> j) {
    final name = j['name'] as String, dir = j['.tag'] == 'folder';
    return Entry(path, name, dir, dir ? 0 : (j['size'] as num? ?? 0).toInt(), CloudVfs.time(j['client_modified']), hidden: name.startsWith('.'));
  }

  @override
  Future<String> account() async => '${(await data(await ask('POST', '$_api/users/get_current_account')))['email'] ?? ''}';

  @override
  Future<List<Entry>> list(String path) async {
    final out = <Entry>[];
    var j = await _do('files/list_folder', {'path': _p(path), 'limit': 2000});
    while (true) {
      for (final x in (j['entries'] as List).cast<Map<String, dynamic>>()) {
        if (x['.tag'] != 'deleted') out.add(_entry(join(path.isEmpty ? '/' : path, x['name'] as String), x));
      }
      if (j['has_more'] != true) return out;
      j = await _do('files/list_folder/continue', {'cursor': j['cursor']});
    }
  }

  @override
  Future<Entry?> stat(String path) async {
    if (_p(path).isEmpty) return const Entry('/', '/', true, 0, 0);
    try {
      return _entry(path, await _do('files/get_metadata', {'path': _p(path)}));
    } on CloudException catch (e) {
      if (e.reason.startsWith('path/not_found')) return null;
      rethrow;
    }
  }

  @override
  Stream<List<int>> read(String path, {int start = 0}) async* {
    final headers = {'dropbox-api-arg': _arg({'path': _p(path)}), if (start > 0) 'range': 'bytes=$start-'};
    yield* CloudVfs.rest(await ask('POST', '$_content/files/download', headers: headers, also: {if (start > 0) 416}), start);
  }

  @override
  Future<void> write(String path, Stream<List<int>> data, {int start = 0, int? length}) async {
    final to = {'path': _p(path), 'mode': 'overwrite', 'mute': true};
    Future<Map<String, dynamic>> send(String what, Object arg, List<int> b) async => super
        .data(await ask('POST', '$_content/files/$what', bytes: b, headers: {'dropbox-api-arg': _arg(arg), 'content-type': 'application/octet-stream'}));
    String? id;
    var at = 0;
    await for (final (b, last) in CloudVfs.pieces(data, CloudVfs.piece)) {
      if (id == null && last) {
        await send('upload', to, b);
        return;
      }
      final where = {'session_id': id, 'offset': at};
      if (id == null) {
        id = (await send('upload_session/start', const {'close': false}, b))['session_id'] as String;
      } else {
        await (last ? send('upload_session/finish', {'cursor': where, 'commit': to}, b) : send('upload_session/append_v2', {'cursor': where}, b));
      }
      at += b.length;
    }
  }

  @override
  Future<void> mkdir(String path) async {
    if (_p(path).isEmpty) return;
    try {
      await _do('files/create_folder_v2', {'path': _p(path)});
    } on CloudException catch (e) {
      if (!e.reason.startsWith('path/conflict/folder')) rethrow;
    }
  }

  @override
  Future<void> rename(String from, String to) => _do('files/move_v2', {'from_path': _p(from), 'to_path': _p(to)});

  /// The service keeps it for a while.
  @override
  Future<void> delete(Entry e) => _do('files/delete_v2', {'path': _p(e.path)});
}
