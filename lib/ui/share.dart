import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/natural.dart';
import '../core/share/accounts.dart';
import '../core/share/handoff.dart';
import '../core/share/mail.dart';
import '../core/share/telegram.dart';
import '../core/share/zip_writer.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'keys.dart';
import 'pane.dart' show touchUi;
import 'share_text.dart';

ShareAccounts get shareAccounts => ShareAccounts.of(app.dataDir);

const _lineGreen = Color(0xFF06A94D), _telegramBlue = Color(0xFF2495D3), _mailRed = Color(0xFFD9654B);

/// Everything one can do with the chosen files to pass them on, in the order shown.
List<(String, IconData, Color?, void Function(BuildContext, Pane))> get shareActions => [
      (ts('line'), Icons.chat_bubble, _lineGreen, shareLine),
      (ts('telegram'), Icons.telegram, _telegramBlue, shareTelegram),
      (ts('email'), Icons.mail, _mailRed, shareEmail),
      if (!Platform.isLinux) (ts('otherApps'), Icons.ios_share, null, shareOther),
      (tr('copy'), Icons.copy, null, copySelection),
      (ts('compress'), Icons.folder_zip_outlined, null, compressSelection),
    ];

/// The buttons under a preview.
class ShareBar extends StatelessWidget {
  const ShareBar({super.key, required this.pane, this.onDone});
  final Pane pane;

  /// Called before an action, with the context that action should use.
  final BuildContext Function(BuildContext)? onDone;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final cs = Theme.of(context).colorScheme;
        final all = shareActions;
        final across = box.maxWidth < 92.0 * all.length ? 3 : all.length;
        final width = min(120.0, (box.maxWidth - 12) / across);
        return Padding(
          padding: const EdgeInsets.all(6),
          child: Center(
            heightFactor: 1,
            child: SizedBox(
              width: width * across,
              child: Wrap(children: [
                for (final (label, icon, color, run) in all)
                  SizedBox(
                    width: width,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => run(onDone?.call(context) ?? context, pane),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
                        child: Column(children: [
                          Icon(icon, size: 22, color: color ?? cs.primary),
                          const SizedBox(height: 4),
                          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                        ]),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
        );
      });
}

/// The same buttons for a phone, where the preview has no room of its own.
Future<void> showShareSheet(BuildContext context, Pane pane) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: ShareBar(
              pane: pane,
              onDone: (_) {
                Navigator.pop(c);
                return context;
              }),
        ),
      ),
    );

// ---- getting files ready

/// Runs [work]; when it takes longer than a moment, shows how far it is.
Future<T?> _busy<T>(BuildContext context, String title, Future<T> Function(void Function(double), CancelToken) work) async {
  final at = ValueNotifier<double?>(null);
  final cancel = CancelToken();
  final nav = Navigator.of(context, rootNavigator: true);
  Route<void>? route;
  final wait = Timer(const Duration(milliseconds: 300), () {
    if (!context.mounted) return;
    route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(title),
          content: SizedBox(
              width: 320,
              child: ValueListenableBuilder(
                  valueListenable: at, builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 5, borderRadius: BorderRadius.circular(3)))),
          actions: [TextButton(onPressed: cancel.cancel, child: Text(tr('cancel')))],
        ),
      ),
    );
    unawaited(nav.push(route!));
  });
  try {
    return await work((v) => at.value = v, cancel);
  } on ShareCancelled {
    return null;
  } catch (e) {
    app.say(describeError(e));
    return null;
  } finally {
    wait.cancel();
    if (route?.isActive ?? false) nav.removeRoute(route!);
  }
}

/// A folder for copies made only to be sent. Another app may still be reading
/// the last ones, so they stay for a day.
Future<Directory> _outbox() async {
  final d = await Directory(p.join(Directory.systemTemp.path, 'ingun-share')).create(recursive: true);
  final old = DateTime.now().subtract(const Duration(days: 1));
  for (final e in d.listSync(followLinks: false)) {
    try {
      if (e.statSync().modified.isBefore(old)) e.deleteSync(recursive: true);
    } on FileSystemException {
      // Still in use.
    }
  }
  return d.createTemp();
}

/// The chosen items as files on this device: folders are packed, and what is
/// on a server is fetched first. Null when that failed or was cancelled.
Future<List<String>?> _filesOf(BuildContext context, Pane pane) async {
  var paths = await _local(context, pane);
  if (paths == null || paths.isEmpty || !context.mounted) return null;
  if (paths.any(FileSystemEntity.isDirectorySync)) {
    final box = (await _outbox()).path;
    if (!context.mounted) return null;
    paths = await _busy(context, ts('compressing'), (progress, cancel) async {
      final out = <String>[];
      for (final f in paths!) {
        if (FileSystemEntity.isDirectorySync(f)) {
          final z = freePath(box, zipName([f]));
          await zipFiles([f], z, progress: progress, cancel: cancel);
          out.add(z);
        } else {
          out.add(f);
        }
      }
      return out;
    });
  }
  return paths;
}

Future<List<String>?> _local(BuildContext context, Pane pane) async {
  final s = pane.selection;
  if (pane.conn == null) return [for (final e in s) e.path];
  final r = await app.transfer(s, pane.conn, null, (await _outbox()).path, move: false, record: false);
  return r.clean ? [for (final (_, b) in r.pairs) b] : null;
}

// ---- the actions

void copySelection(BuildContext context, Pane pane) {
  final n = pane.selection.length;
  if (n == 0) return;
  app.setClip(pane, false);
  app.say(ts('copied', ['$n']));
}

Future<void> compressSelection(BuildContext context, Pane pane) async {
  if (pane.selection.isEmpty) return;
  final conn = pane.conn, dir = pane.path;
  final paths = await _local(context, pane);
  if (paths == null || paths.isEmpty || !context.mounted) return;
  // Search results and the like can come from elsewhere; the archive goes beside its files.
  final target = freePath(p.dirname(paths.first), paths.length > 1 && conn != null ? '${pane.title}.zip'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_') : zipName(paths));
  final made = await _busy(context, ts('compressing'), (progress, cancel) async {
    await zipFiles(paths, target, progress: progress, cancel: cancel);
    return true;
  });
  if (made != true) return;
  if (conn != null) {
    final e = await app.vfs(null).stat(target);
    final r = await app.transfer([e!], null, conn, dir, move: false, record: false);
    if (!r.clean) return;
  } else {
    app.search.touched(target);
    if (pane.path == p.dirname(target) && pane.conn == null) await pane.refresh(quiet: true, select: target);
  }
  app.say(ts('zipped', [p.basename(target)]));
}

Future<void> shareOther(BuildContext context, Pane pane) async {
  final f = await _filesOf(context, pane);
  if (f != null && !await Handoff.system(f)) app.say(tr('cannotOpen'));
}

Future<void> shareLine(BuildContext context, Pane pane) async {
  final f = await _filesOf(context, pane);
  if (f != null && context.mounted) await _handTo(context, ShareApp.line, f);
}

/// Opens the other app with the files. True when it is now up to the person there.
Future<bool> _handTo(BuildContext context, ShareApp to, List<String> files) async {
  final name = ts(to.name);
  switch (await Handoff.to(to, files)) {
    case Handed.chooser:
      return true;
    case Handed.paste:
      app.say(ts('pasteThere', [name, keysText('Ctrl+V')]));
      return true;
    case Handed.single:
      final box = (await _outbox()).path;
      if (!context.mounted) return false;
      final z = freePath(box, zipName(files));
      final ok = await _busy(context, ts('compressing'), (progress, cancel) async {
        await zipFiles(files, z, progress: progress, cancel: cancel);
        return true;
      });
      if (ok != true) return false;
      app.say(ts('onePacked', [name]));
      return await Handoff.to(to, [z]) == Handed.chooser;
    case Handed.missing:
      if (context.mounted) await showMissingApp(context, name, _download(to));
      return false;
  }
}

/// Says that an app is not installed and offers the page it comes from.
Future<void> showMissingApp(BuildContext context, String name, String url) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(ts('appMissing', [name])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('close'))),
          FilledButton(
              onPressed: () {
                Navigator.pop(c);
                Handoff.openUrl(url);
              },
              child: Text(ts('getApp'))),
        ],
      ),
    );

String _download(ShareApp a) => Platform.isIOS
    ? 'https://apps.apple.com/app/${a == ShareApp.line ? 'id443904275' : 'id686449807'}'
    : Platform.isAndroid
    ? 'https://play.google.com/store/apps/details?id=${a == ShareApp.line ? 'jp.naver.line.android' : 'org.telegram.messenger'}'
    : a == ShareApp.line
        ? 'https://www.line.me/en/'
        : 'https://desktop.telegram.org/';

Future<void> shareTelegram(BuildContext context, Pane pane) async {
  await shareAccounts.load();
  if (!context.mounted) return;
  final f = await _filesOf(context, pane);
  if (f == null || !context.mounted) return;
  await showDialog<void>(context: context, builder: (_) => _TelegramDialog(files: f, home: context));
}

Future<void> shareEmail(BuildContext context, Pane pane) async {
  await shareAccounts.load();
  if (!context.mounted) return;
  final f = await _filesOf(context, pane);
  if (f == null || !context.mounted) return;
  await showDialog<void>(context: context, builder: (_) => _MailDialog(files: f));
}

// ---- dialogs

class _Frame extends StatelessWidget {
  const _Frame({required this.title, required this.children, this.actions = const []});
  final String title;
  final List<Widget> children, actions;
  @override
  Widget build(BuildContext context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 700),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 8, 4),
              child: Row(children: [
                Expanded(child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
                IconButton(tooltip: tr('close'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
              ]),
            ),
            Flexible(child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 4, 20, 16), children: children)),
            if (actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: OverflowBar(alignment: MainAxisAlignment.end, spacing: 8, overflowSpacing: 8, overflowAlignment: OverflowBarAlignment.end, children: actions),
              ),
          ]),
        ),
      );
}

Widget _note(BuildContext c, String t) => Text(t, style: TextStyle(fontSize: 13, color: Theme.of(c).colorScheme.onSurfaceVariant));
Widget _wrong(BuildContext c, String t) =>
    Padding(padding: const EdgeInsets.only(top: 10), child: Text(t, style: TextStyle(fontSize: 13, color: Theme.of(c).colorScheme.error)));
Widget _head(String t) => Padding(padding: const EdgeInsets.only(top: 16, bottom: 4), child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)));

class _Files extends StatelessWidget {
  const _Files(this.files);
  final List<String> files;
  @override
  Widget build(BuildContext context) => _note(
      context, '${files.length == 1 ? p.basename(files.first) : tr('items', ['${files.length}'])}  ·  ${formatSize(files.fold(0, (a, f) => a + FileStat.statSync(f).size))}');
}

class _TelegramDialog extends StatefulWidget {
  const _TelegramDialog({required this.files, required this.home});
  final List<String> files;

  /// What stays when this dialog closes.
  final BuildContext home;
  @override
  State<_TelegramDialog> createState() => _TelegramDialogState();
}

class _TelegramDialogState extends State<_TelegramDialog> {
  final _text = TextEditingController();

  /// Shrinks as files arrive, so trying again sends nothing twice.
  late final _left = [...widget.files];
  CancelToken? _cancel;
  double _done = 0;
  String? _error;

  @override
  void dispose() {
    _cancel?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _send(TelegramBot b, TelegramChat to) async {
    final big = _left.where((f) => FileStat.statSync(f).size > TelegramApi.maxFile).firstOrNull;
    if (big != null) return setState(() => _error = ts('tooBig', [p.basename(big), '50 MB']));
    final cancel = CancelToken();
    setState(() {
      _cancel = cancel;
      _done = 0;
      _error = null;
    });
    final api = TelegramApi(b.token);
    final total = max(1, _left.fold(0, (a, f) => a + FileStat.statSync(f).size));
    final id = to.id;
    var before = 0;
    try {
      while (_left.isNotEmpty) {
        final f = _left.first;
        await api.sendFile(to, f, caption: _left.length == widget.files.length ? _text.text.trim() : '', cancel: cancel, progress: (n) {
          if (mounted) setState(() => _done = (before + n) / total);
        });
        before += FileStat.statSync(f).size;
        _left.removeAt(0);
      }
      if (to.id != id) await shareAccounts.save();
      app.say(ts('sent', [to.name]));
      if (mounted) Navigator.pop(context);
    } on ShareCancelled {
      if (mounted) setState(() => _cancel = null);
    } catch (e) {
      if (mounted) {
        setState(() {
          _cancel = null;
          _error = describeError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: shareAccounts,
        builder: (context, _) {
          final busy = _cancel != null;
          return _Frame(title: ts('sendTelegram'), children: [
            _Files(_left),
            if (busy) ...[
              const SizedBox(height: 18),
              LinearProgressIndicator(value: _done >= 1 ? null : _done, minHeight: 6, borderRadius: BorderRadius.circular(3)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: _note(context, '${ts('sending')} ${(_done * 100).floor()}%')),
                TextButton(onPressed: _cancel!.cancel, child: Text(tr('cancel'))),
              ]),
            ] else ...[
              if (_error != null) _wrong(context, _error!),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.telegram, color: _telegramBlue, size: 32),
                title: Text(ts('telegramApp')),
                subtitle: Text(ts('telegramAppHelp')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(context);
                  _handTo(widget.home, ShareApp.telegram, _left);
                },
              ),
              _head(ts('savedChats')),
              _note(context, ts('savedChatsHelp')),
              if (shareAccounts.bots.isNotEmpty) ...[
                const SizedBox(height: 10),
                TextField(controller: _text, maxLength: 1000, minLines: 1, maxLines: 4, decoration: InputDecoration(labelText: ts('message'), counterText: '')),
                for (final b in shareAccounts.bots)
                  for (final c in b.chats)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(radius: 16, child: Text(c.name.isEmpty ? '?' : c.name.characters.first)),
                      title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text('@${b.name}'),
                      trailing: FilledButton(onPressed: () => _send(b, c), child: Text(ts('send'))),
                    ),
              ],
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(onPressed: () => connectTelegram(context), icon: const Icon(Icons.add, size: 18), label: Text(ts('addChat'))),
              ),
            ],
          ]);
        },
      );
}

Future<void> connectTelegram(BuildContext context) => showDialog<void>(context: context, builder: (_) => const _ConnectTelegram());

class _ConnectTelegram extends StatefulWidget {
  const _ConnectTelegram();
  @override
  State<_ConnectTelegram> createState() => _ConnectTelegramState();
}

class _ConnectTelegramState extends State<_ConnectTelegram> {
  final _token = TextEditingController(text: shareAccounts.bots.lastOrNull?.token);
  final _code = TelegramApi.newCode();
  var _cancel = CancelToken();
  String? _bot, _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // A bot from before only needs the next person or group.
    if (_token.text.isNotEmpty) _check();
  }

  @override
  void dispose() {
    _cancel.cancel();
    _token.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final token = _token.text.trim();
    if (!TelegramApi.tokenShape.hasMatch(token)) return setState(() => _error = ts('badToken'));
    final cancel = _cancel = CancelToken();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = TelegramApi(token), name = await api.me();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _bot = name;
      });
      final chat = await api.waitForStart(_code, cancel);
      await shareAccounts.addChat(token, name, chat);
      app.say(shareAccounts.kept ? ts('connected', [chat.name]) : ts('notKept'));
      if (mounted) Navigator.pop(context);
    } on ShareCancelled {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _bot = null;
        _error = e is TelegramError && (e.code == 401 || e.code == 404) ? ts('badToken') : describeError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final person = 'https://t.me/$_bot?start=$_code', group = 'https://t.me/$_bot?startgroup=$_code';
    return _Frame(title: ts('addChat'), children: [
      _head('1'),
      Text(ts('botStep1')),
      const SizedBox(height: 8),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(onPressed: () => Handoff.openUrl('https://t.me/BotFather'), icon: const Icon(Icons.open_in_new, size: 16), label: const Text('BotFather')),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: _token,
        enabled: !_busy && _bot == null,
        // Whoever sees the token can use the bot.
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(labelText: ts('botToken'), hintText: '123456789:AA…',
            suffixIcon: _bot == null
                ? null
                : IconButton(
                    tooltip: tr('edit'),
                    onPressed: () {
                      _cancel.cancel();
                      setState(() => _bot = null);
                    },
                    icon: const Icon(Icons.edit_outlined, size: 18))),
        onSubmitted: (_) => _check(),
      ),
      if (_error != null) _wrong(context, _error!),
      const SizedBox(height: 10),
      if (_bot == null)
        FilledButton(onPressed: _busy ? null : _check, child: Text(tr('connect')))
      else ...[
        _head('2'),
        Text(ts('botStep2')),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(onPressed: () => Handoff.openUrl(person), icon: const Icon(Icons.telegram, size: 18), label: Text(ts('openBot'))),
          OutlinedButton.icon(onPressed: () => Handoff.openUrl(group), icon: const Icon(Icons.group_add_outlined, size: 18), label: Text(ts('addGroup'))),
          OutlinedButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: person));
                app.say(ts('linkCopied'));
              },
              icon: const Icon(Icons.link, size: 18),
              label: Text(ts('copyLink'))),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Expanded(child: _note(context, ts('waiting'))),
        ]),
      ],
      const SizedBox(height: 14),
      _note(context, tr('passwordNote')),
    ]);
  }
}

class _MailDialog extends StatefulWidget {
  const _MailDialog({required this.files});
  final List<String> files;
  @override
  State<_MailDialog> createState() => _MailDialogState();
}

class _MailDialogState extends State<_MailDialog> {
  final _to = TextEditingController(), _text = TextEditingController();
  late final _subject = TextEditingController(text: widget.files.map(p.basename).take(3).join(', '));

  /// Null is the mail app on this device.
  MailAccount? _from = shareAccounts.mail.firstOrNull;
  bool _busy = false;
  String? _error;

  /// Gmail's limit, and what most other servers take.
  static const _most = 25 * 1000 * 1000;

  @override
  void dispose() {
    _to.dispose();
    _text.dispose();
    _subject.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final a = _from, to = parseAddresses(_to.text);
    if (a == null) {
      final ok = await Handoff.mailApp(widget.files, to: to ?? [], subject: _subject.text, text: _text.text);
      if (!mounted) return;
      if (!ok) return setState(() => _error = ts('noMailApp'));
      Navigator.pop(context);
      return;
    }
    if (to == null) return setState(() => _error = ts('badAddress'));
    final size = widget.files.fold(0, (n, f) => n + FileStat.statSync(f).size);
    if (a.isGmail && size > _most) return setState(() => _error = ts('tooBig', [tr('items', ['${widget.files.length}']), '25 MB']));
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await sendMail(a, to: to, subject: _subject.text, text: _text.text, paths: widget.files);
      await shareAccounts.wrote(to);
      app.say(ts('sent', [to.join(', ')]));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is MailSignInError ? ts('wrongSignIn') : describeError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: shareAccounts,
        builder: (context, _) {
          final mail = shareAccounts.mail;
          final typed = _from != null || Handoff.mailTakesText;
          return _Frame(
            title: ts('sendEmail'),
            actions: [FilledButton.icon(onPressed: _busy ? null : _send, icon: const Icon(Icons.send, size: 18), label: Text(ts(_from == null ? 'openMailApp' : 'send')))],
            children: [
              _Files(widget.files),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('${_from?.address}${mail.length}'),
                initialValue: _from?.address ?? '',
                isExpanded: true,
                decoration: InputDecoration(labelText: ts('from')),
                items: [
                  for (final a in mail) DropdownMenuItem(value: a.address, child: Text(a.address, overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: '', child: Text(ts('mailApp'), overflow: TextOverflow.ellipsis)),
                ],
                onChanged: _busy ? null : (v) => setState(() => _from = mail.where((a) => a.address == v).firstOrNull),
              ),
              if (_from == null) Padding(padding: const EdgeInsets.only(top: 6), child: _note(context, ts('mailAppHelp'))),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            final a = await addMailAccount(context);
                            if (a != null && mounted) setState(() => _from = a);
                          },
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(ts('addMail'))),
              ),
              if (typed) ...[
                const SizedBox(height: 8),
                TextField(controller: _to, enabled: !_busy, autofocus: !touchUi, keyboardType: TextInputType.emailAddress, decoration: InputDecoration(labelText: ts('to'))),
                if (shareAccounts.recent.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final r in shareAccounts.recent.take(5))
                        ActionChip(
                            label: Text(r),
                            onPressed: () {
                              final has = parseAddresses(_to.text) ?? [];
                              if (!has.contains(r)) _to.text = [...has, r].join(', ');
                            }),
                    ]),
                  ),
                const SizedBox(height: 10),
                TextField(controller: _subject, enabled: !_busy, decoration: InputDecoration(labelText: ts('subject'))),
                const SizedBox(height: 10),
                TextField(controller: _text, enabled: !_busy, minLines: 3, maxLines: 8, decoration: InputDecoration(labelText: ts('message'))),
              ],
              if (_error != null) _wrong(context, _error!),
              if (_busy) const Padding(padding: EdgeInsets.only(top: 14), child: LinearProgressIndicator()),
            ],
          );
        },
      );
}

Future<MailAccount?> addMailAccount(BuildContext context) => showDialog<MailAccount>(context: context, builder: (_) => const _AddMail());

enum _MailKind { gmail, outlook, other }

class _AddMail extends StatefulWidget {
  const _AddMail();
  @override
  State<_AddMail> createState() => _AddMailState();
}

class _AddMailState extends State<_AddMail> {
  var _kind = _MailKind.gmail;
  final _address = TextEditingController(), _password = TextEditingController();
  final _name = TextEditingController(), _host = TextEditingController(), _port = TextEditingController(text: '587'), _user = TextEditingController();
  var _security = MailSecurity.startTls;
  bool _anyCert = false, _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_address, _password, _name, _host, _port, _user]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final address = _address.text.trim(), port = int.tryParse(_port.text) ?? 0;
    if (!validAddress(address)) return setState(() => _error = ts('badAddress'));
    if (_kind == _MailKind.other && (_host.text.trim().isEmpty || port < 1 || port > 65535)) return setState(() => _error = ts('mailServer'));
    final a = _kind == _MailKind.gmail
        ? MailAccount.gmail(address, _password.text)
        : MailAccount(
            address: address, name: _name.text.trim(), host: _host.text.trim(), port: port, security: _security,
            // An internal server may take mail from its own network without a sign-in.
            user: _password.text.isEmpty ? '' : (_user.text.trim().isEmpty ? address : _user.text.trim()), password: _password.text, allowBadCert: _anyCert);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await checkMail(a);
      await shareAccounts.addMail(a);
      if (!shareAccounts.kept) app.say(ts('notKept'));
      if (mounted) Navigator.pop(context, a);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is MailSignInError ? ts('wrongSignIn') : describeError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 10);
    Widget field(TextEditingController c, String label, {bool secret = false, TextInputType? type}) => TextField(
        controller: c, enabled: !_busy, obscureText: secret, autocorrect: false, enableSuggestions: false, keyboardType: type, decoration: InputDecoration(labelText: label));
    final outlook = _kind == _MailKind.outlook;
    return _Frame(
      title: ts('addMail'),
      actions: [
        if (outlook)
          FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('close')))
        else
          FilledButton(onPressed: _busy ? null : _save, child: Text(tr('connect'))),
      ],
      children: [
        SegmentedButton<_MailKind>(
          showSelectedIcon: false,
          segments: [
            const ButtonSegment(value: _MailKind.gmail, label: Text('Gmail')),
            const ButtonSegment(value: _MailKind.outlook, label: Text('Outlook')),
            ButtonSegment(value: _MailKind.other, label: Text(ts('workMail'), overflow: TextOverflow.ellipsis)),
          ],
          selected: {_kind},
          onSelectionChanged: _busy
              ? null
              : (s) => setState(() {
                    _kind = s.first;
                    _error = null;
                  }),
        ),
        const SizedBox(height: 14),
        if (outlook)
          Text(ts('outlookHelp'))
        else ...[
          field(_address, ts('emailAddress'), type: TextInputType.emailAddress),
          gap,
          if (_kind == _MailKind.gmail) ...[
            Text(ts('gmailHelp')),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                  onPressed: () => Handoff.openUrl('https://myaccount.google.com/apppasswords'), icon: const Icon(Icons.open_in_new, size: 16), label: Text(ts('makeAppPassword'))),
            ),
            gap,
            field(_password, ts('appPassword'), secret: true),
          ] else ...[
            field(_name, ts('yourName')),
            gap,
            Row(children: [
              Expanded(flex: 3, child: field(_host, ts('mailServer'))),
              const SizedBox(width: 8),
              Expanded(child: field(_port, tr('port'), type: TextInputType.number)),
            ]),
            gap,
            DropdownButtonFormField<MailSecurity>(
              initialValue: _security,
              decoration: InputDecoration(labelText: tr('security')),
              items: [
                const DropdownMenuItem(value: MailSecurity.startTls, child: Text('STARTTLS')),
                const DropdownMenuItem(value: MailSecurity.tls, child: Text('SSL/TLS')),
                DropdownMenuItem(value: MailSecurity.none, child: Text(tr('none'))),
              ],
              onChanged: (v) => setState(() {
                _security = v!;
                _port.text = switch (v) { MailSecurity.startTls => '587', MailSecurity.tls => '465', MailSecurity.none => '25' };
              }),
            ),
            gap,
            field(_user, tr('user')),
            gap,
            field(_password, tr('password'), secret: true),
            if (_security != MailSecurity.none)
              CheckboxListTile(
                  contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, title: Text(tr('allowBadCert')), value: _anyCert, onChanged: (v) => setState(() => _anyCert = v!)),
          ],
          gap,
          _note(context, tr('passwordNote')),
        ],
        if (_error != null) _wrong(context, _error!),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 14), child: LinearProgressIndicator()),
      ],
    );
  }
}

/// The saved accounts, for the settings.
class ShareAccountsList extends StatefulWidget {
  const ShareAccountsList({super.key});
  @override
  State<ShareAccountsList> createState() => _ShareAccountsListState();
}

class _ShareAccountsListState extends State<ShareAccountsList> {
  @override
  void initState() {
    super.initState();
    shareAccounts.load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: shareAccounts,
        builder: (context, _) {
          Widget row(IconData i, Color c, String title, String sub, VoidCallback remove) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(i, color: c),
                title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(tooltip: tr('remove'), onPressed: remove, icon: const Icon(Icons.delete_outline, size: 20)),
              );
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final b in shareAccounts.bots)
              for (final c in b.chats) row(Icons.telegram, _telegramBlue, c.name, '@${b.name}', () => shareAccounts.removeChat(b, c)),
            for (final a in shareAccounts.mail) row(Icons.mail, _mailRed, a.address, a.host, () => shareAccounts.removeMail(a)),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(onPressed: () => connectTelegram(context), icon: const Icon(Icons.telegram, size: 18), label: Text(ts('addChat'))),
              OutlinedButton.icon(onPressed: () => addMailAccount(context), icon: const Icon(Icons.mail_outline, size: 18), label: Text(ts('addMail'))),
            ]),
            const SizedBox(height: 8),
            _note(context, ts('lineNote')),
          ]);
        },
      );
}
