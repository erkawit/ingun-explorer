import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import '../core/native.dart';
import '../i18n.dart';
import '../state.dart';
import 'theme.dart';

/// Colours, language and text size for a window of the app.
class AppFrame extends StatelessWidget {
  const AppFrame({super.key, required this.home, this.around});
  final Widget home;
  final Widget Function(Widget child)? around;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final dark = app.theme == ThemeMode.dark ||
              (app.theme == ThemeMode.system &&
                  WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark);
          Native.titleBar(dark);
          Native.appearance(app.theme.name);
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
                child: around?.call(child!) ?? child!,
              );
            },
            home: home,
          );
        },
      );
}
