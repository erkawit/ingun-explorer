import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'core/linux/package_kind.dart';
import 'core/linux/system.dart';
import 'core/native.dart';
import 'core/update.dart';

/// Looks for new versions of the app, fetches them, and keeps a fetched one
/// until it is installed.
class Updates extends ChangeNotifier {
  Directory? _dir;
  late Version current;
  late String Function() _lang;
  UpdateSource _source = UpdateSource();

  /// File of a release for this system; null = this app cannot update itself.
  String? file;
  bool get supported => _dir != null && file != null;

  /// Looks by itself, now and then.
  bool auto = true;

  /// The newest version found, until it is in use.
  Update? found;

  /// The one that lies on this device, ready to install.
  Update? ready;

  /// The version that this start of the app brought; for one message.
  Version? arrived;

  Version? _shown;
  DateTime _checked = DateTime(2000);
  bool checking = false, failed = false, damaged = false;

  /// A check since the app was opened found out what is newest.
  bool checkedNow = false;

  /// Bytes fetched so far; null = not downloading.
  int? bytes;
  bool _cancel = false;
  bool get downloading => bytes != null;
  double get part => found == null || found!.size == 0 ? 0 : (bytes ?? 0) / found!.size;

  /// What the button leads to: a version to fetch, or one to install.
  Update? get news => found ?? ready;
  bool get isReady => ready != null && (found == null || found!.version == ready!.version);

  File get _state => File(p.join(_dir!.path, 'state.json'));
  String get readyPath => p.join(_dir!.path, ready!.version.tag, ready!.file);

  /// Reads what an earlier start left. [from] stands in for GitHub in tests.
  Future<void> start(String dataDir, Version now, String Function() lang, {String? file, String? from}) async {
    _dir = Directory(p.join(dataDir, 'updates'));
    current = now;
    _lang = lang;
    this.file = file ?? updateFile;
    var j = const <String, dynamic>{};
    try {
      j = jsonDecode(await _state.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      // The first start.
    }
    auto = j['auto'] != false;
    _shown = Version.parse('${j['shown']}');
    _checked = DateTime.fromMillisecondsSinceEpoch(j['checked'] as int? ?? 0);
    found = Update.of(j['found']);
    ready = Update.of(j['ready']);
    // Our own checks of the app stand in for GitHub, or switch this off.
    from ??= Platform.environment['INGUN_UPDATES'] ?? j['source'] as String?;
    if (from == 'off') {
      this.file = null;
    } else if (from != null) {
      _from = from;
      _source = UpdateSource(base: from);
    }
    if (found != null && (!(found!.version > current) || found!.file != this.file)) found = null;
    if (ready != null && (!(ready!.version > current) || ready!.file != this.file || !File(readyPath).existsSync())) {
      if (ready!.version == current) arrived = current;
      ready = null;
    }
    if (j['image'] case final String at when Platform.isMacOS) {
      // The disk image of the last update. Its installer closes in a moment.
      Timer(const Duration(seconds: 6), () => unawaited(Process.run('/usr/bin/hdiutil', ['detach', at, '-quiet'])));
    }
    await _tidy();
    await _save();
    notifyListeners();
  }

  String? _from;

  /// Mac: where the disk image with the installer is open.
  String? _image;

  /// Removes installers that are no longer needed, and halves of downloads.
  Future<void> _tidy() async {
    try {
      if (!_dir!.existsSync()) return;
      await for (final e in _dir!.list()) {
        if (e is! Directory || p.basename(e.path) == ready?.version.tag) continue;
        // Another window may be fetching it just now.
        final parts = e.listSync().whereType<File>().where((f) => f.path.endsWith('.part'));
        if (parts.any((f) => DateTime.now().difference(f.lastModifiedSync()).inHours < 1)) continue;
        await e.delete(recursive: true);
      }
    } on FileSystemException {
      // Next time.
    }
  }

  Future<void> _saved = Future.value();

  /// One after another: Windows refuses to replace a file that is just being
  /// replaced.
  Future<void> _save() => _saved = _saved.then((_) => _write());

  Future<void> _write() async {
    try {
      await _dir!.create(recursive: true);
      final t = File('${_state.path}.$pid.tmp');
      await t.writeAsString(
          jsonEncode({
            'auto': auto,
            'shown': _shown?.tag,
            'checked': _checked.millisecondsSinceEpoch,
            'found': found?.toJson(),
            'ready': ready?.toJson(),
            'source': ?_from,
            'image': ?_image,
          }),
          flush: true);
      await t.rename(_state.path);
    } on FileSystemException catch (e) {
      debugPrint('updates: $e');
    }
  }

  void setAuto(bool v) {
    auto = v;
    notifyListeners();
    unawaited(_save());
  }

  /// Whether [news] is to be shown without being asked for: a new version once,
  /// a downloaded one at every start.
  bool get unseen => found != null && !isReady && found!.version != _shown;
  void seen() {
    if (found == null || _shown == found!.version) return;
    _shown = found!.version;
    unawaited(_save());
  }

  /// Looks for a new version. By itself it does so at most every [every], and
  /// says nothing about a failure.
  Future<void> check({Duration? every}) async {
    if (!supported || checking || downloading) return;
    if (every != null && (!auto || DateTime.now().difference(_checked).abs() < every)) return;
    checking = true;
    failed = false;
    notifyListeners();
    try {
      final u = await _source.find(current, file!, _lang());
      // Nothing newer than the one that is ready does not take that away.
      found = u;
      _checked = DateTime.now();
      checkedNow = true;
      if (u != null && ready?.version == u.version && ready!.sha256 != u.sha256) ready = null;
      await _save();
    } catch (e) {
      failed = every == null;
      debugPrint('updates: $e');
    }
    checking = false;
    notifyListeners();
  }

  /// Fetches the version found. True once it is ready to install.
  Future<bool> download() async {
    final u = found;
    if (u == null || downloading) return false;
    if (isReady) return true;
    bytes = 0;
    _cancel = failed = damaged = false;
    notifyListeners();
    final dir = Directory(p.join(_dir!.path, u.version.tag));
    final part = File(p.join(dir.path, '${DateTime.now().microsecondsSinceEpoch}.part'));
    var shown = 0;
    try {
      await dir.create(recursive: true);
      await _source.download(u, part, cancelled: () => _cancel, progress: (n) {
        bytes = n;
        final percent = n * 200 ~/ u.size;
        if (percent == shown) return;
        shown = percent;
        notifyListeners();
      });
      await part.rename(p.join(dir.path, u.file));
      ready = u;
      await _tidy();
      await _save();
    } on DownloadCancelled {
      // Said by the person.
    } catch (e) {
      debugPrint('updates: $e');
      failed = true;
      damaged = e is DownloadDamaged;
    }
    if (part.existsSync()) {
      try {
        part.deleteSync();
      } on FileSystemException {
        // Tidied at a later start.
      }
    }
    bytes = null;
    notifyListeners();
    return isReady;
  }

  void cancel() => _cancel = true;

  /// Hands the downloaded version to its installer. False if that did not start.
  /// On Windows and a Mac the app has to close right after.
  Future<bool> install() async {
    final u = ready;
    if (u == null) return false;
    // It may have waited for days where others can reach it.
    if (!await UpdateSource.matches(File(readyPath), u)) {
      ready = null;
      failed = damaged = true;
      await _save();
      notifyListeners();
      return false;
    }
    try {
      if (Platform.isWindows) {
        await Process.start(readyPath, const ['/AUTO=1'], mode: ProcessStartMode.detached);
        return true;
      }
      if (Platform.isMacOS) {
        final r = await Process.run('/usr/bin/hdiutil', ['attach', '-nobrowse', '-noautoopen', readyPath]);
        final at = RegExp(r'/Volumes/.*$', multiLine: true).firstMatch('${r.stdout}')?[0]?.trim();
        if (r.exitCode != 0 || at == null) return false;
        _image = at;
        await _save();
        final o = await Process.run('/usr/bin/open', ['-n', p.join(at, 'IngUn Explorer.app'), '--args', '--auto']);
        return o.exitCode == 0;
      }
      if (Linux.on) return await PackageKind.replaceWith(readyPath, u.sha256);
      return await Native.openFile(readyPath);
    } on ProcessException catch (e) {
      debugPrint('updates: $e');
      return false;
    }
  }
}
