import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../cloudshare.dart';
import '../core/natural.dart';
import '../core/nearby.dart';
import '../core/radio.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';

IconData systemIcon(String system) => switch (system) {
      'android' || 'ios' => Icons.smartphone,
      'macos' => Icons.laptop_mac,
      'windows' => Icons.desktop_windows_outlined,
      _ => Icons.computer,
    };

/// CloudShare's window. With [files] it asks which device gets them.
Future<void> showNearby(BuildContext context, {List<Entry> files = const [], ConnSpec? from}) {
  // The first visit switches it on; whoever switched it off again keeps that.
  if (!app.share.on && !app.shareSeen) {
    app.shareSeen = true;
    unawaited(app.share.set(true));
  }
  return showDialog<void>(context: context, builder: (_) => _Nearby(files: files, from: from));
}

class _Nearby extends StatelessWidget {
  const _Nearby({required this.files, required this.from});
  final List<Entry> files;
  final ConnSpec? from;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final share = app.share;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 680),
        child: ListenableBuilder(
          listenable: share,
          builder: (context, _) {
            final radio = share.service?.radioState;
            final found = share.devices;
            return ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 8, 0),
                child: Row(children: [
                  Icon(Icons.wifi_tethering, color: cs.primary),
                  const SizedBox(width: 10),
                  const Expanded(child: Text('CloudShare', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
                  IconButton(tooltip: tr('close'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: Text(files.isEmpty ? tr('csHelp') : tr('csChoose', ['${files.length}']), style: TextStyle(color: cs.onSurfaceVariant)),
              ),
              if (share.on) ...[
                SizedBox(height: 150, child: _Radar(quiet: found.isNotEmpty)),
                if (found.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                    child: Text(tr('csLooking'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                  ),
                for (final d in found)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    leading: CircleAvatar(backgroundColor: cs.primary.withValues(alpha: 0.14), foregroundColor: cs.primary, child: Icon(systemIcon(d.system))),
                    title: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    trailing: files.isEmpty ? null : Icon(Icons.send_rounded, color: cs.primary),
                    onTap: () {
                      if (files.isEmpty) return app.say(tr('csSelect'));
                      Navigator.pop(context);
                      unawaited(share.send(d, files, from));
                    },
                  ),
                if (radio != null && radio != RadioState.on)
                  Container(
                    margin: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
                    child: Row(children: [
                      Icon(Icons.bluetooth_disabled, color: cs.onSurfaceVariant),
                      const SizedBox(width: 12),
                      Expanded(child: Text(tr('csNoBluetooth'), style: const TextStyle(fontSize: 13))),
                      if (radio != RadioState.missing) TextButton(onPressed: () => share.start(ask: true), child: Text(tr('csUseBluetooth'))),
                    ]),
                  ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 14, 14),
                child: SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr('csVisible')), value: share.on, onChanged: share.set),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

/// Rings that spread while looking around.
class _Radar extends StatefulWidget {
  const _Radar({required this.quiet});
  final bool quiet;
  @override
  State<_Radar> createState() => _RadarState();
}

class _RadarState extends State<_Radar> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          painter: _Rings(_c, Theme.of(context).colorScheme.primary),
          child: Center(child: Image.asset('assets/icon.png', width: 52, height: 52, filterQuality: FilterQuality.medium)),
        ),
      );
}

class _Rings extends CustomPainter {
  _Rings(this.at, this.color) : super(repaint: at);
  final Animation<double> at;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final most = min(size.width, size.height) / 2 - 2;
    for (var i = 0; i < 3; i++) {
      final t = (at.value + i / 3) % 1;
      canvas.drawCircle(
          size.center(Offset.zero),
          30 + (most - 30) * t,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = color.withValues(alpha: (1 - t) * 0.55));
    }
  }

  @override
  bool shouldRepaint(_Rings old) => old.color != color;
}

/// The questions CloudShare asks by itself, laid over whatever is open.
class NearbyPrompts extends StatelessWidget {
  const NearbyPrompts({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app.share,
        builder: (context, _) {
          final o = app.share.offer, s = app.share.sending;
          return Stack(children: [
            child,
            if (o != null || s != null) ...[
              const Positioned.fill(child: ModalBarrier(color: Colors.black54, dismissible: false)),
              Positioned.fill(
                child: SafeArea(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 380), child: o != null ? _OfferCard(offer: o) : _SendingCard(sending: s!)),
                    ),
                  ),
                ),
              ),
            ],
          ]);
        },
      );
}

class _Card extends StatelessWidget {
  const _Card({required this.icon, required this.title, required this.text, required this.code, required this.actions, this.busy = false});
  final IconData icon;
  final String title, text, code;
  final bool busy;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      elevation: 12,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Stack(alignment: Alignment.center, children: [
            CircleAvatar(radius: 32, backgroundColor: cs.primary.withValues(alpha: 0.14), foregroundColor: cs.primary, child: Icon(icon, size: 32)),
            if (busy) const SizedBox(width: 72, height: 72, child: CircularProgressIndicator(strokeWidth: 3)),
          ]),
          const SizedBox(height: 16),
          Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(text, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant)),
          if (code.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(code, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: 8, color: cs.primary)),
            Text(tr('csCode'), textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
          ],
          const SizedBox(height: 20),
          Row(children: [for (final (i, a) in actions.indexed) ...[if (i > 0) const SizedBox(width: 10), Expanded(child: a)]]),
        ]),
      ),
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({required this.offer});
  final Offer offer;
  @override
  Widget build(BuildContext context) => _Card(
        icon: systemIcon(offer.system),
        title: tr('csOffer', [offer.from, '${offer.count}']),
        text: '${offer.first}${offer.count > 1 ? '  +${offer.count - 1}' : ''}\n${formatSize(offer.bytes)}',
        code: offer.code,
        actions: [
          OutlinedButton(onPressed: offer.decline, child: Text(tr('csDecline'))),
          FilledButton(onPressed: offer.accept, child: Text(tr('csAccept'))),
        ],
      );
}

class _SendingCard extends StatelessWidget {
  const _SendingCard({required this.sending});
  final Sending sending;
  @override
  Widget build(BuildContext context) => _Card(
        icon: systemIcon(sending.device.system),
        busy: true,
        title: sending.device.name,
        text: sending.step == SendStep.linking ? tr('csLinking') : tr('csWaiting', [sending.device.name]),
        code: sending.code,
        actions: [OutlinedButton(onPressed: sending.cancel, child: Text(tr('cancel')))],
      );
}
