import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'services/db_service.dart';
import 'services/app_settings.dart';
import 'screens/splash_screen.dart';
import 'config/theme.dart';
import 'l10n/strings.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  sqfliteFfiInit();
  await DbService().database;
  // Load persisted UI language + theme/font/etc. before the first build so
  // the initial render already uses the right locale and theme (no flash).
  await LocaleController.instance.load();
  await AppSettings.instance.load();

  await windowManager.ensureInitialized();

  const windowOptions = WindowOptions(
    size: Size(1280, 760),
    minimumSize: Size(960, 560),
    center: true,
    backgroundColor: Color(0xFF0B0C0E),
    titleBarStyle: TitleBarStyle.hidden,
  );

  windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  runApp(const TiprowPersonalApp());
}

class TiprowPersonalApp extends StatefulWidget {
  const TiprowPersonalApp({super.key});

  @override
  State<TiprowPersonalApp> createState() => TiprowAppState();
}

class TiprowAppState extends State<TiprowPersonalApp> {
  ThemeMode get themeMode => AppSettings.instance.themeMode;
  bool get isDark => _isDarkFor(AppSettings.instance.themeMode);

  bool _isDarkFor(ThemeMode mode) {
    if (mode == ThemeMode.system) {
      return WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark;
    }
    return mode == ThemeMode.dark;
  }

  void toggleTheme() {
    AppSettings.instance
        .setThemeMode(isDark ? ThemeMode.light : ThemeMode.dark);
  }

  @override
  Widget build(BuildContext context) {
    // AnimatedBuilder rebuilds the whole app tree when AppSettings
    // notifies — this is the fan-out point that makes a single
    // setThemeMode() call propagate to every consumer of AppTheme.
    return AnimatedBuilder(
      animation: AppSettings.instance,
      builder: (context, _) {
        final mode = AppSettings.instance.themeMode;
        final dark = _isDarkFor(mode);
        final appTheme = dark ? AppTheme.dark : AppTheme.light;
        return StringsScope(
          child: AppThemeProvider(
            initialMode: mode,
            child: fluent.FluentApp(
              title: 'Tiprow Personal',
              debugShowCheckedModeBanner: false,
              themeMode: mode,
              theme: _buildFluentTheme(AppTheme.light),
              darkTheme: _buildFluentTheme(AppTheme.dark),
              builder: (context, child) {
                return Theme(
                  data: _buildMaterialTheme(appTheme),
                  child: ScrollConfiguration(
                    behavior: _NoScrollbarBehavior(),
                    child: child ?? const SizedBox.shrink(),
                  ),
                );
              },
              home: const SplashScreen(),
            ),
          ),
        );
      },
    );
  }

  fluent.FluentThemeData _buildFluentTheme(AppTheme t) {
    return fluent.FluentThemeData(
      brightness: t.brightness,
      scaffoldBackgroundColor: t.background,
      micaBackgroundColor: t.background,
      fontFamily: 'Inter',
      accentColor: fluent.AccentColor.swatch({
        'normal': t.accent,
        'light': t.accentHover,
        'lighter': t.accent,
        'lightest': t.accentSubtle,
        'dark': t.accent,
        'darker': t.accent,
        'darkest': t.accent,
      }),
      navigationPaneTheme: fluent.NavigationPaneThemeData(
        backgroundColor: t.background,
        iconPadding: EdgeInsets.zero,
        headerPadding: EdgeInsets.zero,
        tileColor: fluent.WidgetStateProperty.all(Colors.transparent),
      ),
    );
  }

  ThemeData _buildMaterialTheme(AppTheme t) {
    return ThemeData(
      brightness: t.brightness,
      scaffoldBackgroundColor: t.background,
      canvasColor: t.background,
      dividerColor: t.border,
      splashColor: t.accent.withOpacity(0.1),
      highlightColor: t.accent.withOpacity(0.05),
      hoverColor: t.surfaceElevated,
      colorScheme: ColorScheme(
        brightness: t.brightness,
        primary: t.accent,
        onPrimary: Colors.white,
        secondary: t.accent,
        onSecondary: Colors.white,
        error: t.danger,
        onError: Colors.white,
        surface: t.surface,
        onSurface: t.textPrimary,
      ),
      iconTheme: IconThemeData(color: t.textSecondary, size: 16),
      scrollbarTheme: ScrollbarThemeData(
        thumbVisibility: WidgetStateProperty.all(false),
        trackVisibility: WidgetStateProperty.all(false),
      ),
    );
  }
}

class _NoScrollbarBehavior extends ScrollBehavior {
  const _NoScrollbarBehavior();

  @override
  Widget buildScrollbar(
      BuildContext context, Widget child, ScrollableDetails details) {
    return child;
  }

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
      };
}
