import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import '../core/native.dart';
import '../i18n.dart';
import '../state.dart';
import '../ui/sheets.dart' show appLabel;
import '../ui/theme.dart';
import 'install.dart';
import 'scenes.dart';
import 'text.dart';

/// The app's own installer: it introduces the app, then puts it in place.
Future<void> runSetup(List<String> args) async {
  // Nothing is saved here: settings belong to the installed copy.
  app = AppState(Directory.systemTemp.path);
  await Native.setupWindow(SetupPage.size);
  final installer = Installer.from(args);
  final auto = args.contains('--auto') && installer.updating;
  // An update leaves the desktop as it is.
  if (auto) installer.shortcut = false;
  runApp(MaterialApp(
    title: 'IngUn Explorer',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    locale: Locale(app.lang),
    supportedLocales: [for (final l in languageNames.keys) Locale(l)],
    localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
    home: SetupPage(installer, auto: auto),
  ));
}

enum _Step { welcome, options, working, done, failed }

class SetupPage extends StatefulWidget {
  const SetupPage(this.installer, {super.key, this.auto = false});

  /// Installs and opens the app without a press: the person asked for it in
  /// the version that is being replaced.
  final bool auto;
  final Installer installer;
  static const size = Size(920, 580);
  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: const Duration(milliseconds: 5200));
  late final _folder = TextEditingController(text: widget.installer.folder);
  var _scene = 0;
  var _step = _Step.welcome;
  double _progress = 0;
  String _error = '';

  static const _features = [
    (Icons.vertical_split_outlined, 'panes'),
    (Icons.search, 'search'),
    (Icons.image_outlined, 'preview'),
    (Icons.swap_horiz, 'send'),
  ];

  @override
  void initState() {
    super.initState();
    _clock.addStatusListener((s) {
      if (s == AnimationStatus.completed) _show((_scene + 1) % _features.length);
    });
    if (widget.auto) WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_replace()));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_still) {
      _clock.stop();
      _clock.value = 0.7;
    } else if (!_clock.isAnimating) {
      _clock.forward();
    }
  }

  bool get _still => MediaQuery.of(context).disableAnimations;

  @override
  void dispose() {
    _clock.dispose();
    _folder.dispose();
    super.dispose();
  }

  void _show(int i) {
    setState(() => _scene = i);
    if (!_still) _clock.forward(from: 0);
  }

  Future<void> _install() async {
    final it = widget.installer;
    if (it.hasOptions && _folder.text.trim().isNotEmpty) it.folder = _folder.text.trim();
    setState(() {
      _step = _Step.working;
      _progress = 0;
    });
    try {
      await it.run((v) {
        if (mounted && v > _progress) setState(() => _progress = v);
      });
      _step = _Step.done;
    } on MacBlocked {
      _step = _Step.failed;
      _error = st('macBlocked');
    } catch (e) {
      _step = _Step.failed;
      _error = '$e'.replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() {});
  }

  Future<void> _replace() async {
    // The old copy is closing just now.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (mounted) await _install();
    if (_step == _Step.done) await _launch();
  }

  Future<void> _launch() async {
    try {
      await widget.installer.launch();
      // Leaving at once would let some other window come to the front.
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      exit(0);
    } catch (e) {
      setState(() {
        _step = _Step.failed;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = cs.brightness == Brightness.dark;
    Native.titleBar(dark);
    return Scaffold(
      backgroundColor: cs.surface,
      body: Stack(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: 420,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(36, 48, 32, 32),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _header(cs),
                const SizedBox(height: 20),
                Expanded(child: SingleChildScrollView(child: _swap(_step == _Step.options ? _options(cs) : _list(cs), _step == _Step.options))),
                const SizedBox(height: 16),
                SizedBox(height: 64, child: _swap(_footer(cs), _step)),
              ]),
            ),
          ),
          Expanded(child: ColoredBox(color: dark ? const Color(0xFF0C3B37) : const Color(0xFF0F766E), child: _stage(cs))),
        ]),
        // The frame of the window is hidden, so this strip moves it.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 40,
          child: GestureDetector(behavior: HitTestBehavior.opaque, onPanStart: (_) => Native.dragWindow()),
        ),
        if (!Platform.isMacOS)
          Positioned(
            right: 6,
            top: 6,
            child: Row(children: [
              _corner(Icons.remove, st('minimize'), Native.minimizeWindow),
              _corner(Icons.close, st('close'), _step == _Step.working ? null : () => exit(0)),
            ]),
          ),
      ]),
    );
  }

  Widget _swap(Widget child, Object key) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        layoutBuilder: (now, old) => Stack(alignment: Alignment.topLeft, children: [...old, ?now]),
        child: KeyedSubtree(key: ValueKey(key), child: child),
      );

  Widget _corner(IconData i, String label, VoidCallback? f) => IconButton(
        onPressed: f,
        tooltip: label,
        icon: Icon(i, size: 18),
        style: IconButton.styleFrom(
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white38,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );

  Widget _header(ColorScheme cs) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Image.asset('assets/icon.png', width: 60, height: 60, filterQuality: FilterQuality.medium),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('IngUn Explorer', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700, height: 1.2)),
              Text(appLabel, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
            ]),
          ),
        ]),
        const SizedBox(height: 16),
        Text(st(_step == _Step.done ? 'readyInfo' : 'lead'), style: TextStyle(fontSize: 14, height: 1.5, color: cs.onSurfaceVariant)),
      ]);

  Widget _list(ColorScheme cs) {
    final lit = _step == _Step.done ? -1 : _scene;
    return Column(children: [
        for (final (i, (icon, key)) in _features.indexed)
          Semantics(
            button: true,
            selected: i == lit,
            child: InkWell(
              onTap: _step == _Step.done ? null : () => _show(i),
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(color: cs.primary.withValues(alpha: i == lit ? 0.12 : 0), borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  Icon(icon, size: 22, color: i == lit ? cs.primary : cs.onSurfaceVariant),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(st(key), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.35)),
                      Text(st('${key}Info'), style: TextStyle(fontSize: 12.5, height: 1.35, color: cs.onSurfaceVariant)),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
      ]);
  }

  Widget _options(ColorScheme cs) {
    final it = widget.installer;
    Widget check(String key, bool v, void Function(bool) f) => InkWell(
          onTap: () => setState(() => f(!v)),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Checkbox(value: v, onChanged: (x) => setState(() => f(x!))),
              const SizedBox(width: 6),
              Expanded(child: Text(st(key), style: const TextStyle(fontSize: 13.5))),
            ]),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(st('where'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: TextField(controller: _folder, style: const TextStyle(fontSize: 13))),
        const SizedBox(width: 8),
        TextButton(
          onPressed: () async {
            final d = await Native.pickFolder(_folder.text);
            if (d != null) setState(() => _folder.text = '$d${d.endsWith(r'\') ? '' : r'\'}IngUn Explorer');
          },
          child: Text(st('change')),
        ),
      ]),
      const SizedBox(height: 14),
      check('shortcut', it.shortcut, (v) => it.shortcut = v),
      check('everyone', it.everyone, (v) => it.everyone = v),
    ]);
  }

  // Keyed by its text: a new button takes the focus again, where one reused
  // from the step before would not.
  Widget _main(String text, VoidCallback f) => _Focused(
        key: ValueKey(text),
        builder: (node) => FilledButton(
          onPressed: f,
          focusNode: node,
          style: FilledButton.styleFrom(
            minimumSize: const Size(150, 48),
            padding: const EdgeInsets.symmetric(horizontal: 26),
            textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: Text(text),
        ),
      );

  Widget _quiet(String text, VoidCallback f) => TextButton(
        onPressed: f,
        style: TextButton.styleFrom(minimumSize: const Size(0, 48), padding: const EdgeInsets.symmetric(horizontal: 18), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
        child: Text(text),
      );

  Widget _footer(ColorScheme cs) {
    final it = widget.installer;
    final go = _main(st(it.updating ? 'update' : 'install'), _install);
    return switch (_step) {
      _Step.welcome => Row(children: [go, const SizedBox(width: 8), if (it.hasOptions) _quiet(st('options'), () => setState(() => _step = _Step.options))]),
      _Step.options => Row(children: [go, const SizedBox(width: 8), _quiet(st('back'), () => setState(() => _step = _Step.welcome))]),
      _Step.working => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          Row(children: [
            Expanded(child: Text(st('installing'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
            Text('${(_progress * 100).round()}%', style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
          const SizedBox(height: 10),
          TweenAnimationBuilder<double>(
            tween: Tween(end: _progress),
            duration: const Duration(milliseconds: 250),
            builder: (_, v, _) => ClipRRect(
                borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: v, minHeight: 8, backgroundColor: cs.surfaceContainerHighest)),
          ),
        ]),
      _Step.done => Row(children: [
          Flexible(child: _main(st('launch'), _launch)),
          const SizedBox(width: 8),
          _quiet(st('close'), () => exit(0)),
        ]),
      _Step.failed => Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(st('failed'), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: cs.error)),
              Tooltip(message: _error, child: Text(_error, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))),
            ]),
          ),
          const SizedBox(width: 12),
          _quiet(tr('retry'), _install),
        ]),
    };
  }

  /// The right half: a small copy of the app at work, or the finished sign.
  Widget _stage(ColorScheme cs) => Center(
        child: _step == _Step.done
            ? TweenAnimationBuilder<double>(
                tween: Tween(begin: _still ? 1 : 0, end: 1),
                duration: const Duration(milliseconds: 500),
                curve: Curves.easeOutBack,
                builder: (_, v, child) => Transform.scale(scale: 0.7 + 0.3 * v, child: Opacity(opacity: v.clamp(0, 1), child: child)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Image.asset('assets/icon.png', width: 190, height: 190, filterQuality: FilterQuality.medium),
                  const SizedBox(height: 24),
                  Text(st('ready'), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: Colors.white)),
                ]),
              )
            : Container(
                width: 432,
                height: 318,
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [BoxShadow(color: Color(0x59000000), blurRadius: 40, offset: Offset(0, 18))],
                ),
                child: Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: Row(children: [
                      Image.asset('assets/icon.png', width: 20, height: 20, filterQuality: FilterQuality.medium),
                      const SizedBox(width: 8),
                      Text(st(_features[_scene].$2), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                      child: ExcludeSemantics(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 250),
                          child: AnimatedBuilder(key: ValueKey(_scene), animation: _clock, builder: (_, _) => Scene(_scene, _clock.value)),
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
      );
}

/// Gives its button the keyboard as soon as it is on screen, whatever had it.
class _Focused extends StatefulWidget {
  const _Focused({super.key, required this.builder});
  final Widget Function(FocusNode node) builder;
  @override
  State<_Focused> createState() => _FocusedState();
}

class _FocusedState extends State<_Focused> {
  final _node = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _node.requestFocus();
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_node);
}
