import 'package:flutter/material.dart';
import 'db_service.dart';

/// Reactive cache over `DbService.settings` for app-wide preferences.
///
/// Single source of truth for theme / font / locale-adjacent UI settings
/// that need to propagate across the widget tree. Anything stored here is
/// also persisted in SQLite via `DbService`, so `db.resetAll()` wipes it.
///
/// Usage:
///   await AppSettings.instance.load();   // call once in main()
///   AppSettings.instance.setThemeMode(ThemeMode.light);
///   AnimatedBuilder(animation: AppSettings.instance, builder: ...)
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  // ── Theme ───────────────────────────────────────────────────────────────
  ThemeMode _themeMode = ThemeMode.dark;
  ThemeMode get themeMode => _themeMode;

  // ── Terminal appearance ────────────────────────────────────────────────
  String _terminalTheme = 'Dracula';
  String _fontFamily = 'Fira Code';
  double _fontSize = 14.0;
  bool _copyOnSelect = true;
  String _shellPath = 'powershell.exe';
  String _sftpLocalPath = '';

  String get terminalTheme => _terminalTheme;
  String get fontFamily => _fontFamily;
  double get fontSize => _fontSize;
  bool get copyOnSelect => _copyOnSelect;
  String get shellPath => _shellPath;
  String get sftpLocalPath => _sftpLocalPath;

  // ── Custom theme overrides (terminal_screen) ───────────────────────────
  bool _useCustomTheme = false;
  int? _customBackground;
  int? _customForeground;
  int? _customSidebar;
  int? _customToolbar;
  int? _customMenuBar;
  int? _customDialog;
  int? _customInput;
  int? _customBorder;
  int? _customAccent;
  int? _customAIPanel;
  String? _customBackgroundImage;
  String? _customSidebarImage;
  String? _customAIPanelImage;
  double _customBackgroundOpacity = 0.3;

  bool get useCustomTheme => _useCustomTheme;
  Color? get customBackground =>
      _customBackground == null ? null : Color(_customBackground!);
  Color? get customForeground =>
      _customForeground == null ? null : Color(_customForeground!);
  Color? get customSidebar =>
      _customSidebar == null ? null : Color(_customSidebar!);
  Color? get customToolbar =>
      _customToolbar == null ? null : Color(_customToolbar!);
  Color? get customMenuBar =>
      _customMenuBar == null ? null : Color(_customMenuBar!);
  Color? get customDialog =>
      _customDialog == null ? null : Color(_customDialog!);
  Color? get customInput =>
      _customInput == null ? null : Color(_customInput!);
  Color? get customBorder =>
      _customBorder == null ? null : Color(_customBorder!);
  Color? get customAccent =>
      _customAccent == null ? null : Color(_customAccent!);
  Color? get customAIPanel =>
      _customAIPanel == null ? null : Color(_customAIPanel!);
  String? get customBackgroundImage => _customBackgroundImage;
  String? get customSidebarImage => _customSidebarImage;
  String? get customAIPanelImage => _customAIPanelImage;
  double get customBackgroundOpacity => _customBackgroundOpacity;

  // ── Load all from DB ────────────────────────────────────────────────────
  Future<void> load() async {
    final db = DbService();
    final raw = await db.getSetting('theme_mode');
    _themeMode = _parseThemeMode(raw);
    _terminalTheme = await db.getSettingOr('terminal_theme', 'Dracula');
    _fontFamily = await db.getSettingOr('font_family', 'Fira Code');
    _fontSize = await db.getDouble('font_size', defaultValue: 14.0);
    _copyOnSelect = await db.getBool('copy_on_select', defaultValue: true);
    _shellPath = await db.getSettingOr('shell_path', 'powershell.exe');
    _sftpLocalPath = await db.getSettingOr('sftp_local_path', '');

    _useCustomTheme = await db.getBool('use_custom_theme');
    _customBackground = await db.getColor('custom_background');
    _customForeground = await db.getColor('custom_foreground');
    _customSidebar = await db.getColor('custom_sidebar');
    _customToolbar = await db.getColor('custom_toolbar');
    _customMenuBar = await db.getColor('custom_menubar');
    _customDialog = await db.getColor('custom_dialog');
    _customInput = await db.getColor('custom_input');
    _customBorder = await db.getColor('custom_border');
    _customAccent = await db.getColor('custom_accent');
    _customAIPanel = await db.getColor('custom_aipanel');
    final bgImg = await db.getSetting('custom_bg_image');
    final sbImg = await db.getSetting('custom_sidebar_image');
    final aiImg = await db.getSetting('custom_aipanel_image');
    _customBackgroundImage = (bgImg?.isEmpty ?? true) ? null : bgImg;
    _customSidebarImage = (sbImg?.isEmpty ?? true) ? null : sbImg;
    _customAIPanelImage = (aiImg?.isEmpty ?? true) ? null : aiImg;
    _customBackgroundOpacity =
        await db.getDouble('custom_bg_opacity', defaultValue: 0.3);
  }

  // ── Setters that persist + notify ──────────────────────────────────────
  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    await DbService().setSetting('theme_mode', _themeModeName(mode));
    notifyListeners();
  }

  Future<void> setTerminalTheme(String name) async {
    if (_terminalTheme == name) return;
    _terminalTheme = name;
    await DbService().setSetting('terminal_theme', name);
    notifyListeners();
  }

  Future<void> setFontFamily(String name) async {
    if (_fontFamily == name) return;
    _fontFamily = name;
    await DbService().setSetting('font_family', name);
    notifyListeners();
  }

  Future<void> setFontSize(double size) async {
    if (_fontSize == size) return;
    _fontSize = size;
    await DbService().setDouble('font_size', size);
    notifyListeners();
  }

  Future<void> setCopyOnSelect(bool v) async {
    if (_copyOnSelect == v) return;
    _copyOnSelect = v;
    await DbService().setBool('copy_on_select', v);
    notifyListeners();
  }

  Future<void> setShellPath(String path) async {
    if (_shellPath == path) return;
    _shellPath = path;
    await DbService().setSetting('shell_path', path);
    notifyListeners();
  }

  Future<void> setSftpLocalPath(String path) async {
    if (_sftpLocalPath == path) return;
    _sftpLocalPath = path;
    await DbService().setSetting('sftp_local_path', path);
    notifyListeners();
  }

  Future<void> setUseCustomTheme(bool v) async {
    if (_useCustomTheme == v) return;
    _useCustomTheme = v;
    await DbService().setBool('use_custom_theme', v);
    notifyListeners();
  }

  Future<void> setCustomColor(CustomColorSlot slot, Color? color) async {
    final argb = color?.value;
    final db = DbService();
    switch (slot) {
      case CustomColorSlot.background:
        _customBackground = argb;
        await db.setColor('custom_background', argb);
      case CustomColorSlot.foreground:
        _customForeground = argb;
        await db.setColor('custom_foreground', argb);
      case CustomColorSlot.sidebar:
        _customSidebar = argb;
        await db.setColor('custom_sidebar', argb);
      case CustomColorSlot.toolbar:
        _customToolbar = argb;
        await db.setColor('custom_toolbar', argb);
      case CustomColorSlot.menuBar:
        _customMenuBar = argb;
        await db.setColor('custom_menubar', argb);
      case CustomColorSlot.dialog:
        _customDialog = argb;
        await db.setColor('custom_dialog', argb);
      case CustomColorSlot.input:
        _customInput = argb;
        await db.setColor('custom_input', argb);
      case CustomColorSlot.border:
        _customBorder = argb;
        await db.setColor('custom_border', argb);
      case CustomColorSlot.accent:
        _customAccent = argb;
        await db.setColor('custom_accent', argb);
      case CustomColorSlot.aiPanel:
        _customAIPanel = argb;
        await db.setColor('custom_aipanel', argb);
    }
    notifyListeners();
  }

  Future<void> setCustomBackgroundImage(String? path) async {
    _customBackgroundImage = (path?.isEmpty ?? true) ? null : path;
    await DbService().setSetting('custom_bg_image', _customBackgroundImage ?? '');
    notifyListeners();
  }

  Future<void> setCustomSidebarImage(String? path) async {
    _customSidebarImage = (path?.isEmpty ?? true) ? null : path;
    await DbService().setSetting('custom_sidebar_image', _customSidebarImage ?? '');
    notifyListeners();
  }

  Future<void> setCustomAIPanelImage(String? path) async {
    _customAIPanelImage = (path?.isEmpty ?? true) ? null : path;
    await DbService().setSetting('custom_aipanel_image', _customAIPanelImage ?? '');
    notifyListeners();
  }

  Future<void> setCustomBackgroundOpacity(double v) async {
    if (_customBackgroundOpacity == v) return;
    _customBackgroundOpacity = v;
    await DbService().setDouble('custom_bg_opacity', v);
    notifyListeners();
  }

  // ── Encoders ──────────────────────────────────────────────────────────
  static String _themeModeName(ThemeMode m) {
    switch (m) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
    }
  }

  static ThemeMode _parseThemeMode(String? raw) {
    switch (raw) {
      case 'light':
        return ThemeMode.light;
      case 'system':
        return ThemeMode.system;
      case 'dark':
      default:
        return ThemeMode.dark;
    }
  }
}

enum CustomColorSlot {
  background,
  foreground,
  sidebar,
  toolbar,
  menuBar,
  dialog,
  input,
  border,
  accent,
  aiPanel,
}
