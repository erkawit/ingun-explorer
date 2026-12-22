import 'dart:io';

import 'package:path/path.dart' as p;

import 'vfs.dart';

enum LetterCase { keep, lower, upper }

class RenameRule {
  RenameRule({this.find = '', this.replace = '', this.regex = false, this.pattern = '{name}', this.start = 1, this.letters = LetterCase.keep});
  String find, replace, pattern;
  bool regex;
  int start;
  LetterCase letters;

  /// New names in the order given. `{name}` is the old name, `{n}`, `{nn}`,
  /// `{nnn}` a counter with that many digits, `{date}` the modified day.
  /// Extensions stay as they are. Throws [FormatException] on a bad regex.
  List<String> apply(List<Entry> items) {
    final re = find.isEmpty ? null : RegExp(regex ? find : RegExp.escape(find), unicode: true);
    return [
      for (var i = 0; i < items.length; i++) () {
        final e = items[i];
        final ext = e.isDir ? '' : p.extension(e.name);
        var stem = e.name.substring(0, e.name.length - ext.length);
        if (re != null) {
          stem = stem.replaceAllMapped(re, (m) => regex
              ? replace.replaceAllMapped(RegExp(r'\$(\d)'), (g) {
                  final k = int.parse(g[1]!);
                  return k <= m.groupCount ? m[k] ?? '' : '';
                })
              : replace);
        }
        final d = DateTime.fromMillisecondsSinceEpoch(e.modified);
        stem = pattern.replaceAllMapped(RegExp(r'\{(name|date|n+)\}'), (m) => switch (m[1]!) {
              'name' => stem,
              'date' => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}',
              final n => '${start + i}'.padLeft(n.length, '0'),
            });
        stem = switch (letters) {
          LetterCase.keep => stem,
          LetterCase.lower => stem.toLowerCase(),
          LetterCase.upper => stem.toUpperCase(),
        };
        return '$stem$ext';
      }(),
    ];
  }
}

bool validName(String n, {bool? windows}) {
  if (n.trim().isEmpty || n == '.' || n == '..' || n.contains('/') || n.contains('\u0000')) return false;
  if (!(windows ?? Platform.isWindows)) return true;
  if (RegExp(r'[<>:"\\|?*\x00-\x1f]').hasMatch(n) || n.endsWith('.') || n.endsWith(' ')) return false;
  return !RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\..*)?$', caseSensitive: false).hasMatch(n);
}

/// Renames many items as one step. Names may swap or shift among each other
/// (a→b, b→a), so clashing ones pass through a temporary name. If anything
/// fails, everything already renamed is put back.
Future<void> renameAll(Vfs v, List<(String, String)> pairs) async {
  final todo = [for (final x in pairs) if (x.$1 != x.$2) x];
  String key(String s) => Platform.isWindows ? s.toLowerCase() : s;
  final from = {for (final x in todo) key(x.$1)};
  if ({for (final x in todo) key(x.$2)}.length != todo.length) throw VfsException('Two items would get the same name');
  for (final (_, b) in todo) {
    if (!from.contains(key(b)) && await v.stat(b) != null) {
      throw VfsException('Already exists: $b');
    }
  }
  final done = <(String, String)>[];
  Future<void> step(String a, String b) async {
    await v.rename(a, b);
    done.add((a, b));
  }

  try {
    final second = <(String, String)>[];
    var i = 0;
    for (final (a, b) in todo) {
      if (from.contains(key(b))) {
        final t = v.join(v.parent(a), '.ingun-rename-${DateTime.now().microsecondsSinceEpoch}-${i++}');
        await step(a, t);
        second.add((t, b));
      } else {
        await step(a, b);
      }
    }
    for (final (t, b) in second) {
      await step(t, b);
    }
  } catch (_) {
    for (final (a, b) in done.reversed) {
      try {
        await v.rename(b, a);
      } catch (_) {}
    }
    rethrow;
  }
}
