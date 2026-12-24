import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide showSearch;
import 'package:path/path.dart' as p;

import '../core/local_fs.dart';
import '../core/native.dart';
import '../core/natural.dart';
import '../core/peer.dart';
import '../core/search.dart';
import '../core/transfer.dart';
import '../core/trash.dart';
import '../core/update.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../pick/text.dart';
import '../state.dart';
import 'delete.dart';
import 'delete_text.dart';
import 'dialogs.dart';
import 'share.dart';
import 'share_text.dart';
import 'theme.dart';
import 'update.dart';

const appVersion = '1.5.0';

/// Counts the builds given out for trying; a released one does not show it.
const testBuild = 1;
const appLabel = bool.fromEnvironment('RELEASE') ? appVersion : '$appVersion · Test $testBuild';

/// The same for comparing with the versions on GitHub.
final appBuild = Version.parse(const bool.fromEnvironment('RELEASE') ? appVersion : '$appVersion-test.$testBuild')!;

Future<void> _panel(BuildContext context, String title, Widget child, {double width = 480, List<Widget> actions = const []}) => showDialog<void>(
      context: context,
      builder: (c) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width, maxHeight: 680),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 8, 6),
              child: Row(children: [
                Expanded(child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
                ...actions,
                IconButton(tooltip: tr('close'), onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close)),
              ]),
            ),
            Flexible(child: child),
          ]),
        ),
      ),
    );

Future<void> showSettings(BuildContext context) => _panel(
      context,
      tr('settings'),
      ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          Widget label(String t) => Padding(padding: const EdgeInsets.only(top: 14, bottom: 6), child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)));
          return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
            label(tr('theme')),
            SegmentedButton<ThemeMode>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: ThemeMode.system, label: Text(tr('system'))),
                ButtonSegment(value: ThemeMode.light, label: Text(tr('light'))),
                ButtonSegment(value: ThemeMode.dark, label: Text(tr('dark'))),
              ],
              selected: {app.theme},
              onSelectionChanged: (s) => app.change(() => app.theme = s.first),
            ),
            label('${tr('textSize')}  ${(app.textScale * 100).round()}%'),
            Row(children: [
              const Text('A', style: TextStyle(fontSize: 12)),
              Expanded(
                  child: Slider(
                      value: app.textScale, min: 0.8, max: 1.6, divisions: 8, onChanged: (v) => app.change(() => app.textScale = v))),
              const Text('A', style: TextStyle(fontSize: 20)),
            ]),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr('boldText')), value: app.bold, onChanged: (v) => app.change(() => app.bold = v)),
            label(tr('language')),
            DropdownButtonFormField<String>(
              initialValue: app.language ?? '',
              items: [
                DropdownMenuItem(value: '', child: Text('${tr('system')} (${languageNames[systemLanguage()]})')),
                for (final e in languageNames.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => app.change(() => app.language = v == '' ? null : v),
            ),
            const SizedBox(height: 8),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr('hiddenFiles')), value: app.showHidden, onChanged: (v) => app.setView(() => app.showHidden = v)),
            if (Platform.isWindows || Platform.isMacOS)
              SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr('markForeign')), value: app.markForeign, onChanged: (v) => app.change(() => app.markForeign = v)),
            _SystemSwitch(
                title: tr('defaultApp'),
                hint: tr(Platform.isWindows ? 'defaultWindows' : Platform.isMacOS ? 'defaultMac' : 'defaultAndroid'),
                failed: tr('defaultFailed'),
                read: Native.isDefault,
                write: Native.setDefault),
            if (Platform.isWindows)
              _SystemSwitch(title: tk('setting'), hint: tk('settingHint'), failed: tk('settingFailed'), read: Native.isDialog, write: Native.setDialog),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(td('log')),
              subtitle: Text(td('logHint')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showDeleteLog(context),
            ),
            label(ts('accounts')),
            const ShareAccountsList(),
            const SizedBox(height: 12),
            const Divider(),
            const UpdateSettings(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('IngUn Explorer $appLabel'),
              trailing: TextButton(onPressed: () => showLicensePage(context: context, applicationName: 'IngUn Explorer', applicationVersion: appLabel), child: const Text('Licenses')),
            ),
          ]);
        },
      ),
    );

/// Something this app does in the system's place. The system holds the answer,
/// not our own settings, since other programs can change it too.
class _SystemSwitch extends StatefulWidget {
  const _SystemSwitch({required this.title, required this.hint, required this.failed, required this.read, required this.write});
  final String title, hint, failed;

  /// Null where it can't be chosen, such as in a portable copy.
  final Future<bool?> Function() read;
  final Future<bool> Function(bool) write;
  @override
  State<_SystemSwitch> createState() => _SystemSwitchState();
}

class _SystemSwitchState extends State<_SystemSwitch> {
  bool? _on;
  bool _known = false, _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    final v = await widget.read();
    if (!mounted) return;
    setState(() {
      _on = v;
      _known = true;
      _busy = false;
    });
  }

  Future<void> _set(bool v) async {
    setState(() => _busy = true);
    if (!await widget.write(v)) app.say(widget.failed);
    await _read();
  }

  @override
  Widget build(BuildContext context) => !_known || (_on == null && !Platform.isWindows)
      ? const SizedBox()
      : SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(widget.title),
          subtitle: Text(_on == null ? tr('defaultPortable') : widget.hint),
          value: _on ?? false,
          onChanged: _on == null || _busy ? null : _set);
}

Future<void> showTransfers(BuildContext context) => _panel(
      context,
      tr('transfers'),
      ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final cs = Theme.of(context).colorScheme;
          if (app.jobs.isEmpty) return Padding(padding: const EdgeInsets.all(40), child: Center(child: Icon(Icons.swap_vert, size: 44, color: cs.outlineVariant)));
          return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 12, 16), children: [
            for (final j in app.jobs.reversed) _JobTile(job: j),
          ]);
        },
      ),
      width: 560,
      actions: [TextButton(onPressed: app.clearFinished, child: Text(tr('clearDone')))],
    );

String jobStatus(TransferJob j) {
  final pr = j.progress;
  final left = j.speed > 0 ? (pr.totalBytes - pr.bytes) / j.speed : 0;
  final time = left > 0 && !pr.scanning ? '  ·  ${Duration(seconds: left.round()).toString().split('.').first}' : '';
  final count = '${pr.files}/${pr.totalFiles}  ·  ${formatSize(pr.bytes)} / ${formatSize(pr.totalBytes)}';
  return switch (j.state) {
    JobState.queued => tr('queued'),
    JobState.running => pr.totalFiles == 0 ? tr('preparing') : '$count  ·  ${formatSize(j.speed.round())}/s$time',
    JobState.paused => '${tr('paused')}  ·  $count',
    JobState.done => '${tr('done')}  ·  ${pr.totalFiles}  ·  ${formatSize(pr.bytes)}',
    JobState.failed => '${tr('failed')}: ${j.result?.errors.length ?? 0}',
    JobState.cancelled => tr('cancelled'),
  };
}

double? jobValue(TransferJob j) {
  final pr = j.progress;
  if (j.state == JobState.done) return 1;
  if (pr.scanning && pr.totalBytes == 0) return null;
  return pr.totalBytes > 0 ? pr.bytes / pr.totalBytes : (pr.totalFiles > 0 ? pr.files / pr.totalFiles : null);
}

class _JobTile extends StatelessWidget {
  const _JobTile({required this.job});
  final TransferJob job;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final err = job.result?.errors ?? const <String>[];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(job.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500))),
          if (job.state == JobState.running) IconButton(tooltip: tr('pause'), onPressed: job.pause, icon: const Icon(Icons.pause)),
          if (job.state == JobState.paused) IconButton(tooltip: tr('resume'), onPressed: job.resume, icon: const Icon(Icons.play_arrow)),
          if (job.active) IconButton(tooltip: tr('cancel'), onPressed: job.cancel, icon: const Icon(Icons.close)),
        ]),
        if (job.active) Padding(padding: const EdgeInsets.only(right: 8, bottom: 6), child: LinearProgressIndicator(value: jobValue(job), minHeight: 5, borderRadius: BorderRadius.circular(3))),
        Text(jobStatus(job), style: TextStyle(fontSize: 12.5, color: job.state == JobState.failed ? cs.error : cs.onSurfaceVariant)),
        for (final e in err.take(5)) Text(e, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.error)),
      ]),
    );
  }
}

Future<void> showTrash(BuildContext context) async {
  var items = await Trash.list();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      Future<void> run(Future<void> Function() f) async {
        try {
          await f();
        } catch (e) {
          app.say(describeError(e));
        }
        items = await Trash.list();
        app.refreshVisible();
        if (c.mounted) set(() {});
      }

      Future<void> purge(List<Trashed> all) async {
        final now = <Entry>[];
        for (final t in all) {
          final e = await LocalVfs().stat(t.stored);
          now.add(Entry(t.stored, p.basename(t.original), e?.isDir ?? false, e?.size ?? 0, 0));
        }
        if (!c.mounted) return;
        await deleteForever(c, now, from: tr('trash'), paths: [for (final t in all) t.original], run: () async {
          try {
            for (final t in all) {
              await Trash.purge(t);
            }
            return null;
          } catch (e) {
            app.say(describeError(e));
            return describeError(e);
          }
        });
      }

      return AlertDialog(
        title: Text(tr('trash')),
        content: SizedBox(
          width: 520,
          height: 420,
          child: items.isEmpty
              ? Center(child: Text(tr('emptyFolder')))
              : ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (_, i) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(p.basename(items[i].original), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${p.dirname(items[i].original)}\n${formatDate(items[i].when)}', maxLines: 2, overflow: TextOverflow.ellipsis),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(tooltip: tr('restore'), onPressed: () => run(() => Trash.restore(items[i])), icon: const Icon(Icons.restore)),
                      IconButton(tooltip: tr('deleteForever'), onPressed: () => run(() => purge([items[i]])), icon: const Icon(Icons.delete_forever_outlined)),
                    ]),
                  ),
                ),
        ),
        actions: [
          TextButton(
              onPressed: items.isEmpty
                  ? null
                  : () => run(() => purge(items)),
              child: Text(tr('emptyTrash'))),
          FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('close'))),
        ],
      );
    }),
  );
}

Future<void> showShare(BuildContext context) => _panel(context, tr('ipTransfer'), const _Share());

class _Share extends StatefulWidget {
  const _Share();
  @override
  State<_Share> createState() => _ShareState();
}

class _ShareState extends State<_Share> {
  List<String> _ips = [];
  final _found = <String, PeerFound>{};
  StreamSubscription<PeerFound>? _sub;

  @override
  void initState() {
    super.initState();
    if (app.shareFolder.isEmpty) app.shareFolder = app.places['downloads'] ?? app.places['home'] ?? app.volumes.firstOrNull?.path ?? '';
    unawaited(localAddresses().then((l) {
      if (mounted) setState(() => _ips = l);
    }));
    _sub = discoverPeers().listen((f) {
      if (_ips.contains(f.host) && f.port == app.server?.port) return;
      if (mounted) setState(() => _found[f.host] = f);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final cs = Theme.of(context).colorScheme;
          final s = app.server;
          final here = app.pane;
          return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
            Text(tr('ipHelp'), style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 14),
            if (s == null) ...[
              DropdownButtonFormField<String>(
                initialValue: app.shareFolder,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr('folder')),
                items: [
                  for (final f in {app.shareFolder, if (here.conn == null && !here.isHome) here.path, ...app.places.values, for (final v in app.volumes) v.path}.where((f) => f.isNotEmpty))
                    DropdownMenuItem(value: f, child: Text(f, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => app.change(() => app.shareFolder = v!),
              ),
              const SizedBox(height: 10),
              TextFormField(
                  initialValue: '${app.sharePort}',
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(labelText: tr('port')),
                  onChanged: (v) {
                    final n = int.tryParse(v);
                    if (n != null && n > 0 && n < 65536) app.sharePort = n;
                  }),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr('readOnly')), value: app.shareReadOnly, onChanged: (v) => app.change(() => app.shareReadOnly = v)),
              FilledButton.icon(onPressed: app.startSharing, icon: const Icon(Icons.wifi_tethering), label: Text(tr('startSharing'))),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(10)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('pairingCode'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                  SelectableText(groupedCode(s.code), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: 1.5)),
                  const SizedBox(height: 8),
                  Text(tr('address'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                  for (final ip in _ips) SelectableText('$ip:${s.port}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Text(s.root, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                ]),
              ),
              const SizedBox(height: 10),
              OutlinedButton(onPressed: app.stopSharing, child: Text(tr('stopSharing'))),
            ],
            const SizedBox(height: 16),
            Row(children: [
              Expanded(child: Text(tr('nearby'), style: const TextStyle(fontWeight: FontWeight.w600))),
              TextButton.icon(
                  onPressed: () => showDialog<void>(context: context, builder: (_) => const ConnectionDialog(host: '')),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(tr('connect'))),
            ]),
            for (final f in _found.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.devices_outlined),
                title: Text(f.name),
                subtitle: Text('${f.host}:${f.port}'),
                onTap: () {
                  Navigator.pop(context);
                  showDialog<void>(context: context, builder: (_) => ConnectionDialog(host: f.host, port: f.port));
                },
              ),
          ]);
        },
      );
}

/// Search over the name index; results follow each keystroke.
Future<void> showSearch(BuildContext context) => showDialog<void>(context: context, builder: (_) => const _SearchBox());

class _SearchBox extends StatefulWidget {
  const _SearchBox();
  @override
  State<_SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<_SearchBox> {
  List<Hit> _hits = [];
  String _q = '';
  int _cursor = 0;
  late bool _here = false;
  final Pane _pane = app.pane;
  bool _asking = false;

  /// While the first scan runs, more matches keep turning up.
  late final Timer _more = Timer.periodic(const Duration(seconds: 1), (_) {
    if (app.search.building && !_asking && _q.trim().isNotEmpty) _run(again: true);
  });

  @override
  void initState() {
    super.initState();
    _more;
  }

  @override
  void dispose() {
    _more.cancel();
    super.dispose();
  }

  Future<void> _run({bool again = false}) async {
    final q = _q;
    _asking = true;
    final h = await app.search.search(q, under: _here ? _pane.path : null);
    if (mounted && q == _q) {
      setState(() {
        _asking = false;
        final at = again && _cursor > 0 && _cursor < _hits.length ? _hits[_cursor].path : null;
        _hits = h;
        _cursor = at == null ? 0 : max(0, h.indexWhere((x) => x.path == at));
      });
    }
  }

  void _open(Hit h) {
    Navigator.pop(context);
    if (h.isDir) {
      _pane.go(null, h.path);
    } else {
      _pane.go(null, p.dirname(h.path), select: h.path);
    }
  }

  void _move(int d) => setState(() => _cursor = (_cursor + d).clamp(0, _hits.isEmpty ? 0 : _hits.length - 1));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final phone = MediaQuery.sizeOf(context).width < 700;
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: phone ? const EdgeInsets.all(8) : const EdgeInsets.fromLTRB(24, 70, 24, 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 560),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
          },
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                autofocus: true,
                decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: '${tr('search')}  (a b, *.pdf)'),
                onChanged: (v) {
                  _q = v;
                  _run();
                },
                onSubmitted: (_) {
                  if (_hits.isNotEmpty) _open(_hits[_cursor]);
                },
              ),
            ),
            ListenableBuilder(
              listenable: app,
              builder: (_, _) => Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Row(children: [
                  ChoiceChip(label: Text(tr('searchAll')), selected: !_here, onSelected: (_) => setState(() {
                    _here = false;
                    _run();
                  })),
                  const SizedBox(width: 6),
                  if (_pane.conn == null && !_pane.isHome)
                    ChoiceChip(label: Text(tr('searchHere')), selected: _here, onSelected: (_) => setState(() {
                      _here = true;
                      _run();
                    })),
                  const Spacer(),
                  Flexible(
                    child: Text(app.search.building ? tr('indexing', ['${app.search.indexed}']) : tr('items', ['${app.search.indexed}']),
                        overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                  ),
                ]),
              ),
            ),
            if (_hits.isNotEmpty) const Divider(),
            Flexible(
              child: _hits.isEmpty
                  ? Padding(padding: const EdgeInsets.all(28), child: Text(_q.trim().isEmpty ? '' : tr('noResults'), style: TextStyle(color: cs.onSurfaceVariant)))
                  : ListView.builder(
                      itemCount: _hits.length,
                      itemBuilder: (_, i) {
                        final h = _hits[i];
                        final (ic, col) = iconFor(Entry(h.path, h.name, h.isDir, h.size, h.modified), cs);
                        return Material(
                          color: i == _cursor && !Platform.isAndroid ? cs.primary.withValues(alpha: 0.14) : Colors.transparent,
                          child: ListTile(
                            dense: true,
                            leading: Icon(ic, color: col),
                            title: Text(h.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(p.dirname(h.path), maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: h.isDir || phone ? null : Text(formatSize(h.size), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
                            onTap: () => _open(h),
                          ),
                        );
                      },
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Shown on Android until file access is granted.
class StorageGate extends StatelessWidget {
  const StorageGate({super.key});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Image.asset('assets/icon.png', width: 88, height: 88),
            const SizedBox(height: 20),
            Text(tr('storageWhy'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 20),
            FilledButton(onPressed: Native.requestStorageAccess, child: Text(tr('grant'))),
          ]),
        ),
      );
}
