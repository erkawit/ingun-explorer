import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/drives.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import 'drives_text.dart';
import 'pane.dart';

/// Shows what the server of [spec] offers this sign-in. Returns the path to
/// connect to, or null.
Future<String?> pickDrive(BuildContext context, ConnSpec spec) =>
    showDialog<String>(context: context, builder: (_) => DrivePicker(spec: spec));

IconData driveIcon(DriveKind k) => switch (k) {
      DriveKind.share || DriveKind.hidden => Icons.folder_shared_outlined,
      DriveKind.disk => Icons.storage,
      DriveKind.home => Icons.home_outlined,
      DriveKind.folder => Icons.folder_outlined,
    };

class DrivePicker extends StatefulWidget {
  const DrivePicker({super.key, required this.spec, this.vfs});
  final ConnSpec spec;

  /// Stands in for the server in tests.
  final Vfs? vfs;
  @override
  State<DrivePicker> createState() => _DrivePickerState();
}

class _DrivePickerState extends State<DrivePicker> {
  // Its own connection: this one is not saved yet, or is being changed.
  late final Vfs _vfs = widget.vfs ?? Vfs.open(widget.spec);
  final _before = <String>[];
  String _at = '/';
  List<Drive>? _drives;
  final _access = <String, bool?>{};
  String? _error;

  /// The server could not be asked, so nothing is known about its drives.
  bool _unreached = false;
  int _load = 0;

  bool get _top => _at == '/';

  @override
  void initState() {
    super.initState();
    unawaited(_list('/'));
  }

  @override
  void dispose() {
    _load++;
    unawaited(_vfs.close());
    super.dispose();
  }

  Future<void> _list(String at) async {
    final id = ++_load;
    setState(() {
      _at = at;
      _drives = _error = null;
    });
    try {
      final l = await findDrives(_vfs, at).timeout(const Duration(seconds: 40));
      if (id != _load) return;
      setState(() => _drives = l);
      for (final d in l) {
        if (_access.containsKey(d.path)) continue;
        final ok = await canOpen(_vfs, d);
        if (id != _load) return;
        setState(() => _access[d.path] = ok);
      }
    } catch (e) {
      if (id != _load) return;
      setState(() {
        _error = describeError(e);
        _unreached = e is SocketException || e is TimeoutException;
      });
    }
  }

  void _into(Drive d) {
    _before.add(_at);
    unawaited(_list(d.path));
  }

  /// What was not meant for everyone appears once it is known to open.
  List<Drive> get _shown => [
        for (final d in _drives ?? const <Drive>[])
          if ((d.kind != DriveKind.disk && d.kind != DriveKind.hidden) || _access[d.path] == true) d
      ];

  Widget _row(Drive d) {
    final cs = Theme.of(context).colorScheme;
    final closed = _access[d.path] == false;
    final about = closed
        ? td('noAccess')
        : d.note.isNotEmpty
            ? d.note
            : switch (d.kind) {
                DriveKind.disk => td('disk'),
                DriveKind.hidden => td('hidden'),
                DriveKind.home => '${td('home')}  ${d.path}',
                _ => '',
              };
    return ListTile(
      dense: !touchUi,
      enabled: !closed,
      contentPadding: const EdgeInsets.only(left: 12, right: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      leading: Icon(closed ? Icons.lock_outline : driveIcon(d.kind), color: closed ? null : cs.primary),
      title: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
      subtitle: about.isEmpty ? null : Text(about, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: closed ? null : IconButton(tooltip: td('inside'), onPressed: () => _into(d), icon: const Icon(Icons.chevron_right)),
      onTap: () => Navigator.pop(context, d.path),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = _shown;
    final soft = TextStyle(color: cs.onSurfaceVariant);
    final noShares = _top && widget.spec.kind == ConnKind.smb && !(_error != null && _unreached);
    // Hidden shares may still turn up while the server is being asked.
    final asking = _error == null && (_drives == null || (l.isEmpty && _drives!.any((d) => !_access.containsKey(d.path))));
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      title: Row(children: [
        if (_top)
          Icon(Icons.dns_outlined, color: cs.primary)
        else
          IconButton(tooltip: tr('back'), visualDensity: VisualDensity.compact, onPressed: () => unawaited(_list(_before.removeLast())), icon: const Icon(Icons.arrow_back)),
        const SizedBox(width: 10),
        Expanded(
            child: Text(_top ? td('title', [widget.spec.host]) : _at,
                maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
      ]),
      content: SizedBox(
        width: 440,
        height: 360,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (l.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 6), child: Text(td('help'), style: soft)),
          Expanded(
            child: asking
                ? const Center(child: CircularProgressIndicator())
                : l.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(12),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            if (_error != null) Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: cs.error)),
                            if (_error != null && noShares) const SizedBox(height: 10),
                            if (_error == null || noShares) Text(td(noShares ? 'noneShared' : 'none'), textAlign: TextAlign.center, style: soft),
                          ]),
                        ),
                      )
                    // The rows draw on a surface of their own, so that they stay inside the list.
                    : Material(type: MaterialType.transparency, child: ListView(children: [for (final d in l) _row(d)])),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('cancel'))),
        TextButton(onPressed: _drives == null ? null : () => Navigator.pop(context, _at), child: Text(td(_top ? 'all' : 'here'))),
      ],
    );
  }
}
