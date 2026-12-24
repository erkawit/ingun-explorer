import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/rename.dart';
import '../core/vfs.dart';

enum PickMode { open, save, folder }

/// Kinds of files the other program offers: "Pictures", "*.png;*.jpg".
class PickFilter {
  PickFilter(this.name, String spec) : patterns = [for (final s in spec.split(';')) if (s.trim().isNotEmpty) s.trim()];
  final String name;
  final List<String> patterns;

  late final List<RegExp> _tests = [for (final x in patterns) _glob(x)];

  static RegExp _glob(String s) => RegExp(
      '^${s == '*.*' ? '.*' : s.split('').map((c) => switch (c) { '*' => '.*', '?' => '.', _ => RegExp.escape(c) }).join()}\$',
      caseSensitive: false);

  bool matches(String name) => _tests.isEmpty || _tests.any((t) => t.hasMatch(name));

  /// The endings it names, such as "png"; nothing for "all files".
  List<String> get extensions => [
        for (final x in patterns)
          if (x.startsWith('*.') && !x.substring(2).contains(RegExp(r'[*?]'))) x.substring(2)
      ];

  /// The name, with the patterns where the program left them out.
  String get label => name.isEmpty ? patterns.join('; ') : name.contains('*') || patterns.isEmpty ? name : '$name (${patterns.join('; ')})';
}

/// A button, list or box that the other program adds to the window.
class PickControl {
  PickControl._(this.id, this.kind, this._state, this.label, this.text, this.checked, this.selected, this.items);

  /// From a line that starts with "control"; null if it makes no sense.
  static PickControl? parse(List<String> l) {
    if (l.length < 8) return null;
    return PickControl._(l[1], l[2], int.tryParse(l[3]) ?? 3, PickRequest.plain(l[4]), l[5], l[6] == '1', l[7], [
      for (var i = 8; i + 2 < l.length; i += 3)
        if ((int.tryParse(l[i + 1]) ?? 3) & 2 != 0) (l[i], PickRequest.plain(l[i + 2]))
    ]);
  }

  final String id;

  /// button, check, list, edit, text or line
  final String kind;
  final int _state;
  final String label;
  String text;
  bool checked;

  /// The chosen one of [items], by its number.
  String selected;
  final List<(String, String)> items;

  bool get enabled => _state & 1 != 0;
  bool get visible => _state & 2 != 0;
}

/// What another program asked for, as windows/dialog/dialog.cpp wrote it: lines
/// with tabs between the parts.
class PickRequest {
  PickRequest(this.mode);

  factory PickRequest.parse(String text) {
    final lines = [for (final l in text.split('\n')) if (l.isNotEmpty) l.split('\t')];
    String one(String key) => lines.where((l) => l[0] == key && l.length > 1).firstOrNull?[1] ?? '';
    final r = PickRequest(PickMode.values.asNameMap()[one('mode')] ?? PickMode.open)
      ..program = one('program')
      ..title = one('title')
      ..ok = plain(one('ok'))
      ..cancel = plain(one('cancel'))
      ..label = plain(one('label'))
      ..folder = one('folder')
      ..name = one('name')
      ..extension = one('extension').replaceFirst(RegExp(r'^\.'), '')
      ..options = int.tryParse(one('options')) ?? 0;
    for (final l in lines) {
      if (l[0] == 'filter' && l.length > 2) r.filters.add(PickFilter(l[1], l[2]));
      if (l[0] == 'place' && l.length > 1) r.places.add(l[1]);
      if (l[0] == 'control') r.put(PickControl.parse(l));
    }
    r.type = ((int.tryParse(one('type')) ?? 1) - 1).clamp(0, r.filters.isEmpty ? 0 : r.filters.length - 1);
    return r;
  }

  /// Windows marks the letter that works with Alt: "&Open", in Thai "เปิด(&O)".
  static String plain(String s) => s.replaceFirst(RegExp(r'\s*\(&.\)'), '').replaceAllMapped(RegExp('&(.)'), (m) => m[1]!);

  final PickMode mode;
  String program = '', title = '', ok = '', cancel = '', label = '', folder = '', name = '', extension = '';
  final filters = <PickFilter>[];
  final places = <String>[];
  final controls = <PickControl>[];

  /// Adds a control, or replaces what it was before.
  void put(PickControl? c) {
    if (c == null) return;
    final i = controls.indexWhere((x) => x.id == c.id);
    i < 0 ? controls.add(c) : controls[i] = c;
  }

  /// The chosen filter, counted from 0.
  int type = 0;
  int options = 0;

  /// A pattern typed into the name, such as *.pdf; it takes the filter's place.
  PickFilter? typed;

  // FILEOPENDIALOGOPTIONS
  bool get asksBeforeReplacing => options & 0x2 != 0;
  bool get onlyListedTypes => options & 0x4 != 0;
  bool get many => mode == PickMode.open && options & 0x200 != 0;
  bool get mustExist => mode == PickMode.folder || options & 0x1000 != 0;
  bool get anyName => options & 0x100 != 0;
  bool get asksBeforeCreating => mode == PickMode.open && options & 0x2000 != 0;
  bool get refusesReadOnly => mode == PickMode.save && options & 0x8000 != 0;
  bool get triesOut => mode == PickMode.save && options & 0x10000 == 0;
  bool get showsHidden => options & 0x10000000 != 0;

  PickFilter? get filter => typed ?? (filters.isEmpty ? null : filters[type]);

  bool shows(Entry e) => e.isDir || (mode != PickMode.folder && (filter?.matches(e.name) ?? true));

  /// Every file name in what was typed: one as it is, several each in quotes.
  static List<String> names(String text) {
    final t = text.trim();
    if (!t.contains('"')) return [if (t.isNotEmpty) t];
    return [
      for (final m in RegExp('"([^"]*)"').allMatches(t))
        if (m[1]!.trim().isNotEmpty) m[1]!.trim()
    ];
  }

  static String join(List<String> names) => names.length == 1 ? names.first : [for (final n in names) '"$n"'].join(' ');

  /// The ending a new file gets. A program that names none wants the name as
  /// it was typed.
  String _ending() {
    final e = filter?.extensions ?? const <String>[];
    if (extension.isEmpty) return '';
    return e.isEmpty || e.any((x) => x.toLowerCase() == extension.toLowerCase()) ? extension : e.first;
  }

  /// [name] with the ending that belongs to the chosen type. [known] tells
  /// whether the system knows files that end in ".xyz".
  Future<String> withEnding(String name, Future<bool> Function(String) known) async {
    if (mode != PickMode.save) return name;
    final want = _ending();
    if (want.isEmpty) return name;
    final low = name.toLowerCase();
    if ([want, if (filter != null) ...filter!.extensions].any((x) => low.endsWith('.${x.toLowerCase()}'))) return name;
    final has = p.extension(name);
    if (!onlyListedTypes && has.length > 1 && await known(has)) return name;
    return '${name.replaceFirst(RegExp(r'\.+$'), '')}.$want';
  }

  /// [name] after the type was changed from [before]: the old type's ending
  /// gives way to the new one's.
  String retyped(String name, PickFilter before) {
    final want = _ending();
    if (mode != PickMode.save || want.isEmpty || name.isEmpty) return name;
    if (filter!.extensions.any((x) => name.toLowerCase().endsWith('.${x.toLowerCase()}'))) return name;
    for (final x in before.extensions) {
      if (name.length > x.length + 1 && name.toLowerCase().endsWith('.${x.toLowerCase()}')) return '${name.substring(0, name.length - x.length)}$want';
    }
    return name;
  }
}

/// What to do about the names in the box.
sealed class PickStep {}

class PickGo extends PickStep {
  PickGo(this.folder);
  final String folder;
}

class PickOnly extends PickStep {
  PickOnly(this.pattern);
  final String pattern;
}

enum PickTrouble { missing, badName, readOnly, denied }

class PickProblem extends PickStep {
  PickProblem(this.what, this.name);
  final PickTrouble what;
  final String name;
}

/// Ready to hand over, once the person has agreed to [replaces] or [creates].
class PickDone extends PickStep {
  PickDone(this.paths, {this.replaces = false, this.creates = false});
  final List<String> paths;
  final bool replaces, creates;
}

/// Works out what the names typed or chosen in the folder [at] lead to; an
/// empty [at] is the start page.
Future<PickStep?> pickStep(PickRequest r, String at, String text, Future<bool> Function(String) known) async {
  final names = PickRequest.names(text);
  if (names.isEmpty) return r.mode == PickMode.folder && at.isNotEmpty ? PickDone([at]) : null;
  String full(String n) {
    if (Platform.isWindows && RegExp(r'^[A-Za-z]:$').hasMatch(n)) n = '$n\\';
    if (n.startsWith('%')) {
      n = n.replaceFirstMapped(RegExp('^%([^%]+)%'), (m) => Platform.environment[m[1]!.toUpperCase()] ?? m[0]!);
    }
    return p.normalize(p.isAbsolute(n) || at.isEmpty ? n : p.join(at, n));
  }

  if (names.length == 1) {
    final n = names.first;
    if (r.mode != PickMode.folder && n.contains(RegExp('[*?]')) && !n.contains(RegExp(r'[\\/]'))) return PickOnly(n);
    final path = full(n);
    if (await FileSystemEntity.isDirectory(path)) return r.mode == PickMode.folder ? PickDone([path]) : PickGo(path);
    if (r.mode == PickMode.folder) return PickProblem(PickTrouble.missing, n);
  }
  final paths = <String>[];
  for (final n in names.take(r.mode == PickMode.save || !r.many ? 1 : names.length)) {
    // Never relative to wherever this program happens to run.
    if (at.isEmpty && !p.isAbsolute(n)) return null;
    var path = full(n);
    if (!r.anyName && !validName(p.basename(path))) return PickProblem(PickTrouble.badName, n);
    if (r.mode == PickMode.save) path = p.join(p.dirname(path), await r.withEnding(p.basename(path), known));
    var there = await FileSystemEntity.isFile(path);
    if (!there && r.mode == PickMode.open && p.extension(path).isEmpty) {
      // "report" for report.pdf, as long as the list shows such files.
      for (final x in [r.extension, ...?r.filter?.extensions]) {
        if (x.isEmpty || !await FileSystemEntity.isFile('$path.$x')) continue;
        path = '$path.$x';
        there = true;
        break;
      }
    }
    if (!there && r.mustExist) return PickProblem(PickTrouble.missing, n);
    if (!await FileSystemEntity.isDirectory(p.dirname(path))) return PickProblem(PickTrouble.missing, n);
    paths.add(path);
    if (r.mode == PickMode.save) {
      if (there && r.refusesReadOnly && (await FileStat.stat(path)).mode & 0x80 == 0) return PickProblem(PickTrouble.readOnly, n);
      if (!there && r.triesOut && !await _canCreate(path)) return PickProblem(PickTrouble.denied, p.dirname(path));
      return PickDone(paths, replaces: there && r.asksBeforeReplacing);
    }
    if (!there && r.asksBeforeCreating) return PickDone([path], creates: true);
  }
  return PickDone(paths);
}

/// Better to learn now than after the other program has closed its window.
Future<bool> _canCreate(String path) async {
  final f = File(path);
  try {
    await f.create(exclusive: true);
  } on FileSystemException {
    return false;
  }
  try {
    await f.delete();
  } on FileSystemException {
    // Something looks into it already; the program replaces it.
  }
  return true;
}
