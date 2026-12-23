import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/native.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'eject_text.dart';
import 'pane.dart';
import 'place_text.dart';

bool canEject(Volume v) => v.removable || v.network || v.picked;

IconData volumeIcon(Volume v) => v.network
    ? Icons.lan_outlined
    : v.removable
        ? Icons.usb
        : v.picked
            ? Icons.folder_open
        : Platform.isAndroid || Platform.isIOS
            ? Icons.smartphone
            : Icons.storage;

/// Ejects a drive or disconnects a network drive, asking first where that is
/// more than unplugging, and says how it went.
Future<void> ejectVolume(BuildContext context, Volume v) async {
  if (Platform.isAndroid && !await _ask(context, te('eject'), te('android'), te('settings'))) return;
  if (!context.mounted) return;
  // Windows forgets the drive; a Mac only closes what was opened.
  if (v.network &&
      Platform.isWindows &&
      !await _ask(context, te('disconnectAsk', [v.label]), [if (v.remote.isNotEmpty) v.remote, te('disconnectHelp')].join('\n\n'), te('disconnect'))) {
    return;
  }
  var r = await app.eject(v);
  if (r.state == EjectState.busy && v.network && Platform.isWindows) {
    if (!context.mounted || !await _ask(context, te('busy', [v.label]), te('forceHelp'), te('force'), danger: true)) return;
    r = await app.eject(v, force: true);
  }
  final text = switch (r.state) {
    EjectState.ok when v.picked => tf('forgotten', [v.label]),
    EjectState.ok => te(v.network ? 'disconnected' : 'ejected', [v.label]),
    EjectState.busy => r.by.isEmpty ? '${te('busy', [v.label])}. ${te('busyHelp')}' : te('busyBy', [v.label, r.by]),
    EjectState.copying => te('copying', [v.label]),
    EjectState.failed => '${te('failed', [v.label])}${r.why.isEmpty ? '' : ': ${r.why}'}',
    EjectState.system => null,
  };
  if (text != null) app.say(text);
}

Future<void> disconnectFrom(ConnSpec c) async => app.say(te(await app.disconnect(c) ? 'disconnected' : 'copying', [c.label]));

Future<bool> _ask(BuildContext context, String title, String text, String yes, {bool danger = false}) async {
  final cs = Theme.of(context).colorScheme;
  return await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Text(text)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('cancel'))),
            FilledButton(
                autofocus: !danger,
                style: danger ? FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError) : null,
                onPressed: () => Navigator.pop(c, true),
                child: Text(yes)),
          ],
        ),
      ) ??
      false;
}

/// Lets the person add a folder from outside the app, and opens it.
Future<void> addPlace() async {
  final path = await Native.addFolder();
  if (path == null) return;
  await app.volumesChanged();
  await app.pane.go(null, path);
}

class EjectButton extends StatelessWidget {
  const EjectButton(this.volume, {super.key});
  final Volume volume;

  @override
  Widget build(BuildContext context) => app.ejecting.contains(volume.path)
      ? const Padding(padding: EdgeInsets.all(5), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)))
      : _SmallButton(volume.picked ? Icons.close : volume.network ? Icons.link_off : Icons.eject, volume.picked ? tf('forget') : te(volume.network ? 'disconnect' : 'eject'), () => unawaited(ejectVolume(context, volume)));
}

class DisconnectButton extends StatelessWidget {
  const DisconnectButton(this.conn, {super.key});
  final ConnSpec conn;

  @override
  Widget build(BuildContext context) => _SmallButton(Icons.link_off, te('disconnect'), () => unawaited(disconnectFrom(conn)));
}

class _SmallButton extends StatelessWidget {
  const _SmallButton(this.icon, this.tip, this.onPressed);
  final IconData icon;
  final String tip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      constraints: BoxConstraints.tightFor(width: touchUi ? 40 : 24, height: touchUi ? 40 : 24),
      padding: EdgeInsets.zero,
      iconSize: 17,
      onPressed: onPressed,
      icon: Icon(icon));
}
