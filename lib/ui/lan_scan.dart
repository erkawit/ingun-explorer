import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/lan_scan.dart';
import '../core/lan_system.dart';
import '../core/native.dart';
import '../core/natural.dart';
import '../core/nearby.dart';
import '../core/peer.dart';
import '../core/share/handoff.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../lan.dart';
import '../state.dart';
import 'dialogs.dart';
import 'lan_text.dart';
import 'share_text.dart';

/// The devices on the network, as a table on wide screens and cards on phones.
Future<void> showLanScan(BuildContext context) => showDialog<void>(context: context, builder: (_) => const LanScanDialog());

IconData lanIcon(LanDevice d) => switch (d.kind) {
      LanKind.router => Icons.router_outlined,
      LanKind.printer => Icons.print_outlined,
      LanKind.phone => Icons.smartphone,
      LanKind.computer => Icons.desktop_windows_outlined,
      LanKind.storage => Icons.dns_outlined,
      LanKind.tv => Icons.tv,
      LanKind.camera => Icons.videocam_outlined,
      LanKind.other => Icons.devices_other,
    };

enum LanSort { name, ip, mac, maker, ping }

/// This device comes first and empty texts last, whichever way the table is sorted.
List<LanDevice> sortLan(List<LanDevice> l, LanSort by, bool desc, [String Function(LanDevice)? shown]) {
  shown ??= (d) => d.name;
  int text(String a, String b) => a.isEmpty == b.isEmpty ? (desc ? naturalCompare(b, a) : naturalCompare(a, b)) : (a.isEmpty ? 1 : -1);
  return l
    ..sort((a, b) {
      if (a.self != b.self) return a.self ? -1 : 1;
      final c = switch (by) {
        LanSort.name => text(shown!(a), shown(b)),
        LanSort.mac => text(a.mac, b.mac),
        LanSort.maker => text(a.maker, b.maker),
        LanSort.ping => (a.ms ?? 1e9).compareTo(b.ms ?? 1e9) * (desc ? -1 : 1),
        LanSort.ip => ipNumber(a.ip).compareTo(ipNumber(b.ip)) * (desc ? -1 : 1),
      };
      return c != 0 ? c : ipNumber(a.ip).compareTo(ipNumber(b.ip));
    });
}

/// The person's own name for the device, or else the one it gives itself.
String lanName(LanDevice d) {
  final n = d.self ? '' : app.lanNames.of(d);
  return n.isEmpty ? d.name : n;
}

/// Asks for a name that only this device shows.
Future<void> nameLanDevice(BuildContext context, LanDevice d) async {
  final before = app.lanNames.of(d);
  final n = await showDialog<String>(context: context, builder: (_) => _NameDialog(device: d, before: before));
  if (n != null) app.change(() => app.lanNames.set(d, n));
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.device, required this.before});
  final LanDevice device;
  final String before;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.before)..selection = TextSelection(baseOffset: 0, extentOffset: widget.before.length);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.device;
    void save() => Navigator.pop(context, _text.text);
    return AlertDialog(
      title: Text(tl('nameIt')),
      content: SizedBox(
        width: 400,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text([if (d.name.isNotEmpty) d.name, d.ip].join('  ·  '), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 14),
          TextField(
            controller: _text,
            autofocus: true,
            maxLength: 60,
            decoration: InputDecoration(labelText: tr('name'), hintText: tl('nameHint'), counterText: ''),
            onSubmitted: (_) => save(),
          ),
          const SizedBox(height: 12),
          Text(tl(d.mac.isEmpty ? 'nameByIp' : 'nameHelp'), style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ]),
      ),
      actions: [
        if (widget.before.isNotEmpty) TextButton(onPressed: () => Navigator.pop(context, ''), child: Text(tr('remove'))),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('cancel'))),
        FilledButton(onPressed: save, child: Text(tr('save'))),
      ],
    );
  }
}

class LanScanDialog extends StatefulWidget {
  const LanScanDialog({super.key});
  @override
  State<LanScanDialog> createState() => _LanScanDialogState();
}

class _LanScanDialogState extends State<LanScanDialog> {
  static String _lastRange = '';
  final _range = TextEditingController(text: _lastRange);
  List<String> _nets = [], _own = [];
  bool _ready = false;
  String? _error;
  LanSort _by = LanSort.ip;
  bool _desc = false;

  // What to send, fixed when the window opens.
  final _files = app.pane.selection;
  final _from = app.pane.conn;
  late final _receivers = Receivers(() {
    if (mounted) setState(() {});
  });

  @override
  void initState() {
    super.initState();
    _receivers;
    unawaited(_networks(opening: true));
  }

  /// Finds this device's address and fills in its whole network, 1 to 254. A
  /// range typed since the window opened stays.
  Future<void> _networks({bool opening = false}) async {
    final before = _nets;
    final l = await ownRanges();
    final own = await localAddresses();
    if (!mounted) return;
    setState(() {
      _ready = true;
      _nets = l;
      _own = own;
      if (!lan.running && l.isNotEmpty && (opening ? !l.contains(_range.text) : _range.text.trim().isEmpty || (before.contains(_range.text) && !l.contains(_range.text)))) {
        _range.text = l.first;
      }
    });
  }

  @override
  void dispose() {
    _lastRange = _range.text;
    _receivers.close();
    _range.dispose();
    super.dispose();
  }

  /// This device's own addresses in the chosen range.
  String get _here {
    final ips = parseRange(_range.text, _own)?.toSet() ?? {};
    return _own.where(ips.contains).join(', ');
  }

  Future<void> _scan() async {
    if (lan.running) return lan.stop();
    // Perhaps another Wi-Fi by now.
    await _networks();
    if (!mounted || lan.running) return;
    final ips = parseRange(_range.text, _own);
    setState(() => _error = ips == null ? tl(_nets.isEmpty && _range.text.trim().isEmpty ? 'noNetwork' : 'badRange') : null);
    if (ips == null) return;
    FocusScope.of(context).unfocus();
    if (app.deviceName.isEmpty) app.deviceName = await Native.deviceName();
    await lan.start(ips, ownName: app.deviceName);
  }

  // ---- what a device can do

  void _connect(LanDevice d, ConnKind kind) {
    final old = app.connections.where((c) => c.host == d.ip && c.kind == kind).firstOrNull;
    Navigator.pop(context);
    if (old != null) {
      unawaited(app.pane.go(old, old.startPath));
    } else {
      showDialog<void>(
        context: context,
        builder: (_) => ConnectionDialog(host: d.ip, kind: kind, name: lanName(d), port: kind == ConnKind.peer ? d.peerPort : (kind == ConnKind.smb && !d.ports.contains(445) ? 139 : null)),
      );
    }
  }

  void _send(NearbyDevice to) {
    Navigator.pop(context);
    _files.isEmpty ? app.say(tr('csSelect')) : unawaited(app.share.send(to, _files, _from));
  }

  /// Things to press, the most useful first.
  List<(IconData, String, VoidCallback)> _actions(LanDevice d) {
    // Nothing is sent to this device itself.
    if (d.self) return const [];
    final to = _receivers.at(d.ip);
    final web = [for (final p in const [80, 443, 8080]) if (d.ports.contains(p)) p].firstOrNull;
    return [
      if (to != null) (Icons.wifi_tethering, 'CloudShare', () => _send(to)),
      if (d.hasFiles) (Icons.folder_shared_outlined, tl('files'), () => _connect(d, ConnKind.smb)),
      if (d.peerPort != null) (Icons.lan_outlined, tr('ipTransfer'), () => _connect(d, ConnKind.peer)),
      if (d.ports.contains(21)) (Icons.folder_open, 'FTP', () => _connect(d, ConnKind.ftp)),
      if (web != null)
        (Icons.language, tl('web'), () => unawaited(Handoff.openUrl('${web == 443 ? 'https' : 'http'}://${d.ip}${web == 8080 ? ':8080' : ''}/'))),
    ];
  }

  /// Marks this device in the list.
  Widget _me() {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(6)),
      child: Text(tl('me'), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: cs.onPrimary)),
    );
  }

  /// Services that this app has no button for.
  static String _rest(LanDevice d) => {
        for (final p in d.ports)
          if (!const {21, 80, 139, 443, 445, 8080, 42042}.contains(p)) lanPorts[p]!
      }.join(' · ');

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    app.say(ts('copied', [text.contains('\n') ? tl('found', ['${text.split('\n').length - 1}']) : text]));
  }

  void _copyAll(List<LanDevice> l) => _copy([
        [tr('name'), 'IP', 'MAC', tl('maker'), 'Ping', tl('services')].join('\t'),
        for (final d in l) [lanName(d), d.ip, d.mac, d.maker, d.ms == null ? '' : formatMs(d.ms!), {for (final p in d.ports) lanPorts[p]!}.join(' ')].join('\t')
      ].join('\n'));

  // ---- pictures

  Widget _dot(LanDevice d) => Tooltip(
        message: d.answered ? '' : tl('quiet'),
        child: Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: d.answered ? const Color(0xFF2FA66A) : null,
            border: d.answered ? null : Border.all(color: Theme.of(context).colorScheme.onSurfaceVariant, width: 1.5),
          ),
        ),
      );

  Widget _chip((IconData, String, VoidCallback) a) {
    final cs = Theme.of(context).colorScheme;
    final main = a.$2 == 'CloudShare';
    return Material(
      color: main ? cs.primary : cs.primary.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: a.$3,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(a.$1, size: 15, color: main ? cs.onPrimary : cs.primary),
            const SizedBox(width: 5),
            Text(a.$2, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: main ? cs.onPrimary : cs.primary)),
          ]),
        ),
      ),
    );
  }

  String _makerText(LanDevice d) => d.maker.isEmpty && d.madeUpMac ? tl('random') : d.maker;

  void _details(LanDevice d) => showDialog<void>(
        context: context,
        builder: (c) => ListenableBuilder(
          listenable: Listenable.merge([lan, app]),
          builder: (c, _) {
            final cs = Theme.of(c).colorScheme;
            final given = app.lanNames.of(d).isNotEmpty;
            final rows = [
              if (given) (tl('ownName'), d.name),
              ('IP', d.ip),
              ('MAC', d.mac),
              (tl('maker'), _makerText(d)),
              (tl('model'), d.model),
              (tl('group'), d.workgroup),
              ('Ping', d.ms != null ? formatMs(d.ms!) : (d.answered ? '' : tl('quiet'))),
              (tl('services'), [for (final p in d.ports) '${lanPorts[p]} ($p)'].join(', ')),
            ].where((r) => r.$2.isNotEmpty);
            return AlertDialog(
              title: Row(children: [Icon(lanIcon(d), color: cs.primary), const SizedBox(width: 10), Expanded(child: Text(lanName(d).isEmpty ? d.ip : lanName(d))),
                if (d.self) _me() else IconButton(tooltip: tl('nameIt'), onPressed: () => nameLanDevice(c, d), icon: const Icon(Icons.edit_outlined, size: 20)),
              ]),
              content: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    for (final (k, v) in rows)
                      Row(children: [
                        SizedBox(width: 92, child: Text(k, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant))),
                        Expanded(child: SelectableText(v)),
                        if (k == 'IP' || k == 'MAC')
                          IconButton(tooltip: tr('copy'), visualDensity: VisualDensity.compact, iconSize: 16, onPressed: () => _copy(v), icon: const Icon(Icons.copy))
                        else
                          const SizedBox(height: 34),
                      ]),
                    if (d.mac.isEmpty && LanSystem.hidesMac)
                      Padding(padding: const EdgeInsets.only(top: 6), child: Text(tl('noMac'), style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant))),
                    const SizedBox(height: 14),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final a in _actions(d))
                        _chip((a.$1, a.$2, () {
                          Navigator.pop(c);
                          a.$3();
                        }))
                    ]),
                  ]),
                ),
              ),
              actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('close')))],
            );
          },
        ),
      );

  static const _wide = [(LanSort.name, 26), (LanSort.ip, 14), (LanSort.mac, 17), (LanSort.maker, 18), (LanSort.ping, 9)];

  Widget _header() {
    final cs = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant);
    final text = {LanSort.name: tr('name'), LanSort.ip: 'IP', LanSort.mac: 'MAC', LanSort.maker: tl('maker'), LanSort.ping: tl('ping')};
    return Container(
      color: cs.surfaceContainerLow,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
      height: 34,
      child: Row(children: [
        const SizedBox(width: 48),
        for (final (k, w) in _wide)
          Expanded(
            flex: w,
            child: InkWell(
              onTap: () => setState(() {
                _desc = _by == k && !_desc;
                _by = k;
              }),
              child: Row(children: [
                Flexible(child: Text(text[k]!, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
                if (_by == k) Icon(_desc ? Icons.arrow_drop_down : Icons.arrow_drop_up, size: 18, color: cs.primary),
              ]),
            ),
          ),
        Expanded(flex: 34, child: Text(tl('services'), style: style)),
      ]),
    );
  }

  Widget _pencil(LanDevice d) => IconButton(
        tooltip: tl('nameIt'),
        visualDensity: VisualDensity.compact,
        iconSize: 15,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        onPressed: () => nameLanDevice(context, d),
        icon: const Icon(Icons.edit_outlined),
      );

  Widget _row(LanDevice d) {
    final cs = Theme.of(context).colorScheme;
    final soft = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    Widget cell(int w, String t, [TextStyle? s]) =>
        Expanded(flex: w, child: Padding(padding: const EdgeInsets.only(right: 8), child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: s ?? const TextStyle(fontSize: 13))));
    final acts = _actions(d), rest = _rest(d);
    return InkWell(
      onTap: () => _details(d),
      child: Container(
        constraints: const BoxConstraints(minHeight: 42),
        padding: const EdgeInsets.fromLTRB(20, 5, 20, 5),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant))),
        child: Row(children: [
          _dot(d),
          const SizedBox(width: 11),
          Icon(lanIcon(d), size: 18, color: cs.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            flex: 26,
            child: Row(children: [
              Flexible(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(lanName(d).isEmpty ? '–' : lanName(d),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  if (app.lanNames.of(d).isNotEmpty && d.name.isNotEmpty) Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: soft.copyWith(fontSize: 12)),
                ]),
              ),
              d.self ? Padding(padding: const EdgeInsets.only(left: 8), child: _me()) : _pencil(d),
              const SizedBox(width: 6),
            ]),
          ),
          cell(14, d.ip),
          cell(17, d.mac.isEmpty ? '–' : d.mac, soft),
          cell(18, _makerText(d).isEmpty ? '–' : _makerText(d), soft),
          cell(9, d.ms == null ? '–' : formatMs(d.ms!), soft),
          Expanded(
            flex: 34,
            child: Wrap(spacing: 6, runSpacing: 5, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final a in acts) _chip(a),
              if (rest.isNotEmpty) Text(rest, style: soft.copyWith(fontSize: 12)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _card(LanDevice d) {
    final cs = Theme.of(context).colorScheme;
    final acts = _actions(d), rest = _rest(d);
    final about = [if (lanName(d) != d.name && d.name.isNotEmpty) d.name, if (lanName(d).isNotEmpty) d.ip, if (_makerText(d).isNotEmpty) _makerText(d), if (d.ms != null) formatMs(d.ms!)].join('  ·  ');
    return InkWell(
      onTap: () => _details(d),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(lanIcon(d), size: 24, color: d.answered ? cs.primary : cs.onSurfaceVariant)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(lanName(d).isEmpty ? d.ip : lanName(d), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              if (about.isNotEmpty) Text(about, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
              if (d.mac.isNotEmpty) Text(d.mac, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
              if (!d.answered) Text(tl('quiet'), style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
              if (acts.isNotEmpty || rest.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    for (final a in acts) _chip(a),
                    if (rest.isNotEmpty) Text(rest, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                  ]),
                ),
            ]),
          ),
          if (d.self) _me() else IconButton(tooltip: tl('nameIt'), iconSize: 19, color: cs.onSurfaceVariant, onPressed: () => nameLanDevice(context, d), icon: const Icon(Icons.edit_outlined)),
        ]),
      ),
    );
  }

  Widget _note(IconData i, String t, {Widget? action}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(9)),
      child: Row(children: [Icon(i, size: 18, color: cs.onSurfaceVariant), const SizedBox(width: 10), Expanded(child: Text(t, style: const TextStyle(fontSize: 13))), ?action]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context), table = size.width >= 860;
    return Dialog(
      insetPadding: EdgeInsets.all(size.width < 600 ? 8 : 16),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120, maxHeight: 760),
        child: ListenableBuilder(
          listenable: Listenable.merge([lan, app, app.share]),
          builder: (context, _) {
            final l = sortLan(lan.devices, _by, _desc, lanName);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 8, 0),
                child: Row(children: [
                  Icon(Icons.travel_explore, color: cs.primary),
                  const SizedBox(width: 10),
                  Expanded(child: Text(tl('scan'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
                  if (l.isNotEmpty) IconButton(tooltip: tl('copyAll'), onPressed: () => _copyAll(l), icon: const Icon(Icons.copy_all_outlined)),
                  IconButton(tooltip: tr('close'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
                ]),
              ),
              Padding(padding: const EdgeInsets.fromLTRB(20, 2, 20, 12), child: Text(tl('help'), style: TextStyle(color: cs.onSurfaceVariant))),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: TextField(
                      controller: _range,
                      enabled: !lan.running,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: tl('range'),
                        hintText: '192.168.1.1-254',
                        helperText: _here.isEmpty ? null : '${tl('me')}: $_here',
                        errorText: _error,
                        errorMaxLines: 3,
                        suffixIcon: _nets.length < 2
                            ? null
                            : PopupMenuButton<String>(
                                tooltip: tr('adapter'),
                                icon: const Icon(Icons.expand_more),
                                itemBuilder: (_) => [for (final n in _nets) PopupMenuItem(value: n, child: Text(n))],
                                onSelected: (v) => setState(() => _range.text = v),
                              ),
                      ),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _scan(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    height: 40,
                    child: FilledButton.icon(
                      onPressed: _ready ? _scan : null,
                      style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                      icon: Icon(lan.running ? Icons.stop : Icons.search, size: 19),
                      label: Text(tl(lan.running ? 'stop' : 'start')),
                    ),
                  ),
                ]),
              ),
              if (!app.share.on)
                _note(Icons.wifi_tethering_off, tl('shareOff'), action: TextButton(onPressed: () => unawaited(app.share.set(true)), child: Text(tl('turnOn'))))
              else if (_files.isNotEmpty)
                _note(Icons.wifi_tethering, tl('sending', ['${_files.length}'])),
              SizedBox(height: 3, child: lan.running ? LinearProgressIndicator(value: lan.done < lan.total ? lan.done / lan.total : null) : null),
              if (table && l.isNotEmpty) _header(),
              Expanded(
                child: l.isEmpty
                    ? Center(child: Text(lan.running ? '' : tl(lan.finished ? 'none' : 'first'), style: TextStyle(color: cs.onSurfaceVariant)))
                    : ListView.builder(itemCount: l.length, itemBuilder: (_, i) => table ? _row(l[i]) : _card(l[i])),
              ),
              if (lan.running || lan.finished)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 9, 20, 11),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${tl('found', ['${l.length}'])}${lan.done < lan.total ? '   ·   ${tl('progress', ['${lan.done}', '${lan.total}'])}' : ''}',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    if (LanSystem.hidesMac && l.isNotEmpty) Text(tl('noMac'), style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
                  ]),
                ),
            ]);
          },
        ),
      ),
    );
  }
}
