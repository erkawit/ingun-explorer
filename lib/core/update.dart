import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'linux/package_kind.dart';
import 'linux/system.dart';

/// A version such as 1.4.0, or 1.4.0 · Test 5, which comes before the 1.4.0
/// that is released.
class Version implements Comparable<Version> {
  const Version(this.major, this.minor, this.patch, [this.test]);
  final int major, minor, patch;
  final int? test;

  /// Reads "1.4.0", "v1.4.0" and the tag of a test build, "v1.4.0-test.5".
  static Version? parse(String s) {
    final m = RegExp(r'^v?(\d{1,6})\.(\d{1,6})\.(\d{1,6})(?:-test\.(\d{1,6}))?$').firstMatch(s.trim());
    return m == null ? null : Version(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), m[4] == null ? null : int.parse(m[4]!));
  }

  /// The release that a test build leads to.
  Version get release => Version(major, minor, patch);
  String get tag => 'v$major.$minor.$patch${test == null ? '' : '-test.$test'}';

  @override
  int compareTo(Version other) {
    for (final (a, b) in [(major, other.major), (minor, other.minor), (patch, other.patch)]) {
      if (a != b) return a.compareTo(b);
    }
    return (test ?? 1 << 30).compareTo(other.test ?? 1 << 30);
  }

  bool operator >(Version o) => compareTo(o) > 0;
  @override
  bool operator ==(Object other) => other is Version && compareTo(other) == 0;
  @override
  int get hashCode => Object.hash(major, minor, patch, test);
  @override
  String toString() => '$major.$minor.$patch${test == null ? '' : ' · Test $test'}';
}

/// A newer version that can be downloaded.
class Update {
  const Update(this.version, this.file, this.size, this.sha256, this.notes);
  final Version version;

  /// Its file for this system, on the release page.
  final String file;
  final int size;
  final String sha256;

  /// What is new since the version in use, as written in the CHANGELOG.
  final String notes;

  Map<String, Object?> toJson() => {'version': version.tag, 'file': file, 'size': size, 'sha256': sha256, 'notes': notes};
  static Update? of(Object? j) {
    if (j is! Map) return null;
    final v = Version.parse('${j['version']}'), size = j['size'];
    if (v == null || size is! int) return null;
    return Update(v, '${j['file']}', size, '${j['sha256']}', '${j['notes']}');
  }
}

class DownloadCancelled implements Exception {}

/// The file is not what the release page promises.
class DownloadDamaged implements Exception {}

/// Where new versions come from: the releases on GitHub. The addresses used
/// here have no hourly limit, unlike GitHub's API, whose limit all people
/// behind one mobile network share.
class UpdateSource {
  UpdateSource({String? base})
      : _pages = base ?? 'https://github.com/$_repo',
        _raw = base == null ? 'https://raw.githubusercontent.com/$_repo' : '$base/raw',
        _api = base == null ? 'https://api.github.com/repos/$_repo' : '$base/api';
  static const _repo = 'erkawit/ingun-explorer';
  final String _pages, _raw, _api;

  Future<T> _with<T>(Future<T> Function(HttpClient) work) async {
    final c = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'IngUn-Explorer';
    try {
      return await work(c);
    } finally {
      c.close(force: true);
    }
  }

  static Future<HttpClientResponse> _get(HttpClient c, String url, {int? from, int? to, bool follow = true}) async {
    final r = await c.getUrl(Uri.parse(url));
    r.followRedirects = follow;
    if (from != null) r.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-${to ?? ''}');
    return r.close().timeout(const Duration(seconds: 20));
  }

  /// A small text; null if there is no such page.
  static Future<String?> _text(HttpClient c, String url) async {
    final r = await _get(c, url);
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw HttpException('${r.statusCode}', uri: Uri.parse(url));
    final out = BytesBuilder(copy: false);
    await for (final b in r.timeout(const Duration(seconds: 20))) {
      out.add(b);
      if (out.length > 4 << 20) throw HttpException('Too long', uri: Uri.parse(url));
    }
    return utf8.decode(out.takeBytes(), allowMalformed: true);
  }

  Future<Version?> _latest(HttpClient c, bool tests) async {
    Version? best;
    if (tests) {
      // Only the API knows the releases marked as tests.
      try {
        final l = jsonDecode(await _text(c, '$_api/releases?per_page=20') ?? '[]') as List;
        for (final r in l.cast<Map<String, dynamic>>()) {
          final v = Version.parse('${r['tag_name']}');
          if (v != null && r['draft'] != true && (best == null || v > best)) best = v;
        }
      } catch (_) {
        // The released versions below are still found.
      }
    }
    // Leads to …/releases/tag/v1.4.0
    final r = await _get(c, '$_pages/releases/latest', follow: false);
    await r.drain<void>();
    if (r.statusCode >= 400 && r.statusCode != 404) throw HttpException('${r.statusCode}');
    final v = Version.parse((r.headers.value(HttpHeaders.locationHeader) ?? '').split('/').last);
    return v != null && (best == null || v > best) ? v : best;
  }

  String _file(Version v, String name) => '$_pages/releases/download/${v.tag}/$name';

  /// The newest version after [current] that has [file] ready; null if there is
  /// none. A test build also finds newer test builds.
  Future<Update?> find(Version current, String file, String lang) => _with((c) async {
        final v = await _latest(c, current.test != null);
        if (v == null || !(v > current)) return null;
        // The files are built after a release is published. Until this one is
        // there, nobody is told.
        final sums = await _text(c, _file(v, 'SHA256SUMS.txt')) ?? '';
        final sum = RegExp('^([0-9a-f]{64}) [ *]${RegExp.escape(file)}\$', multiLine: true).firstMatch(sums)?[1];
        if (sum == null) return null;
        final r = await _get(c, _file(v, file), from: 0, to: 0);
        await r.drain<void>();
        final size = int.tryParse((r.headers.value(HttpHeaders.contentRangeHeader) ?? '').split('/').last);
        if (r.statusCode != 206 || size == null) return null;
        String? log;
        for (final name in [if (lang != 'en') 'CHANGELOG.$lang.md', 'CHANGELOG.md']) {
          try {
            log = notesBetween(await _text(c, '$_raw/${v.tag}/$name') ?? '', current, v);
          } catch (_) {
            // An update without its story is better than none.
          }
          if (log != null && log.isNotEmpty) break;
        }
        return Update(v, file, size, sum, log ?? '');
      });

  /// Fetches [u] to [to]. A connection that breaks is picked up where it
  /// stopped, a few times.
  Future<void> download(Update u, File to, {required void Function(int bytes) progress, required bool Function() cancelled}) => _with((c) async {
        var have = 0, tries = 0;
        final out = await to.open(mode: FileMode.write);
        try {
          while (have < u.size) {
            final before = have;
            try {
              final r = await _get(c, _file(u.version, u.file), from: have);
              if (r.statusCode == 200 && have > 0) {
                // This server starts over.
                have = 0;
                await out.setPosition(0);
              } else if (r.statusCode != 206 && r.statusCode != 200) {
                await r.drain<void>();
                throw HttpException('${r.statusCode}');
              }
              await for (final b in r.timeout(const Duration(seconds: 30))) {
                if (cancelled()) throw DownloadCancelled();
                if (have + b.length > u.size) throw DownloadDamaged();
                await out.writeFrom(b);
                have += b.length;
                progress(have);
              }
              if (have < u.size) throw const HttpException('Connection closed');
            } on DownloadCancelled {
              rethrow;
            } on DownloadDamaged {
              rethrow;
            } on FileSystemException {
              rethrow;
            } catch (_) {
              if (cancelled()) throw DownloadCancelled();
              tries = have > before ? 0 : tries + 1;
              if (tries > 3) rethrow;
              await Future<void>.delayed(Duration(seconds: 1 << max(0, tries - 1)));
            }
          }
          if (cancelled()) throw DownloadCancelled();
          await out.flush();
        } finally {
          await out.close();
        }
        if (!await matches(to, u)) throw DownloadDamaged();
      });

  static Future<bool> matches(File f, Update u) async {
    try {
      return await f.length() == u.size && '${await sha256.bind(f.openRead()).first}' == u.sha256;
    } on FileSystemException {
      return false;
    }
  }
}

/// The parts of a CHANGELOG about versions after [from], up to [to]. A test
/// build of 1.4.0 shows what 1.4.0 brings.
String notesBetween(String log, Version from, Version to) {
  final out = <(Version, List<String>)>[];
  for (final l in const LineSplitter().convert(log)) {
    if (l.startsWith('# ')) {
      final v = Version.parse(l.trim().split(' ').last);
      // A heading that names no version starts a part of its own, left out.
      out.add((v ?? const Version(0, 0, 0), []));
    } else if (out.isNotEmpty) {
      out.last.$2.add(l);
    }
  }
  final some = [for (final (v, l) in out) if (v > from && !(v > to.release)) (v, l.join('\n').trim())];
  if (some.length == 1) return some.single.$2;
  return some.map((x) => '# ${x.$1}\n\n${x.$2}').join('\n\n');
}

/// How a downloaded version gets into place.
enum InstallWay {
  /// Android's own installer, or the app's own one on Windows and a Mac.
  installer,

  /// The person unpacks the new copy themselves (Windows, without installing).
  portable,
}

/// The file of a release for this system; null where the app cannot update
/// itself, such as on an iPhone.
String? get updateFile => Platform.isAndroid
    ? 'IngUn-Explorer.apk'
    : Platform.isMacOS
        ? 'IngUn-Explorer.dmg'
        : Platform.isWindows
            ? (installWay == InstallWay.portable ? 'IngUn-Explorer-Portable.zip' : 'IngUn-Explorer-Setup.exe')
            : Linux.on
                ? PackageKind.updateFile
                : null;

// The setup program leaves its uninstaller beside the app.
InstallWay get installWay => Platform.isWindows && !File(p.join(p.dirname(Platform.resolvedExecutable), 'unins000.exe')).existsSync()
    ? InstallWay.portable
    : InstallWay.installer;
