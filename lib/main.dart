import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'services/db_service.dart';
import 'screens/splash_screen.dart';
import 'config/theme.dart';
import 'l10n/strings.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  sqfliteFfiInit();
  await DbService().database;
  // Load persisted UI language before the first build so the initial
  // render already uses the correct locale (no flash of English).
  await LocaleController.instance.load();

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
  final GlobalKey<_RootState> _rootKey = GlobalKey<_RootState>();

  ThemeMode get themeMode => _rootKey.currentState?.mode ?? ThemeMode.dark;
  bool get isDark =>
      _rootKey.currentState?.isDark ??
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark;

  void toggleTheme() => _rootKey.currentState?.toggle();
  void setTheme(bool dark) => _rootKey.currentState?.setMode(dark ? ThemeMode.dark : ThemeMode.light);

  @override
  Widget build(BuildContext context) {
    return _Root(key: _rootKey);
  }
}

class _Root extends StatefulWidget {
  const _Root({super.key});

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  ThemeMode _mode = ThemeMode.dark;

  ThemeMode get mode => _mode;
  bool get isDark => _mode == ThemeMode.dark;

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    try {
      final saved = await DbService().getSetting('app_theme');
      if (saved == 'light') {
        setState(() => _mode = ThemeMode.light);
      }
    } catch (_) {}
  }

  void toggle() => setMode(_mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark);

  void setMode(ThemeMode m) {
    if (m == _mode) return;
    setState(() => _mode = m);
    DbService().setSetting('app_theme', m == ThemeMode.dark ? 'dark' : 'light').catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final appTheme = isDark ? AppTheme.dark : AppTheme.light;
    // StringsScope wraps the whole app so LocaleController notifications
    // (from the language dropdown) trigger a subtree rebuild — every
    // l10n(context, key) call then re-resolves in the new language
    // without restarting the app.
    return StringsScope(
      child: AppThemeProvider(
        initialMode: _mode,
        child: fluent.FluentApp(
          title: 'Tiprow Personal',
          debugShowCheckedModeBanner: false,
          themeMode: _mode,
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
