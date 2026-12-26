import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/natural.dart';
import '../core/transfer.dart';
import '../core/unpack.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'theme.dart';
import 'unpack_text.dart';

export 'unpack_text.dart' show tu;

bool canUnpack(List<Entry> s) => Unpack.supported && s.isNotEmpty && s.every((e) => !e.isDir && isArchive(e.name));

/// Whether opening [e] unpacks it: yes, unless another app was chosen for its type.
bool unpacksHere(Entry e) => canUnpack([e]) && !app.openers.containsKey(e.ext);

String unpackProblem(UnpackException e, String archive) => switch (e.problem) {
      UnpackProblem.password => tu('wrong'),
      UnpackProblem.other => '${tu('failed', [archive])}${e.detail.isEmpty ? '' : ': ${e.detail}'}',
      final x => '${tu('failed', [archive])}: ${tu(x.name)}',
    };

/// Unpacks the chosen archives beside themselves. One shows what is in it
/// first; several only ask for what is missing, such as a password.
Future<void> unpackSelection(BuildContext at, Pane pane, {Entry? only}) async {
  // The row that was tapped can be gone by the time a question comes up, for
  // example when the keyboard covers it.
  final context = Navigator.of(at, rootNavigator: true).context;
  final all = pane.entries, conn = pane.conn, into = pane.path;
  // Parts of one archive are one archive.
  final sets = <String, List<Entry>>{};
  for (final e in only == null ? pane.selection : [only]) {
    // Search results can come from several folders.
    final near = [for (final x in all) if (!x.isDir && pane.vfs.parent(x.path) == pane.vfs.parent(e.path)) x];
    final names = archiveParts(e.name, [for (final x in near) x.name]);
    sets.putIfAbsent(pane.vfs.join(pane.vfs.parent(e.path), names.first), () => [for (final n in names) near.where((x) => x.name == n).firstOrNull ?? e]);
  }
  final done = <String>[];
  for (final parts in sets.values) {
    if (!context.mounted) return;
    var archive = parts.first.path, to = p.dirname(archive);
    Directory? box;
    if (conn != null) {
      // Fetched, unpacked here and sent back.
      box = await Directory.systemTemp.createTemp('ingun-unpack');
      final r = await app.transfer(parts, conn, null, box.path, move: false, record: false);
      archive = p.join(box.path, parts.first.name);
      to = p.join(box.path, 'out');
      await Directory(to).create();
      if (!r.clean) {
        await box.delete(recursive: true);
        continue;
      }
    }
    try {
      if (!context.mounted) return;
      final made = await _one(context, archive, to, ask: sets.length == 1);
      if (made == null) continue;
      if (conn != null) {
        final here = [for (final x in made) (await app.vfs(null).stat(x))!];
        final r = await app.transfer(here, null, conn, into, move: false, record: false);
        if (!r.clean) continue;
        done.addAll([for (final (_, x) in r.pairs) x]);
      } else {
        done.addAll(made);
      }
    } finally {
      if (box != null) unawaited(box.delete(recursive: true).then((_) {}, onError: (Object _) {}));
    }
  }
  if (done.isEmpty) return;
  final names = [for (final x in done) conn == null ? p.basename(x) : x.split('/').last];
  app.say(tu('done', [names.length > 3 ? tr('items', ['${names.length}']) : names.join(', ')]));
  if (pane.conn?.id == conn?.id && pane.path == into) await pane.refresh(quiet: true);
}

/// Returns what came out; null = it failed or was cancelled, which the person knows.
Future<List<String>?> _one(BuildContext context, String archive, String to, {required bool ask}) async {
  final name = p.basename(archive);
  Contents? contents;
  var password = '', ownFolder = true, wrong = false;
  if (!ask) {
    try {
      contents = await Unpack.look(archive);
      ask = contents.locked;
    } on UnpackException catch (e) {
      if (e.problem != UnpackProblem.password) {
        app.say(unpackProblem(e, name));
        return null;
      }
      ask = true;
    }
  }
  while (true) {
    if (ask) {
      if (!context.mounted) return null;
      final r = await showDialog<(Contents, String, bool)>(
          context: context, builder: (_) => UnpackDialog(archive: archive, contents: contents, password: password, wrong: wrong, ownFolder: ownFolder));
      if (r == null) return null;
      (contents, password, ownFolder) = r;
    }
    final c = contents!;
    if (c.known && !await _fits(c.bytes, to)) return null;
    final job = await app.unpack(archive, to, c, password: password, ownFolder: ownFolder);
    final problem = job.problem;
    if (problem?.problem == UnpackProblem.password) {
      ask = wrong = true;
      continue;
    }
    if (problem != null) app.say(unpackProblem(problem, name));
    return job.state == JobState.done ? [for (final (_, x) in job.result!.pairs) x] : null;
  }
}

/// Says so when the drive has too little room. One that does not tell is tried.
Future<bool> _fits(int bytes, String dir) async {
  await app.loadPlaces();
  final on = app.volumes.where((v) => p.equals(v.path, dir) || p.isWithin(v.path, dir)).toList()..sort((a, b) => b.path.length - a.path.length);
  if (on.isEmpty || on.first.total <= 0 || bytes <= on.first.free) return true;
  app.say(tu('needSpace', [formatSize(bytes), formatSize(on.first.free)]));
  return false;
}

/// Shows what is in an archive and asks how to unpack it. Closes with the
/// contents, the password and whether to make a folder.
class UnpackDialog extends StatefulWidget {
  const UnpackDialog({super.key, required this.archive, this.contents, this.password = '', this.wrong = false, this.ownFolder = true});
  final String archive, password;
  final Contents? contents;
  final bool wrong, ownFolder;
  @override
  State<UnpackDialog> createState() => _UnpackDialogState();
}

class _UnpackDialogState extends State<UnpackDialog> {
  late Contents? _contents = widget.contents;
  late final _password = TextEditingController(text: widget.password);
  late bool _wrong = widget.wrong, _ownFolder = widget.ownFolder;

  /// Even the names are encrypted, so the password comes first.
  bool _closed = false;
  bool _reading = false, _show = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_contents == null) unawaited(_look());
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    final given = _password.text;
    setState(() => _reading = true);
    try {
      final c = await Unpack.look(widget.archive, password: given);
      if (mounted) setState(() => _contents = c);
    } on UnpackException catch (e) {
      if (!mounted) return;
      setState(() {
        if (e.problem == UnpackProblem.password) {
          _wrong = _closed && given.isNotEmpty;
          _closed = true;
        } else {
          _error = unpackProblem(e, p.basename(widget.archive));
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
    if (mounted) setState(() => _reading = false);
  }

  Future<void> _go() async {
    if (_reading || _error != null) return;
    if (_contents == null) {
      await _look();
      if (!mounted || _contents == null) return;
    }
    Navigator.pop(context, (_contents!, _password.text, _ownFolder));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final faint = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final c = _contents;
    // A .tar.gz tells only while it is unpacked whether it needs one; it has none of its own.
    final ask = _closed || widget.wrong || (c?.locked ?? false);
    return AlertDialog(
      title: Text(tu('title', [p.basename(widget.archive)]), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_error != null)
            Text(_error!, style: TextStyle(color: cs.error))
          else if (c == null && !_closed) ...[
            Text(tu('reading'), style: faint),
            const SizedBox(height: 12),
            const LinearProgressIndicator(minHeight: 4),
          ],
          if (c != null && c.known) ...[
            Text(tu('count', ['${c.files}', formatSize(c.bytes)]), style: faint),
            const SizedBox(height: 6),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: c.entries.length + (c.files > c.entries.length ? 1 : 0),
                  itemBuilder: (_, i) {
                    if (i == c.entries.length) return Padding(padding: const EdgeInsets.all(6), child: Text(tu('more', ['${c.files - i}']), style: faint));
                    final e = c.entries[i];
                    final (icon, color) = iconFor(e, cs);
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(children: [
                        Icon(icon, size: 20, color: color),
                        const SizedBox(width: 10),
                        Expanded(child: Text(e.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5))),
                        const SizedBox(width: 8),
                        Text(formatSize(e.size), style: faint),
                      ]),
                    );
                  },
                ),
              ),
            ),
          ],
          if (ask && _error == null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: TextField(
                controller: _password,
                autofocus: true,
                obscureText: !_show,
                enableSuggestions: false,
                autocorrect: false,
                onChanged: (_) => setState(() => _wrong = false),
                onSubmitted: (_) => _go(),
                decoration: InputDecoration(
                  labelText: tu('password'),
                  errorText: _wrong ? tu('wrong') : null,
                  suffixIcon: IconButton(icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined), onPressed: () => setState(() => _show = !_show)),
                ),
              ),
            ),
          if (c != null && c.roots > 1)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _ownFolder,
              onChanged: (v) => setState(() => _ownFolder = v!),
              title: Text(tu('folder', [archiveStem(p.basename(widget.archive))]), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr(_error == null ? 'cancel' : 'close'))),
        if (_error == null)
          FilledButton(onPressed: _reading || (ask && _password.text.isEmpty) || (c == null && !_closed) ? null : _go, child: Text(tu('unpack'))),
      ],
    );
  }
}
