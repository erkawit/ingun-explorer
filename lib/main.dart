import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/linux/desktop.dart';
import 'core/linux/system.dart';
import 'core/native.dart';
import 'pick/page.dart';
import 'setup/setup_page.dart';
import 'state.dart';
import 'ui/frame.dart';
import 'ui/home.dart';
import 'ui/nearby.dart';
import 'ui/sheets.dart' show appBuild;
import 'ui/update.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  Native.init();
  if (args.contains('--setup') || (Platform.isMacOS && await Native.isSetup())) return runSetup(args);
  if (Platform.isWindows && args.firstOrNull == '--pick') return runPick();
  if ((Platform.isMacOS || Linux.on) && args.length == 1 && args.first.startsWith('--default-')) {
    // For scripts; Windows answers these before the app starts.
    exit(await Native.setDefault(args.first == '--default-on') ? 0 : 1);
  }
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['smb_connect'], await rootBundle.loadString('third_party/smb_connect/LICENSE'));
    yield LicenseEntryWithLineBreaks(['oui-data'], await rootBundle.loadString('assets/makers.LICENSE'));
    if (Platform.isAndroid || Platform.isLinux) yield LicenseEntryWithLineBreaks(['7-Zip'], await rootBundle.loadString('assets/7zip.LICENSE'));
    yield LicenseEntryWithLineBreaks(['Anuphan'], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  if (Linux.on) {
    // Another program's "Show in folder" started the app; what to show follows.
    final first = args.firstOrNull == '--show-items' ? LinuxDesktop.asked.stream.first : null;
    await LinuxDesktop.listen();
    if (first != null) args = await first.timeout(const Duration(seconds: 5), onTimeout: () => const []);
  }
  await AppState.load();
  if (args.isNotEmpty) app.openPath(args.first == '--home' ? '' : args.first);
  app.refreshVisible();
  await app.updates.start(app.dataDir, appBuild, () => app.lang);
  app.updates.addListener(app.notice);
  runApp(IngUnApp(quiet: args.isNotEmpty && args.first != '--home'));
}

class IngUnApp extends StatefulWidget {
  const IngUnApp({super.key, this.quiet = false});
  final bool quiet;
  @override
  State<IngUnApp> createState() => _IngUnAppState();
}

class _IngUnAppState extends State<IngUnApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    app.startServices();
  }

  @override
  void didChangeLocales(List<Locale>? locales) => app.touch();

  @override
  void didChangePlatformBrightness() => setState(() {});

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) app.refreshVisible();
    if (state == AppLifecycleState.paused) app.save();
  }

  @override
  Widget build(BuildContext context) => AppFrame(
        around: (child) => NearbyPrompts(child: child),
        home: UpdatePrompts(quiet: widget.quiet, child: const HomePage()),
      );
}
