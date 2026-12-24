import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'core/native.dart';
import 'i18n.dart';
import 'setup/setup_page.dart';
import 'state.dart';
import 'ui/home.dart';
import 'ui/nearby.dart';
import 'ui/sheets.dart' show appBuild;
import 'ui/update.dart';
import 'ui/theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  Native.init();
  if (args.contains('--setup') || (Platform.isMacOS && await Native.isSetup())) return runSetup(args);
  if (Platform.isMacOS && args.length == 1 && args.first.startsWith('--default-')) {
    // For scripts; Windows answers these before the app starts.
    exit(await Native.setDefault(args.first == '--default-on') ? 0 : 1);
  }
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['smb_connect'], await rootBundle.loadString('third_party/smb_connect/LICENSE'));
    yield LicenseEntryWithLineBreaks(['oui-data'], await rootBundle.loadString('assets/makers.LICENSE'));
    if (Platform.isAndroid) yield LicenseEntryWithLineBreaks(['7-Zip'], await rootBundle.loadString('assets/7zip.LICENSE'));
    yield LicenseEntryWithLineBreaks(['Anuphan'], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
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
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final dark = app.theme == ThemeMode.dark ||
              (app.theme == ThemeMode.system &&
                  WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark);
          Native.titleBar(dark);
          return MaterialApp(
            title: 'IngUn Explorer',
            debugShowCheckedModeBanner: false,
            theme: buildTheme(Brightness.light),
            darkTheme: buildTheme(Brightness.dark),
            themeMode: app.theme,
            themeAnimationDuration: Duration.zero,
            locale: Locale(app.lang),
            supportedLocales: [for (final l in languageNames.keys) Locale(l)],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) {
              final mq = MediaQuery.of(context);
              // The person's choice multiplies whatever the system already asks for.
              return MediaQuery(
                data: mq.copyWith(
                  textScaler: TextScaler.linear((mq.textScaler.scale(100) / 100 * app.textScale).clamp(0.7, 2.4)),
                  boldText: mq.boldText || app.bold,
                ),
                child: NearbyPrompts(child: child!),
              );
            },
            home: UpdatePrompts(quiet: widget.quiet, child: const HomePage()),
          );
        },
      );
}
