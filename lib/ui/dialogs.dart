import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/clouds.dart';
import '../core/dav.dart';
import '../core/drives.dart';
import '../core/cloud_vfs.dart';
import '../core/native.dart';
import '../core/oauth.dart';
import '../core/peer.dart';
import '../core/rename.dart';
import '../core/share/handoff.dart';
import '../core/transfer.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'cloud_text.dart';
import 'drives.dart';
import 'drives_text.dart';

/// Checks for name clashes, asks once, then queues the transfer.
Future<void> sendFiles(BuildContext context, List<Entry> items, ConnSpec? from, ConnSpec? to, String dir,
    {required bool move}) async {
  if (items.isEmpty) return;
  var conflict = Conflict.keepBoth;
  final sameFolder = from?.id == to?.id && app.vfs(from).parent(items.first.path) == dir;
  if (!sameFolder) {
    int clash;
    try {
      final there = {for (final e in await app.vfs(to).list(dir)) caseless ? e.name.toLowerCase() : e.name};
      clash = items.where((e) => there.contains(caseless ? e.name.toLowerCase() : e.name)).length;
    } catch (e) {
      app.say(describeError(e));
      return;
    }
    if (clash > 0) {
      if (!context.mounted) return;
      final c = await showDialog<Conflict>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('conflict', ['$clash'])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('cancel'))),
            TextButton(onPressed: () => Navigator.pop(c, Conflict.skip), child: Text(tr('skip'))),
            TextButton(onPressed: () => Navigator.pop(c, Conflict.replace), child: Text(tr('replace'))),
            FilledButton(onPressed: () => Navigator.pop(c, Conflict.keepBoth), child: Text(tr('keepBoth'))),
          ],
        ),
      );
      if (c == null) return;
      conflict = c;
    }
  }
  unawaited(app.transfer(items, from, to, dir, move: move, conflict: conflict));
}

Future<void> pasteInto(BuildContext context, Pane pane) async {
  if (pane.isHome) return;
  var c = app.clip;
  // Files copied in Windows Explorer win when they are newer than ours.
  final sys = await Native.clipboardFiles();
  if (sys.isNotEmpty && (c == null || c.conn != null || !_same(sys, [for (final e in c.entries) e.path]))) {
    final items = [for (final s in sys) ?await app.vfs(null).stat(s)];
    c = FileClip(items, null, false);
  }
  if (c == null || !context.mounted) return;
  await sendFiles(context, c.entries, c.conn, pane.conn, pane.path, move: c.cut);
  if (c.cut) app.change(() => app.clip = null);
}

bool _same(List<String> a, List<String> b) => a.length == b.length && a.toSet().containsAll(b);

Future<String?> askName(BuildContext context, String title, String initial, {bool file = false}) {
  final c = TextEditingController(text: initial);
  // Leave the extension out of the selection: it rarely changes.
  final dot = file ? initial.lastIndexOf('.') : -1;
  c.selection = TextSelection(baseOffset: 0, extentOffset: dot > 0 ? dot : initial.length);
  return showDialog<String>(
    context: context,
    builder: (d) => StatefulBuilder(builder: (d, set) {
      final ok = validName(c.text);
      void done() {
        if (ok) Navigator.pop(d, c.text);
      }

      return AlertDialog(
        title: Text(title),
        content: SizedBox(
            width: 380,
            child: TextField(controller: c, autofocus: true, onChanged: (_) => set(() {}), onSubmitted: (_) => done())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(tr('cancel'))),
          FilledButton(onPressed: ok ? done : null, child: const Text('OK')),
        ],
      );
    }),
  );
}

Future<void> renameSelection(BuildContext context, Pane pane) async {
  final s = pane.selection;
  if (s.isEmpty) return;
  if (s.length > 1) {
    await showDialog<void>(context: context, builder: (_) => BatchRename(pane: pane, items: s));
    return;
  }
  final n = await askName(context, tr('rename'), s.first.name, file: !s.first.isDir);
  if (n == null || n == s.first.name) return;
  await app.rename(pane, [(s.first.path, pane.vfs.join(pane.vfs.parent(s.first.path), n))]);
}

Future<void> newFolderIn(BuildContext context, Pane pane) async {
  if (pane.isHome) return;
  final n = await askName(context, tr('newFolder'), tr('newFolder'));
  if (n != null) await app.newFolder(pane, n);
}

class BatchRename extends StatefulWidget {
  const BatchRename({super.key, required this.pane, required this.items});
  final Pane pane;
  final List<Entry> items;
  @override
  State<BatchRename> createState() => _BatchRenameState();
}

class _BatchRenameState extends State<BatchRename> {
  final rule = RenameRule();
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    List<String> names;
    var bad = <int>{};
    try {
      names = rule.apply(widget.items);
    } on FormatException {
      names = [for (final e in widget.items) e.name];
      bad = {-1};
    }
    final mine = {for (final e in widget.items) e.name};
    final others = {for (final e in widget.pane.entries) if (!mine.contains(e.name)) e.name.toLowerCase()};
    final seen = <String, int>{};
    for (var i = 0; i < names.length; i++) {
      final k = names[i].toLowerCase();
      if (!validName(names[i]) || others.contains(k)) bad.add(i);
      final first = seen[k];
      if (first != null) bad.addAll([first, i]);
      seen[k] = i;
    }
    final changed = [for (var i = 0; i < names.length; i++) if (names[i] != widget.items[i].name) i].length;
    Widget field(String label, String value, void Function(String) f, {double? width, TextInputType? type}) => SizedBox(
          width: width,
          child: TextFormField(
              initialValue: value,
              keyboardType: type,
              decoration: InputDecoration(labelText: label),
              onChanged: (v) => setState(() => f(v))),
        );
    return AlertDialog(
      title: Text('${tr('batchRename')} (${widget.items.length})'),
      content: SizedBox(
        width: 640,
        height: 460,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: field(tr('find'), '', (v) => rule.find = v)),
            const SizedBox(width: 8),
            Expanded(child: field(tr('replaceWith'), '', (v) => rule.replace = v)),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: field(tr('pattern'), rule.pattern, (v) => rule.pattern = v)),
            const SizedBox(width: 8),
            field(tr('startNumber'), '1', (v) => rule.start = int.tryParse(v) ?? 1, width: 110, type: TextInputType.number),
          ]),
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(tr('patternHelp'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))),
          Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            FilterChip(label: Text(tr('useRegex')), selected: rule.regex, onSelected: (v) => setState(() => rule.regex = v)),
            for (final (l, t) in [(LetterCase.keep, 'Aa'), (LetterCase.lower, 'aa'), (LetterCase.upper, 'AA')])
              ChoiceChip(label: Text(t), selected: rule.letters == l, onSelected: (_) => setState(() => rule.letters = l)),
          ]),
          const SizedBox(height: 8),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(8)),
              child: ListView.builder(
                itemCount: names.length,
                itemBuilder: (_, i) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: Row(children: [
                    Expanded(child: Text(widget.items[i].name, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant))),
                    const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward, size: 14)),
                    Expanded(
                        child: Text(names[i],
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: bad.contains(i) ? cs.error : null, fontWeight: names[i] != widget.items[i].name ? FontWeight.w600 : null))),
                  ]),
                ),
              ),
            ),
          ),
          if (bad.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(tr('nameClash'), style: TextStyle(color: cs.error))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('cancel'))),
        FilledButton(
          onPressed: bad.isNotEmpty || changed == 0 || _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  final v = widget.pane.vfs;
                  final ok = await app.rename(widget.pane, [
                    for (var i = 0; i < names.length; i++)
                      if (names[i] != widget.items[i].name)
                        (widget.items[i].path, v.join(v.parent(widget.items[i].path), names[i]))
                  ]);
                  if (!context.mounted) return;
                  ok ? Navigator.pop(context) : setState(() => _busy = false);
                },
          child: Text('${tr('rename')} ($changed)'),
        ),
      ],
    );
  }
}

class ConnectionDialog extends StatefulWidget {
  const ConnectionDialog({super.key, this.edit, this.host, this.port, this.kind = ConnKind.peer, this.name = ''});
  final ConnSpec? edit;

  /// What to connect to on [host], and what to call it.
  final ConnKind kind;
  final String name;
  final String? host;
  final int? port;
  @override
  State<ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends State<ConnectionDialog> {
  late final ConnSpec c;
  late final TextEditingController _port;
  List<NetworkInterface> _nics = [];
  bool _busy = false;
  String? _error;
  int _kindTick = 0;

  /// Ends the wait for the browser.
  Completer<void>? _signing;

  /// WebDAV: the address as it is typed, and whether to pin the drive.
  late String _address;
  late bool _pin;

  @override
  void initState() {
    super.initState();
    final e = widget.edit;
    c = e == null
        ? ConnSpec(id: 'c${DateTime.now().microsecondsSinceEpoch}', kind: widget.host != null || widget.kind == ConnKind.dav ? widget.kind : ConnKind.smb, name: widget.name, host: widget.host ?? '', port: widget.port)
        : (ConnSpec.fromJson(Map.of(e.toJson()))
          ..password = e.password
          ..proxyPassword = e.proxyPassword);
    _port = TextEditingController(text: '${c.port}');
    _address = c.kind == ConnKind.dav ? addressOf(c) : '';
    _pin = e == null || app.isPinned(e, e.startPath);
    unawaited(NetworkInterface.list(type: InternetAddressType.IPv4).then((l) {
      if (mounted) setState(() => _nics = l);
    }));
  }

  void _kind(ConnKind k) => setState(() {
        if (c.port == ConnSpec.defaultPort(c.kind)) _port.text = '${ConnSpec.defaultPort(k)}';
        c.kind = k;
        c.port = int.tryParse(_port.text) ?? ConnSpec.defaultPort(k);
        _kindTick++;
      });

  /// The service that the address belongs to; null for any other.
  CloudService? get _service {
    bool same(String a, String b) => a.replaceFirst(RegExp(r'/+$'), '').toLowerCase() == b.replaceFirst(RegExp(r'/+$'), '').toLowerCase();
    return cloudServices.where((s) => s.address.isEmpty ? c.name == s.name : same(s.address, _address.trim())).firstOrNull;
  }

  void _choose(CloudService? s) => setState(() {
        // A name that a person typed stays.
        if (c.name.isEmpty || cloudServices.any((x) => x.name == c.name)) c.name = s?.name ?? '';
        if (s != null && s.address.isNotEmpty || cloudServices.any((x) => x.address == _address)) _address = s?.address ?? '';
        _kindTick++;
      });

  /// Has the person sign in to [l] with the browser and connects.
  Future<void> _signIn(CloudLogin l) async {
    final stop = _signing = Completer<void>();
    setState(() {
      _busy = true;
      _error = null;
    });
    final kind = c.kind, host = c.host, before = c.password;
    c.kind = l.kind;
    // Its own checks of the certificate must not be off from another kind.
    c.allowBadCert = false;
    app.signingIn = tcl('waiting');
    app.notice();
    String? wrong;
    try {
      await CloudKeys.signIn(c, open: Handoff.openUrl, cancelled: stop.future, page: tcl('signedIn'));
      final v = Vfs.open(c) as CloudVfs;
      try {
        c.user = await v.account();
      } finally {
        unawaited(v.close());
      }
      c.host = Uri.parse(l.authorize).host;
      if (c.name.isEmpty || cloudServices.any((s) => s.name == c.name)) {
        // Two accounts of one service need telling apart.
        final twin = app.connections.any((x) => x.kind == l.kind && x.id != c.id);
        c.name = twin && c.user.isNotEmpty ? '${l.name} (${c.user})' : l.name;
      }
    } on SignInCancelled {
      wrong = '';
    } catch (e) {
      wrong = describeError(e);
    } finally {
      app.signingIn = null;
      app.notice();
      _signing = null;
    }
    if (!mounted) return;
    if (wrong != null) {
      c
        ..kind = kind
        ..host = host
        ..password = before;
      setState(() {
        _busy = false;
        _error = wrong!.isEmpty ? null : wrong;
      });
      return;
    }
    await _save(true);
  }

  @override
  void dispose() {
    _signing?.complete();
    super.dispose();
  }

  void _tidyHost() {
    c.host = c.host.trim();
    // People paste addresses like ftp://host:2121/ or 192.168.1.5:42042.
    final m = RegExp(r'^(?:(?:ftps?|smb|http)://|\\\\)?([^/:\\]+)(?::(\d+))?[/\\]?$').firstMatch(c.host);
    if (m != null) {
      c.host = m[1]!;
      if (m[2] != null) c.port = int.parse(m[2]!);
    }
  }

  /// Sending files to this device itself makes no sense.
  Future<bool> _isSelf() async {
    if (c.kind != ConnKind.peer || c.proxy != ProxyKind.none || !await isThisDevice(c.host, c.port, sharedPort: app.server?.port)) return false;
    if (mounted) {
      setState(() {
        _busy = false;
        _error = tr('ownAddress');
      });
    }
    return true;
  }

  /// Looks up what the server offers and connects straight to the choice.
  Future<void> _find() async {
    setState(() {
      _tidyHost();
      _port.text = '${c.port}';
      _error = null;
      _kindTick++;
    });
    if (await _isSelf() || !mounted) return;
    final path = await pickDrive(context, c);
    if (path == null || !mounted) return;
    setState(() {
      c.name = connectionName(c.name, widget.name.isEmpty ? c.host : widget.name, c.startPath, path);
      c.startPath = path;
      _kindTick++;
    });
    await _save(true);
  }

  Future<void> _save(bool open) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final dav = c.kind == ConnKind.dav, cloud = c.kind.cloud;
    if (c.kind.signsIn) {
      // Its address is known.
    } else if (!dav) {
      _tidyHost();
    } else if (!readAddress(c, _address)) {
      setState(() {
        _busy = false;
        _error = tcl('badAddress');
      });
      return;
    }
    if (await _isSelf()) return;
    if (open) {
      if (dav) {
        try {
          await DavVfs.locate(c).timeout(const Duration(seconds: 40));
          _address = addressOf(c);
        } catch (e) {
          if (mounted) {
            setState(() {
              _busy = false;
              _error = describeError(e);
            });
          }
          return;
        }
      }
      final v = Vfs.open(c);
      try {
        await v.list(c.startPath).timeout(const Duration(seconds: 40));
      } catch (e) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = describeError(e);
          });
        }
        unawaited(v.close());
        return;
      }
      unawaited(v.close());
    }
    await app.saveConnection(c);
    final old = widget.edit;
    if (cloud && old != null && old.startPath != c.startPath) app.unpin(c, old.startPath);
    if (cloud) _pin ? app.pin(c, [c.startPath]) : app.unpin(c, c.startPath);
    if (open) unawaited(app.pane.go(c, c.startPath));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget text(String label, String v, void Function(String) f, {bool secret = false, TextInputType? type, String? hint}) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: TextFormField(
            key: ValueKey('$label$_kindTick'),
            initialValue: v,
            obscureText: secret,
            autocorrect: !secret,
            enableSuggestions: false,
            keyboardType: type,
            decoration: InputDecoration(labelText: label, hintText: hint),
            onChanged: f,
          ),
        );
    Widget pick<T>(String label, T v, Map<T, String> m, void Function(T) f) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: DropdownButtonFormField<T>(
            initialValue: v,
            isExpanded: true,
            decoration: InputDecoration(labelText: label),
            items: [for (final e in m.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))],
            onChanged: (x) => setState(() => f(x as T)),
          ),
        );
    final peer = c.kind == ConnKind.peer, dav = c.kind == ConnKind.dav, signs = c.kind.signsIn;
    final logins = [for (final l in CloudLogin.all) if (l.ready) l];
    const other = CloudService('', '');
    final nics = {'': tr('automatic'), for (final n in _nics) n.name: '${n.name} (${n.addresses.first.address})'};
    if (!nics.containsKey(c.interfaceName)) nics[c.interfaceName] = c.interfaceName;
    return AlertDialog(
      title: Text(widget.edit != null ? tr('edit') : c.kind.cloud ? tcl('add') : tr('addConnection')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            if (!signs) SegmentedButton<ConnKind>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: ConnKind.smb, label: Text('SMB')),
                ButtonSegment(value: ConnKind.ftp, label: Text('FTP')),
                ButtonSegment(value: ConnKind.peer, label: Text('IP')),
                ButtonSegment(value: ConnKind.dav, label: Text('Cloud')),
              ],
              selected: {c.kind},
              onSelectionChanged: _busy ? null : (s) => _kind(s.first),
            ),
            if (!signs) const SizedBox(height: 14),
            if (_signing != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(children: [
                  const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 12),
                  Expanded(child: Text(tcl('waiting'))),
                ]),
              )
            else if (dav && widget.edit == null && logins.isNotEmpty) ...[
              Text(tcl('signIn'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              const SizedBox(height: 8),
              for (final l in logins)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FilledButton.tonalIcon(onPressed: _busy ? null : () => _signIn(l), icon: const Icon(Icons.cloud_outlined, size: 20), label: Text(l.name)),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 14),
                child: Text(tcl('orOther'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ),
            ] else if (signs) ...[
              Text('${CloudLogin.of(c.kind).name}  ${c.user}', style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(height: 10),
              if (CloudLogin.of(c.kind).ready)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilledButton.tonalIcon(onPressed: _busy ? null : () => _signIn(CloudLogin.of(c.kind)), icon: const Icon(Icons.login, size: 20), label: Text(tcl('again'))),
                ),
              const SizedBox(height: 16),
            ],
            if (dav)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: DropdownButtonFormField<CloudService>(
                  key: ValueKey('service$_kindTick'),
                  initialValue: _service ?? other,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tcl('service')),
                  items: [
                    for (final s in cloudServices) DropdownMenuItem(value: s, child: Text(s.name)),
                    DropdownMenuItem(value: other, child: Text(tcl('other'))),
                  ],
                  onChanged: (s) => _choose(s == other ? null : s),
                ),
              ),
            text(tr('name'), c.name, (v) => c.name = v),
            if (dav) ...[
              text(tcl(_service?.address.isEmpty ?? true ? 'yours' : 'address'), _address, (v) => setState(() => _address = v), type: TextInputType.url, hint: 'https://cloud.example.com'),
              if (RegExp(r'^\s*(http|webdav|dav)://', caseSensitive: false).hasMatch(_address))
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Text(tcl('plain'), style: TextStyle(fontSize: 12, color: cs.error)),
                ),
            ] else if (!signs) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: text(tr('host'), c.host, (v) => setState(() => c.host = v), type: TextInputType.url, hint: '192.168.1.10')),
              const SizedBox(width: 8),
              SizedBox(
                width: 100,
                child: TextField(
                    controller: _port,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(labelText: tr('port')),
                    onChanged: (v) => c.port = int.tryParse(v) ?? c.port),
              ),
            ]),
            if (!peer && !signs) text(tr('user'), c.user, (v) => c.user = v),
            if (!signs) text(tr(peer ? 'pairingCode' : 'password'), c.password, (v) => c.password = v, secret: !peer),
            if (dav)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Text(tcl('appPassword'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ),
            if (c.kind == ConnKind.smb) text(tr('domain'), c.domain, (v) => c.domain = v),
            text(tr('startFolder'), c.startPath, (v) => c.startPath = v.startsWith('/') ? v : '/$v'),
            if (c.kind == ConnKind.ftp) ...[
              pick(tr('security'), c.tls, {TlsMode.none: tr('none'), TlsMode.explicit: tr('tlsExplicit'), TlsMode.implicit: tr('tlsImplicit')},
                  (v) => c.tls = v),
            ],
            if (dav && (_service?.address.isEmpty ?? true) || c.kind == ConnKind.ftp && c.tls != TlsMode.none)
              CheckboxListTile(
                  value: c.allowBadCert,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(tr('allowBadCert')),
                  onChanged: (v) => setState(() => c.allowBadCert = v!)),
            if (dav || signs)
              CheckboxListTile(
                  value: _pin,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(tcl('pin')),
                  onChanged: (v) => setState(() => _pin = v!)),
            if (dav || signs) const SizedBox(height: 14),
            if (c.kind == ConnKind.smb)
              CheckboxListTile(
                  value: c.oldServer,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(tr('oldServer')),
                  onChanged: (v) => setState(() => c.oldServer = v!)),
            if (!dav && !signs) Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 16),
              child: FilledButton.tonalIcon(
                  onPressed: _busy || c.host.trim().isEmpty ? null : _find, icon: const Icon(Icons.manage_search, size: 20), label: Text(td('find'))),
            ),
            pick(tr('adapter'), c.interfaceName, nics, (v) => c.interfaceName = v),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(onPressed: Native.vpnSettings, icon: const Icon(Icons.vpn_key_outlined, size: 18), label: Text(tr('openVpn'))),
            ),
            const SizedBox(height: 4),
            pick(tr('proxy'), c.proxy, {ProxyKind.none: tr('none'), ProxyKind.socks5: 'SOCKS5', ProxyKind.http: 'HTTP CONNECT'}, (v) => c.proxy = v),
            if (c.proxy != ProxyKind.none) ...[
              Row(children: [
                Expanded(child: text('${tr('proxy')}: ${tr('host')}', c.proxyHost, (v) => c.proxyHost = v.trim())),
                const SizedBox(width: 8),
                SizedBox(width: 100, child: text(tr('port'), '${c.proxyPort}', (v) => c.proxyPort = int.tryParse(v) ?? 1080, type: TextInputType.number)),
              ]),
              text('${tr('proxy')}: ${tr('user')}', c.proxyUser, (v) => c.proxyUser = v),
              text('${tr('proxy')}: ${tr('password')}', c.proxyPassword, (v) => c.proxyPassword = v, secret: true),
            ],
            Text(tr('passwordNote'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: cs.error))),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('cancel'))),
        TextButton(onPressed: _busy ? null : () => _save(false), child: Text(tr('save'))),
        FilledButton(
            onPressed: _busy ? null : () => _save(true),
            child: _busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('connect'))),
      ],
    );
  }
}

