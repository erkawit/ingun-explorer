import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/burn.dart';
import '../core/delete_log.dart';
import '../core/natural.dart';
import '../core/usb_layout.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'burn_text.dart';
import 'delete.dart';
import 'delete_text.dart';
import 'eject_text.dart';
import 'theme.dart';

/// Drives from this size on often hold backups.
const _large = 200 * 1000 * 1000 * 1000;

/// What the menu offers for the selection: text, picture and what to do.
List<(String, IconData, void Function(BuildContext, Pane))> burnActions(Pane pane) {
  final s = pane.selection;
  if (pane.conn != null || s.isEmpty) return const [];
  if (s.length == 1 && !s.first.isDir && DiscImage.named(s.first.name)) {
    return [
      if (Burn.discs) (tb('burnImage'), Icons.album_outlined, (c, x) => burnDisc(c, x.selection, image: true)),
      if (Burn.drives) (tb('writeImage'), Icons.usb, (c, x) => writeDrive(c, x.selection.first)),
    ];
  }
  return [if (Burn.discs) (tb('burnFiles'), Icons.album_outlined, (c, x) => burnDisc(c, x.selection))];
}

String _title(String key) => tb(key).replaceAll('…', '');

/// Asks for the burner, then writes [items], or the disc that the only one of
/// them is an [image] of.
Future<void> burnDisc(BuildContext context, List<Entry> items, {bool image = false}) async {
  if (app.burning != null) return app.say(tb('one'));
  final nav = Navigator.of(context, rootNavigator: true);
  final look = image ? await _look(items.first) : null;
  if ((image && look == null) || !nav.mounted) return;
  final c = await showDialog<DiscChoice>(context: nav.context, builder: (_) => DiscDialog(items: items, image: look));
  if (c == null) return;
  final job = BurnJob(image ? items.first.name : _title('burnFiles'));
  await _write(
    nav,
    job,
    lost: c.burner.blank ? null : '${c.burner.disc} (${c.burner.name})',
    run: () => image
        ? Burn.image(job, c.burner, items.first.path, check: c.check)
        : Burn.files(job, c.burner, [for (final e in items) e.path], c.name, big: c.big, check: c.check),
    done: tb('doneDisc'),
    half: tb('badDisc'),
  );
}

/// Asks for the drive, with a detailed warning, then writes the image over it.
Future<void> writeDrive(BuildContext context, Entry image) async {
  if (app.burning != null) return app.say(tb('one'));
  final nav = Navigator.of(context, rootNavigator: true);
  final look = await _look(image);
  if (look == null || !nav.mounted) return;
  final c = await showDialog<DriveChoice>(context: nav.context, builder: (_) => DriveDialog(file: image, image: look));
  if (c == null) return;
  if (!await Burn.allow(c.target)) return app.say(tb('refused'));
  final job = BurnJob(image.name);
  await _write(
    nav,
    job,
    lost: tb('whole', [driveName(c.target)]),
    over: c.target.paths,
    run: () => Burn.drive(job, c.target, image.path, check: c.check, files: look.needs != null),
    done: tb('doneDrive', [c.target.name]),
    hint: tb(look.needs != null ? 'startHint' : 'formatHint'),
    half: tb('emptyDrive'),
    busy: c.target.name,
  );
}

/// "SanDisk Ultra (E:, F:)" or "SanDisk Ultra (HOLIDAY)"
String driveName(BurnTarget t) {
  final parts = t.volumes.isNotEmpty ? t.volumes : [for (final x in t.paths) x.length <= 3 ? x.replaceAll('\\', '') : p.basename(x)];
  return parts.isEmpty ? t.name : '${t.name} (${parts.join(', ')})';
}

Future<DiscImage?> _look(Entry e) async {
  try {
    return await DiscImage.look(e.path);
  } catch (x) {
    app.say(describeError(x));
    return null;
  }
}

/// Records what is given up, writes, and says how it went. Hours can lie in
/// between, so the answer is a window that stays.
Future<void> _write(NavigatorState nav, BurnJob job,
    {required String? lost, required Future<(BurnState, String)> Function() run, required String done, required String half,
    List<String> over = const [], String? hint, String busy = ''}) async {
  // Two windows could have been answered at the same time.
  if (app.burning != null) return app.say(tb('one'));
  final log = DeleteLog(app.dataDir);
  int? id;
  final r = await app.burn(job, () async {
    if (lost != null) {
      try {
        id = await log.confirmed([lost]);
      } catch (e) {
        app.say(describeError(e));
      }
    }
    return run();
  }, over: over);
  if (r == null) return app.say(te('copying', [busy]));
  final (state, why) = r;
  final ok = state == BurnState.ok;
  if (id != null) {
    try {
      await log.finished(id!, job.touched ? null : (why.isEmpty ? tb('nothing') : why));
    } catch (_) {
      // The confirmation itself is on record.
    }
  }
  if (!nav.mounted) return;
  // A cancelled check leaves a complete disc or drive.
  final whole = job.phase == BurnPhase.check;
  final (title, text) = switch (state) {
    BurnState.ok => (done, hint),
    BurnState.cancelled => (tb('stopped'), !job.touched ? tb('nothing') : whole ? null : half),
    BurnState.different => (tb('failed'), tb('different')),
    BurnState.busy => (tb('failed'), tb('busy', [busy])),
    BurnState.failed => (tb('failed'), [if (why.isNotEmpty) why, job.touched ? half : tb('nothing')].join('\n\n')),
  };
  await showDialog<void>(
    context: nav.context,
    builder: (c) {
      final cs = Theme.of(c).colorScheme;
      return AlertDialog(
        icon: Icon(ok ? Icons.check_circle_outline : Icons.error_outline, size: 34, color: ok ? cs.primary : cs.error),
        title: Text(title),
        content: text == null ? null : ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Text(text)),
        actions: [FilledButton(autofocus: true, onPressed: () => Navigator.pop(c), child: Text(tr('close')))],
      );
    },
  );
}

/// The tick and the locked button of a step that cannot be undone. Both start
/// over when something else is chosen.
mixin _Careful<T extends StatefulWidget> on State<T> {
  int left = deleteWait;
  bool sure = false, check = true;
  Timer? _clock;

  bool get ready => sure && left <= 0;

  void startOver() {
    _clock?.cancel();
    left = deleteWait;
    sure = false;
    _clock = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => left--);
      if (left <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  TextStyle get faint => TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant);

  Widget line(IconData icon, String text, {bool bad = true}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 17, color: bad ? cs.error : cs.onSurfaceVariant)),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
      ]),
    );
  }

  Widget box(List<Widget> children) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(8), border: Border.all(color: cs.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  Widget file(Entry e) {
    final cs = Theme.of(context).colorScheme;
    return Row(children: [
      Icon(iconFor(e, cs).$1, size: 18, color: iconFor(e, cs).$2),
      const SizedBox(width: 8),
      Expanded(child: Text(e.name, maxLines: 2, overflow: TextOverflow.ellipsis)),
      if (!e.isDir) Text(formatSize(e.size), style: faint),
    ]);
  }

  Widget head(String text, bool loading, VoidCallback refresh) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(children: [
          Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
          if (loading)
            const Padding(padding: EdgeInsets.all(12), child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)))
          else
            IconButton(tooltip: tr('refresh'), iconSize: 20, onPressed: refresh, icon: const Icon(Icons.refresh)),
        ]),
      );

  Widget option(IconData icon, String title, String sub, {required bool on, required VoidCallback? pick}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: on,
        child: ListTile(
          dense: true,
          enabled: pick != null,
          selected: on,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: on ? cs.primary : cs.outlineVariant, width: on ? 2 : 1)),
          leading: Icon(icon),
          title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: sub.isEmpty ? null : Text(sub),
          trailing: Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, size: 20),
          onTap: pick,
        ),
      ),
    );
  }

  Widget tick(String text, bool value, void Function(bool) set, {bool bad = false}) {
    final cs = Theme.of(context).colorScheme;
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      dense: !bad,
      activeColor: bad ? cs.error : null,
      checkColor: bad ? cs.onError : null,
      title: Text(text, style: bad ? const TextStyle(fontWeight: FontWeight.w600) : null),
      value: value,
      onChanged: (v) => setState(() => set(v!)),
    );
  }

  List<Widget> buttons(String label, VoidCallback? go, {required bool bad}) {
    final cs = Theme.of(context).colorScheme;
    return [
      // Enter means no here.
      TextButton(autofocus: true, onPressed: () => Navigator.pop(context), child: Text(tr('cancel'))),
      FilledButton(
        style: bad ? FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError) : null,
        onPressed: go,
        child: Text('$label${bad && left > 0 ? ' ($left)' : ''}'),
      ),
    ];
  }
}

// ---- discs

class DiscChoice {
  DiscChoice(this.burner, this.name, {required this.big, required this.check});
  final Burner burner;
  final String name;
  final bool big, check;
}

class DiscDialog extends StatefulWidget {
  const DiscDialog({super.key, required this.items, this.image});
  final List<Entry> items;

  /// Null = [items] are to become files on the disc.
  final DiscImage? image;
  @override
  State<DiscDialog> createState() => _DiscDialogState();
}

class _DiscDialogState extends State<DiscDialog> with _Careful {
  List<Burner>? _all;
  Burner? _burner;
  late final _name = TextEditingController(text: _firstName());
  bool _counting = false, _big = false;
  int _files = 0, _bytes = 0;

  /// What the files take on the disc, which gives each whole blocks.
  int _need = 0;

  String _firstName() {
    final n = widget.items.length == 1 ? widget.items.first.name : p.basename(p.dirname(widget.items.first.path));
    final clean = n.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
    return clean.characters.take(16).toString();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    if (widget.image != null) {
      _need = widget.image!.size;
    } else {
      _counting = true;
      unawaited(_count());
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _all = null);
    final all = await Burn.burners();
    if (!mounted) return;
    setState(() {
      _all = all;
      final old = _burner?.id;
      _pick(all.where((b) => b.id == old).firstOrNull ?? all.where((b) => b.disc.isNotEmpty).firstOrNull ?? all.firstOrNull);
    });
  }

  void _pick(Burner? b) {
    _burner = b;
    startOver();
  }

  Future<void> _count() async {
    void add(int size) {
      _files++;
      _bytes += size;
      _need += (size / 2048).ceil() * 2048 + 4096;
      if (size >= 0xFFFFFFFF) _big = true;
    }

    for (final e in widget.items) {
      if (!e.isDir) {
        add(e.size);
        continue;
      }
      await for (final x in Directory(e.path).list(recursive: true, followLinks: false).handleError((_) {})) {
        if (!mounted) return;
        if (x is File) {
          add(max(0, (await x.stat()).size));
        } else {
          _need += 4096;
        }
      }
    }
    // The tables of contents of the three formats.
    _need += 1024 * 1024;
    if (mounted) setState(() => _counting = false);
  }

  @override
  Widget build(BuildContext context) {
    final b = _burner, image = widget.image;
    final bad = b != null && b.disc.isNotEmpty && !b.blank && b.erasable;
    final fits = b == null || b.disc.isEmpty || _need <= b.size;
    final right = image == null || image.disc;
    final go = b != null && b.disc.isNotEmpty && (b.blank || (bad && ready)) && fits && right && !_counting;
    String about(Burner b) => b.disc.isEmpty
        ? tb('noDisc')
        : b.blank
            ? tb('blank', [b.disc, formatSize(b.size)])
            : tb(b.erasable ? 'full' : 'notErasable', [b.disc]);
    return AlertDialog(
      icon: const Icon(Icons.album_outlined, size: 34),
      title: Text(_title(image == null ? 'burnFiles' : 'burnImage')),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          box([
            for (final e in widget.items.take(4)) Padding(padding: const EdgeInsets.only(bottom: 5), child: file(e)),
            if (widget.items.length > 4) Text(td('more', ['${widget.items.length - 4}'])),
            if (image == null) Text(_counting ? tb('counting') : tb('contents', ['$_files', formatSize(_bytes)]), style: faint),
          ]),
          if (!right) line(Icons.error_outline, tb('notDisc')),
          head(tb('burner'), _all == null, () => unawaited(_load())),
          if (_all?.isEmpty ?? false) Text(tb('noBurner')),
          for (final x in _all ?? const <Burner>[])
            option(Icons.album, x.name, about(x), on: identical(x, b), pick: () => setState(() => _pick(x))),
          if (!fits && !_counting) line(Icons.error_outline, tb('tooBig', [formatSize(_need), formatSize(b.size)])),
          if (image == null) ...[
            const SizedBox(height: 10),
            TextField(controller: _name, maxLength: 16, decoration: InputDecoration(labelText: tb('discName'), counterText: '')),
          ],
          tick(tb('check'), check, (v) => check = v),
          if (bad) ...[
            line(Icons.warning_amber_rounded, tb('eraseWarn')),
            tick(tb('discSure'), sure, (v) => sure = v, bad: true),
            Text(td('kept'), style: faint),
          ],
        ]),
      ),
      actions: buttons(tb(bad ? 'eraseStart' : 'start'), go ? () => Navigator.pop(context, DiscChoice(b, _name.text.trim(), big: _big, check: check)) : null, bad: bad),
    );
  }
}

// ---- USB drives

class DriveChoice {
  DriveChoice(this.target, {required this.check});
  final BurnTarget target;
  final bool check;
}

class DriveDialog extends StatefulWidget {
  const DriveDialog({super.key, required this.file, required this.image});
  final Entry file;
  final DiscImage image;
  @override
  State<DriveDialog> createState() => _DriveDialogState();
}

class _DriveDialogState extends State<DriveDialog> with _Careful {
  List<BurnTarget>? _all;

  /// Never chosen for the person, even when there is only one.
  BurnTarget? _target;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _all = null;
      _target = null;
      sure = false;
    });
    final all = await Burn.targets();
    if (mounted) setState(() => _all = all);
  }

  /// What is on it now, which tells drives of the same make apart.
  Iterable<String> _on(BurnTarget t) => [
        for (final v in app.volumes)
          if (v.total > 0 && t.paths.any((x) => p.equals(x, v.path))) '${v.label}: ${tr('freeOf', [formatSize(v.free), formatSize(v.total)])}'
      ];

  int get _need => widget.image.needs ?? widget.image.size;

  /// Why the image cannot go there.
  String? _not(BurnTarget t) => t.holds(widget.file.path)
      ? tb('holdsImage')
      : t.size > 0 && _need > t.size
          ? tb('tooBig', [formatSize(_need), formatSize(t.size)])
          : null;

  @override
  Widget build(BuildContext context) {
    final t = _target;
    final i = widget.image;
    final wrong = i.size == 0 || i.size % 512 != 0
        ? tb('notWhole')
        : switch (i.problem) { LayoutProblem.cut => tb('cutShort'), LayoutProblem.large => tb('noSplit'), null => null };
    return AlertDialog(
      icon: Icon(Icons.usb, size: 34, color: Theme.of(context).colorScheme.error),
      title: Text(_title('writeImage')),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          box([file(widget.file)]),
          if (wrong != null)
            line(Icons.error_outline, wrong)
          else if (i.needs != null)
            line(Icons.check_circle_outline, tb('asFiles'))
          else if (!i.drive)
            line(Icons.info_outline, tb('notBoot')),
          head(tb('drive'), _all == null, () => unawaited(_load())),
          if (_all?.isEmpty ?? false) Text(tb('noDrive')),
          for (final x in _all ?? const <BurnTarget>[])
            option(Icons.usb, driveName(x), [[if (x.size > 0) formatSize(x.size), ?_not(x)].join('  ·  '), ..._on(x)].where((s) => s.isNotEmpty).join('\n'),
                on: identical(x, t),
                pick: _not(x) != null
                    ? null
                    : () => setState(() {
                          _target = x;
                          startOver();
                        })),
          if (_all?.isNotEmpty ?? false) Text(tb('unplug'), style: faint),
          if (t != null) ...[
            line(Icons.warning_amber_rounded, tb('driveWarn')),
            if (t.size >= _large) line(Icons.warning_amber_rounded, tb('driveLarge')),
            const SizedBox(height: 8),
            tick(tb('driveSure', [driveName(t)]), sure, (v) => sure = v, bad: true),
            Text('${td('kept')} ${tb('askNext')}', style: faint),
          ],
          tick(tb('check'), check, (v) => check = v),
        ]),
      ),
      actions: buttons(tb('driveStart'), t != null && wrong == null && ready ? () => Navigator.pop(context, DriveChoice(t, check: check)) : null, bad: t != null),
    );
  }
}

/// How far the disc or drive is, at the bottom of the window.
class BurnBar extends StatelessWidget {
  const BurnBar({super.key});

  @override
  Widget build(BuildContext context) {
    final j = app.burning;
    if (j == null) return const SizedBox();
    return ListenableBuilder(
      listenable: j,
      builder: (context, _) {
        final phase = switch (j.phase) {
          BurnPhase.prepare => tb('prepare'),
          BurnPhase.erase => tb('erase'),
          BurnPhase.write => tb('write'),
          BurnPhase.finish => tb('finish'),
          BurnPhase.check => tb('checking'),
        };
        final known = j.phase == BurnPhase.write || j.phase == BurnPhase.check;
        // Stopping while a disc is erased or closed would only spoil it.
        final can = !j.stopping && (known || j.phase == BurnPhase.prepare);
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$phase: ${j.title}${known ? '   ${(j.part * 100).floor()}%' : ''}   ${tb('keep')}',
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                const SizedBox(height: 4),
                LinearProgressIndicator(value: known ? j.part : null, minHeight: 4, borderRadius: BorderRadius.circular(2)),
              ]),
            ),
            IconButton(tooltip: tr('cancel'), iconSize: 20, onPressed: can ? j.cancel : null, icon: const Icon(Icons.close)),
          ]),
        );
      },
    );
  }
}
