import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

/// Tiprow design system — macOS-aligned (Sonoma / Sequoia aesthetic).
///
/// Single source of truth for colors, typography, spacing, radii, motion.
/// All screens read tokens via `AppTheme.of(context)`.
class AppTheme {
  final Brightness brightness;

  // --- Surfaces ---
  final Color background; // window / root
  final Color surface; // main content pane
  final Color surfaceElevated; // cards, popovers
  final Color surfaceSunken; // code blocks, terminal bg
  final Color overlay; // modal scrim
  final Color sidebarBackground; // rail + list sidebar chrome (lighter than bg in dark)
  final Color titleBarBackground; // vibrancy-lift between window and content
  final Color sidebarBorderRight; // hairline between sidebar and content
  final Color rowHover; // ambient list-row hover tint

  // --- Borders ---
  final Color border; // hairline 1px default
  final Color borderStrong; // emphasized outlines
  final Color borderSubtle; // dividers

  // --- Text ---
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color textInverse;

  // --- Accent / semantic ---
  final Color accent; // primary brand
  final Color accentHover;
  final Color accentSubtle; // 12% bg tint
  final Color success;
  final Color warning;
  final Color danger;
  final Color info;

  // --- Syntax-ish highlights (for tags, pills) ---
  final Color tagBlue;
  final Color tagGreen;
  final Color tagOrange;
  final Color tagPink;

  const AppTheme._({
    required this.brightness,
    required this.background,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceSunken,
    required this.overlay,
    required this.sidebarBackground,
    required this.titleBarBackground,
    required this.sidebarBorderRight,
    required this.rowHover,
    required this.border,
    required this.borderStrong,
    required this.borderSubtle,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.textInverse,
    required this.accent,
    required this.accentHover,
    required this.accentSubtle,
    required this.success,
    required this.warning,
    required this.danger,
    required this.info,
    required this.tagBlue,
    required this.tagGreen,
    required this.tagOrange,
    required this.tagPink,
  });

  bool get isDark => brightness == Brightness.dark;

  // ─── Dark (macOS Sonoma-aligned) ───────────────────────────────────────
  // Warm charcoal with a 5-step luminance ladder; sidebar is LIGHTER than
  // content (NSVisualEffectView analogue). This drives the "層次分明" feel.
  static const AppTheme dark = AppTheme._(
    brightness: Brightness.dark,
    background: Color(0xFF1E1E22),
    surface: Color(0xFF1E1E22),
    surfaceElevated: Color(0xFF2A2A2E),
    surfaceSunken: Color(0xFF1A1A1E),
    overlay: Color(0xCC000000),
    sidebarBackground: Color(0xFF28282C), // LIGHTER than content — macOS layering
    titleBarBackground: Color(0xFF242428),
    sidebarBorderRight: Color(0xFF2E2E33),
    rowHover: Color(0x140A84FF),
    border: Color(0xFF3A3A40),
    borderStrong: Color(0xFF48484E),
    borderSubtle: Color(0xFF2E2E33),
    textPrimary: Color(0xFFF2F2F7),
    textSecondary: Color(0xFFAEAEB2),
    textTertiary: Color(0xFF8E8E93),
    textInverse: Color(0xFF000000),
    accent: Color(0xFF0A84FF), // Apple systemBlue dark
    accentHover: Color(0xFF409CFF),
    accentSubtle: Color(0x290A84FF),
    success: Color(0xFF30D158),
    warning: Color(0xFFFF9F0A),
    danger: Color(0xFFFF453A),
    info: Color(0xFF64D2FF),
    tagBlue: Color(0xFF64D2FF),
    tagGreen: Color(0xFF30D158),
    tagOrange: Color(0xFFFF9F0A),
    tagPink: Color(0xFFFF6482),
  );

  // ─── Light (macOS paper + translucent sidebar) ─────────────────────────
  static const AppTheme light = AppTheme._(
    brightness: Brightness.light,
    background: Color(0xFFFBFBFD),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFFFFFFF),
    surfaceSunken: Color(0xFFF2F2F7),
    overlay: Color(0x4D000000),
    sidebarBackground: Color(0xFFE8E8EC),
    titleBarBackground: Color(0xFFF5F5F7),
    sidebarBorderRight: Color(0xFFE5E5EA),
    rowHover: Color(0x14007AFF),
    border: Color(0xFFD1D1D6),
    borderStrong: Color(0xFFC7C7CC),
    borderSubtle: Color(0xFFE5E5EA),
    textPrimary: Color(0xFF000000),
    textSecondary: Color(0xFF3C3C43),
    textTertiary: Color(0xFF8E8E93),
    textInverse: Color(0xFFFFFFFF),
    accent: Color(0xFF007AFF), // Apple systemBlue light
    accentHover: Color(0xFF0060DF),
    accentSubtle: Color(0x1A007AFF),
    success: Color(0xFF34C759),
    warning: Color(0xFFFF9500),
    danger: Color(0xFFFF3B30),
    info: Color(0xFF5AC8FA),
    tagBlue: Color(0xFF5AC8FA),
    tagGreen: Color(0xFF34C759),
    tagOrange: Color(0xFFFF9500),
    tagPink: Color(0xFFFF2D55),
  );

  /// Read theme from an InheritedWidget ancestor.
  static AppTheme of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_AppThemeScope>();
    return scope?.theme ??
        (MediaQuery.platformBrightnessOf(context) == Brightness.dark
            ? AppTheme.dark
            : AppTheme.light);
  }

  // ─── Spacing ───────────────────────────────────────────────────────────
  static const double space1 = 4;
  static const double space2 = 8;
  static const double space3 = 12;
  static const double space4 = 16;
  static const double space5 = 20;
  static const double space6 = 24;
  static const double space8 = 32;
  static const double space10 = 40;
  static const double space12 = 48;
  static const double space16 = 64;

  // ─── Radii (macOS aligned) ─────────────────────────────────────────────
  static const double radiusXs = 4;
  static const double radiusSm = 6;
  static const double radiusMd = 8;
  static const double radiusLg = 10;
  static const double radiusXl = 12;

  // ─── Motion ────────────────────────────────────────────────────────────
  static const Duration motionFast = Duration(milliseconds: 120);
  static const Duration motionBase = Duration(milliseconds: 180);
  static const Duration motionSlow = Duration(milliseconds: 260);
  static const Curve motionEase = Cubic(0.2, 0.0, 0.0, 1.0);

  // ─── Typography (macOS SF Pro / Inter) ─────────────────────────────────
  // Inter carries display + body on Windows; SF Pro Text/Display/Mono
  // resolves natively on macOS.
  TextStyle display({
    double size = 28,
    FontWeight weight = FontWeight.w600,
    Color? color,
    double? letterSpacing,
  }) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: weight,
        color: color ?? textPrimary,
        letterSpacing: letterSpacing ?? size * -0.028,
        height: 1.12,
      );

  TextStyle displayLg({
    double size = 34,
    FontWeight weight = FontWeight.w700,
    Color? color,
  }) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: weight,
        color: color ?? textPrimary,
        letterSpacing: size * -0.030,
        height: 1.08,
      );

  TextStyle heading({double size = 18, FontWeight weight = FontWeight.w600, Color? color}) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: weight,
        color: color ?? textPrimary,
        letterSpacing: size * -0.024,
        height: 1.18,
      );

  TextStyle subheading({double size = 15, FontWeight weight = FontWeight.w600, Color? color}) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: weight,
        color: color ?? textPrimary,
        letterSpacing: size * -0.020,
        height: 1.3,
      );

  TextStyle body({double size = 14, Color? color, FontWeight? weight}) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: weight ?? FontWeight.w400,
        color: color ?? textPrimary,
        letterSpacing: size * -0.006,
        height: 1.47,
      );

  TextStyle bodySm({double size = 13, Color? color, FontWeight? weight}) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: weight ?? FontWeight.w400,
        color: color ?? textPrimary,
        letterSpacing: size * -0.005,
        height: 1.45,
      );

  TextStyle label({double size = 13, Color? color, FontWeight? weight}) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: weight ?? FontWeight.w500,
        color: color ?? textPrimary,
        letterSpacing: size * -0.005,
        height: 1.4,
      );

  TextStyle caption({double size = 12, Color? color}) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: FontWeight.w400,
        color: color ?? textTertiary,
        letterSpacing: 0,
        height: 1.35,
      );

  TextStyle mono({double size = 13, Color? color, FontWeight? weight}) =>
      GoogleFonts.jetBrainsMono(
        fontSize: size,
        fontWeight: weight ?? FontWeight.w400,
        color: color ?? textPrimary,
        height: 1.5,
        letterSpacing: 0,
      );

  TextStyle monoSm({double size = 11, Color? color, FontWeight? weight}) =>
      GoogleFonts.jetBrainsMono(
        fontSize: size,
        fontWeight: weight ?? FontWeight.w400,
        color: color ?? textTertiary,
        height: 1.4,
        letterSpacing: 0,
      );

  // Uppercase section eyebrow (e.g. "CONNECTIONS · 12")
  TextStyle eyebrow({Color? color}) => GoogleFonts.jetBrainsMono(
        fontSize: 10,
        fontWeight: FontWeight.w600,
        color: color ?? textTertiary,
        letterSpacing: 1.4,
        height: 1.1,
      );

  // ─── Shadows (light-only — dark mode uses tone contrast) ───────────────
  List<BoxShadow> get cardShadow => isDark
      ? const []
      : const [
          BoxShadow(color: Color(0x0A000000), blurRadius: 2, offset: Offset(0, 1)),
          BoxShadow(color: Color(0x0F000000), blurRadius: 12, offset: Offset(0, 4)),
        ];

  List<BoxShadow> get popoverShadow => const [
        BoxShadow(color: Color(0x2E000000), blurRadius: 32, offset: Offset(0, 12)),
      ];

  // Back-compat aliases used across the codebase.
  List<BoxShadow> get shadowSm => cardShadow;
  List<BoxShadow> get shadowMd => cardShadow;
  List<BoxShadow> get shadowLg => popoverShadow;
}

/// Root provider. Wrap your app in `AppThemeProvider` to distribute [AppTheme].
class AppThemeProvider extends StatefulWidget {
  final Widget child;
  final ThemeMode initialMode;
  const AppThemeProvider({
    super.key,
    required this.child,
    this.initialMode = ThemeMode.dark,
  });

  static _AppThemeProviderState of(BuildContext context) {
    return context.findAncestorStateOfType<_AppThemeProviderState>()!;
  }

  @override
  State<AppThemeProvider> createState() => _AppThemeProviderState();
}

class _AppThemeProviderState extends State<AppThemeProvider> {
  late ThemeMode _mode = widget.initialMode;

  ThemeMode get mode => _mode;

  bool get isDark {
    if (_mode == ThemeMode.system) {
      return MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    }
    return _mode == ThemeMode.dark;
  }

  void setMode(ThemeMode m) {
    if (m == _mode) return;
    setState(() => _mode = m);
    _syncSystemChrome();
  }

  void toggle() {
    setMode(isDark ? ThemeMode.light : ThemeMode.dark);
  }

  @override
  void didUpdateWidget(covariant AppThemeProvider old) {
    super.didUpdateWidget(old);
    // Keep in sync if the parent rebuilds with a different prop.
    if (old.initialMode != widget.initialMode && widget.initialMode != _mode) {
      setState(() => _mode = widget.initialMode);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSystemChrome();
  }

  void _syncSystemChrome() {
    final theme = isDark ? AppTheme.dark : AppTheme.light;
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: theme.background,
      statusBarIconBrightness:
          theme.isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: theme.background,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = isDark ? AppTheme.dark : AppTheme.light;
    return _AppThemeScope(theme: theme, child: widget.child);
  }
}

class _AppThemeScope extends InheritedWidget {
  final AppTheme theme;
  const _AppThemeScope({required this.theme, required super.child});

  @override
  bool updateShouldNotify(_AppThemeScope oldWidget) => oldWidget.theme != theme;
}
