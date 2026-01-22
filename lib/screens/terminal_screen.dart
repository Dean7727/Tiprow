import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:ui' as ui;
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:archive/archive.dart';
import '../models/user.dart';
import '../config/api_config.dart';
import '../services/auth_service.dart';
import '../services/localization_service.dart';
import '../services/ai_service.dart';
import '../services/database_service.dart';
import '../services/remote_service.dart';
import '../services/sync_service.dart';
import '../services/encryption_service.dart';
import 'login_screen.dart';
import 'settings_screen.dart';
import 'vnc_viewer_screen.dart';
import 'rdp_connection_screen.dart';

class TerminalScreen extends StatefulWidget {
  final User user;

  const TerminalScreen({super.key, required this.user});

  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  // Multi-terminal tabs
  List<TerminalTab> _terminalTabs = [];
  int _activeTerminalTabIndex = 0;

  // Legacy terminal references (will point to active tab)
  Terminal get _terminal => _terminalTabs.isNotEmpty
      ? _terminalTabs[_activeTerminalTabIndex].terminal
      : _defaultTerminal;
  TerminalController get _terminalController => _terminalTabs.isNotEmpty
      ? _terminalTabs[_activeTerminalTabIndex].controller
      : _defaultTerminalController;
  Pty? get _pty => _terminalTabs.isNotEmpty
      ? _terminalTabs[_activeTerminalTabIndex].pty
      : null;
  set _pty(Pty? value) {
    if (_terminalTabs.isNotEmpty) {
      _terminalTabs[_activeTerminalTabIndex].pty = value;
    }
  }
  FocusNode get _terminalFocusNode => _terminalTabs.isNotEmpty
      ? _terminalTabs[_activeTerminalTabIndex].focusNode
      : _defaultFocusNode;

  // Default instances (used before tabs are created)
  late Terminal _defaultTerminal;
  late TerminalController _defaultTerminalController;
  final FocusNode _defaultFocusNode = FocusNode();
  final FocusNode _mainKeyboardFocusNode = FocusNode();

  final _authService = AuthService();
  final GlobalKey _screenshotKey = GlobalKey();

  // IME 輸入支援 (中文/日文)
  final TextEditingController _imeController = TextEditingController();
  final FocusNode _imeFocusNode = FocusNode();
  bool _showImeInput = false;
  Timer? _imeDebounceTimer;
  String _lastImeText = '';

  // Windows IME 直接輸入支援
  final TextEditingController _winImeController = TextEditingController();
  final FocusNode _winImeFocusNode = FocusNode();
  String _winImeComposing = ''; // 正在組字的文字

  // Sidebar
  bool _sidebarExpanded = true;
  String _selectedCategory = 'all';
  List<ConnectionGroup> _connectionGroups = [];
  Set<String> _deletedConnectionKeys = {};  // 記錄已刪除的連線 (name:host:port)

  // Trial reminder
  bool _showTrialReminder = false;

  // Copy on select
  bool _copyOnSelect = true;

  // Fullscreen
  bool _isFullscreen = false;

  // PTY mode flag (false = Process mode, needs manual echo)
  bool _isPtyMode = false;

  // Flag to indicate intentional shell stop (for SSH connection)
  bool _intentionalShellStop = false;

  // Update check
  static const String _currentVersion = '2.0.1';
  String? _latestVersion;
  String? _updateUrl;
  bool _hasUpdate = false;

  // SSH client
  SSHClient? _sshClient;
  SSHSession? _sshSession;

  // Remote connections (RDP/VNC)
  final _remoteService = RemoteService();
  List<RemoteConnection> _remoteConnections = [];

  // Port forwarding
  final List<_PortForward> _portForwards = [];

  // Double Ctrl+C detection
  DateTime? _lastCtrlC;

  // Theme & Font
  String _currentTheme = 'Dracula';
  String _currentFont = 'Consolas';  // 支援中文 fallback
  double _fontSize = 14.0;

  // 主題配色定義 - 優化對比度，特別是綠色（資料夾）
  static final Map<String, TerminalTheme> _themes = {
    'Dracula': TerminalTheme(
      cursor: const Color(0xFFBD93F9),
      selection: const Color(0x8044475A),  // 50% opacity - 更明顯的選取
      foreground: const Color(0xFFF8F8F2),
      background: const Color(0xFF282A36),
      black: const Color(0xFF21222C),
      red: const Color(0xFFFF5555),
      green: const Color(0xFF8AE98A),  // 柔和綠色，更好閱讀
      yellow: const Color(0xFFF1FA8C),
      blue: const Color(0xFFBD93F9),
      magenta: const Color(0xFFFF79C6),
      cyan: const Color(0xFF8BE9FD),
      white: const Color(0xFFF8F8F2),
      brightBlack: const Color(0xFF6272A4),
      brightRed: const Color(0xFFFF6E6E),
      brightGreen: const Color(0xFF9AEE9A),  // 柔和亮綠色
      brightYellow: const Color(0xFFFFFFA5),
      brightBlue: const Color(0xFFD6ACFF),
      brightMagenta: const Color(0xFFFF92DF),
      brightCyan: const Color(0xFFA4FFFF),
      brightWhite: const Color(0xFFFFFFFF),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Monokai Pro': TerminalTheme(
      cursor: const Color(0xFFFFD866),
      selection: const Color(0x8049483E),  // 50% opacity
      foreground: const Color(0xFFFCFCFA),
      background: const Color(0xFF2D2A2E),
      black: const Color(0xFF1A181A),
      red: const Color(0xFFFF6188),
      green: const Color(0xFFA9DC76),  // 柔和綠色
      yellow: const Color(0xFFFFD866),
      blue: const Color(0xFFFC9867),
      magenta: const Color(0xFFAB9DF2),
      cyan: const Color(0xFF78DCE8),
      white: const Color(0xFFFCFCFA),
      brightBlack: const Color(0xFF727072),
      brightRed: const Color(0xFFFF6188),
      brightGreen: const Color(0xFFA9DC76),
      brightYellow: const Color(0xFFFFD866),
      brightBlue: const Color(0xFFFC9867),
      brightMagenta: const Color(0xFFAB9DF2),
      brightCyan: const Color(0xFF78DCE8),
      brightWhite: const Color(0xFFFFFFFF),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Nord': TerminalTheme(
      cursor: const Color(0xFFD8DEE9),
      selection: const Color(0x80434C5E),  // 50% opacity
      foreground: const Color(0xFFD8DEE9),
      background: const Color(0xFF2E3440),
      black: const Color(0xFF3B4252),
      red: const Color(0xFFBF616A),
      green: const Color(0xFFA3BE8C),  // Nord 綠色較柔和
      yellow: const Color(0xFFEBCB8B),
      blue: const Color(0xFF81A1C1),
      magenta: const Color(0xFFB48EAD),
      cyan: const Color(0xFF88C0D0),
      white: const Color(0xFFE5E9F0),
      brightBlack: const Color(0xFF4C566A),
      brightRed: const Color(0xFFBF616A),
      brightGreen: const Color(0xFFA3BE8C),
      brightYellow: const Color(0xFFEBCB8B),
      brightBlue: const Color(0xFF81A1C1),
      brightMagenta: const Color(0xFFB48EAD),
      brightCyan: const Color(0xFF8FBCBB),
      brightWhite: const Color(0xFFECEFF4),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'One Dark': TerminalTheme(
      cursor: const Color(0xFF528BFF),
      selection: const Color(0x803E4451),  // 50% opacity
      foreground: const Color(0xFFABB2BF),
      background: const Color(0xFF282C34),
      black: const Color(0xFF282C34),
      red: const Color(0xFFE06C75),
      green: const Color(0xFF98C379),  // 已經是柔和綠
      yellow: const Color(0xFFE5C07B),
      blue: const Color(0xFF61AFEF),
      magenta: const Color(0xFFC678DD),
      cyan: const Color(0xFF56B6C2),
      white: const Color(0xFFABB2BF),
      brightBlack: const Color(0xFF5C6370),
      brightRed: const Color(0xFFE06C75),
      brightGreen: const Color(0xFF98C379),
      brightYellow: const Color(0xFFE5C07B),
      brightBlue: const Color(0xFF61AFEF),
      brightMagenta: const Color(0xFFC678DD),
      brightCyan: const Color(0xFF56B6C2),
      brightWhite: const Color(0xFFFFFFFF),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Solarized Dark': TerminalTheme(
      cursor: const Color(0xFF839496),
      selection: const Color(0x80073642),  // 50% opacity
      foreground: const Color(0xFF839496),
      background: const Color(0xFF002B36),
      black: const Color(0xFF073642),
      red: const Color(0xFFDC322F),
      green: const Color(0xFF859900),
      yellow: const Color(0xFFB58900),
      blue: const Color(0xFF268BD2),
      magenta: const Color(0xFFD33682),
      cyan: const Color(0xFF2AA198),
      white: const Color(0xFFEEE8D5),
      brightBlack: const Color(0xFF002B36),
      brightRed: const Color(0xFFCB4B16),
      brightGreen: const Color(0xFF586E75),
      brightYellow: const Color(0xFF657B83),
      brightBlue: const Color(0xFF839496),
      brightMagenta: const Color(0xFF6C71C4),
      brightCyan: const Color(0xFF93A1A1),
      brightWhite: const Color(0xFFFDF6E3),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Solarized Light': TerminalTheme(
      cursor: const Color(0xFF657B83),
      selection: const Color(0x33EEE8D5),  // 50% opacity
      foreground: const Color(0xFF657B83),
      background: const Color(0xFFFDF6E3),
      black: const Color(0xFF073642),
      red: const Color(0xFFDC322F),
      green: const Color(0xFF859900),
      yellow: const Color(0xFFB58900),
      blue: const Color(0xFF268BD2),
      magenta: const Color(0xFFD33682),
      cyan: const Color(0xFF2AA198),
      white: const Color(0xFFEEE8D5),
      brightBlack: const Color(0xFF002B36),
      brightRed: const Color(0xFFCB4B16),
      brightGreen: const Color(0xFF586E75),
      brightYellow: const Color(0xFF657B83),
      brightBlue: const Color(0xFF839496),
      brightMagenta: const Color(0xFF6C71C4),
      brightCyan: const Color(0xFF93A1A1),
      brightWhite: const Color(0xFFFDF6E3),
      searchHitBackground: Colors.yellow.withOpacity(0.5),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.7),
      searchHitForeground: Colors.black,
    ),
    'Gruvbox Dark': TerminalTheme(
      cursor: const Color(0xFFEBDBB2),
      selection: const Color(0x33504945),  // 50% opacity
      foreground: const Color(0xFFEBDBB2),
      background: const Color(0xFF282828),
      black: const Color(0xFF282828),
      red: const Color(0xFFCC241D),
      green: const Color(0xFF98971A),
      yellow: const Color(0xFFD79921),
      blue: const Color(0xFF458588),
      magenta: const Color(0xFFB16286),
      cyan: const Color(0xFF689D6A),
      white: const Color(0xFFA89984),
      brightBlack: const Color(0xFF928374),
      brightRed: const Color(0xFFFB4934),
      brightGreen: const Color(0xFFB8BB26),
      brightYellow: const Color(0xFFFABD2F),
      brightBlue: const Color(0xFF83A598),
      brightMagenta: const Color(0xFFD3869B),
      brightCyan: const Color(0xFF8EC07C),
      brightWhite: const Color(0xFFEBDBB2),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Tokyo Night': TerminalTheme(
      cursor: const Color(0xFFC0CAF5),
      selection: const Color(0x3333467C),  // 50% opacity
      foreground: const Color(0xFFC0CAF5),
      background: const Color(0xFF1A1B26),
      black: const Color(0xFF15161E),
      red: const Color(0xFFF7768E),
      green: const Color(0xFF9ECE6A),
      yellow: const Color(0xFFE0AF68),
      blue: const Color(0xFF7AA2F7),
      magenta: const Color(0xFFBB9AF7),
      cyan: const Color(0xFF7DCFFF),
      white: const Color(0xFFA9B1D6),
      brightBlack: const Color(0xFF414868),
      brightRed: const Color(0xFFF7768E),
      brightGreen: const Color(0xFF9ECE6A),
      brightYellow: const Color(0xFFE0AF68),
      brightBlue: const Color(0xFF7AA2F7),
      brightMagenta: const Color(0xFFBB9AF7),
      brightCyan: const Color(0xFF7DCFFF),
      brightWhite: const Color(0xFFC0CAF5),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Catppuccin Mocha': TerminalTheme(
      cursor: const Color(0xFFF5E0DC),
      selection: const Color(0x3345475A),  // 50% opacity
      foreground: const Color(0xFFCDD6F4),
      background: const Color(0xFF1E1E2E),
      black: const Color(0xFF45475A),
      red: const Color(0xFFF38BA8),
      green: const Color(0xFFA6E3A1),
      yellow: const Color(0xFFF9E2AF),
      blue: const Color(0xFF89B4FA),
      magenta: const Color(0xFFF5C2E7),
      cyan: const Color(0xFF94E2D5),
      white: const Color(0xFFBAC2DE),
      brightBlack: const Color(0xFF585B70),
      brightRed: const Color(0xFFF38BA8),
      brightGreen: const Color(0xFFA6E3A1),
      brightYellow: const Color(0xFFF9E2AF),
      brightBlue: const Color(0xFF89B4FA),
      brightMagenta: const Color(0xFFF5C2E7),
      brightCyan: const Color(0xFF94E2D5),
      brightWhite: const Color(0xFFA6ADC8),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'GitHub Dark': TerminalTheme(
      cursor: const Color(0xFFC9D1D9),
      selection: const Color(0x33388BFD),  // 50% opacity
      foreground: const Color(0xFFC9D1D9),
      background: const Color(0xFF0D1117),
      black: const Color(0xFF484F58),
      red: const Color(0xFFFF7B72),
      green: const Color(0xFF3FB950),
      yellow: const Color(0xFFD29922),
      blue: const Color(0xFF58A6FF),
      magenta: const Color(0xFFBC8CFF),
      cyan: const Color(0xFF39C5CF),
      white: const Color(0xFFB1BAC4),
      brightBlack: const Color(0xFF6E7681),
      brightRed: const Color(0xFFFFA198),
      brightGreen: const Color(0xFF56D364),
      brightYellow: const Color(0xFFE3B341),
      brightBlue: const Color(0xFF79C0FF),
      brightMagenta: const Color(0xFFD2A8FF),
      brightCyan: const Color(0xFF56D4DD),
      brightWhite: const Color(0xFFF0F6FC),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Ayu Dark': TerminalTheme(
      cursor: const Color(0xFFFFCC66),
      selection: const Color(0x33253340),  // 50% opacity
      foreground: const Color(0xFFB3B1AD),
      background: const Color(0xFF0A0E14),
      black: const Color(0xFF01060E),
      red: const Color(0xFFEA6C73),
      green: const Color(0xFF91B362),
      yellow: const Color(0xFFF9AF4F),
      blue: const Color(0xFF53BDFA),
      magenta: const Color(0xFFFAE994),
      cyan: const Color(0xFF90E1C6),
      white: const Color(0xFFC7C7C7),
      brightBlack: const Color(0xFF686868),
      brightRed: const Color(0xFFF07178),
      brightGreen: const Color(0xFFC2D94C),
      brightYellow: const Color(0xFFFFB454),
      brightBlue: const Color(0xFF59C2FF),
      brightMagenta: const Color(0xFFFFEE99),
      brightCyan: const Color(0xFF95E6CB),
      brightWhite: const Color(0xFFFFFFFF),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Material Dark': TerminalTheme(
      cursor: const Color(0xFFFFCC00),
      selection: const Color(0x333F3F3F),  // 50% opacity
      foreground: const Color(0xFFEEFFFF),
      background: const Color(0xFF212121),
      black: const Color(0xFF000000),
      red: const Color(0xFFE53935),
      green: const Color(0xFF91B859),
      yellow: const Color(0xFFFFB62C),
      blue: const Color(0xFF6182B8),
      magenta: const Color(0xFFFF5370),
      cyan: const Color(0xFF39ADB5),
      white: const Color(0xFFA0A0A0),
      brightBlack: const Color(0xFF4A4A4A),
      brightRed: const Color(0xFFFF5370),
      brightGreen: const Color(0xFFC3E88D),
      brightYellow: const Color(0xFFFFCB6B),
      brightBlue: const Color(0xFF82AAFF),
      brightMagenta: const Color(0xFFF07178),
      brightCyan: const Color(0xFF89DDFF),
      brightWhite: const Color(0xFFFFFFFF),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Synthwave 84': TerminalTheme(
      cursor: const Color(0xFFFF7EDB),
      selection: const Color(0x33614D85),  // 50% opacity
      foreground: const Color(0xFFF4EEE4),
      background: const Color(0xFF262335),
      black: const Color(0xFF241B2F),
      red: const Color(0xFFFE4450),
      green: const Color(0xFF72F1B8),
      yellow: const Color(0xFFFEDE5D),
      blue: const Color(0xFF03EDF9),
      magenta: const Color(0xFFFF7EDB),
      cyan: const Color(0xFF03EDF9),
      white: const Color(0xFFF4EEE4),
      brightBlack: const Color(0xFF614D85),
      brightRed: const Color(0xFFFE4450),
      brightGreen: const Color(0xFF72F1B8),
      brightYellow: const Color(0xFFFEDE5D),
      brightBlue: const Color(0xFF03EDF9),
      brightMagenta: const Color(0xFFFF7EDB),
      brightCyan: const Color(0xFF03EDF9),
      brightWhite: const Color(0xFFFFFFFF),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Cyberpunk': TerminalTheme(
      cursor: const Color(0xFF00FF00),
      selection: const Color(0x331A4D2E),  // 50% opacity
      foreground: const Color(0xFF00FF00),
      background: const Color(0xFF0D0208),
      black: const Color(0xFF0D0208),
      red: const Color(0xFFFF0055),
      green: const Color(0xFF00FF00),
      yellow: const Color(0xFFFFFF00),
      blue: const Color(0xFF00BFFF),
      magenta: const Color(0xFFFF00FF),
      cyan: const Color(0xFF00FFFF),
      white: const Color(0xFF00FF00),
      brightBlack: const Color(0xFF1A4D2E),
      brightRed: const Color(0xFFFF0055),
      brightGreen: const Color(0xFF00FF00),
      brightYellow: const Color(0xFFFFFF00),
      brightBlue: const Color(0xFF00BFFF),
      brightMagenta: const Color(0xFFFF00FF),
      brightCyan: const Color(0xFF00FFFF),
      brightWhite: const Color(0xFFFFFFFF),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Night Owl': TerminalTheme(
      cursor: const Color(0xFF80A4C2),
      selection: const Color(0x331D3B53),  // 50% opacity
      foreground: const Color(0xFFD6DEEB),
      background: const Color(0xFF011627),
      black: const Color(0xFF011627),
      red: const Color(0xFFEF5350),
      green: const Color(0xFF22DA6E),
      yellow: const Color(0xFFADDB67),
      blue: const Color(0xFF82AAFF),
      magenta: const Color(0xFFC792EA),
      cyan: const Color(0xFF21C7A8),
      white: const Color(0xFFFFFFFF),
      brightBlack: const Color(0xFF575656),
      brightRed: const Color(0xFFEF5350),
      brightGreen: const Color(0xFF22DA6E),
      brightYellow: const Color(0xFFFFEB95),
      brightBlue: const Color(0xFF82AAFF),
      brightMagenta: const Color(0xFFC792EA),
      brightCyan: const Color(0xFF7FDBCA),
      brightWhite: const Color(0xFFFFFFFF),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Everforest': TerminalTheme(
      cursor: const Color(0xFFD3C6AA),
      selection: const Color(0x33503946),  // 50% opacity
      foreground: const Color(0xFFD3C6AA),
      background: const Color(0xFF2D353B),
      black: const Color(0xFF343F44),
      red: const Color(0xFFE67E80),
      green: const Color(0xFFA7C080),
      yellow: const Color(0xFFDBBC7F),
      blue: const Color(0xFF7FBBB3),
      magenta: const Color(0xFFD699B6),
      cyan: const Color(0xFF83C092),
      white: const Color(0xFFD3C6AA),
      brightBlack: const Color(0xFF475258),
      brightRed: const Color(0xFFE67E80),
      brightGreen: const Color(0xFFA7C080),
      brightYellow: const Color(0xFFDBBC7F),
      brightBlue: const Color(0xFF7FBBB3),
      brightMagenta: const Color(0xFFD699B6),
      brightCyan: const Color(0xFF83C092),
      brightWhite: const Color(0xFFD3C6AA),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Palenight': TerminalTheme(
      cursor: const Color(0xFFFFCC00),
      selection: const Color(0x33444267),  // 50% opacity
      foreground: const Color(0xFFA6ACCD),
      background: const Color(0xFF292D3E),
      black: const Color(0xFF292D3E),
      red: const Color(0xFFF07178),
      green: const Color(0xFFC3E88D),
      yellow: const Color(0xFFFFCB6B),
      blue: const Color(0xFF82AAFF),
      magenta: const Color(0xFFC792EA),
      cyan: const Color(0xFF89DDFF),
      white: const Color(0xFFA6ACCD),
      brightBlack: const Color(0xFF676E95),
      brightRed: const Color(0xFFF07178),
      brightGreen: const Color(0xFFC3E88D),
      brightYellow: const Color(0xFFFFCB6B),
      brightBlue: const Color(0xFF82AAFF),
      brightMagenta: const Color(0xFFC792EA),
      brightCyan: const Color(0xFF89DDFF),
      brightWhite: const Color(0xFFFFFFFF),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
    'Classic Light': TerminalTheme(
      cursor: const Color(0xFF000000),
      selection: const Color(0x33000000),  // 50% opacity
      foreground: const Color(0xFF000000),
      background: const Color(0xFFFFFFFF),
      black: const Color(0xFF000000),
      red: const Color(0xFFCC0000),
      green: const Color(0xFF008800),
      yellow: const Color(0xFFCC6600),
      blue: const Color(0xFF0000CC),
      magenta: const Color(0xFF880088),
      cyan: const Color(0xFF008888),
      white: const Color(0xFFFFFFFF),
      brightBlack: const Color(0xFF555555),
      brightRed: const Color(0xFFFF0000),
      brightGreen: const Color(0xFF00CC00),
      brightYellow: const Color(0xFFFFCC00),
      brightBlue: const Color(0xFF0000FF),
      brightMagenta: const Color(0xFFCC00CC),
      brightCyan: const Color(0xFF00CCCC),
      brightWhite: const Color(0xFFFFFFFF),
      searchHitBackground: Colors.yellow.withOpacity(0.5),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.7),
      searchHitForeground: Colors.black,
    ),
    'VGA': TerminalTheme(
      cursor: const Color(0xFFAAAAAA),
      selection: const Color(0x33AAAAAA),  // 50% opacity
      foreground: const Color(0xFFAAAAAA),
      background: const Color(0xFF000000),
      black: const Color(0xFF000000),
      red: const Color(0xFFAA0000),
      green: const Color(0xFF00AA00),
      yellow: const Color(0xFFAA5500),
      blue: const Color(0xFF0000AA),
      magenta: const Color(0xFFAA00AA),
      cyan: const Color(0xFF00AAAA),
      white: const Color(0xFFAAAAAA),
      brightBlack: const Color(0xFF555555),
      brightRed: const Color(0xFFFF5555),
      brightGreen: const Color(0xFF55FF55),
      brightYellow: const Color(0xFFFFFF55),
      brightBlue: const Color(0xFF5555FF),
      brightMagenta: const Color(0xFFFF55FF),
      brightCyan: const Color(0xFF55FFFF),
      brightWhite: const Color(0xFFFFFFFF),
      searchHitBackground: Colors.yellow.withOpacity(0.3),
      searchHitBackgroundCurrent: Colors.orange.withOpacity(0.5),
      searchHitForeground: Colors.black,
    ),
  };

  // ==================== 全局主題顏色 ====================
  // 從當前終端主題派生 UI 顏色

  TerminalTheme get _currentThemeData => _themes[_currentTheme] ?? _themes['Dracula']!;

  // 背景顏色系列
  Color get themeBackground => _currentThemeData.background;
  Color get themeSurface => Color.lerp(_currentThemeData.background, _currentThemeData.black, 0.5) ?? _currentThemeData.background;
  Color get themeSurfaceVariant => _currentThemeData.black;
  Color get themeCardBackground => Color.lerp(_currentThemeData.background, Colors.white, 0.05) ?? _currentThemeData.background;

  // 前景顏色系列
  Color get themeForeground => _currentThemeData.foreground;
  Color get themeTextPrimary => _currentThemeData.foreground;
  Color get themeTextSecondary => _currentThemeData.brightBlack;
  Color get themeTextMuted => Color.lerp(_currentThemeData.brightBlack, _currentThemeData.background, 0.3) ?? _currentThemeData.brightBlack;

  // 強調色
  Color get themePrimary => _currentThemeData.blue;
  Color get themePrimaryVariant => _currentThemeData.brightBlue;
  Color get themeSecondary => _currentThemeData.cyan;
  Color get themeAccent => _currentThemeData.magenta;

  // 語義色
  Color get themeSuccess => _currentThemeData.green;
  Color get themeWarning => _currentThemeData.yellow;
  Color get themeError => _currentThemeData.red;
  Color get themeInfo => _currentThemeData.cyan;

  // 邊框和分隔線
  Color get themeBorder => Color.lerp(_currentThemeData.brightBlack, _currentThemeData.background, 0.5) ?? _currentThemeData.brightBlack;
  Color get themeDivider => Color.lerp(_currentThemeData.brightBlack, _currentThemeData.background, 0.7) ?? _currentThemeData.brightBlack;

  // 懸停和選中狀態
  Color get themeHover => _currentThemeData.selection;
  Color get themeSelected => Color.lerp(_currentThemeData.blue, _currentThemeData.background, 0.7) ?? _currentThemeData.blue;

  // 根據語言顯示可用字型
  List<String> _getAvailableFonts() {
    final lang = LocalizationService.currentLanguage;
    switch (lang) {
      case AppLanguage.zh:
        return [
          'Fira Code', 'JetBrains Mono', 'Cascadia Code', 'Cascadia Mono',
          'Source Code Pro', 'Hack', 'IBM Plex Mono', 'Roboto Mono',
          'Ubuntu Mono', 'Consolas', 'Monaco', 'Menlo', 'Courier New',
          '微軟正黑體', '微軟雅黑', '新細明體', '標楷體', 'Noto Sans TC',
        ];
      case AppLanguage.ja:
        return [
          'Fira Code', 'JetBrains Mono', 'Cascadia Code', 'Cascadia Mono',
          'Source Code Pro', 'Hack', 'IBM Plex Mono', 'Roboto Mono',
          'Ubuntu Mono', 'Consolas', 'Monaco', 'Menlo', 'Courier New',
          'MS Gothic', 'Meiryo', 'Yu Gothic', 'Noto Sans JP',
        ];
      default:
        return [
          'Fira Code', 'JetBrains Mono', 'Cascadia Code', 'Cascadia Mono',
          'Source Code Pro', 'Hack', 'IBM Plex Mono', 'Roboto Mono',
          'Ubuntu Mono', 'Consolas', 'Monaco', 'Menlo', 'Courier New',
          'DejaVu Sans Mono', 'Liberation Mono',
        ];
    }
  }

  // Current connection
  String? _currentConnection;
  Connection? _lastConnectedConnection;

  // Keyboard shortcuts
  Map<String, ShortcutConfig> _shortcuts = {};

  // AI Panel
  bool _showAIPanel = false;
  final _aiInputController = TextEditingController();
  final _aiService = AIService();
  bool _aiProcessing = false;
  List<AIMessage> _aiMessages = [];
  /// AI Permission Levels: 'none', 'readonly', 'approval', 'full'
  String _aiPermissionLevel = 'approval';  // 預設需要確認，安全模式
  // Token 用量追蹤
  TokenUsage _tokenUsage = TokenUsage();
  // AI Agent 待確認指令
  String? _pendingAICommand;
  // AI Agent 待確認指令 (Agent 循環用)
  String? _pendingAgentCommand;
  TerminalTab? _pendingAgentTab;
  String? _pendingAgentTask;
  // AI Panel 高度 (用於拖動調整)
  double _aiPanelHeight = 250.0;
  static const double _minAiPanelHeight = 150.0;
  static const double _maxAiPanelHeight = 500.0;
  // AI Panel 位置模式: 'bottom', 'right', 'left', 'window'
  String _aiPanelPosition = 'bottom';
  double _aiPanelWidth = 400.0;  // 左右模式時的寬度
  static const double _minAiPanelWidth = 300.0;
  static const double _maxAiPanelWidth = 600.0;
  // AI Agent 當前步驟狀態
  String _currentAgentStep = '';

  // AI 紀錄 (本地存儲) - 按對話分組
  List<Map<String, dynamic>> _aiLogs = [];

  // Ctrl+X 兩次退出 SSH 追蹤
  DateTime? _lastCtrlXTime;
  String? _currentAISessionId;
  String? _currentAISessionTitle;

  // Linux 指令搜尋 (AI 模式)
  bool _showCommandSearch = false;
  String _commandSearchQuery = '';
  int _selectedCommandIndex = 0;

  // 終端機指令搜尋 (直接在終端)
  bool _showTerminalCommandSearch = false;
  String _terminalSearchQuery = '';
  int _terminalSelectedIndex = 0;
  final _terminalSearchController = TextEditingController();
  final _terminalSearchFocusNode = FocusNode();

  // AI Token 使用量追蹤
  int _sessionTokensUsed = 0;

  // 常用 Linux 指令列表
  static const List<Map<String, String>> _linuxCommands = [
    // 檔案操作
    {'cmd': 'ls', 'desc': '列出目錄內容'},
    {'cmd': 'ls -la', 'desc': '列出所有檔案（含隱藏檔）詳細資訊'},
    {'cmd': 'ls -lh', 'desc': '列出檔案（人類可讀大小）'},
    {'cmd': 'cd', 'desc': '切換目錄'},
    {'cmd': 'pwd', 'desc': '顯示當前工作目錄'},
    {'cmd': 'mkdir', 'desc': '建立新目錄'},
    {'cmd': 'mkdir -p', 'desc': '建立多層目錄'},
    {'cmd': 'rm', 'desc': '刪除檔案'},
    {'cmd': 'rm -rf', 'desc': '強制刪除目錄及內容'},
    {'cmd': 'cp', 'desc': '複製檔案'},
    {'cmd': 'cp -r', 'desc': '複製目錄'},
    {'cmd': 'mv', 'desc': '移動或重新命名檔案'},
    {'cmd': 'touch', 'desc': '建立空檔案或更新時間戳'},
    {'cmd': 'cat', 'desc': '顯示檔案內容'},
    {'cmd': 'head', 'desc': '顯示檔案開頭'},
    {'cmd': 'tail', 'desc': '顯示檔案結尾'},
    {'cmd': 'tail -f', 'desc': '即時監控檔案變化'},
    {'cmd': 'less', 'desc': '分頁顯示檔案'},
    {'cmd': 'more', 'desc': '分頁顯示檔案'},
    {'cmd': 'nano', 'desc': 'Nano 文字編輯器'},
    {'cmd': 'vim', 'desc': 'Vim 文字編輯器'},
    {'cmd': 'chmod', 'desc': '變更檔案權限'},
    {'cmd': 'chmod +x', 'desc': '添加執行權限'},
    {'cmd': 'chmod -x', 'desc': '移除執行權限'},
    {'cmd': 'chmod +r', 'desc': '添加讀取權限'},
    {'cmd': 'chmod +w', 'desc': '添加寫入權限'},
    {'cmd': 'chmod 755', 'desc': '擁有者全部權限，其他人讀取執行 (rwxr-xr-x)'},
    {'cmd': 'chmod 644', 'desc': '擁有者讀寫，其他人唯讀 (rw-r--r--)'},
    {'cmd': 'chmod 777', 'desc': '所有人全部權限 (rwxrwxrwx)'},
    {'cmd': 'chmod 666', 'desc': '所有人讀寫權限 (rw-rw-rw-)'},
    {'cmd': 'chmod 600', 'desc': '僅擁有者讀寫 (rw-------)'},
    {'cmd': 'chmod 700', 'desc': '僅擁有者全部權限 (rwx------)'},
    {'cmd': 'chmod 400', 'desc': '僅擁有者唯讀 (r--------)'},
    {'cmd': 'chmod -R', 'desc': '遞迴變更目錄權限'},
    {'cmd': 'chmod u+x', 'desc': '擁有者添加執行權限'},
    {'cmd': 'chmod g+w', 'desc': '群組添加寫入權限'},
    {'cmd': 'chmod o-r', 'desc': '其他人移除讀取權限'},
    {'cmd': 'chmod a+x', 'desc': '所有人添加執行權限'},
    {'cmd': 'chown', 'desc': '變更檔案擁有者'},
    {'cmd': 'chown -R', 'desc': '遞迴變更目錄擁有者'},
    {'cmd': 'chown user:group', 'desc': '同時變更擁有者和群組'},
    {'cmd': 'chgrp', 'desc': '變更檔案群組'},
    {'cmd': 'ln -s', 'desc': '建立符號連結'},
    {'cmd': 'find', 'desc': '搜尋檔案'},
    {'cmd': 'locate', 'desc': '快速搜尋檔案'},
    {'cmd': 'which', 'desc': '顯示指令路徑'},
    {'cmd': 'whereis', 'desc': '搜尋指令位置'},

    // 文字處理
    {'cmd': 'grep', 'desc': '搜尋文字內容'},
    {'cmd': 'grep -r', 'desc': '遞迴搜尋文字'},
    {'cmd': 'grep -i', 'desc': '忽略大小寫搜尋'},
    {'cmd': 'sed', 'desc': '串流編輯器'},
    {'cmd': 'awk', 'desc': '文字處理工具'},
    {'cmd': 'cut', 'desc': '擷取文字欄位'},
    {'cmd': 'sort', 'desc': '排序文字'},
    {'cmd': 'uniq', 'desc': '移除重複行'},
    {'cmd': 'wc', 'desc': '計算字數、行數'},
    {'cmd': 'diff', 'desc': '比較檔案差異'},
    {'cmd': 'tr', 'desc': '轉換字元'},

    // 系統資訊
    {'cmd': 'uname -a', 'desc': '顯示系統資訊'},
    {'cmd': 'hostname', 'desc': '顯示主機名稱'},
    {'cmd': 'uptime', 'desc': '顯示系統運行時間'},
    {'cmd': 'whoami', 'desc': '顯示當前使用者'},
    {'cmd': 'id', 'desc': '顯示使用者 ID'},
    {'cmd': 'date', 'desc': '顯示日期時間'},
    {'cmd': 'cal', 'desc': '顯示日曆'},
    {'cmd': 'df -h', 'desc': '顯示磁碟使用量'},
    {'cmd': 'du -sh', 'desc': '顯示目錄大小'},
    {'cmd': 'free -h', 'desc': '顯示記憶體使用量'},
    {'cmd': 'top', 'desc': '即時顯示程序'},
    {'cmd': 'htop', 'desc': '互動式程序管理'},
    {'cmd': 'ps aux', 'desc': '顯示所有程序'},
    {'cmd': 'kill', 'desc': '終止程序'},
    {'cmd': 'killall', 'desc': '終止所有同名程序'},
    {'cmd': 'pkill', 'desc': '依名稱終止程序'},
    {'cmd': 'lscpu', 'desc': '顯示 CPU 資訊'},
    {'cmd': 'lsmem', 'desc': '顯示記憶體資訊'},
    {'cmd': 'lsblk', 'desc': '列出區塊裝置'},
    {'cmd': 'lsusb', 'desc': '列出 USB 裝置'},
    {'cmd': 'lspci', 'desc': '列出 PCI 裝置'},
    {'cmd': 'dmesg', 'desc': '顯示核心訊息'},

    // 網路
    {'cmd': 'ping', 'desc': '測試網路連線'},
    {'cmd': 'curl', 'desc': 'URL 請求工具'},
    {'cmd': 'wget', 'desc': '下載檔案'},
    {'cmd': 'ssh', 'desc': 'SSH 遠端連線'},
    {'cmd': 'scp', 'desc': 'SSH 檔案複製'},
    {'cmd': 'rsync', 'desc': '同步檔案'},
    {'cmd': 'ifconfig', 'desc': '網路介面設定'},
    {'cmd': 'ip addr', 'desc': '顯示 IP 位址'},
    {'cmd': 'ip route', 'desc': '顯示路由表'},
    {'cmd': 'netstat', 'desc': '網路統計資訊'},
    {'cmd': 'ss', 'desc': '網路 Socket 統計'},
    {'cmd': 'nslookup', 'desc': 'DNS 查詢'},
    {'cmd': 'dig', 'desc': 'DNS 查詢工具'},
    {'cmd': 'traceroute', 'desc': '追蹤路由路徑'},
    {'cmd': 'nmap', 'desc': '網路掃描工具'},
    {'cmd': 'tcpdump', 'desc': '網路封包擷取'},
    {'cmd': 'iptables', 'desc': '防火牆設定'},
    {'cmd': 'ufw', 'desc': 'Ubuntu 防火牆'},
    {'cmd': 'firewalld', 'desc': 'Firewalld 防火牆'},

    // 套件管理
    {'cmd': 'apt update', 'desc': '更新套件列表 (Debian/Ubuntu)'},
    {'cmd': 'apt upgrade', 'desc': '升級套件 (Debian/Ubuntu)'},
    {'cmd': 'apt install', 'desc': '安裝套件 (Debian/Ubuntu)'},
    {'cmd': 'apt remove', 'desc': '移除套件 (Debian/Ubuntu)'},
    {'cmd': 'apt search', 'desc': '搜尋套件 (Debian/Ubuntu)'},
    {'cmd': 'yum update', 'desc': '更新套件 (RHEL/CentOS)'},
    {'cmd': 'yum install', 'desc': '安裝套件 (RHEL/CentOS)'},
    {'cmd': 'dnf update', 'desc': '更新套件 (Fedora)'},
    {'cmd': 'dnf install', 'desc': '安裝套件 (Fedora)'},
    {'cmd': 'pacman -S', 'desc': '安裝套件 (Arch)'},
    {'cmd': 'pacman -Syu', 'desc': '更新系統 (Arch)'},

    // 壓縮
    {'cmd': 'tar -cvf', 'desc': '建立 tar 檔'},
    {'cmd': 'tar -xvf', 'desc': '解壓 tar 檔'},
    {'cmd': 'tar -czvf', 'desc': '建立 tar.gz 檔'},
    {'cmd': 'tar -xzvf', 'desc': '解壓 tar.gz 檔'},
    {'cmd': 'zip', 'desc': '建立 zip 檔'},
    {'cmd': 'unzip', 'desc': '解壓 zip 檔'},
    {'cmd': 'gzip', 'desc': '壓縮檔案'},
    {'cmd': 'gunzip', 'desc': '解壓縮檔案'},

    // 使用者管理
    {'cmd': 'useradd', 'desc': '新增使用者'},
    {'cmd': 'useradd -m', 'desc': '新增使用者並建立家目錄'},
    {'cmd': 'useradd -s', 'desc': '新增使用者並指定 Shell'},
    {'cmd': 'useradd -G', 'desc': '新增使用者並加入群組'},
    {'cmd': 'adduser', 'desc': '互動式新增使用者 (Debian/Ubuntu)'},
    {'cmd': 'userdel', 'desc': '刪除使用者'},
    {'cmd': 'userdel -r', 'desc': '刪除使用者及家目錄'},
    {'cmd': 'usermod', 'desc': '修改使用者'},
    {'cmd': 'usermod -aG', 'desc': '將使用者加入群組'},
    {'cmd': 'usermod -L', 'desc': '鎖定使用者帳號'},
    {'cmd': 'usermod -U', 'desc': '解鎖使用者帳號'},
    {'cmd': 'usermod -s', 'desc': '變更使用者 Shell'},
    {'cmd': 'usermod -d', 'desc': '變更使用者家目錄'},
    {'cmd': 'passwd', 'desc': '變更密碼'},
    {'cmd': 'passwd -l', 'desc': '鎖定使用者密碼'},
    {'cmd': 'passwd -u', 'desc': '解鎖使用者密碼'},
    {'cmd': 'passwd -e', 'desc': '強制使用者下次登入變更密碼'},
    {'cmd': 'chage', 'desc': '設定密碼過期策略'},
    {'cmd': 'chage -l', 'desc': '查看密碼過期資訊'},
    {'cmd': 'groupadd', 'desc': '新增群組'},
    {'cmd': 'groupdel', 'desc': '刪除群組'},
    {'cmd': 'groupmod', 'desc': '修改群組'},
    {'cmd': 'groups', 'desc': '顯示使用者群組'},
    {'cmd': 'gpasswd -a', 'desc': '將使用者加入群組'},
    {'cmd': 'gpasswd -d', 'desc': '將使用者從群組移除'},
    {'cmd': 'newgrp', 'desc': '切換當前群組'},
    {'cmd': 'su', 'desc': '切換使用者'},
    {'cmd': 'su -', 'desc': '切換使用者並載入環境'},
    {'cmd': 'sudo', 'desc': '以管理員執行'},
    {'cmd': 'sudo -i', 'desc': '以 root 登入'},
    {'cmd': 'sudo -u', 'desc': '以指定使用者執行'},
    {'cmd': 'sudo -s', 'desc': '開啟 root shell'},
    {'cmd': 'visudo', 'desc': '編輯 sudoers'},
    {'cmd': 'getent passwd', 'desc': '列出所有使用者'},
    {'cmd': 'getent group', 'desc': '列出所有群組'},
    {'cmd': 'last', 'desc': '顯示登入記錄'},
    {'cmd': 'lastlog', 'desc': '顯示所有使用者最後登入'},
    {'cmd': 'who', 'desc': '顯示目前登入使用者'},
    {'cmd': 'w', 'desc': '顯示登入使用者及活動'},
    {'cmd': 'finger', 'desc': '顯示使用者資訊'},
    {'cmd': 'users', 'desc': '顯示登入使用者名稱'},
    {'cmd': 'login', 'desc': '登入系統'},
    {'cmd': 'logout', 'desc': '登出系統'},
    {'cmd': 'exit', 'desc': '退出 Shell'},

    // 服務管理
    {'cmd': 'systemctl start', 'desc': '啟動服務'},
    {'cmd': 'systemctl stop', 'desc': '停止服務'},
    {'cmd': 'systemctl restart', 'desc': '重啟服務'},
    {'cmd': 'systemctl reload', 'desc': '重新載入服務設定'},
    {'cmd': 'systemctl status', 'desc': '查看服務狀態'},
    {'cmd': 'systemctl enable', 'desc': '開機自動啟動'},
    {'cmd': 'systemctl disable', 'desc': '取消開機自動啟動'},
    {'cmd': 'systemctl list-units', 'desc': '列出所有服務'},
    {'cmd': 'systemctl daemon-reload', 'desc': '重新載入 systemd'},
    {'cmd': 'service start', 'desc': '啟動服務 (SysV)'},
    {'cmd': 'service stop', 'desc': '停止服務 (SysV)'},
    {'cmd': 'service restart', 'desc': '重啟服務 (SysV)'},
    {'cmd': 'service status', 'desc': '查看服務狀態 (SysV)'},
    {'cmd': 'chkconfig', 'desc': '設定開機服務 (SysV)'},
    {'cmd': 'journalctl', 'desc': '查看系統日誌'},
    {'cmd': 'journalctl -u', 'desc': '查看服務日誌'},
    {'cmd': 'journalctl -f', 'desc': '即時查看日誌'},
    {'cmd': 'journalctl --since', 'desc': '查看指定時間後的日誌'},

    // 磁碟管理
    {'cmd': 'fdisk -l', 'desc': '列出磁碟分割區'},
    {'cmd': 'fdisk', 'desc': '磁碟分割工具'},
    {'cmd': 'parted', 'desc': 'GNU 分割工具'},
    {'cmd': 'mkfs.ext4', 'desc': '格式化為 ext4'},
    {'cmd': 'mkfs.xfs', 'desc': '格式化為 xfs'},
    {'cmd': 'mkfs.ntfs', 'desc': '格式化為 ntfs'},
    {'cmd': 'mount', 'desc': '掛載檔案系統'},
    {'cmd': 'umount', 'desc': '卸載檔案系統'},
    {'cmd': 'mount -a', 'desc': '掛載 fstab 中所有裝置'},
    {'cmd': 'blkid', 'desc': '顯示區塊裝置 UUID'},
    {'cmd': 'lsblk', 'desc': '列出區塊裝置'},
    {'cmd': 'df -h', 'desc': '顯示磁碟使用量'},
    {'cmd': 'df -i', 'desc': '顯示 inode 使用量'},
    {'cmd': 'du -sh', 'desc': '顯示目錄大小'},
    {'cmd': 'du -ah', 'desc': '顯示所有檔案大小'},
    {'cmd': 'fsck', 'desc': '檢查修復檔案系統'},
    {'cmd': 'e2fsck', 'desc': '檢查 ext 檔案系統'},
    {'cmd': 'xfs_repair', 'desc': '修復 xfs 檔案系統'},
    {'cmd': 'tune2fs', 'desc': '調整 ext 檔案系統參數'},
    {'cmd': 'resize2fs', 'desc': '調整 ext 分割區大小'},
    {'cmd': 'lvextend', 'desc': '擴展邏輯卷'},
    {'cmd': 'lvreduce', 'desc': '縮小邏輯卷'},
    {'cmd': 'vgdisplay', 'desc': '顯示卷組資訊'},
    {'cmd': 'pvdisplay', 'desc': '顯示物理卷資訊'},
    {'cmd': 'lvdisplay', 'desc': '顯示邏輯卷資訊'},
    {'cmd': 'dd', 'desc': '複製轉換檔案'},
    {'cmd': 'dd if=/dev/zero', 'desc': '建立空白檔案'},
    {'cmd': 'dd if=/dev/sda', 'desc': '備份磁碟'},
    {'cmd': 'sync', 'desc': '同步檔案系統緩衝區'},

    // 排程任務
    {'cmd': 'crontab -e', 'desc': '編輯排程任務'},
    {'cmd': 'crontab -l', 'desc': '列出排程任務'},
    {'cmd': 'crontab -r', 'desc': '刪除所有排程任務'},
    {'cmd': 'at', 'desc': '設定單次排程'},
    {'cmd': 'atq', 'desc': '列出待執行任務'},
    {'cmd': 'atrm', 'desc': '刪除待執行任務'},
    {'cmd': 'batch', 'desc': '系統空閒時執行'},

    // 系統資訊進階
    {'cmd': 'uname -r', 'desc': '顯示核心版本'},
    {'cmd': 'cat /etc/os-release', 'desc': '顯示發行版資訊'},
    {'cmd': 'lsb_release -a', 'desc': '顯示 LSB 資訊'},
    {'cmd': 'hostnamectl', 'desc': '顯示/設定主機名稱'},
    {'cmd': 'timedatectl', 'desc': '顯示/設定時區'},
    {'cmd': 'localectl', 'desc': '顯示/設定語系'},
    {'cmd': 'dmidecode', 'desc': '顯示硬體資訊'},
    {'cmd': 'lshw', 'desc': '列出硬體資訊'},
    {'cmd': 'hwinfo', 'desc': '硬體資訊工具'},
    {'cmd': 'sensors', 'desc': '顯示溫度感測器'},
    {'cmd': 'vmstat', 'desc': '虛擬記憶體統計'},
    {'cmd': 'iostat', 'desc': 'I/O 統計'},
    {'cmd': 'mpstat', 'desc': 'CPU 統計'},
    {'cmd': 'sar', 'desc': '系統活動報告'},
    {'cmd': 'strace', 'desc': '追蹤系統呼叫'},
    {'cmd': 'ltrace', 'desc': '追蹤函式庫呼叫'},

    // 程序管理進階
    {'cmd': 'nice', 'desc': '以指定優先權執行'},
    {'cmd': 'renice', 'desc': '變更程序優先權'},
    {'cmd': 'nohup', 'desc': '背景執行（不中斷）'},
    {'cmd': 'disown', 'desc': '從工作列表移除'},
    {'cmd': 'jobs', 'desc': '列出背景工作'},
    {'cmd': 'fg', 'desc': '將工作移到前景'},
    {'cmd': 'bg', 'desc': '將工作移到背景'},
    {'cmd': 'pgrep', 'desc': '依名稱搜尋程序 PID'},
    {'cmd': 'pidof', 'desc': '取得程序 PID'},
    {'cmd': 'fuser', 'desc': '顯示使用檔案的程序'},
    {'cmd': 'lsof', 'desc': '列出開啟的檔案'},
    {'cmd': 'lsof -i', 'desc': '列出網路連線'},
    {'cmd': 'pstree', 'desc': '以樹狀顯示程序'},

    // Git
    {'cmd': 'git init', 'desc': '初始化 Git 儲存庫'},
    {'cmd': 'git clone', 'desc': '複製儲存庫'},
    {'cmd': 'git status', 'desc': '查看狀態'},
    {'cmd': 'git add', 'desc': '加入暫存區'},
    {'cmd': 'git add .', 'desc': '加入所有變更'},
    {'cmd': 'git commit -m', 'desc': '提交變更'},
    {'cmd': 'git push', 'desc': '推送到遠端'},
    {'cmd': 'git pull', 'desc': '從遠端拉取'},
    {'cmd': 'git branch', 'desc': '列出分支'},
    {'cmd': 'git checkout', 'desc': '切換分支'},
    {'cmd': 'git merge', 'desc': '合併分支'},
    {'cmd': 'git log', 'desc': '查看提交歷史'},
    {'cmd': 'git diff', 'desc': '查看差異'},
    {'cmd': 'git stash', 'desc': '暫存變更'},
    {'cmd': 'git reset', 'desc': '重置變更'},

    // Docker
    {'cmd': 'docker ps', 'desc': '列出容器'},
    {'cmd': 'docker images', 'desc': '列出映像'},
    {'cmd': 'docker run', 'desc': '執行容器'},
    {'cmd': 'docker stop', 'desc': '停止容器'},
    {'cmd': 'docker rm', 'desc': '刪除容器'},
    {'cmd': 'docker rmi', 'desc': '刪除映像'},
    {'cmd': 'docker exec', 'desc': '在容器中執行指令'},
    {'cmd': 'docker logs', 'desc': '查看容器日誌'},
    {'cmd': 'docker-compose up', 'desc': '啟動 Compose'},
    {'cmd': 'docker-compose down', 'desc': '停止 Compose'},

    // 其他常用
    {'cmd': 'echo', 'desc': '輸出文字'},
    {'cmd': 'export', 'desc': '設定環境變數'},
    {'cmd': 'alias', 'desc': '設定指令別名'},
    {'cmd': 'history', 'desc': '顯示指令歷史'},
    {'cmd': 'clear', 'desc': '清除畫面'},
    {'cmd': 'exit', 'desc': '離開終端'},
    {'cmd': 'reboot', 'desc': '重新開機'},
    {'cmd': 'shutdown', 'desc': '關機'},
    {'cmd': 'crontab -e', 'desc': '編輯排程任務'},
    {'cmd': 'crontab -l', 'desc': '列出排程任務'},
    {'cmd': 'screen', 'desc': 'Screen 終端管理'},
    {'cmd': 'tmux', 'desc': 'Tmux 終端管理'},
    {'cmd': 'nohup', 'desc': '背景執行（不中斷）'},
    {'cmd': 'xargs', 'desc': '建構並執行指令'},
    {'cmd': 'tee', 'desc': '同時輸出到檔案和標準輸出'},
    {'cmd': 'time', 'desc': '計算指令執行時間'},
    {'cmd': 'watch', 'desc': '定期執行指令'},
    {'cmd': 'timeout', 'desc': '限時執行指令'},
    {'cmd': 'env', 'desc': '顯示環境變數'},
    {'cmd': 'printenv', 'desc': '列印環境變數'},
    {'cmd': 'set', 'desc': '設定 shell 變數'},
    {'cmd': 'source', 'desc': '執行腳本'},
    {'cmd': 'bash', 'desc': '啟動 Bash shell'},
    {'cmd': 'sh', 'desc': '啟動 Shell'},
    {'cmd': 'zsh', 'desc': '啟動 Zsh shell'},

    // 常用 Pipe 組合
    {'cmd': 'ps aux | grep', 'desc': '搜尋程序'},
    {'cmd': 'ls -la | grep', 'desc': '搜尋檔案'},
    {'cmd': 'cat file | wc -l', 'desc': '計算行數'},
    {'cmd': 'cat file | head -n 10', 'desc': '顯示前 10 行'},
    {'cmd': 'cat file | tail -n 10', 'desc': '顯示後 10 行'},
    {'cmd': 'cat file | sort | uniq', 'desc': '排序並去重'},
    {'cmd': 'history | grep', 'desc': '搜尋歷史指令'},
    {'cmd': 'find . -name "*.log" | xargs rm', 'desc': '刪除所有 log 檔'},
    {'cmd': 'du -sh * | sort -h', 'desc': '依大小排序目錄'},
    {'cmd': 'netstat -tulpn | grep LISTEN', 'desc': '顯示監聽端口'},
    {'cmd': 'ss -tulpn | grep LISTEN', 'desc': '顯示監聽端口 (ss)'},

    // Kubernetes
    {'cmd': 'kubectl get pods', 'desc': '列出 Pods'},
    {'cmd': 'kubectl get pods -A', 'desc': '列出所有命名空間 Pods'},
    {'cmd': 'kubectl get svc', 'desc': '列出 Services'},
    {'cmd': 'kubectl get nodes', 'desc': '列出節點'},
    {'cmd': 'kubectl get deploy', 'desc': '列出 Deployments'},
    {'cmd': 'kubectl describe pod', 'desc': '描述 Pod 詳情'},
    {'cmd': 'kubectl logs', 'desc': '查看 Pod 日誌'},
    {'cmd': 'kubectl logs -f', 'desc': '即時查看 Pod 日誌'},
    {'cmd': 'kubectl exec -it', 'desc': '進入 Pod shell'},
    {'cmd': 'kubectl apply -f', 'desc': '套用 YAML 設定'},
    {'cmd': 'kubectl delete -f', 'desc': '刪除 YAML 設定'},
    {'cmd': 'kubectl scale', 'desc': '調整副本數'},
    {'cmd': 'kubectl rollout restart', 'desc': '重啟 Deployment'},
    {'cmd': 'kubectl port-forward', 'desc': '端口轉發'},
    {'cmd': 'kubectl config use-context', 'desc': '切換 context'},
    {'cmd': 'kubectl get configmap', 'desc': '列出 ConfigMap'},
    {'cmd': 'kubectl get secret', 'desc': '列出 Secrets'},
    {'cmd': 'kubectl top pods', 'desc': '顯示 Pod 資源使用'},
    {'cmd': 'kubectl top nodes', 'desc': '顯示節點資源使用'},

    // Python
    {'cmd': 'python', 'desc': '執行 Python'},
    {'cmd': 'python3', 'desc': '執行 Python 3'},
    {'cmd': 'pip install', 'desc': '安裝 Python 套件'},
    {'cmd': 'pip3 install', 'desc': '安裝 Python 3 套件'},
    {'cmd': 'pip list', 'desc': '列出已安裝套件'},
    {'cmd': 'pip freeze', 'desc': '輸出套件列表'},
    {'cmd': 'pip freeze > requirements.txt', 'desc': '匯出 requirements.txt'},
    {'cmd': 'pip install -r requirements.txt', 'desc': '安裝 requirements.txt'},
    {'cmd': 'python -m venv venv', 'desc': '建立虛擬環境'},
    {'cmd': 'source venv/bin/activate', 'desc': '啟用虛擬環境'},
    {'cmd': 'deactivate', 'desc': '停用虛擬環境'},
    {'cmd': 'conda activate', 'desc': '啟用 Conda 環境'},
    {'cmd': 'conda deactivate', 'desc': '停用 Conda 環境'},
    {'cmd': 'conda env list', 'desc': '列出 Conda 環境'},
    {'cmd': 'conda install', 'desc': '安裝 Conda 套件'},

    // Node.js / NPM
    {'cmd': 'node', 'desc': '執行 Node.js'},
    {'cmd': 'npm init', 'desc': '初始化專案'},
    {'cmd': 'npm install', 'desc': '安裝套件'},
    {'cmd': 'npm install -g', 'desc': '全域安裝套件'},
    {'cmd': 'npm run', 'desc': '執行 npm script'},
    {'cmd': 'npm run dev', 'desc': '執行開發模式'},
    {'cmd': 'npm run build', 'desc': '建置專案'},
    {'cmd': 'npm start', 'desc': '啟動專案'},
    {'cmd': 'npm test', 'desc': '執行測試'},
    {'cmd': 'npm update', 'desc': '更新套件'},
    {'cmd': 'npm outdated', 'desc': '檢查過時套件'},
    {'cmd': 'npm list', 'desc': '列出已安裝套件'},
    {'cmd': 'npx', 'desc': '執行 npm 套件'},
    {'cmd': 'yarn install', 'desc': 'Yarn 安裝套件'},
    {'cmd': 'yarn add', 'desc': 'Yarn 新增套件'},
    {'cmd': 'yarn dev', 'desc': 'Yarn 開發模式'},
    {'cmd': 'yarn build', 'desc': 'Yarn 建置'},
    {'cmd': 'pnpm install', 'desc': 'pnpm 安裝套件'},

    // MySQL/MariaDB
    {'cmd': 'mysql -u root -p', 'desc': '登入 MySQL'},
    {'cmd': 'mysql -u root -p database', 'desc': '登入並選擇資料庫'},
    {'cmd': 'mysqldump -u root -p database > backup.sql', 'desc': '備份資料庫'},
    {'cmd': 'mysql -u root -p database < backup.sql', 'desc': '還原資料庫'},
    {'cmd': 'mysqlcheck -u root -p --all-databases', 'desc': '檢查所有資料庫'},

    // PostgreSQL
    {'cmd': 'psql -U postgres', 'desc': '登入 PostgreSQL'},
    {'cmd': 'psql -U user -d database', 'desc': '登入並選擇資料庫'},
    {'cmd': 'pg_dump database > backup.sql', 'desc': '備份資料庫'},
    {'cmd': 'pg_restore -d database backup.dump', 'desc': '還原資料庫'},

    // Redis
    {'cmd': 'redis-cli', 'desc': '連接 Redis'},
    {'cmd': 'redis-cli ping', 'desc': '測試 Redis 連線'},
    {'cmd': 'redis-cli info', 'desc': 'Redis 資訊'},
    {'cmd': 'redis-cli keys "*"', 'desc': '列出所有 keys'},
    {'cmd': 'redis-cli flushall', 'desc': '清空所有資料'},

    // 更多網路工具
    {'cmd': 'curl -I', 'desc': '只取得 HTTP 標頭'},
    {'cmd': 'curl -X POST', 'desc': '發送 POST 請求'},
    {'cmd': 'curl -X POST -d', 'desc': '發送 POST 資料'},
    {'cmd': 'curl -H "Content-Type: application/json"', 'desc': '設定 JSON 標頭'},
    {'cmd': 'wget -c', 'desc': '續傳下載'},
    {'cmd': 'wget -r', 'desc': '遞迴下載'},
    {'cmd': 'nc -zv', 'desc': '測試端口連線'},
    {'cmd': 'telnet', 'desc': 'Telnet 連線'},
    {'cmd': 'mtr', 'desc': '網路診斷工具'},
    {'cmd': 'whois', 'desc': '網域查詢'},
    {'cmd': 'host', 'desc': 'DNS 查詢'},
    {'cmd': 'arp -a', 'desc': '顯示 ARP 表'},
    {'cmd': 'route -n', 'desc': '顯示路由表'},

    // 日誌分析
    {'cmd': 'tail -f /var/log/syslog', 'desc': '即時查看系統日誌'},
    {'cmd': 'tail -f /var/log/auth.log', 'desc': '即時查看認證日誌'},
    {'cmd': 'tail -f /var/log/nginx/access.log', 'desc': '即時查看 Nginx 存取日誌'},
    {'cmd': 'tail -f /var/log/nginx/error.log', 'desc': '即時查看 Nginx 錯誤日誌'},
    {'cmd': 'tail -f /var/log/apache2/access.log', 'desc': '即時查看 Apache 存取日誌'},
    {'cmd': 'journalctl -f', 'desc': '即時查看 journald 日誌'},
    {'cmd': 'journalctl -xe', 'desc': '查看最近錯誤日誌'},
    {'cmd': 'journalctl --since today', 'desc': '查看今天的日誌'},
    {'cmd': 'dmesg | tail', 'desc': '查看最新核心訊息'},

    // 效能監控
    {'cmd': 'vmstat', 'desc': '虛擬記憶體統計'},
    {'cmd': 'iostat', 'desc': '磁碟 I/O 統計'},
    {'cmd': 'mpstat', 'desc': 'CPU 使用統計'},
    {'cmd': 'sar', 'desc': '系統活動報告'},
    {'cmd': 'perf top', 'desc': '效能分析工具'},
    {'cmd': 'strace', 'desc': '追蹤系統呼叫'},
    {'cmd': 'ltrace', 'desc': '追蹤程式庫呼叫'},
    {'cmd': 'iotop', 'desc': '磁碟 I/O 監控'},
    {'cmd': 'nethogs', 'desc': '網路流量監控'},
    {'cmd': 'iftop', 'desc': '網路頻寬監控'},
    {'cmd': 'bmon', 'desc': '頻寬監控'},
    {'cmd': 'nload', 'desc': '網路負載監控'},

    // 安全工具
    {'cmd': 'ssh-keygen', 'desc': '產生 SSH 金鑰'},
    {'cmd': 'ssh-keygen -t ed25519', 'desc': '產生 Ed25519 金鑰'},
    {'cmd': 'ssh-copy-id', 'desc': '複製公鑰到遠端'},
    {'cmd': 'gpg --gen-key', 'desc': '產生 GPG 金鑰'},
    {'cmd': 'gpg --encrypt', 'desc': 'GPG 加密'},
    {'cmd': 'gpg --decrypt', 'desc': 'GPG 解密'},
    {'cmd': 'openssl genrsa', 'desc': '產生 RSA 金鑰'},
    {'cmd': 'openssl req -new', 'desc': '產生憑證請求'},
    {'cmd': 'openssl x509', 'desc': '查看憑證'},
    {'cmd': 'fail2ban-client status', 'desc': 'Fail2ban 狀態'},
    {'cmd': 'fail2ban-client set', 'desc': 'Fail2ban 設定'},
    {'cmd': 'last', 'desc': '顯示登入歷史'},
    {'cmd': 'lastlog', 'desc': '顯示使用者最後登入'},
    {'cmd': 'who', 'desc': '顯示已登入使用者'},
    {'cmd': 'w', 'desc': '顯示使用者活動'},

    // Nginx
    {'cmd': 'nginx -t', 'desc': '測試 Nginx 設定'},
    {'cmd': 'nginx -s reload', 'desc': '重載 Nginx 設定'},
    {'cmd': 'nginx -s stop', 'desc': '停止 Nginx'},

    // Apache
    {'cmd': 'apachectl configtest', 'desc': '測試 Apache 設定'},
    {'cmd': 'apachectl restart', 'desc': '重啟 Apache'},
    {'cmd': 'a2ensite', 'desc': '啟用網站'},
    {'cmd': 'a2dissite', 'desc': '停用網站'},
    {'cmd': 'a2enmod', 'desc': '啟用模組'},

    // 程序控制
    {'cmd': 'bg', 'desc': '將工作放到背景'},
    {'cmd': 'fg', 'desc': '將工作放到前景'},
    {'cmd': 'jobs', 'desc': '列出背景工作'},
    {'cmd': 'disown', 'desc': '解除工作與終端關聯'},
    {'cmd': 'nice', 'desc': '設定程序優先級'},
    {'cmd': 'renice', 'desc': '變更程序優先級'},
    {'cmd': 'pgrep', 'desc': '依名稱查找程序 PID'},
    {'cmd': 'pidof', 'desc': '取得程序 PID'},
    {'cmd': 'lsof', 'desc': '列出開啟的檔案'},
    {'cmd': 'lsof -i', 'desc': '列出網路連線'},
    {'cmd': 'lsof -i :80', 'desc': '查看使用 80 端口的程序'},
    {'cmd': 'fuser', 'desc': '查看使用檔案的程序'},

    // 磁碟管理
    {'cmd': 'fdisk -l', 'desc': '列出磁碟分區'},
    {'cmd': 'parted -l', 'desc': '列出分區資訊'},
    {'cmd': 'mount', 'desc': '掛載檔案系統'},
    {'cmd': 'umount', 'desc': '卸載檔案系統'},
    {'cmd': 'mkfs.ext4', 'desc': '格式化為 ext4'},
    {'cmd': 'mkfs.xfs', 'desc': '格式化為 xfs'},
    {'cmd': 'blkid', 'desc': '顯示區塊裝置 UUID'},
    {'cmd': 'tune2fs', 'desc': '調整 ext 檔案系統'},
    {'cmd': 'resize2fs', 'desc': '調整 ext 分區大小'},
    {'cmd': 'lvs', 'desc': '列出 LVM 邏輯卷'},
    {'cmd': 'vgs', 'desc': '列出 LVM 卷組'},
    {'cmd': 'pvs', 'desc': '列出 LVM 物理卷'},

    // AWS CLI
    {'cmd': 'aws s3 ls', 'desc': '列出 S3 桶'},
    {'cmd': 'aws s3 cp', 'desc': '複製到/從 S3'},
    {'cmd': 'aws s3 sync', 'desc': '同步到 S3'},
    {'cmd': 'aws ec2 describe-instances', 'desc': '列出 EC2 實例'},
    {'cmd': 'aws ecs list-clusters', 'desc': '列出 ECS 叢集'},
    {'cmd': 'aws logs tail', 'desc': '查看 CloudWatch 日誌'},

    // Terraform
    {'cmd': 'terraform init', 'desc': '初始化 Terraform'},
    {'cmd': 'terraform plan', 'desc': '預覽變更'},
    {'cmd': 'terraform apply', 'desc': '套用變更'},
    {'cmd': 'terraform destroy', 'desc': '銷毀資源'},
    {'cmd': 'terraform state list', 'desc': '列出狀態'},

    // Ansible
    {'cmd': 'ansible-playbook', 'desc': '執行 Playbook'},
    {'cmd': 'ansible all -m ping', 'desc': '測試所有主機連線'},
    {'cmd': 'ansible-galaxy install', 'desc': '安裝 Galaxy 角色'},

    // Go
    {'cmd': 'go run', 'desc': '執行 Go 程式'},
    {'cmd': 'go build', 'desc': '編譯 Go 程式'},
    {'cmd': 'go mod init', 'desc': '初始化 Go 模組'},
    {'cmd': 'go mod tidy', 'desc': '整理 Go 依賴'},
    {'cmd': 'go get', 'desc': '安裝 Go 套件'},
    {'cmd': 'go test', 'desc': '執行 Go 測試'},
    {'cmd': 'go fmt', 'desc': '格式化 Go 程式碼'},

    // Rust
    {'cmd': 'cargo new', 'desc': '建立 Rust 專案'},
    {'cmd': 'cargo build', 'desc': '編譯 Rust 專案'},
    {'cmd': 'cargo run', 'desc': '執行 Rust 專案'},
    {'cmd': 'cargo test', 'desc': '執行 Rust 測試'},
    {'cmd': 'cargo update', 'desc': '更新依賴'},
    {'cmd': 'rustup update', 'desc': '更新 Rust'},

    // Java/Maven/Gradle
    {'cmd': 'java -jar', 'desc': '執行 JAR 檔'},
    {'cmd': 'javac', 'desc': '編譯 Java'},
    {'cmd': 'mvn clean install', 'desc': 'Maven 清除並安裝'},
    {'cmd': 'mvn package', 'desc': 'Maven 打包'},
    {'cmd': 'mvn test', 'desc': 'Maven 測試'},
    {'cmd': 'gradle build', 'desc': 'Gradle 建置'},
    {'cmd': 'gradle test', 'desc': 'Gradle 測試'},

    // Flutter/Dart
    {'cmd': 'flutter run', 'desc': '執行 Flutter 應用'},
    {'cmd': 'flutter build', 'desc': '建置 Flutter 應用'},
    {'cmd': 'flutter build apk', 'desc': '建置 APK'},
    {'cmd': 'flutter build ios', 'desc': '建置 iOS'},
    {'cmd': 'flutter build windows', 'desc': '建置 Windows'},
    {'cmd': 'flutter clean', 'desc': '清除 Flutter 快取'},
    {'cmd': 'flutter pub get', 'desc': '安裝 Flutter 套件'},
    {'cmd': 'flutter pub upgrade', 'desc': '升級 Flutter 套件'},
    {'cmd': 'flutter doctor', 'desc': 'Flutter 環境檢查'},
    {'cmd': 'dart run', 'desc': '執行 Dart 程式'},

    // MongoDB
    {'cmd': 'mongosh', 'desc': '連接 MongoDB Shell'},
    {'cmd': 'mongo', 'desc': '連接 MongoDB (舊版)'},
    {'cmd': 'mongodump', 'desc': '備份 MongoDB'},
    {'cmd': 'mongorestore', 'desc': '還原 MongoDB'},
    {'cmd': 'mongoexport', 'desc': '匯出 MongoDB 資料'},
    {'cmd': 'mongoimport', 'desc': '匯入 MongoDB 資料'},

    // Elasticsearch
    {'cmd': 'curl -X GET "localhost:9200"', 'desc': 'Elasticsearch 健康檢查'},
    {'cmd': 'curl -X GET "localhost:9200/_cat/indices"', 'desc': '列出 ES 索引'},
    {'cmd': 'curl -X GET "localhost:9200/_cluster/health"', 'desc': 'ES 叢集健康'},

    // RabbitMQ
    {'cmd': 'rabbitmqctl status', 'desc': 'RabbitMQ 狀態'},
    {'cmd': 'rabbitmqctl list_queues', 'desc': '列出 RabbitMQ 佇列'},
    {'cmd': 'rabbitmqctl list_connections', 'desc': '列出 RabbitMQ 連線'},

    // Helm (Kubernetes)
    {'cmd': 'helm install', 'desc': '安裝 Helm chart'},
    {'cmd': 'helm upgrade', 'desc': '升級 Helm release'},
    {'cmd': 'helm uninstall', 'desc': '移除 Helm release'},
    {'cmd': 'helm list', 'desc': '列出 Helm releases'},
    {'cmd': 'helm repo add', 'desc': '新增 Helm repo'},
    {'cmd': 'helm repo update', 'desc': '更新 Helm repos'},
    {'cmd': 'helm search repo', 'desc': '搜尋 Helm charts'},

    // 更多 Git 進階指令
    {'cmd': 'git rebase', 'desc': '變基分支'},
    {'cmd': 'git rebase -i', 'desc': '互動式變基'},
    {'cmd': 'git cherry-pick', 'desc': '選取提交'},
    {'cmd': 'git bisect', 'desc': '二分法找 bug'},
    {'cmd': 'git reflog', 'desc': '查看引用日誌'},
    {'cmd': 'git remote -v', 'desc': '列出遠端倉庫'},
    {'cmd': 'git fetch', 'desc': '取得遠端更新'},
    {'cmd': 'git tag', 'desc': '列出/建立標籤'},
    {'cmd': 'git blame', 'desc': '查看每行作者'},
    {'cmd': 'git show', 'desc': '顯示提交內容'},
    {'cmd': 'git clean -fd', 'desc': '清除未追蹤檔案'},

    // 系統診斷
    {'cmd': 'systemctl list-units', 'desc': '列出系統服務'},
    {'cmd': 'systemctl list-failed', 'desc': '列出失敗服務'},
    {'cmd': 'systemctl daemon-reload', 'desc': '重載 systemd 設定'},
    {'cmd': 'timedatectl', 'desc': '時間設定'},
    {'cmd': 'hostnamectl', 'desc': '主機名稱設定'},
    {'cmd': 'localectl', 'desc': '語系設定'},

    // 文件編輯器
    {'cmd': 'code', 'desc': '開啟 VS Code'},
    {'cmd': 'code .', 'desc': '在當前目錄開啟 VS Code'},
    {'cmd': 'emacs', 'desc': 'Emacs 編輯器'},
    {'cmd': 'vi', 'desc': 'Vi 編輯器'},

    // 更多壓縮格式
    {'cmd': 'tar -cjvf', 'desc': '建立 tar.bz2 檔'},
    {'cmd': 'tar -xjvf', 'desc': '解壓 tar.bz2 檔'},
    {'cmd': 'xz', 'desc': 'XZ 壓縮'},
    {'cmd': 'unxz', 'desc': 'XZ 解壓'},
    {'cmd': '7z x', 'desc': '解壓 7z 檔'},
    {'cmd': '7z a', 'desc': '建立 7z 檔'},
    {'cmd': 'rar x', 'desc': '解壓 RAR 檔'},

    // 檔案同步與備份
    {'cmd': 'rsync -avz', 'desc': '壓縮同步檔案'},
    {'cmd': 'rsync -avz --progress', 'desc': '同步並顯示進度'},
    {'cmd': 'rsync -avz --delete', 'desc': '同步並刪除多餘'},
    {'cmd': 'scp -r', 'desc': '遞迴複製目錄'},

    // 更多 Docker 指令
    {'cmd': 'docker build', 'desc': '建置映像'},
    {'cmd': 'docker build -t', 'desc': '建置並標記映像'},
    {'cmd': 'docker push', 'desc': '推送映像'},
    {'cmd': 'docker pull', 'desc': '拉取映像'},
    {'cmd': 'docker network ls', 'desc': '列出網路'},
    {'cmd': 'docker volume ls', 'desc': '列出磁碟區'},
    {'cmd': 'docker system prune', 'desc': '清理未使用資源'},
    {'cmd': 'docker-compose logs', 'desc': '查看 Compose 日誌'},
    {'cmd': 'docker-compose ps', 'desc': '列出 Compose 容器'},

    // GCP
    {'cmd': 'gcloud auth login', 'desc': 'GCP 登入'},
    {'cmd': 'gcloud config set project', 'desc': '設定 GCP 專案'},
    {'cmd': 'gcloud compute instances list', 'desc': '列出 GCE 實例'},
    {'cmd': 'gcloud container clusters list', 'desc': '列出 GKE 叢集'},

    // Azure
    {'cmd': 'az login', 'desc': 'Azure 登入'},
    {'cmd': 'az account set', 'desc': '設定 Azure 訂閱'},
    {'cmd': 'az vm list', 'desc': '列出 Azure VM'},
    {'cmd': 'az aks list', 'desc': '列出 AKS 叢集'},

    // 常用快捷組合
    {'cmd': '!!', 'desc': '執行上一個指令'},
    {'cmd': r'!$', 'desc': '上一個指令的最後參數'},
    {'cmd': 'cd -', 'desc': '切換到上一個目錄'},
    {'cmd': 'cd ~', 'desc': '切換到家目錄'},
    {'cmd': 'Ctrl+R', 'desc': '搜尋歷史指令'},
    {'cmd': 'Ctrl+C', 'desc': '終止當前程序'},
    {'cmd': 'Ctrl+Z', 'desc': '暫停當前程序'},
    {'cmd': 'Ctrl+D', 'desc': '登出/結束輸入'},
    {'cmd': 'Ctrl+L', 'desc': '清除螢幕'},

    // 進階文字處理
    {'cmd': 'jq', 'desc': 'JSON 處理工具'},
    {'cmd': 'jq "."', 'desc': '格式化 JSON'},
    {'cmd': 'yq', 'desc': 'YAML 處理工具'},
    {'cmd': 'xmllint', 'desc': 'XML 處理工具'},
    {'cmd': 'column -t', 'desc': '對齊欄位'},
    {'cmd': 'paste', 'desc': '合併檔案欄位'},
    {'cmd': 'join', 'desc': '合併檔案行'},
    {'cmd': 'comm', 'desc': '比較已排序檔案'},
    {'cmd': 'split', 'desc': '分割檔案'},
    {'cmd': 'csplit', 'desc': '依模式分割檔案'},

    // 網路除錯
    {'cmd': 'curl -v', 'desc': '詳細輸出 HTTP 請求'},
    {'cmd': r'curl -o /dev/null -w "%{http_code}"', 'desc': '只取得 HTTP 狀態碼'},
    {'cmd': 'httpie', 'desc': 'HTTP 客戶端'},
    {'cmd': 'ab', 'desc': 'Apache Benchmark'},
    {'cmd': 'wrk', 'desc': 'HTTP 壓力測試'},
    {'cmd': 'siege', 'desc': 'HTTP 負載測試'},

    // 開發工具
    {'cmd': 'make', 'desc': '執行 Makefile'},
    {'cmd': 'make clean', 'desc': '清除建置檔'},
    {'cmd': 'cmake', 'desc': 'CMake 建置'},
    {'cmd': 'gcc', 'desc': 'C 編譯器'},
    {'cmd': 'g++', 'desc': 'C++ 編譯器'},
    {'cmd': 'gdb', 'desc': 'GDB 除錯器'},
    {'cmd': 'valgrind', 'desc': '記憶體除錯'},

    // 容器編排 (更多 K8s)
    {'cmd': 'kubectl get all', 'desc': '列出所有資源'},
    {'cmd': 'kubectl get events', 'desc': '列出事件'},
    {'cmd': 'kubectl get pvc', 'desc': '列出 PVC'},
    {'cmd': 'kubectl get ingress', 'desc': '列出 Ingress'},
    {'cmd': 'kubectl create namespace', 'desc': '建立命名空間'},
    {'cmd': 'kubectl delete namespace', 'desc': '刪除命名空間'},
    {'cmd': 'kubectl label', 'desc': '設定標籤'},
    {'cmd': 'kubectl annotate', 'desc': '設定註解'},
    {'cmd': 'kubectl edit', 'desc': '編輯資源'},
    {'cmd': 'kubectl patch', 'desc': '修補資源'},
    {'cmd': 'kubectl cordon', 'desc': '禁止調度到節點'},
    {'cmd': 'kubectl drain', 'desc': '排空節點'},

    // ===== 更多基礎 Linux 指令 =====

    // find 進階用法
    {'cmd': 'find . -type f', 'desc': '搜尋檔案'},
    {'cmd': 'find . -type d', 'desc': '搜尋目錄'},
    {'cmd': 'find . -name "*.txt"', 'desc': '依名稱搜尋'},
    {'cmd': 'find . -iname "*.txt"', 'desc': '忽略大小寫搜尋'},
    {'cmd': 'find . -size +100M', 'desc': '搜尋大於 100MB 的檔案'},
    {'cmd': 'find . -size -1M', 'desc': '搜尋小於 1MB 的檔案'},
    {'cmd': 'find . -mtime -7', 'desc': '7 天內修改的檔案'},
    {'cmd': 'find . -mtime +30', 'desc': '30 天前修改的檔案'},
    {'cmd': 'find . -mmin -60', 'desc': '60 分鐘內修改的檔案'},
    {'cmd': 'find . -atime -1', 'desc': '1 天內存取的檔案'},
    {'cmd': 'find . -empty', 'desc': '搜尋空檔案/目錄'},
    {'cmd': 'find . -perm 755', 'desc': '搜尋特定權限檔案'},
    {'cmd': 'find . -user root', 'desc': '搜尋特定擁有者的檔案'},
    {'cmd': 'find . -group www-data', 'desc': '搜尋特定群組的檔案'},
    {'cmd': 'find . -newer file.txt', 'desc': '搜尋比 file.txt 新的檔案'},
    {'cmd': 'find . -exec rm {} \\;', 'desc': '搜尋並執行指令'},
    {'cmd': 'find . -exec chmod 644 {} \\;', 'desc': '搜尋並變更權限'},
    {'cmd': 'find . -delete', 'desc': '搜尋並刪除'},
    {'cmd': 'find . -maxdepth 2', 'desc': '限制搜尋深度'},
    {'cmd': 'find . ! -name "*.log"', 'desc': '排除特定檔案'},

    // grep 進階用法
    {'cmd': 'grep -n', 'desc': '顯示行號'},
    {'cmd': 'grep -c', 'desc': '計算匹配次數'},
    {'cmd': 'grep -l', 'desc': '只顯示匹配的檔名'},
    {'cmd': 'grep -L', 'desc': '顯示不匹配的檔名'},
    {'cmd': 'grep -v', 'desc': '反向匹配'},
    {'cmd': 'grep -w', 'desc': '完整單字匹配'},
    {'cmd': 'grep -A 3', 'desc': '顯示匹配後 3 行'},
    {'cmd': 'grep -B 3', 'desc': '顯示匹配前 3 行'},
    {'cmd': 'grep -C 3', 'desc': '顯示匹配前後 3 行'},
    {'cmd': 'grep -E', 'desc': '使用擴展正規表達式'},
    {'cmd': 'grep -P', 'desc': '使用 Perl 正規表達式'},
    {'cmd': 'grep -o', 'desc': '只輸出匹配部分'},
    {'cmd': 'grep --include="*.py"', 'desc': '只搜尋特定類型檔案'},
    {'cmd': 'grep --exclude="*.log"', 'desc': '排除特定類型檔案'},
    {'cmd': 'grep --exclude-dir=node_modules', 'desc': '排除目錄'},
    {'cmd': 'egrep', 'desc': '擴展 grep (同 grep -E)'},
    {'cmd': 'fgrep', 'desc': '固定字串 grep'},
    {'cmd': 'zgrep', 'desc': '搜尋壓縮檔'},

    // sed 用法
    {'cmd': 'sed "s/old/new/"', 'desc': '替換第一個匹配'},
    {'cmd': 'sed "s/old/new/g"', 'desc': '替換所有匹配'},
    {'cmd': 'sed -i "s/old/new/g"', 'desc': '直接修改檔案'},
    {'cmd': 'sed -i.bak "s/old/new/g"', 'desc': '修改並備份'},
    {'cmd': 'sed "1d"', 'desc': '刪除第一行'},
    {'cmd': 'sed "\$d"', 'desc': '刪除最後一行'},
    {'cmd': 'sed "1,5d"', 'desc': '刪除第 1-5 行'},
    {'cmd': 'sed "/pattern/d"', 'desc': '刪除匹配的行'},
    {'cmd': 'sed -n "5p"', 'desc': '只印出第 5 行'},
    {'cmd': 'sed -n "1,10p"', 'desc': '印出第 1-10 行'},
    {'cmd': 'sed -n "/pattern/p"', 'desc': '印出匹配的行'},
    {'cmd': 'sed "2a new line"', 'desc': '在第 2 行後插入'},
    {'cmd': 'sed "2i new line"', 'desc': '在第 2 行前插入'},
    {'cmd': 'sed "y/abc/ABC/"', 'desc': '字元轉換'},

    // awk 用法
    {'cmd': 'awk "{print}"', 'desc': '印出所有行'},
    {'cmd': 'awk "{print \$1}"', 'desc': '印出第一欄'},
    {'cmd': 'awk "{print \$1, \$3}"', 'desc': '印出第一和第三欄'},
    {'cmd': 'awk "{print \$NF}"', 'desc': '印出最後一欄'},
    {'cmd': 'awk "{print NR, \$0}"', 'desc': '印出行號'},
    {'cmd': 'awk -F ":"', 'desc': '指定分隔符'},
    {'cmd': 'awk -F "," "{print \$1}"', 'desc': '處理 CSV'},
    {'cmd': 'awk "\$1 > 10"', 'desc': '條件過濾'},
    {'cmd': 'awk "/pattern/"', 'desc': '模式匹配'},
    {'cmd': 'awk "NR==1"', 'desc': '第一行'},
    {'cmd': 'awk "NR>1"', 'desc': '跳過第一行'},
    {'cmd': 'awk "END{print NR}"', 'desc': '計算總行數'},
    {'cmd': 'awk "{sum+=\$1} END{print sum}"', 'desc': '計算總和'},
    {'cmd': 'awk "{print length}"', 'desc': '印出每行長度'},
    {'cmd': 'awk "!seen[\$0]++"', 'desc': '去除重複行'},

    // SELinux
    {'cmd': 'getenforce', 'desc': '查看 SELinux 狀態'},
    {'cmd': 'setenforce 0', 'desc': '設定 SELinux 為 Permissive'},
    {'cmd': 'setenforce 1', 'desc': '設定 SELinux 為 Enforcing'},
    {'cmd': 'sestatus', 'desc': '詳細 SELinux 狀態'},
    {'cmd': 'semanage', 'desc': 'SELinux 策略管理'},
    {'cmd': 'restorecon', 'desc': '恢復 SELinux 上下文'},
    {'cmd': 'chcon', 'desc': '變更 SELinux 上下文'},
    {'cmd': 'ausearch', 'desc': '搜尋審計日誌'},
    {'cmd': 'audit2allow', 'desc': '產生 SELinux 策略'},
    {'cmd': 'setsebool', 'desc': '設定 SELinux 布林值'},
    {'cmd': 'getsebool -a', 'desc': '列出所有 SELinux 布林值'},

    // AppArmor
    {'cmd': 'aa-status', 'desc': 'AppArmor 狀態'},
    {'cmd': 'aa-enforce', 'desc': '設定為強制模式'},
    {'cmd': 'aa-complain', 'desc': '設定為投訴模式'},
    {'cmd': 'aa-disable', 'desc': '停用設定檔'},

    // 防火牆 iptables
    {'cmd': 'iptables -L', 'desc': '列出防火牆規則'},
    {'cmd': 'iptables -L -n', 'desc': '列出規則 (數字格式)'},
    {'cmd': 'iptables -L -v', 'desc': '詳細列出規則'},
    {'cmd': 'iptables -A INPUT', 'desc': '新增輸入規則'},
    {'cmd': 'iptables -A OUTPUT', 'desc': '新增輸出規則'},
    {'cmd': 'iptables -A FORWARD', 'desc': '新增轉發規則'},
    {'cmd': 'iptables -D INPUT 1', 'desc': '刪除輸入規則 1'},
    {'cmd': 'iptables -F', 'desc': '清空所有規則'},
    {'cmd': 'iptables -P INPUT DROP', 'desc': '設定預設策略為拒絕'},
    {'cmd': 'iptables -P INPUT ACCEPT', 'desc': '設定預設策略為接受'},
    {'cmd': 'iptables-save', 'desc': '儲存防火牆規則'},
    {'cmd': 'iptables-restore', 'desc': '還原防火牆規則'},
    {'cmd': 'ip6tables', 'desc': 'IPv6 防火牆'},

    // 防火牆 nftables
    {'cmd': 'nft list ruleset', 'desc': '列出 nft 規則'},
    {'cmd': 'nft add table', 'desc': '新增表'},
    {'cmd': 'nft add chain', 'desc': '新增鏈'},
    {'cmd': 'nft add rule', 'desc': '新增規則'},
    {'cmd': 'nft delete rule', 'desc': '刪除規則'},
    {'cmd': 'nft flush ruleset', 'desc': '清空規則'},

    // 防火牆 ufw
    {'cmd': 'ufw status', 'desc': 'UFW 狀態'},
    {'cmd': 'ufw status verbose', 'desc': 'UFW 詳細狀態'},
    {'cmd': 'ufw enable', 'desc': '啟用 UFW'},
    {'cmd': 'ufw disable', 'desc': '停用 UFW'},
    {'cmd': 'ufw allow 22', 'desc': '允許 SSH'},
    {'cmd': 'ufw allow 80', 'desc': '允許 HTTP'},
    {'cmd': 'ufw allow 443', 'desc': '允許 HTTPS'},
    {'cmd': 'ufw allow from 192.168.1.0/24', 'desc': '允許子網路'},
    {'cmd': 'ufw deny 23', 'desc': '拒絕 Telnet'},
    {'cmd': 'ufw delete allow 80', 'desc': '刪除規則'},
    {'cmd': 'ufw reset', 'desc': '重設 UFW'},
    {'cmd': 'ufw default deny incoming', 'desc': '預設拒絕輸入'},
    {'cmd': 'ufw default allow outgoing', 'desc': '預設允許輸出'},

    // 防火牆 firewalld
    {'cmd': 'firewall-cmd --state', 'desc': 'Firewalld 狀態'},
    {'cmd': 'firewall-cmd --list-all', 'desc': '列出所有設定'},
    {'cmd': 'firewall-cmd --get-zones', 'desc': '列出區域'},
    {'cmd': 'firewall-cmd --get-active-zones', 'desc': '列出活動區域'},
    {'cmd': 'firewall-cmd --add-port=80/tcp', 'desc': '開放端口'},
    {'cmd': 'firewall-cmd --add-service=http', 'desc': '開放服務'},
    {'cmd': 'firewall-cmd --permanent', 'desc': '永久設定'},
    {'cmd': 'firewall-cmd --reload', 'desc': '重載設定'},

    // 網路設定 (ip 指令)
    {'cmd': 'ip addr show', 'desc': '顯示 IP 位址'},
    {'cmd': 'ip addr add', 'desc': '新增 IP 位址'},
    {'cmd': 'ip addr del', 'desc': '刪除 IP 位址'},
    {'cmd': 'ip link show', 'desc': '顯示網路介面'},
    {'cmd': 'ip link set eth0 up', 'desc': '啟用網路介面'},
    {'cmd': 'ip link set eth0 down', 'desc': '停用網路介面'},
    {'cmd': 'ip route show', 'desc': '顯示路由表'},
    {'cmd': 'ip route add', 'desc': '新增路由'},
    {'cmd': 'ip route del', 'desc': '刪除路由'},
    {'cmd': 'ip route add default via', 'desc': '設定預設閘道'},
    {'cmd': 'ip neigh show', 'desc': '顯示 ARP 表'},
    {'cmd': 'ip -s link', 'desc': '顯示網路統計'},

    // 網路設定 (nmcli)
    {'cmd': 'nmcli device', 'desc': '列出網路裝置'},
    {'cmd': 'nmcli connection', 'desc': '列出網路連線'},
    {'cmd': 'nmcli connection show', 'desc': '顯示連線詳情'},
    {'cmd': 'nmcli connection up', 'desc': '啟用連線'},
    {'cmd': 'nmcli connection down', 'desc': '停用連線'},
    {'cmd': 'nmcli connection add', 'desc': '新增連線'},
    {'cmd': 'nmcli connection modify', 'desc': '修改連線'},
    {'cmd': 'nmcli connection delete', 'desc': '刪除連線'},
    {'cmd': 'nmcli device wifi list', 'desc': '列出 WiFi'},
    {'cmd': 'nmcli device wifi connect', 'desc': '連接 WiFi'},

    // 更多套件管理
    {'cmd': 'apt autoremove', 'desc': '自動移除無用套件'},
    {'cmd': 'apt autoclean', 'desc': '清理舊套件快取'},
    {'cmd': 'apt clean', 'desc': '清理所有套件快取'},
    {'cmd': 'apt list --installed', 'desc': '列出已安裝套件'},
    {'cmd': 'apt list --upgradable', 'desc': '列出可升級套件'},
    {'cmd': 'apt show', 'desc': '顯示套件資訊'},
    {'cmd': 'apt-cache search', 'desc': '搜尋套件'},
    {'cmd': 'apt-cache depends', 'desc': '顯示依賴關係'},
    {'cmd': 'apt-mark hold', 'desc': '鎖定套件版本'},
    {'cmd': 'apt-mark unhold', 'desc': '解除鎖定'},
    {'cmd': 'dpkg -l', 'desc': '列出已安裝套件 (dpkg)'},
    {'cmd': 'dpkg -i', 'desc': '安裝 .deb 套件'},
    {'cmd': 'dpkg -r', 'desc': '移除套件'},
    {'cmd': 'dpkg -L', 'desc': '列出套件檔案'},
    {'cmd': 'dpkg -S', 'desc': '查詢檔案屬於哪個套件'},
    {'cmd': 'dpkg --configure -a', 'desc': '修復損壞的套件'},

    // RPM/YUM/DNF 進階
    {'cmd': 'yum list installed', 'desc': '列出已安裝套件'},
    {'cmd': 'yum list available', 'desc': '列出可用套件'},
    {'cmd': 'yum info', 'desc': '顯示套件資訊'},
    {'cmd': 'yum search', 'desc': '搜尋套件'},
    {'cmd': 'yum provides', 'desc': '查詢檔案屬於哪個套件'},
    {'cmd': 'yum clean all', 'desc': '清理快取'},
    {'cmd': 'yum history', 'desc': '顯示安裝歷史'},
    {'cmd': 'yum history undo', 'desc': '復原安裝'},
    {'cmd': 'rpm -qa', 'desc': '列出已安裝 RPM'},
    {'cmd': 'rpm -qi', 'desc': '顯示 RPM 資訊'},
    {'cmd': 'rpm -ql', 'desc': '列出 RPM 檔案'},
    {'cmd': 'rpm -qf', 'desc': '查詢檔案屬於哪個 RPM'},
    {'cmd': 'rpm -ivh', 'desc': '安裝 RPM'},
    {'cmd': 'rpm -Uvh', 'desc': '升級 RPM'},
    {'cmd': 'rpm -e', 'desc': '移除 RPM'},

    // Snap
    {'cmd': 'snap list', 'desc': '列出 Snap 套件'},
    {'cmd': 'snap find', 'desc': '搜尋 Snap 套件'},
    {'cmd': 'snap install', 'desc': '安裝 Snap'},
    {'cmd': 'snap remove', 'desc': '移除 Snap'},
    {'cmd': 'snap refresh', 'desc': '更新 Snap'},
    {'cmd': 'snap info', 'desc': 'Snap 套件資訊'},

    // Flatpak
    {'cmd': 'flatpak list', 'desc': '列出 Flatpak'},
    {'cmd': 'flatpak search', 'desc': '搜尋 Flatpak'},
    {'cmd': 'flatpak install', 'desc': '安裝 Flatpak'},
    {'cmd': 'flatpak uninstall', 'desc': '移除 Flatpak'},
    {'cmd': 'flatpak update', 'desc': '更新 Flatpak'},

    // 文字處理進階
    {'cmd': 'sort -n', 'desc': '數字排序'},
    {'cmd': 'sort -r', 'desc': '反向排序'},
    {'cmd': 'sort -k 2', 'desc': '依第二欄排序'},
    {'cmd': 'sort -t "," -k 2', 'desc': '依 CSV 第二欄排序'},
    {'cmd': 'sort -u', 'desc': '排序並去重'},
    {'cmd': 'uniq -c', 'desc': '計算重複次數'},
    {'cmd': 'uniq -d', 'desc': '只顯示重複行'},
    {'cmd': 'uniq -u', 'desc': '只顯示唯一行'},
    {'cmd': 'cut -d ":" -f 1', 'desc': '擷取第一欄'},
    {'cmd': 'cut -c 1-10', 'desc': '擷取前 10 個字元'},
    {'cmd': 'tr "a-z" "A-Z"', 'desc': '轉換為大寫'},
    {'cmd': 'tr -d " "', 'desc': '刪除空格'},
    {'cmd': 'tr -s " "', 'desc': '壓縮連續空格'},
    {'cmd': 'rev', 'desc': '反轉每行'},
    {'cmd': 'tac', 'desc': '反轉檔案行順序'},
    {'cmd': 'nl', 'desc': '加上行號'},
    {'cmd': 'fold -w 80', 'desc': '折行 (80 字元)'},
    {'cmd': 'fmt', 'desc': '格式化段落'},
    {'cmd': 'expand', 'desc': 'Tab 轉空格'},
    {'cmd': 'unexpand', 'desc': '空格轉 Tab'},
    {'cmd': 'pr', 'desc': '格式化列印'},

    // 日期時間
    {'cmd': 'date', 'desc': '顯示日期時間'},
    {'cmd': 'date +"%Y-%m-%d"', 'desc': '格式化日期'},
    {'cmd': 'date +"%H:%M:%S"', 'desc': '格式化時間'},
    {'cmd': 'date +"%Y-%m-%d %H:%M:%S"', 'desc': '完整日期時間'},
    {'cmd': 'date -d "yesterday"', 'desc': '昨天日期'},
    {'cmd': 'date -d "1 week ago"', 'desc': '一週前日期'},
    {'cmd': 'date -d "+1 month"', 'desc': '一個月後日期'},
    {'cmd': 'date -s', 'desc': '設定日期'},
    {'cmd': 'hwclock', 'desc': '硬體時鐘'},
    {'cmd': 'hwclock --systohc', 'desc': '同步系統時間到硬體'},
    {'cmd': 'hwclock --hctosys', 'desc': '同步硬體時間到系統'},
    {'cmd': 'ntpdate', 'desc': 'NTP 時間同步'},
    {'cmd': 'chronyc sources', 'desc': 'Chrony 時間來源'},

    // 計算與數學
    {'cmd': 'bc', 'desc': '計算機'},
    {'cmd': 'expr', 'desc': '表達式計算'},
    {'cmd': 'seq 1 10', 'desc': '產生序列 1-10'},
    {'cmd': 'seq -s "," 1 10', 'desc': '產生逗號分隔序列'},
    {'cmd': 'factor', 'desc': '因數分解'},
    {'cmd': 'shuf', 'desc': '隨機排列'},
    {'cmd': 'shuf -n 1', 'desc': '隨機選擇一項'},

    // 檔案測試
    {'cmd': 'file', 'desc': '識別檔案類型'},
    {'cmd': 'stat', 'desc': '檔案詳細資訊'},
    {'cmd': 'md5sum', 'desc': '計算 MD5'},
    {'cmd': 'sha1sum', 'desc': '計算 SHA1'},
    {'cmd': 'sha256sum', 'desc': '計算 SHA256'},
    {'cmd': 'sha512sum', 'desc': '計算 SHA512'},
    {'cmd': 'base64', 'desc': 'Base64 編碼'},
    {'cmd': 'base64 -d', 'desc': 'Base64 解碼'},
    {'cmd': 'xxd', 'desc': '十六進位 dump'},
    {'cmd': 'hexdump', 'desc': '十六進位顯示'},
    {'cmd': 'od', 'desc': '八進位 dump'},
    {'cmd': 'strings', 'desc': '提取可列印字串'},
    {'cmd': 'cmp', 'desc': '比較二進位檔案'},
    {'cmd': 'diff -u', 'desc': '統一格式差異'},
    {'cmd': 'diff -y', 'desc': '並排比較'},
    {'cmd': 'diff3', 'desc': '三方比較'},
    {'cmd': 'patch', 'desc': '套用 patch'},
    {'cmd': 'patch -p1', 'desc': '套用 patch (去除路徑)'},

    // 檔案系統
    {'cmd': 'tree', 'desc': '樹狀目錄結構'},
    {'cmd': 'tree -L 2', 'desc': '樹狀結構 (深度 2)'},
    {'cmd': 'tree -a', 'desc': '樹狀結構 (含隱藏檔)'},
    {'cmd': 'tree -d', 'desc': '只顯示目錄'},
    {'cmd': 'exa', 'desc': '現代化 ls'},
    {'cmd': 'exa -la', 'desc': 'exa 詳細列表'},
    {'cmd': 'exa --tree', 'desc': 'exa 樹狀'},
    {'cmd': 'ncdu', 'desc': '互動式磁碟使用分析'},
    {'cmd': 'duf', 'desc': '現代化 df'},
    {'cmd': 'dust', 'desc': '現代化 du'},

    // 程序資訊
    {'cmd': 'ps -ef', 'desc': '完整程序列表'},
    {'cmd': 'ps -aux', 'desc': 'BSD 格式程序列表'},
    {'cmd': 'ps -u username', 'desc': '特定使用者的程序'},
    {'cmd': 'ps --forest', 'desc': '樹狀程序列表'},
    {'cmd': 'pmap', 'desc': '程序記憶體映射'},
    {'cmd': 'pwdx', 'desc': '程序工作目錄'},
    {'cmd': 'taskset', 'desc': '設定 CPU 親和性'},
    {'cmd': 'numactl', 'desc': 'NUMA 控制'},
    {'cmd': 'schedtool', 'desc': '排程策略'},
    {'cmd': 'ionice', 'desc': 'I/O 優先級'},
    {'cmd': 'chrt', 'desc': '即時排程優先級'},
    {'cmd': 'tload', 'desc': '文字圖形負載'},
    {'cmd': 'uptime -p', 'desc': '友善格式運行時間'},

    // 記憶體管理
    {'cmd': 'free -m', 'desc': '記憶體使用 (MB)'},
    {'cmd': 'free -g', 'desc': '記憶體使用 (GB)'},
    {'cmd': 'swapon --show', 'desc': '顯示 swap'},
    {'cmd': 'swapoff -a', 'desc': '停用所有 swap'},
    {'cmd': 'swapon -a', 'desc': '啟用所有 swap'},
    {'cmd': 'sync && echo 3 > /proc/sys/vm/drop_caches', 'desc': '清除快取'},
    {'cmd': 'cat /proc/meminfo', 'desc': '記憶體資訊'},
    {'cmd': 'cat /proc/cpuinfo', 'desc': 'CPU 資訊'},

    // 核心模組
    {'cmd': 'lsmod', 'desc': '列出核心模組'},
    {'cmd': 'modinfo', 'desc': '模組資訊'},
    {'cmd': 'modprobe', 'desc': '載入核心模組'},
    {'cmd': 'modprobe -r', 'desc': '移除核心模組'},
    {'cmd': 'insmod', 'desc': '插入核心模組'},
    {'cmd': 'rmmod', 'desc': '移除核心模組'},
    {'cmd': 'depmod', 'desc': '產生模組依賴'},

    // 開機與關機
    {'cmd': 'reboot', 'desc': '重新開機'},
    {'cmd': 'shutdown -h now', 'desc': '立即關機'},
    {'cmd': 'shutdown -r now', 'desc': '立即重新開機'},
    {'cmd': 'shutdown -h +10', 'desc': '10 分鐘後關機'},
    {'cmd': 'shutdown -c', 'desc': '取消關機'},
    {'cmd': 'poweroff', 'desc': '關機'},
    {'cmd': 'halt', 'desc': '停止系統'},
    {'cmd': 'init 0', 'desc': '關機 (init)'},
    {'cmd': 'init 6', 'desc': '重開機 (init)'},
    {'cmd': 'runlevel', 'desc': '顯示執行等級'},
    {'cmd': 'telinit', 'desc': '變更執行等級'},

    // 螢幕與終端
    {'cmd': 'screen -S name', 'desc': '建立 Screen 會話'},
    {'cmd': 'screen -ls', 'desc': '列出 Screen 會話'},
    {'cmd': 'screen -r', 'desc': '重新連接 Screen'},
    {'cmd': 'screen -d', 'desc': '分離 Screen'},
    {'cmd': 'screen -x', 'desc': '共享 Screen'},
    {'cmd': 'tmux new -s name', 'desc': '建立 Tmux 會話'},
    {'cmd': 'tmux ls', 'desc': '列出 Tmux 會話'},
    {'cmd': 'tmux attach -t name', 'desc': '連接 Tmux'},
    {'cmd': 'tmux kill-session -t name', 'desc': '刪除 Tmux 會話'},
    {'cmd': 'tmux split-window', 'desc': '分割 Tmux 窗格'},
    {'cmd': 'tty', 'desc': '顯示終端名稱'},
    {'cmd': 'stty', 'desc': '終端設定'},
    {'cmd': 'reset', 'desc': '重設終端'},
    {'cmd': 'tput', 'desc': '終端控制'},

    // SSH 進階
    {'cmd': 'ssh -p 2222', 'desc': '指定 SSH 端口'},
    {'cmd': 'ssh -i key.pem', 'desc': '使用金鑰檔案'},
    {'cmd': 'ssh -L 8080:localhost:80', 'desc': '本地端口轉發'},
    {'cmd': 'ssh -R 8080:localhost:80', 'desc': '遠端端口轉發'},
    {'cmd': 'ssh -D 1080', 'desc': 'SOCKS 代理'},
    {'cmd': 'ssh -N', 'desc': '不執行遠端命令'},
    {'cmd': 'ssh -f', 'desc': '背景執行'},
    {'cmd': 'ssh -o StrictHostKeyChecking=no', 'desc': '跳過主機金鑰檢查'},
    {'cmd': 'ssh-agent', 'desc': 'SSH 代理'},
    {'cmd': 'ssh-add', 'desc': '添加金鑰到代理'},
    {'cmd': 'ssh-add -l', 'desc': '列出代理中的金鑰'},
    {'cmd': 'ssh-keyscan', 'desc': '掃描 SSH 主機金鑰'},
    {'cmd': 'sshpass', 'desc': '非互動式 SSH 密碼'},

    // 加密與安全
    {'cmd': 'openssl enc -aes-256-cbc', 'desc': 'AES 加密'},
    {'cmd': 'openssl enc -d -aes-256-cbc', 'desc': 'AES 解密'},
    {'cmd': 'openssl rand -base64 32', 'desc': '產生隨機字串'},
    {'cmd': 'openssl s_client', 'desc': 'SSL/TLS 客戶端'},
    {'cmd': 'openssl verify', 'desc': '驗證憑證'},
    {'cmd': 'openssl pkcs12', 'desc': 'PKCS12 處理'},
    {'cmd': 'certbot', 'desc': "Let's Encrypt 工具"},
    {'cmd': 'certbot certonly', 'desc': '只取得憑證'},
    {'cmd': 'certbot renew', 'desc': '更新憑證'},

    // 更多壓縮
    {'cmd': 'tar -cvzf archive.tar.gz dir/', 'desc': '壓縮目錄為 tar.gz'},
    {'cmd': 'tar -xvzf archive.tar.gz', 'desc': '解壓 tar.gz'},
    {'cmd': 'tar -cvjf archive.tar.bz2 dir/', 'desc': '壓縮為 tar.bz2'},
    {'cmd': 'tar -xvjf archive.tar.bz2', 'desc': '解壓 tar.bz2'},
    {'cmd': 'tar -cvJf archive.tar.xz dir/', 'desc': '壓縮為 tar.xz'},
    {'cmd': 'tar -xvJf archive.tar.xz', 'desc': '解壓 tar.xz'},
    {'cmd': 'tar -tvf archive.tar', 'desc': '列出 tar 內容'},
    {'cmd': 'zip -r archive.zip dir/', 'desc': '壓縮目錄為 zip'},
    {'cmd': 'unzip -l archive.zip', 'desc': '列出 zip 內容'},
    {'cmd': 'bzip2', 'desc': 'Bzip2 壓縮'},
    {'cmd': 'bunzip2', 'desc': 'Bzip2 解壓'},
    {'cmd': 'zcat', 'desc': '查看 gzip 檔案內容'},
    {'cmd': 'bzcat', 'desc': '查看 bzip2 檔案內容'},
    {'cmd': 'xzcat', 'desc': '查看 xz 檔案內容'},
    {'cmd': 'pigz', 'desc': '平行 gzip'},
    {'cmd': 'pbzip2', 'desc': '平行 bzip2'},

    // 網路診斷進階
    {'cmd': 'netstat -an', 'desc': '所有連線 (數字)'},
    {'cmd': 'netstat -tulpn', 'desc': '監聽端口'},
    {'cmd': 'netstat -s', 'desc': '網路統計'},
    {'cmd': 'ss -s', 'desc': 'Socket 統計'},
    {'cmd': 'ss -t', 'desc': 'TCP 連線'},
    {'cmd': 'ss -u', 'desc': 'UDP 連線'},
    {'cmd': 'ss -l', 'desc': '監聽中的 Socket'},
    {'cmd': 'ss -p', 'desc': '顯示程序資訊'},
    {'cmd': 'lsof -i :80', 'desc': '使用 80 端口的程序'},
    {'cmd': 'nmap -sn', 'desc': '掃描網路主機'},
    {'cmd': 'nmap -sV', 'desc': '掃描服務版本'},
    {'cmd': 'nmap -O', 'desc': '偵測作業系統'},
    {'cmd': 'nmap -p 1-1000', 'desc': '掃描指定端口範圍'},
    {'cmd': 'tcpdump -i eth0', 'desc': '擷取網路封包'},
    {'cmd': 'tcpdump -w file.pcap', 'desc': '儲存封包到檔案'},
    {'cmd': 'tcpdump -r file.pcap', 'desc': '讀取封包檔案'},
    {'cmd': 'tshark', 'desc': 'Wireshark CLI'},
    {'cmd': 'ethtool', 'desc': '網路介面設定'},
    {'cmd': 'iwconfig', 'desc': '無線網路設定'},
    {'cmd': 'iwlist scan', 'desc': '掃描無線網路'},

    // 更多實用指令
    {'cmd': 'yes', 'desc': '重複輸出字串'},
    {'cmd': 'true', 'desc': '回傳 true'},
    {'cmd': 'false', 'desc': '回傳 false'},
    {'cmd': 'sleep 5', 'desc': '暫停 5 秒'},
    {'cmd': 'wait', 'desc': '等待背景程序'},
    {'cmd': 'read', 'desc': '讀取使用者輸入'},
    {'cmd': 'test', 'desc': '條件測試'},
    {'cmd': 'dirname', 'desc': '取得目錄名稱'},
    {'cmd': 'basename', 'desc': '取得檔案名稱'},
    {'cmd': 'realpath', 'desc': '取得絕對路徑'},
    {'cmd': 'readlink', 'desc': '讀取符號連結'},
    {'cmd': 'mktemp', 'desc': '建立暫存檔案'},
    {'cmd': 'mkfifo', 'desc': '建立命名管道'},
    {'cmd': 'install', 'desc': '複製檔案並設定權限'},
    {'cmd': 'look', 'desc': '查找以指定字串開頭的單字'},
    {'cmd': 'spell', 'desc': '拼寫檢查'},
    {'cmd': 'aspell', 'desc': '互動式拼寫檢查'},
    {'cmd': 'wc -l', 'desc': '計算行數'},
    {'cmd': 'wc -w', 'desc': '計算字數'},
    {'cmd': 'wc -c', 'desc': '計算字元數'},
    {'cmd': 'wc -m', 'desc': '計算字元數 (多位元組)'},
  ];

  // Database
  final _dbService = DatabaseService();
  bool _showDatabasePanel = false;
  final _sqlController = TextEditingController();
  QueryResult? _lastQueryResult;
  List<String> _databases = [];
  List<String> _tables = [];
  String? _currentTableName;  // 當前查詢的資料表名稱
  Map<String, Map<int, Map<String, String>>> _editedCells = {};  // 表名 -> 行索引 -> 欄位名 -> 新值
  List<List<String>>? _originalRows;  // 原始資料（用於比較變更）
  int _currentTabIndex = 0;
  bool _isConnecting = false;
  bool _connectionCancelled = false;
  bool _dbSidebarCollapsed = false;
  String _screenshotSavePath = '';

  @override
  void initState() {
    super.initState();
    _defaultTerminal = Terminal(maxLines: 10000);
    _defaultTerminal.setCursorBlinkMode(true);  // 啟用游標閃爍
    _defaultTerminalController = TerminalController();

    // 創建第一個終端分頁
    _createNewTerminalTab();

    _loadLanguage();
    _loadSettings();
    _loadShortcuts();
    _checkTrialReminder();
    _checkForUpdates();
    // 重要：先初始化 AI 和 SyncService token，再載入連線
    _initAI().then((_) {
      _loadConnections();
    });
    _startShellForTab(_terminalTabs[0]);

    // 添加全域鍵盤監聯器
    HardwareKeyboard.instance.addHandler(_globalKeyHandler);

    // 確保終端機獲得焦點
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _terminalFocusNode.requestFocus();
    });

  }

  /// 終端鍵盤事件處理器 - 攔截快捷鍵避免被終端處理
  /// 只攔截 Alt 組合鍵，所有 Ctrl 鍵都直接傳給終端（讓 nano/vi 等程式正常運作）
  KeyEventResult _handleTerminalKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final isAlt = HardwareKeyboard.instance.isAltPressed;
    final isShift = HardwareKeyboard.instance.isShiftPressed;
    final isCtrl = HardwareKeyboard.instance.isControlPressed;
    final key = event.logicalKey;

    // 檢查是否為需要攔截的快捷鍵
    final isLetterKey = key.keyId >= LogicalKeyboardKey.keyA.keyId &&
                        key.keyId <= LogicalKeyboardKey.keyZ.keyId;
    final isNumberKey = key.keyId >= LogicalKeyboardKey.digit1.keyId &&
                        key.keyId <= LogicalKeyboardKey.digit9.keyId;

    // Ctrl+Shift+C - 複製 (Linux 風格，優先檢查)
    if (isCtrl && isShift && key == LogicalKeyboardKey.keyC) {
      _copyToClipboard();
      return KeyEventResult.handled;
    }

    // Ctrl+Shift+V - 貼上 (Linux 風格，優先檢查)
    if (isCtrl && isShift && key == LogicalKeyboardKey.keyV) {
      _pasteFromClipboard();
      return KeyEventResult.handled;
    }

    // Ctrl+C - 完全不攔截，直接讓終端處理 (發送 SIGINT / 退出程式)
    // 使用者可以用 Ctrl+Shift+C 或滑鼠選取自動複製來複製文字
    if (isCtrl && !isShift && key == LogicalKeyboardKey.keyC) {
      return KeyEventResult.ignored;
    }

    // Ctrl+V - 完全不攔截，使用者可用 Ctrl+Shift+V 或右鍵貼上
    // 這樣在 vim/nano 等程式中 Ctrl+V 可以正常使用
    if (isCtrl && !isShift && key == LogicalKeyboardKey.keyV) {
      return KeyEventResult.ignored;
    }

    // Alt+字母、Alt+數字 (如 Alt+K, Alt+P, Alt+T, Alt+W, Alt+1~9)
    // 攔截讓 _globalKeyHandler 處理
    if (isAlt && (isLetterKey || isNumberKey)) {
      return KeyEventResult.handled;
    }

    // Alt+Shift+字母 (如 Alt+Shift+K, Alt+Shift+S 等)
    if (isAlt && isShift && isLetterKey) {
      return KeyEventResult.handled;
    }

    // Alt+特殊鍵 (如 Alt+, Alt++ Alt+-)
    if (isAlt) {
      final altSpecialKeys = {
        LogicalKeyboardKey.comma,  // 設定 (Alt+,)
        LogicalKeyboardKey.equal,  // 放大 (Alt++)
        LogicalKeyboardKey.minus,  // 縮小 (Alt+-)
        LogicalKeyboardKey.f4,     // 退出 (Alt+F4)
      };
      if (altSpecialKeys.contains(key)) {
        return KeyEventResult.handled;
      }
    }

    // F1 預覽網站
    if (key == LogicalKeyboardKey.f1) {
      return KeyEventResult.handled;
    }

    // F11 全螢幕
    if (key == LogicalKeyboardKey.f11) {
      return KeyEventResult.handled;
    }

    // 其他 Ctrl 組合鍵都不攔截，直接傳給終端 (讓 screen/nano/vim 正常運作)
    return KeyEventResult.ignored;
  }

  /// 全域鍵盤處理器 - 處理快捷鍵
  /// 所有應用快捷鍵都使用 Alt 組合，Ctrl 完全不攔截（讓 nano/vi 等終端程式正常運作）
  bool _globalKeyHandler(KeyEvent event) {
    if (event is! KeyDownEvent) return false;

    final isAlt = HardwareKeyboard.instance.isAltPressed;
    final isShift = HardwareKeyboard.instance.isShiftPressed;
    final key = event.logicalKey;

    // === Alt+Shift 組合鍵 ===
    if (isAlt && isShift) {
      if (key == LogicalKeyboardKey.keyK) {
        _clearScrollback();  // 滾動緩衝區清除
        return true;
      }
      if (key == LogicalKeyboardKey.keyL) {
        _showLanguageDialog();  // 更改語言
        return true;
      }
      if (key == LogicalKeyboardKey.keyS) {
        _showSessionsManager();  // 工作階段
        return true;
      }
      if (key == LogicalKeyboardKey.keyA) {
        _showAILogs();  // 模型日誌
        return true;
      }
      if (key == LogicalKeyboardKey.keyV) {
        _showRemoteConnectionDialog(null, defaultType: 'vnc', quickConnect: true);  // VNC 遠端桌面
        return true;
      }
      if (key == LogicalKeyboardKey.keyR) {
        _showRemoteConnectionDialog(null, defaultType: 'rdp', quickConnect: true);  // RDP 遠端桌面
        return true;
      }
      if (key == LogicalKeyboardKey.keyD) {
        _openDatabaseEditor();  // 資料庫編輯器
        return true;
      }
      if (key == LogicalKeyboardKey.keyB) {
        _showNewDatabaseDialog();  // 新增資料庫
        return true;
      }
      if (key == LogicalKeyboardKey.keyM) {
        _showAISettings();  // 模型權限
        return true;
      }
      if (key == LogicalKeyboardKey.keyF) {
        _showSearch();  // 文字搜尋
        return true;
      }
      if (key == LogicalKeyboardKey.keyC) {
        _copyToClipboard();  // 複製
        return true;
      }
      if (key == LogicalKeyboardKey.keyU) {
        _checkForUpdates();  // 檢查更新
        return true;
      }
    }

    // === Alt 單獨組合鍵 ===
    if (isAlt && !isShift) {
      // 連線管理
      if (key == LogicalKeyboardKey.keyD) {
        _disconnectSSH();  // 中斷連線
        return true;
      }
      if (key == LogicalKeyboardKey.keyR) {
        _reconnect();  // 重新連線
        return true;
      }
      if (key == LogicalKeyboardKey.keyL) {
        _terminal.buffer.clear();  // 清除螢幕
        _terminal.buffer.setCursor(0, 0);
        return true;
      }
      if (key == LogicalKeyboardKey.keyE) {
        _showEncodingDialog();  // 編碼
        return true;
      }
      if (key == LogicalKeyboardKey.keyB) {
        setState(() => _sidebarExpanded = !_sidebarExpanded);  // 切換側邊欄
        return true;
      }
      if (key == LogicalKeyboardKey.keyG) {
        _showSidebarGroups();  // 側邊欄群組
        return true;
      }
      if (key == LogicalKeyboardKey.keyY) {
        _openSSHKeys();  // SSH 金鑰
        return true;
      }
      if (key == LogicalKeyboardKey.keyT) {
        _showFileTransfer();  // 檔案傳輸
        return true;
      }
      if (key == LogicalKeyboardKey.keyP) {
        _showPortForwarding();  // 通訊轉發 (Port forwarding)
        return true;
      }
      if (key == LogicalKeyboardKey.keyU) {
        _showThemeSettings();  // Theme
        return true;
      }
      if (key == LogicalKeyboardKey.keyS) {
        _takeScreenshot();  // Screenshot
        return true;
      }
      if (key == LogicalKeyboardKey.keyX) {
        // 開啟 AI
        if (_terminalTabs.isNotEmpty) {
          setState(() {
            _terminalTabs[_activeTerminalTabIndex].showAIMode = true;
          });
          Future.microtask(() => _terminalTabs[_activeTerminalTabIndex].aiInputFocusNode.requestFocus());
        }
        return true;
      }
      if (key == LogicalKeyboardKey.comma) {
        _openSettings();  // 設定 (Alt+,)
        return true;
      }
      if (key == LogicalKeyboardKey.equal) {
        _zoomIn();  // 放大 (Alt++)
        return true;
      }
      if (key == LogicalKeyboardKey.minus) {
        _zoomOut();  // 縮小 (Alt+-)
        return true;
      }
      if (key == LogicalKeyboardKey.keyO) {
        _resetZoom();  // 重設縮放
        return true;
      }
      // Terminal 切換 Alt+1,2,3,4
      if (key == LogicalKeyboardKey.digit1 && _terminalTabs.isNotEmpty) {
        setState(() => _activeTerminalTabIndex = 0);
        return true;
      }
      if (key == LogicalKeyboardKey.digit2 && _terminalTabs.length > 1) {
        setState(() => _activeTerminalTabIndex = 1);
        return true;
      }
      if (key == LogicalKeyboardKey.digit3 && _terminalTabs.length > 2) {
        setState(() => _activeTerminalTabIndex = 2);
        return true;
      }
      if (key == LogicalKeyboardKey.digit4 && _terminalTabs.length > 3) {
        setState(() => _activeTerminalTabIndex = 3);
        return true;
      }
    }

    // Alt+K - 指令搜尋
    if (isAlt && key == LogicalKeyboardKey.keyK) {
      debugPrint('[GlobalKey] Alt+K pressed!');
      setState(() {
        _showTerminalCommandSearch = true;
        _terminalSearchQuery = '';
        _terminalSelectedIndex = 0;
        _terminalSearchController.clear();
      });
      Future.microtask(() => _terminalSearchFocusNode.requestFocus());
      return true; // 已處理
    }

    // Alt+P - AI 模式
    if (isAlt && key == LogicalKeyboardKey.keyP) {
      if (_terminalTabs.isNotEmpty) {
        setState(() {
          _terminalTabs[_activeTerminalTabIndex].showAIMode =
              !_terminalTabs[_activeTerminalTabIndex].showAIMode;
        });
        if (_terminalTabs[_activeTerminalTabIndex].showAIMode) {
          Future.microtask(() => _terminalTabs[_activeTerminalTabIndex].aiInputFocusNode.requestFocus());
        }
      }
      return true;
    }

    // Alt+T - 新標籤頁
    if (isAlt && key == LogicalKeyboardKey.keyT) {
      _addTab();
      return true;
    }

    // Alt+W - 關閉標籤頁
    if (isAlt && key == LogicalKeyboardKey.keyW) {
      _closeCurrentTab();
      return true;
    }

    // Alt+N - 新連線
    if (isAlt && key == LogicalKeyboardKey.keyN) {
      _showAddConnectionDialog();
      return true;
    }

    // Alt+I - IME 中文輸入
    if (isAlt && key == LogicalKeyboardKey.keyI) {
      debugPrint('[GlobalKey] Alt+I pressed! _showImeInput: $_showImeInput -> ${!_showImeInput}');
      setState(() {
        _showImeInput = !_showImeInput;
      });
      if (_showImeInput) {
        Future.microtask(() {
          _imeFocusNode.requestFocus();
          debugPrint('[IME] Focus requested');
        });
      }
      return true;
    }

    // F1 - 預覽網站
    if (key == LogicalKeyboardKey.f1) {
      _openWebsite();
      return true;
    }

    // F11 - 全螢幕
    if (key == LogicalKeyboardKey.f11) {
      setState(() => _isFullscreen = !_isFullscreen);
      return true;
    }

    // Alt+Enter - 全螢幕
    if (isAlt && key == LogicalKeyboardKey.enter) {
      setState(() => _isFullscreen = !_isFullscreen);
      return true;
    }

    // ESC - 退出全螢幕或關閉搜尋
    if (key == LogicalKeyboardKey.escape) {
      if (_showTerminalCommandSearch) {
        setState(() => _showTerminalCommandSearch = false);
        return true;
      }
      if (_isFullscreen) {
        setState(() => _isFullscreen = false);
        return true;
      }
    }

    return false; // 未處理，讓其他處理器處理
  }

  /// 創建新的終端分頁
  TerminalTab _createNewTerminalTab() {
    final tabId = DateTime.now().millisecondsSinceEpoch.toString();
    final tabIndex = _terminalTabs.length + 1;
    final terminal = Terminal(maxLines: 10000);
    terminal.setCursorBlinkMode(true);  // 啟用游標閃爍
    final tab = TerminalTab(
      id: tabId,
      name: 'Terminal $tabIndex',
      terminal: terminal,
      controller: TerminalController(),
      focusNode: FocusNode(),
    );
    setState(() {
      _terminalTabs.add(tab);
      _activeTerminalTabIndex = _terminalTabs.length - 1;
    });
    return tab;
  }

  Future<void> _loadShortcuts() async {
    final prefs = await SharedPreferences.getInstance();
    final shortcutsJson = prefs.getString('keyboard_shortcuts');

    // 先載入所有預設快捷鍵 (使用 Alt 避免與終端機衝突)
    final Map<String, ShortcutConfig> defaultShortcuts = {
          // === 連線管理 ===
          'add_connection': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyN, label: 'Alt+N'),
          'disconnect': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyD, label: 'Alt+D'),
          'reconnect': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyR, label: 'Alt+R'),
          'exit': ShortcutConfig(alt: true, key: LogicalKeyboardKey.f4, label: 'Alt+F4'),

          // === 終端操作 ===
          'copy': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyC, label: 'Alt+Shift+C'),
          'paste': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyV, label: 'Alt+Shift+V'),
          'select_all': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyA, label: 'Alt+Shift+A'),
          'clear_screen': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyL, label: 'Alt+L'),
          'encoding': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyE, label: 'Alt+E'),
          'clear_scrollback': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyK, label: 'Alt+Shift+K'),

          // === 搜尋 ===
          'find': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyF, label: 'Alt+Shift+F'),
          'command_search': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyK, label: 'Alt+K'),

          // === 工具 ===
          'file_transfer': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyT, label: 'Alt+T'),
          'port_forwarding': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyP, label: 'Alt+P'),
          'ssh_keys': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyY, label: 'Alt+Y'),
          'screenshot': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyS, label: 'Alt+S'),
          'sidebar_groups': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyG, label: 'Alt+G'),
          'open_ai': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyX, label: 'Alt+X'),

          // === 視窗操作 ===
          'fullscreen': ShortcutConfig(key: LogicalKeyboardKey.f11, label: 'F11'),
          'toggle_sidebar': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyB, label: 'Alt+B'),
          'zoom_in': ShortcutConfig(alt: true, key: LogicalKeyboardKey.equal, label: 'Alt++'),
          'zoom_out': ShortcutConfig(alt: true, key: LogicalKeyboardKey.minus, label: 'Alt+-'),
          'zoom_reset': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyO, label: 'Alt+O'),

          // === 設定與外觀 ===
          'settings': ShortcutConfig(alt: true, key: LogicalKeyboardKey.comma, label: 'Alt+,'),
          'theme': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyU, label: 'Alt+U'),
          'language': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyL, label: 'Alt+Shift+L'),
          'sessions': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyS, label: 'Alt+Shift+S'),
          'model_logs': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyA, label: 'Alt+Shift+A'),

          // === 遠端桌面 ===
          'vnc_remote': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyV, label: 'Alt+Shift+V'),
          'rdp_remote': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyR, label: 'Alt+Shift+R'),

          // === 資料庫 ===
          'database_editor': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyD, label: 'Alt+Shift+D'),
          'new_database': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyB, label: 'Alt+Shift+B'),
          'model_permissions': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyM, label: 'Alt+Shift+M'),

          // === 其他 ===
          'browse_website': ShortcutConfig(key: LogicalKeyboardKey.f1, label: 'F1'),
          'check_updates': ShortcutConfig(alt: true, shift: true, key: LogicalKeyboardKey.keyU, label: 'Alt+Shift+U'),
          'about': ShortcutConfig(key: LogicalKeyboardKey.f12, label: 'F12'),

          // === Terminal 切換 ===
          'terminal_1': ShortcutConfig(alt: true, key: LogicalKeyboardKey.digit1, label: 'Alt+1'),
          'terminal_2': ShortcutConfig(alt: true, key: LogicalKeyboardKey.digit2, label: 'Alt+2'),
          'terminal_3': ShortcutConfig(alt: true, key: LogicalKeyboardKey.digit3, label: 'Alt+3'),
          'terminal_4': ShortcutConfig(alt: true, key: LogicalKeyboardKey.digit4, label: 'Alt+4'),
    };

    // 強制使用新的預設快捷鍵（Alt 版本），忽略舊的儲存值
    // 這樣可以確保 Alt 快捷鍵生效，避免與 nano/vi 衝突
    setState(() {
      _shortcuts = defaultShortcuts;
    });
    // 儲存新的預設快捷鍵
    _saveShortcuts();

    // 載入 AI 面板位置設定
    final aiPanelPos = prefs.getString('ai_panel_position') ?? 'bottom';
    final aiPanelH = prefs.getDouble('ai_panel_height') ?? 250.0;
    final aiPanelW = prefs.getDouble('ai_panel_width') ?? 400.0;
    setState(() {
      _aiPanelPosition = aiPanelPos;
      _aiPanelHeight = aiPanelH;
      _aiPanelWidth = aiPanelW;
    });
  }

  Future<void> _saveAIPanelSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ai_panel_position', _aiPanelPosition);
    await prefs.setDouble('ai_panel_height', _aiPanelHeight);
    await prefs.setDouble('ai_panel_width', _aiPanelWidth);
  }

  void _cycleAIPanelPosition() {
    setState(() {
      switch (_aiPanelPosition) {
        case 'bottom':
          _aiPanelPosition = 'top';
          break;
        case 'top':
          _aiPanelPosition = 'right';
          break;
        case 'right':
          _aiPanelPosition = 'left';
          break;
        case 'left':
          _aiPanelPosition = 'window';
          break;
        case 'window':
          _aiPanelPosition = 'bottom';
          break;
        default:
          _aiPanelPosition = 'bottom';
      }
      debugPrint('[AI Panel] Position changed to: $_aiPanelPosition');
    });
    _saveAIPanelSettings();
  }

  String _getAIPanelPositionLabel() {
    switch (_aiPanelPosition) {
      case 'bottom': return '下方';
      case 'top': return '上方';
      case 'right': return '右側';
      case 'left': return '左側';
      case 'window': return '浮動視窗';
      default: return '下方';
    }
  }

  Future<void> _saveShortcuts() async {
    final prefs = await SharedPreferences.getInstance();
    final shortcutsJson = jsonEncode(
      _shortcuts.map((key, value) => MapEntry(key, value.toJson())),
    );
    await prefs.setString('keyboard_shortcuts', shortcutsJson);
  }

  void _executeShortcut(String action) {
    switch (action) {
      case 'add_connection':
        _addConnection();
        break;
      case 'disconnect':
        _disconnect();
        break;
      case 'find':
        _showFindDialog();
        break;
      case 'theme':
        _showThemeSettings();
        break;
      case 'font':
        _showFontSettings();
        break;
      case 'file_transfer':
        _showFileTransfer();
        break;
      case 'sidebar_groups':
        _showSidebarGroups();
        break;
      case 'screenshot':
        _takeScreenshot();
        break;
      case 'fullscreen':
        _toggleFullscreen();
        break;
    }
  }

  Future<void> _initAI() async {
    // Get auth token and pass it to AI service
    final token = await _authService.getToken();
    if (token != null) {
      _aiService.setAuthToken(token);
      _remoteService.setAuthToken(token);
      SyncService().setAuthToken(token); // 確保 SyncService 也有 token
    }
    await _aiService.initialize();
    print('[AI Init] isAvailable=${_aiService.isAvailable}, hasPermission=${_aiService.hasPermission}, tier=${_aiService.tier}, model=${_aiService.modelName}');
    await _loadRemoteConnections();
    setState(() {}); // Refresh UI after AI status is checked
  }

  Future<void> _loadRemoteConnections() async {
    try {
      print('[Remote] Loading remote connections...');
      final connections = await _remoteService.getConnections();
      print('[Remote] Loaded ${connections.length} connections');
      if (mounted) {
        setState(() {
          _remoteConnections = connections;
        });
        print('[Remote] setState completed, _remoteConnections.length = ${_remoteConnections.length}');
      }
    } catch (e) {
      print('[Terminal] Error loading remote connections: $e');
    }
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();

    // 先從本地載入設定
    final savedPermissionLevel = prefs.getString('ai_permission_level');
    debugPrint('[Settings] Loaded AI permission level from local: $savedPermissionLevel');

    // 載入 Token 用量 - 優先使用伺服器回傳的資料
    TokenUsage loadedTokenUsage = TokenUsage();

    // 首先檢查伺服器回傳的使用量
    if (widget.user.tokenUsage != null) {
      loadedTokenUsage = widget.user.tokenUsage!;
      debugPrint('[Settings] Token usage from server: input=${loadedTokenUsage.inputTokensUsed}, output=${loadedTokenUsage.outputTokensUsed}');
      // 同步到本地
      prefs.setString('token_usage', jsonEncode(loadedTokenUsage.toJson()));
    } else {
      // 備用：從本地讀取
      final tokenUsageJson = prefs.getString('token_usage');
      if (tokenUsageJson != null) {
        try {
          loadedTokenUsage = TokenUsage.fromJson(jsonDecode(tokenUsageJson));
          // 檢查是否需要重置（新的月份）
          if (loadedTokenUsage.shouldReset) {
            loadedTokenUsage.reset();
            prefs.setString('token_usage', jsonEncode(loadedTokenUsage.toJson()));
          }
        } catch (e) {
          debugPrint('[Settings] Failed to load token usage: $e');
        }
      }
    }

    setState(() {
      _copyOnSelect = prefs.getBool('copy_on_select') ?? true;
      _currentTheme = prefs.getString('theme') ?? 'Dracula';
      _currentFont = prefs.getString('font') ?? 'Consolas';
      _fontSize = prefs.getDouble('font_size') ?? 14.0;
      _screenshotSavePath = prefs.getString('screenshot_path') ?? '';
      _aiPermissionLevel = savedPermissionLevel ?? 'full';
      _tokenUsage = loadedTokenUsage;
      debugPrint('[Settings] Applied AI permission level: $_aiPermissionLevel');
      debugPrint('[Settings] Token usage: input=${_tokenUsage.inputTokensUsed}, output=${_tokenUsage.outputTokensUsed}');
    });

    // 嘗試從後端載入設定 (雲端同步)
    await _loadSettingsFromBackend();
  }

  Future<void> _loadSettingsFromBackend() async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        print('[Settings] No auth token, skipping backend load');
        return;
      }

      print('[Settings] Loading settings from backend...');
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/sync/settings'),
        headers: ApiConfig.authHeaders(token),
      ).timeout(const Duration(seconds: 5));

      print('[Settings] Backend load response: ${response.statusCode}');

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['settings'] != null) {
          final settings = data['settings'];
          final prefs = await SharedPreferences.getInstance();

          setState(() {
            if (settings['theme'] != null) {
              _currentTheme = settings['theme'];
              prefs.setString('theme', _currentTheme);
            }
            if (settings['font_family'] != null) {
              _currentFont = settings['font_family'];
              prefs.setString('font', _currentFont);
            }
            if (settings['font_size'] != null) {
              _fontSize = (settings['font_size'] as num).toDouble();
              prefs.setDouble('font_size', _fontSize);
            }
            if (settings['copy_on_select'] != null) {
              _copyOnSelect = settings['copy_on_select'] == true || settings['copy_on_select'] == 1;
              prefs.setBool('copy_on_select', _copyOnSelect);
            }
            if (settings['language'] != null) {
              final lang = settings['language'];
              if (lang == 'zh') {
                LocalizationService.setLanguage(AppLanguage.zh);
              } else if (lang == 'ja') {
                LocalizationService.setLanguage(AppLanguage.ja);
              } else {
                LocalizationService.setLanguage(AppLanguage.en);
              }
            }
          });
        }
      }
    } catch (e) {
      print('[Settings] Error loading from backend: $e');
    }
  }

  /// 更新並持久化 Token 用量
  Future<void> _updateTokenUsage({
    required int inputTokens,
    required int outputTokens,
  }) async {
    setState(() {
      _tokenUsage.inputTokensUsed += inputTokens;
      _tokenUsage.outputTokensUsed += outputTokens;
    });

    // 持久化到 SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('token_usage', jsonEncode(_tokenUsage.toJson()));
      debugPrint('[Token] Updated usage: input=${_tokenUsage.inputTokensUsed}, output=${_tokenUsage.outputTokensUsed}');
    } catch (e) {
      debugPrint('[Token] Failed to save token usage: $e');
    }
  }

  Future<void> _loadLanguage() async {
    await LocalizationService.loadLanguage();
    setState(() {});
  }

  Future<void> _loadConnections() async {
    final syncService = SyncService();
    final prefs = await SharedPreferences.getInstance();

    debugPrint('[Load] ========== 開始載入連線 (用戶: ${widget.user.email}, ID: ${widget.user.id}) ==========');

    // 確保 SyncService 有 auth token
    final token = await _authService.getToken();
    if (token != null) {
      syncService.setAuthToken(token);
      debugPrint('[Load] Auth token 已設定: ${token.substring(0, 20)}...');
    } else {
      debugPrint('[Load] 警告：無 auth token，將使用本地資料');
    }

    // 初始化加密服務
    final encryption = EncryptionService();
    if (!encryption.isInitialized) {
      encryption.initialize(widget.user.email, widget.user.createdAt);
      debugPrint('[Load] 加密服務已初始化');
    }

    // 重要：先清除本地數據，防止看到其他用戶的資料
    await prefs.remove('connection_groups');
    await prefs.remove('ssh_keys');
    debugPrint('[Load] 已清除本地快取，準備從 server 載入');

    // 載入已刪除的連線記錄
    await _loadDeletedConnectionKeys();

    // 嘗試從 server 載入連線
    try {
      // 再次確認auth token已設定
      final tokenCheck = await _authService.getToken();
      if (tokenCheck != null) {
        syncService.setAuthToken(tokenCheck);
        debugPrint('[Load] 呼叫getConnections前再次設定auth token');
      } else {
        debugPrint('[Load] 警告：getConnections前token仍為null！');
      }

      // 先修復 SSH 金鑰 ID（將名稱轉換為 ID）
      debugPrint('[Load] 正在修復 SSH 金鑰 ID...');
      final fixResult = await syncService.fixSSHKeyIds();
      if (fixResult != null && fixResult['fixed_count'] != null && fixResult['fixed_count'] > 0) {
        debugPrint('[Load] 已修復 ${fixResult['fixed_count']} 個連線的 SSH 金鑰 ID');
      }

      debugPrint('[Load] 正在呼叫 syncService.getConnections()...');
      final serverConnections = await syncService.getConnections();
      debugPrint('[Load] Server 返回 ${serverConnections.length} 個連線');

      // 如果沒有連線，自動執行診斷
      if (serverConnections.isEmpty) {
        debugPrint('[Load] 連線為空，執行診斷...');
        final diagnose = await syncService.diagnoseConnections();
        if (diagnose != null) {
          final currentUser = diagnose['current_user'];
          final allUsers = diagnose['all_users_with_connections'] as List? ?? [];
          debugPrint('[Diagnose] 當前用戶: ID=${currentUser['id']}, Email=${currentUser['email']}, 連線數=${currentUser['connection_count']}');
          debugPrint('[Diagnose] 所有有連線的用戶: $allUsers');

          // 如果有其他用戶有連線，詢問是否遷移
          if (allUsers.isNotEmpty && currentUser['connection_count'] == 0) {
            final otherUserWithConns = allUsers.firstWhere(
              (u) => u['user_id'] != currentUser['id'] && u['connection_count'] > 0,
              orElse: () => null,
            );
            if (otherUserWithConns != null && mounted) {
              debugPrint('[Diagnose] 發現 user_id=${otherUserWithConns['user_id']} 有 ${otherUserWithConns['connection_count']} 個連線，可能需要遷移');
              // 顯示遷移對話框
              _showMigrationDialog(otherUserWithConns['user_id'], otherUserWithConns['email'], otherUserWithConns['connection_count']);
            }
          }
        }
      }

      // 顯示載入結果 Toast
      if (mounted) {
        _showOverlayToast('載入 ${serverConnections.length} 個連線', serverConnections.isNotEmpty ? Icons.check_circle : Icons.warning);
      }

      // 印出每個連線的詳細資訊
      for (int i = 0; i < serverConnections.length; i++) {
        final conn = serverConnections[i];
        debugPrint('[Load] 連線[$i]: name=${conn['name']}, host=${conn['host']}, group=${conn['group_name']}, type=${conn['type']}, ssh_key_id=${conn['ssh_key_id']}');
      }

      if (serverConnections.isNotEmpty) {
        // 將 server 資料轉換為本地格式
        final groupMap = <String, List<Connection>>{};
        final seen = <String>{};

        for (final conn in serverConnections) {
          final connName = conn['name'] ?? '';
          if (seen.contains(connName)) continue;
          seen.add(connName);

          // 智能推斷連線類型
          String connType = conn['type'] ?? 'SSH';
          String groupName = conn['group_name'] ?? t('servers');

          groupMap.putIfAbsent(groupName, () => []);
          groupMap[groupName]!.add(Connection(
            name: connName,
            host: conn['host'] ?? '',
            port: conn['port'] ?? 22,
            username: conn['username'] ?? '',
            password: conn['password'],
            sshKeyId: conn['ssh_key_id']?.toString(),
            type: connType,
            serverId: conn['id'],
          ));
        }

        // 從伺服器載入群組設定（圖示、顏色）
        final serverGroups = await syncService.getGroups();
        final groupSettings = <String, Map<String, dynamic>>{};
        for (final g in serverGroups) {
          groupSettings[g['name'] ?? ''] = g;
        }
        debugPrint('[Load] 從伺服器載入 ${serverGroups.length} 個群組設定');

        // 創建群組
        final List<ConnectionGroup> groups = [];
        for (final entry in groupMap.entries) {
          IconData icon = Icons.dns;
          Color color = const Color(0xFF2196F3);

          // 優先使用伺服器的群組設定
          if (groupSettings.containsKey(entry.key)) {
            final settings = groupSettings[entry.key]!;
            final iconCode = settings['icon_code'];
            final colorValue = settings['color_value'];
            if (iconCode != null) {
              icon = IconData(iconCode is int ? iconCode : int.tryParse(iconCode.toString()) ?? 0xe1b1, fontFamily: 'MaterialIcons');
            }
            if (colorValue != null) {
              color = Color(colorValue is int ? colorValue : int.tryParse(colorValue.toString()) ?? 0xFF2196F3);
            }
          } else {
            // 備用：根據名稱推斷
            final name = entry.key.toLowerCase();
            if (name.contains('database') || name.contains('資料庫')) {
              icon = Icons.storage;
              color = const Color(0xFF9C27B0);
            } else if (name.contains('cloud') || name.contains('雲端')) {
              icon = Icons.cloud;
              color = const Color(0xFF00BCD4);
            } else if (name.contains('local') || name.contains('本機')) {
              icon = Icons.computer;
              color = const Color(0xFF4CAF50);
            }
          }

          groups.add(ConnectionGroup(
            name: entry.key,
            icon: icon,
            color: color,
            connections: entry.value,
          ));
        }

        debugPrint('[Load] 從連線創建了 ${groups.length} 個群組:');
        for (final g in groups) {
          debugPrint('[Load]   群組: ${g.name}, 連線數: ${g.connections.length}');
        }

        if (groups.isEmpty) {
          debugPrint('[Load] 群組為空，使用預設群組');
          await _setDefaultGroups();
        } else {
          debugPrint('[Load] 設定 ${groups.length} 個群組到 _connectionGroups');
          setState(() {
            _connectionGroups = groups;
          });
        }

        // 保存到本地快取
        await _saveConnectionsToLocal();
        debugPrint('[Load] 從 server 載入完成，共 ${serverConnections.length} 個連線');
        return;
      } else {
        debugPrint('[Load] serverConnections 為空，將使用預設群組');
      }
    } catch (e, stackTrace) {
      debugPrint('[Load] Server 載入失敗: $e');
      debugPrint('[Load] Stack trace: $stackTrace');
    }

    // Server 載入失敗或無數據，使用預設群組
    await _setDefaultGroups();
    debugPrint('[Load] 使用預設群組');
  }

  Future<void> _saveConnectionsToLocal() async {
    final prefs = await SharedPreferences.getInstance();
    // 在保存前記錄密碼狀態
    for (final g in _connectionGroups) {
      for (final c in g.connections) {
        debugPrint('[Save] 連線: ${c.name}, 密碼: ${c.password != null && c.password!.isNotEmpty ? "有(${c.password!.length}字)" : "無"}, sshKeyId: ${c.sshKeyId}');
      }
    }
    final groupsJson = jsonEncode(_connectionGroups.map((g) => {
      'name': g.name,
      'iconCode': g.icon.codePoint,
      'colorValue': g.color.value,
      'connections': g.connections.map((c) => {
        'name': c.name,
        'host': c.host,
        'port': c.port,
        'username': c.username,
        'password': c.password,
        'sshKeyId': c.sshKeyId,
        'type': c.type,
        'serverId': c.serverId,
      }).toList(),
    }).toList());
    await prefs.setString('connection_groups', groupsJson);
    debugPrint('[Save] 已保存 ${_connectionGroups.length} 個群組到本地');
  }

  // 儲存已刪除的連線 keys
  Future<void> _saveDeletedConnectionKeys() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('deleted_connection_keys', _deletedConnectionKeys.toList());
  }

  // 載入已刪除的連線 keys
  Future<void> _loadDeletedConnectionKeys() async {
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getStringList('deleted_connection_keys') ?? [];
    _deletedConnectionKeys = keys.toSet();
    debugPrint('[Delete] 載入已刪除連線: ${_deletedConnectionKeys.length} 筆');
  }

  Future<void> _setDefaultGroups() async {
    setState(() {
      _connectionGroups = [
        ConnectionGroup(name: t('servers'), icon: Icons.dns, color: const Color(0xFF2196F3), connections: []),
        ConnectionGroup(name: t('databases'), icon: Icons.storage, color: const Color(0xFF9C27B0), connections: []),
        ConnectionGroup(name: t('cloud'), icon: Icons.cloud, color: const Color(0xFF00BCD4), connections: []),
        ConnectionGroup(name: t('local'), icon: Icons.computer, color: const Color(0xFF4CAF50), connections: []),
      ];
    });

    // 同步預設群組到伺服器
    final token = await _authService.getToken();
    if (token != null) {
      final syncService = SyncService();
      syncService.setAuthToken(token);
      final groupsData = _connectionGroups.map((g) => {
        'name': g.name,
        'icon_code': g.icon.codePoint,
        'color_value': g.color.value,
      }).toList();
      await syncService.saveGroups(groupsData);
      debugPrint('[Default] 預設群組已同步到伺服器: ${_connectionGroups.length} 個');
    }
  }

  Future<void> _saveConnections() async {
    print('[_saveConnections] Called with ${_connectionGroups.length} groups');

    // 保存到本地
    await _saveConnectionsToLocal();

    // 確保 SyncService 有 auth token
    final token = await _authService.getToken();
    if (token == null) {
      print('[_saveConnections] No auth token, skipping server sync');
      return;
    }

    // 同步到 server
    final syncService = SyncService();
    syncService.setAuthToken(token);
    bool needsLocalUpdate = false;

    // 1. 同步群組到 server
    final groupsData = _connectionGroups.map((g) => {
      'name': g.name,
      'icon_code': g.icon.codePoint,
      'color_value': g.color?.value ?? 0xFF4CAF50,
    }).toList();

    print('[_saveConnections] Syncing ${groupsData.length} groups to server: ${_connectionGroups.map((g) => g.name).toList()}');
    final groupSyncResult = await syncService.saveGroups(groupsData);
    print('[_saveConnections] Group sync result: $groupSyncResult');

    // 2. 同步連線到 server (新增與更新)
    for (final group in _connectionGroups) {
      for (int i = 0; i < group.connections.length; i++) {
        final conn = group.connections[i];
        // 同步所有連線（新增或更新）
        final sshKeyIdInt = conn.sshKeyId != null && conn.sshKeyId!.isNotEmpty ? int.tryParse(conn.sshKeyId!) : null;
        print('[SaveConn] Saving: ${conn.name}, sshKeyId=${conn.sshKeyId}, sshKeyIdInt=$sshKeyIdInt, serverId=${conn.serverId}');
        final result = await syncService.saveConnection(
          groupName: group.name,
          name: conn.name,
          host: conn.host,
          port: conn.port,
          username: conn.username,
          password: conn.password,
          authMethod: conn.sshKeyId != null && conn.sshKeyId!.isNotEmpty ? 'key' : 'password',
          sshKeyId: sshKeyIdInt,
          type: conn.type,
          serverId: conn.serverId,  // 如果有 serverId 就更新，沒有就新增
        );
        print('[SaveConn] Result: $result');

        // 更新本地的 serverId（如果是新增的連線）
        if (result != null && result['id'] != null && conn.serverId == null) {
          group.connections[i] = Connection(
            name: conn.name,
            host: conn.host,
            port: conn.port,
            username: conn.username,
            password: conn.password,
            sshKeyId: conn.sshKeyId,
            type: conn.type,
            serverId: result['id'],
          );
          needsLocalUpdate = true;
        }
      }
    }

    // 如果有更新 serverId，再次保存到本地
    if (needsLocalUpdate) {
      await _saveConnectionsToLocal();
    }
  }

  Future<void> _checkTrialReminder() async {
    if (!widget.user.isTrial) return;

    final prefs = await SharedPreferences.getInstance();
    final lastShown = prefs.getString('trial_reminder_date');
    final today = DateTime.now().toString().substring(0, 10);

    if (lastShown != today) {
      await prefs.setString('trial_reminder_date', today);
      setState(() => _showTrialReminder = true);
    }
  }

  /// 檢查是否有新版本 (使用自己的後端 API)
  Future<void> _checkForUpdates() async {
    try {
      // 取得平台
      String platform = 'windows';
      if (Platform.isMacOS) platform = 'macos';
      if (Platform.isLinux) platform = 'linux';

      // 使用後端 API 檢查更新
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/update/check?version=$_currentVersion&platform=$platform'),
        headers: {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        if (data['success'] == true && data['has_update'] == true) {
          setState(() {
            _hasUpdate = true;
            _latestVersion = data['latest_version'];
            _updateUrl = data['download_url'];
          });

          // 如果是強制更新，顯示提醒
          if (data['force_update'] == true) {
            debugPrint('[Update] Force update required!');
          }
        }
      }
    } catch (e) {
      debugPrint('[Update] Check failed: $e');
    }
  }

  /// 比較版本號
  bool _isNewerVersion(String latest, String current) {
    final latestParts = latest.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final currentParts = current.split('.').map((e) => int.tryParse(e) ?? 0).toList();

    for (int i = 0; i < 3; i++) {
      final l = i < latestParts.length ? latestParts[i] : 0;
      final c = i < currentParts.length ? currentParts[i] : 0;
      if (l > c) return true;
      if (l < c) return false;
    }
    return false;
  }

  Process? _shellProcess;

  Future<void> _startShell() async {
    _terminal.write('正在啟動終端機...\r\n');

    if (Platform.isWindows) {
      await _startWindowsShell();
    } else {
      await _startUnixShell();
    }
  }

  /// 為特定分頁啟動 Shell
  Future<void> _startShellForTab(TerminalTab tab) async {
    tab.terminal.write('正在啟動終端機...\r\n');

    if (Platform.isWindows) {
      await _startWindowsShellForTab(tab);
    } else {
      await _startUnixShellForTab(tab);
    }
  }

  Future<void> _startWindowsShellForTab(TerminalTab tab) async {
    try {
      String shell = 'powershell.exe';
      List<String> args = ['-NoLogo', '-NoExit'];

      try {
        tab.pty = Pty.start(
          shell,
          arguments: args,
          environment: Platform.environment,
          columns: tab.terminal.viewWidth,
          rows: tab.terminal.viewHeight,
        );

        tab.terminal.write('PowerShell 已啟動\r\n');

        tab.pty!.output.cast<List<int>>().transform(const Utf8Decoder()).listen((data) {
          tab.terminal.write(data);
        });

        tab.terminal.onOutput = (data) {
          tab.pty?.write(const Utf8Encoder().convert(data));
        };

        tab.terminal.onResize = (width, height, pixelWidth, pixelHeight) {
          tab.pty?.resize(height, width);
        };

        tab.pty!.exitCode.then((code) {
          tab.pty = null;
          // 如果 tab 有 SSH 連線，不自動重啟 shell
          if (tab.isConnected || tab.sshSession != null) {
            return;
          }
          tab.terminal.write('\r\n[Shell 已結束，代碼: $code]\r\n');
          // 自動重啟 shell
          tab.terminal.write('[自動重啟 Shell...]\r\n');
          Future.delayed(const Duration(milliseconds: 500), () {
            // 再次檢查，避免在延遲期間建立了 SSH 連線
            if (!tab.isConnected && tab.sshSession == null) {
              _startShellForTab(tab);
            }
          });
        });

        return;
      } catch (e) {
        tab.terminal.write('PTY 不可用，使用 Process 模式: $e\r\n');
        // 使用 Process 作為回退方案
        await _startWindowsShellProcessForTab(tab);
      }
    } catch (e) {
      tab.terminal.write('啟動 Shell 失敗: $e\r\n');
    }
  }

  Future<void> _startWindowsShellProcessForTab(TerminalTab tab) async {
    try {
      String shell = 'powershell.exe';
      List<String> args = ['-NoLogo', '-NoExit', '-Command', '-'];

      tab.shellProcess = await Process.start(
        shell,
        args,
        environment: Platform.environment,
        runInShell: true,
      );

      tab.terminal.write('PowerShell 已啟動 (Process 模式)\r\n');

      // 監聽輸出
      tab.shellProcess!.stdout.transform(const SystemEncoding().decoder).listen((data) {
        tab.terminal.write(data.replaceAll('\n', '\r\n'));
      });

      tab.shellProcess!.stderr.transform(const SystemEncoding().decoder).listen((data) {
        tab.terminal.write('\x1B[31m$data\x1B[0m'.replaceAll('\n', '\r\n'));
      });

      // 連接終端輸入到 Process
      tab.terminal.onOutput = (data) {
        tab.shellProcess?.stdin.write(data);
      };

      tab.shellProcess!.exitCode.then((code) {
        tab.shellProcess = null;
        // 如果 tab 有 SSH 連線，不自動重啟 shell
        if (tab.isConnected || tab.sshSession != null) {
          return;
        }
        tab.terminal.write('\r\n[Shell 已結束，代碼: $code]\r\n');
        // 自動重啟 shell
        tab.terminal.write('[自動重啟 Shell...]\r\n');
        Future.delayed(const Duration(milliseconds: 500), () {
          // 再次檢查，避免在延遲期間建立了 SSH 連線
          if (!tab.isConnected && tab.sshSession == null) {
            _startShellForTab(tab);
          }
        });
      });
    } catch (e) {
      tab.terminal.write('啟動 Process Shell 失敗: $e\r\n');
    }
  }

  Future<void> _startUnixShellForTab(TerminalTab tab) async {
    try {
      final shell = Platform.environment['SHELL'] ?? '/bin/bash';

      // 設定正確的終端環境變數
      final environment = Map<String, String>.from(Platform.environment);
      environment['TERM'] = 'xterm-256color';
      environment['LANG'] = 'en_US.UTF-8';
      environment['LC_ALL'] = 'en_US.UTF-8';
      environment['COLORTERM'] = 'truecolor';

      tab.pty = Pty.start(
        shell,
        environment: environment,
        columns: tab.terminal.viewWidth,
        rows: tab.terminal.viewHeight,
      );

      tab.terminal.write('$shell 已啟動\r\n');

      tab.pty!.output.cast<List<int>>().transform(const Utf8Decoder()).listen((data) {
        tab.terminal.write(data);
      });

      tab.terminal.onOutput = (data) {
        tab.pty?.write(const Utf8Encoder().convert(data));
      };

      tab.terminal.onResize = (width, height, pixelWidth, pixelHeight) {
        tab.pty?.resize(height, width);
      };

      tab.pty!.exitCode.then((code) {
        tab.pty = null;
        // 如果 tab 有 SSH 連線，不自動重啟 shell
        if (tab.isConnected || tab.sshSession != null) {
          return;
        }
        tab.terminal.write('\r\n[Shell 已結束，代碼: $code]\r\n');
        // 自動重啟 shell
        tab.terminal.write('[自動重啟 Shell...]\r\n');
        Future.delayed(const Duration(milliseconds: 500), () {
          // 再次檢查，避免在延遲期間建立了 SSH 連線
          if (!tab.isConnected && tab.sshSession == null) {
            _startShellForTab(tab);
          }
        });
      });
    } catch (e) {
      tab.terminal.write('啟動 Shell 失敗: $e\r\n');
    }
  }

  Future<void> _startWindowsShell() async {
    try {
      // 嘗試使用 PowerShell 或 cmd.exe
      String shell = 'powershell.exe';
      List<String> args = ['-NoLogo', '-NoExit'];

      // 嘗試使用 PTY (flutter_pty)
      try {
        _pty = Pty.start(
          shell,
          arguments: args,
          environment: Platform.environment,
          columns: _terminal.viewWidth,
          rows: _terminal.viewHeight,
        );

        _terminal.write('PowerShell 已啟動 (PTY 模式)\r\n');
        _isPtyMode = true;

        // 讀取 PTY 輸出
        _pty!.output.cast<List<int>>().transform(const Utf8Decoder()).listen((data) {
          _terminal.write(data);
        });

        // 連接終端輸入到 PTY
        _terminal.onOutput = (data) {
          debugPrint('[Terminal PTY] onOutput received: ${data.length} chars');
          _pty?.write(const Utf8Encoder().convert(data));
        };

        // 處理終端大小變更
        _terminal.onResize = (width, height, pixelWidth, pixelHeight) {
          _pty?.resize(height, width);
        };

        _pty!.exitCode.then((code) {
          // 如果是故意停止的（為了 SSH 連線），不顯示訊息也不重啟
          if (_intentionalShellStop) {
            _intentionalShellStop = false;
            _pty = null;
            return;
          }
          _terminal.write('\r\n[Shell 已結束，代碼: $code]\r\n');
          _pty = null;
          // 如果不是 SSH 連線，自動重啟 shell
          if (_sshSession == null && _currentConnection == null) {
            _terminal.write('[自動重啟 Shell...]\r\n');
            Future.delayed(const Duration(milliseconds: 500), () {
              _startShell();
            });
          }
        });

        return;
      } catch (e) {
        _terminal.write('PTY 不可用，使用 Process 模式: $e\r\n');
      }

      // 備用：使用 Process
      _shellProcess = await Process.start(
        'cmd.exe',
        [],
        environment: Platform.environment,
        runInShell: false,
        mode: ProcessStartMode.normal,
      );

      _terminal.write('CMD 已啟動 (Process 模式)\r\n');
      _isPtyMode = false;

      // 讀取 stdout (使用 UTF-8 解碼)
      _shellProcess!.stdout.listen(
        (data) {
          final text = utf8.decode(data, allowMalformed: true);
          _terminal.write(text);
        },
        onError: (e) => _terminal.write('stdout 錯誤: $e\r\n'),
      );

      // 讀取 stderr (使用 UTF-8 解碼)
      _shellProcess!.stderr.listen(
        (data) {
          final text = utf8.decode(data, allowMalformed: true);
          _terminal.write(text);
        },
        onError: (e) => _terminal.write('stderr 錯誤: $e\r\n'),
      );

      // 連接終端輸入到 shell stdin (Process模式需要手動echo)
      _terminal.onOutput = (data) {
        debugPrint('Terminal onOutput: $data');
        if (_shellProcess != null) {
          // Process模式：手動echo輸入的字元
          if (!_isPtyMode) {
            // 不echo Enter鍵 (會由shell輸出換行)
            if (data != '\r' && data != '\n') {
              _terminal.write(data);
            }
          }
          _shellProcess!.stdin.add(const Utf8Encoder().convert(data));
          _shellProcess!.stdin.flush();
        } else {
          debugPrint('Shell process is null!');
        }
      };

      // 監聽退出
      _shellProcess!.exitCode.then((code) {
        // 如果是故意停止的（為了 SSH 連線），不顯示訊息也不重啟
        if (_intentionalShellStop) {
          _intentionalShellStop = false;
          _shellProcess = null;
          return;
        }
        _terminal.write('\r\n[Shell 已結束，代碼: $code]\r\n');
        _shellProcess = null;
        // 如果不是 SSH 連線，自動重啟 shell
        if (_sshSession == null && _currentConnection == null) {
          _terminal.write('[自動重啟 Shell...]\r\n');
          Future.delayed(const Duration(milliseconds: 500), () {
            _startShell();
          });
        }
      });

    } catch (e) {
      _terminal.write('無法啟動 Shell: $e\r\n');
    }
  }

  Future<void> _startUnixShell() async {
    try {
      final shell = Platform.environment['SHELL'] ?? '/bin/bash';

      // 設定正確的終端環境變數
      final environment = Map<String, String>.from(Platform.environment);
      environment['TERM'] = 'xterm-256color';
      environment['LANG'] = 'en_US.UTF-8';
      environment['LC_ALL'] = 'en_US.UTF-8';
      environment['COLORTERM'] = 'truecolor';

      // 嘗試使用 PTY
      try {
        _pty = Pty.start(
          shell,
          environment: environment,
          columns: _terminal.viewWidth,
          rows: _terminal.viewHeight,
        );

        _pty!.output.cast<List<int>>().transform(const Utf8Decoder()).listen((data) {
          _terminal.write(data);
        });

        _terminal.onOutput = (data) {
          _pty?.write(const Utf8Encoder().convert(data));
        };

        _terminal.onResize = (width, height, pixelWidth, pixelHeight) {
          _pty?.resize(height, width);
        };

        _pty!.exitCode.then((code) {
          // 如果是故意停止的（為了 SSH 連線），不顯示訊息也不重啟
          if (_intentionalShellStop) {
            _intentionalShellStop = false;
            _pty = null;
            return;
          }
          _terminal.write('\r\n[Shell exited with code $code]\r\n');
          _pty = null;
          // 如果不是 SSH 連線，自動重啟 shell
          if (_sshSession == null && _currentConnection == null) {
            _terminal.write('[自動重啟 Shell...]\r\n');
            Future.delayed(const Duration(milliseconds: 500), () {
              _startShell();
            });
          }
        });
      } catch (e) {
        // PTY 失敗，使用 Process
        _shellProcess = await Process.start(
          shell,
          [],
          environment: environment,
        );

        _shellProcess!.stdout.transform(const Utf8Decoder()).listen((data) {
          _terminal.write(data);
        });

        _shellProcess!.stderr.transform(const Utf8Decoder()).listen((data) {
          _terminal.write(data);
        });

        _terminal.onOutput = (data) {
          _shellProcess?.stdin.add(const Utf8Encoder().convert(data));
        };

        _shellProcess!.exitCode.then((code) {
          // 如果是故意停止的（為了 SSH 連線），不顯示訊息也不重啟
          if (_intentionalShellStop) {
            _intentionalShellStop = false;
            _shellProcess = null;
            return;
          }
          _terminal.write('\r\n[Shell exited with code $code]\r\n');
          _shellProcess = null;
          // 如果不是 SSH 連線，自動重啟 shell
          if (_sshSession == null && _currentConnection == null) {
            _terminal.write('[自動重啟 Shell...]\r\n');
            Future.delayed(const Duration(milliseconds: 500), () {
              _startShell();
            });
          }
        });
      }
    } catch (e) {
      _terminal.write('無法啟動 Shell: $e\r\n');
    }
  }

  Future<void> _logout() async {
    await _authService.logout();
    _pty?.kill();
    _shellProcess?.kill();
    if (mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (context) => const LoginScreen()),
      );
    }
  }

  @override
  void dispose() {
    // 移除全域鍵盤監聯器
    HardwareKeyboard.instance.removeHandler(_globalKeyHandler);
    _mainKeyboardFocusNode.dispose();
    _imeController.dispose();
    _imeFocusNode.dispose();
    _imeDebounceTimer?.cancel();
    _winImeController.dispose();
    _winImeFocusNode.dispose();
    _pty?.kill();
    _shellProcess?.kill();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 使用 Scaffold 包裝 (全域鍵盤處理已在 _globalKeyHandler 中實現)
    return Scaffold(
        backgroundColor: themeBackground,
        body: RepaintBoundary(
          key: _screenshotKey,
          child: _isFullscreen
            ? _buildFullscreenTerminal()
            : Stack(
        children: [
          Column(
            children: [
              // Menu Bar
              _buildMenuBar(),

              // Toolbar
              _buildToolbar(),

              // Main Content with AI Panel at top level
              Expanded(
                child: _buildMainContentWithAI(),
              ),
            ],
          ),

          // Trial Reminder Popup
          if (_showTrialReminder && widget.user.isTrial)
            _buildTrialReminder(),

          // Update Available Notification
          if (_hasUpdate)
            Positioned(
              top: 50,
              right: 16,
              child: Material(
                color: Colors.transparent,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A2A3E),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.orange, width: 1),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.3),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.new_releases, color: Colors.orange, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        '有新版本 v$_latestVersion 可用',
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                      ),
                      const SizedBox(width: 12),
                      TextButton(
                        onPressed: () => _checkUpdates(),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          minimumSize: Size.zero,
                        ),
                        child: const Text('查看', style: TextStyle(color: Colors.blue, fontSize: 13)),
                      ),
                      IconButton(
                        onPressed: () => setState(() => _hasUpdate = false),
                        icon: const Icon(Icons.close, size: 16, color: Colors.grey),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

  // 處理鍵盤事件 (僅在終端沒有焦點時處理)
  void _handleRawKeyEvent(RawKeyEvent event) {
    if (event is! RawKeyDownEvent) return;

    // 如果終端有焦點，讓終端處理大部分按鍵
    // 只處理少數全局快捷鍵（不影響終端操作的）
    final terminalHasFocus = _terminalFocusNode.hasFocus;

    final bool isCtrl = event.isControlPressed;
    final bool isShift = event.isShiftPressed;
    final bool isAlt = event.isAltPressed;
    final key = event.logicalKey;

    // ESC - 退出全螢幕
    if (key == LogicalKeyboardKey.escape && _isFullscreen) {
      setState(() => _isFullscreen = false);
      return;
    }

    // F11 - 全螢幕切換 (全局)
    if (key == LogicalKeyboardKey.f11) {
      setState(() => _isFullscreen = !_isFullscreen);
      return;
    }

    // Alt+Enter - 全螢幕切換 (全局)
    if (isAlt && key == LogicalKeyboardKey.enter) {
      setState(() => _isFullscreen = !_isFullscreen);
      return;
    }

    // Alt+P - AI 助手切換 (全局) - 切換當前分頁的 AI 模式
    if (isAlt && key == LogicalKeyboardKey.keyP) {
      if (_terminalTabs.isNotEmpty) {
        setState(() {
          _terminalTabs[_activeTerminalTabIndex].showAIMode =
              !_terminalTabs[_activeTerminalTabIndex].showAIMode;
        });
      }
      return;
    }

    // Alt+T - 新標籤頁 (全局)
    if (isAlt && key == LogicalKeyboardKey.keyT) {
      _addTab();
      return;
    }

    // Alt+W - 關閉標籤頁 (全局)
    if (isAlt && key == LogicalKeyboardKey.keyW) {
      _closeCurrentTab();
      return;
    }

    // Alt+N - 新連線 (全局)
    if (isAlt && key == LogicalKeyboardKey.keyN) {
      _showAddConnectionDialog();
      return;
    }

    // Alt+O - 快速連線 (全局)
    if (isAlt && key == LogicalKeyboardKey.keyO) {
      _showQuickConnect();
      return;
    }

    // Alt+S - 設定 (全局)
    if (isAlt && key == LogicalKeyboardKey.keyS) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(user: widget.user)));
      return;
    }

    // Alt+K - 指令搜尋 (全局)
    if (isAlt && key == LogicalKeyboardKey.keyK) {
      debugPrint('[RawKeyEvent] Alt+K detected! Opening command search...');
      setState(() {
        _showTerminalCommandSearch = true;
        _terminalSearchQuery = '';
        _terminalSelectedIndex = 0;
        _terminalSearchController.clear();
      });
      Future.microtask(() => _terminalSearchFocusNode.requestFocus());
      return;
    }

    // 如果終端有焦點，讓終端處理其他按鍵
    if (terminalHasFocus) {
      return;
    }

    // 以下快捷鍵只在終端沒有焦點時才處理

    // Ctrl+S - 儲存設定
    if (isCtrl && key == LogicalKeyboardKey.keyS) {
      _saveSettings();
      return;
    }

    // Ctrl+Q - 離開
    if (isCtrl && key == LogicalKeyboardKey.keyQ) {
      _confirmExit();
      return;
    }

    // Ctrl+C - 如果有選取文字則複製，否則發送 SIGINT (僅在終端沒有焦點時)
    if (isCtrl && key == LogicalKeyboardKey.keyC) {
      final selection = _terminalController.selection;
      if (selection != null) {
        final selectedText = _terminal.buffer.getText(selection);
        if (selectedText.isNotEmpty) {
          Clipboard.setData(ClipboardData(text: selectedText));
          _showCopyNotification();
          _terminalController.clearSelection();
          return;
        }
      }
      // 沒有選取時，發送 SIGINT 到終端
      _sendToTerminal('\x03');
      return;
    }

    // Ctrl+V - 貼上 (僅在終端沒有焦點時)
    if (isCtrl && key == LogicalKeyboardKey.keyV) {
      _pasteFromClipboard();
      return;
    }

    // Ctrl+A - 全選
    if (isCtrl && key == LogicalKeyboardKey.keyA) {
      _selectAll();
      return;
    }

    // Ctrl+F - 搜尋
    if (isCtrl && key == LogicalKeyboardKey.keyF) {
      _showSearch();
      return;
    }

    // Ctrl+, - 設定
    if (isCtrl && key == LogicalKeyboardKey.comma) {
      _openSettings();
      return;
    }

    // F1 - 說明
    if (key == LogicalKeyboardKey.f1) {
      _showHelp();
      return;
    }

    // Ctrl+Tab - 下一個標籤
    if (isCtrl && key == LogicalKeyboardKey.tab) {
      _nextTab();
      return;
    }

    // Ctrl+Shift+Tab - 上一個標籤
    if (isCtrl && isShift && key == LogicalKeyboardKey.tab) {
      _previousTab();
      return;
    }

    // Ctrl++ - 放大字型
    if (isCtrl && (key == LogicalKeyboardKey.equal || key == LogicalKeyboardKey.add)) {
      setState(() {
        if (_fontSize < 32) _fontSize += 1;
      });
      return;
    }

    // Ctrl+- - 縮小字型
    if (isCtrl && (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract)) {
      setState(() {
        if (_fontSize > 8) _fontSize -= 1;
      });
      return;
    }

    // Ctrl+0 - 重設字型大小
    if (isCtrl && key == LogicalKeyboardKey.digit0) {
      setState(() => _fontSize = 14.0);
      return;
    }
  }

  // 工作階段管理器
  void _showSessionsManager() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.dns, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('sessions'), style: const TextStyle(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 700,
            height: 480,
            child: Column(
              children: [
                // 搜尋
                TextField(
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: t('search'),
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                    prefixIcon: Icon(Icons.search, color: Colors.grey.shade500),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey.shade700),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.blue.shade400),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                // 連線列表 (2列網格)
                Expanded(
                  child: _connectionGroups.isEmpty
                      ? Center(
                          child: Text(
                            t('no_connections'),
                            style: TextStyle(color: Colors.white),
                          ),
                        )
                      : GridView.builder(
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            childAspectRatio: 2.8,
                          ),
                          itemCount: _connectionGroups.fold<int>(
                            0,
                            (sum, g) => sum + g.connections.length,
                          ),
                          itemBuilder: (context, index) {
                            int count = 0;
                            for (var group in _connectionGroups) {
                              if (index < count + group.connections.length) {
                                final conn = group.connections[index - count];
                                return _buildSessionItem(conn, group, setDialogState);
                              }
                              count += group.connections.length;
                            }
                            return const SizedBox();
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('close'), style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(context);
                _showAddConnectionDialog();
              },
              icon: const Icon(Icons.add, size: 18),
              label: Text(t('add_connection')),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSessionItem(Connection conn, ConnectionGroup group, StateSetter setDialogState) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade800),
      ),
      child: Row(
        children: [
          Icon(group.icon, color: group.color, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  conn.name,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500, fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${conn.username}@${conn.host}:${conn.port}',
                  style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(Icons.play_arrow, color: Colors.green.shade400, size: 20),
            onPressed: () {
              Navigator.pop(context);
              _connectTo(conn);
            },
            tooltip: t('connect'),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
          IconButton(
            icon: Icon(Icons.edit, color: Colors.grey.shade400, size: 18),
            onPressed: () => _editConnection(conn, group, setDialogState),
            tooltip: t('edit'),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
          IconButton(
            icon: Icon(Icons.delete, color: Colors.red.shade400, size: 18),
            onPressed: () => _deleteConnection(conn, group, setDialogState),
            tooltip: t('delete'),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
        ],
      ),
    );
  }

  // 側邊欄連線右鍵選單
  void _showConnectionContextMenu(BuildContext context, Offset position, Connection conn, ConnectionGroup group) {
    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(position.dx, position.dy, position.dx, position.dy),
      color: const Color(0xFF2A2A3E),
      items: [
        PopupMenuItem(
          value: 'connect',
          child: Row(
            children: [
              Icon(Icons.play_arrow, size: 18, color: Colors.green.shade400),
              const SizedBox(width: 8),
              Text(t('connect'), style: const TextStyle(color: Colors.white, fontSize: 13)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'edit',
          child: Row(
            children: [
              Icon(Icons.edit, size: 18, color: Colors.blue.shade400),
              const SizedBox(width: 8),
              Text(t('edit'), style: const TextStyle(color: Colors.white, fontSize: 13)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'duplicate',
          child: Row(
            children: [
              Icon(Icons.copy, size: 18, color: Colors.orange.shade400),
              const SizedBox(width: 8),
              Text(t('duplicate'), style: const TextStyle(color: Colors.white, fontSize: 13)),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'delete',
          child: Row(
            children: [
              Icon(Icons.delete, size: 18, color: Colors.red.shade400),
              const SizedBox(width: 8),
              Text(t('delete'), style: const TextStyle(color: Colors.white, fontSize: 13)),
            ],
          ),
        ),
      ],
    ).then((value) {
      if (value == null) return;
      switch (value) {
        case 'connect':
          _connectTo(conn);
          break;
        case 'edit':
          _showSidebarEditConnectionDialog(conn, group);
          break;
        case 'duplicate':
          _duplicateSidebarConnection(conn, group);
          break;
        case 'delete':
          _deleteSidebarConnection(conn, group);
          break;
      }
    });
  }

  // 側邊欄編輯連線對話框
  void _showSidebarEditConnectionDialog(Connection conn, ConnectionGroup group) {
    final nameController = TextEditingController(text: conn.name);
    final hostController = TextEditingController(text: conn.host);
    final portController = TextEditingController(text: conn.port.toString());
    final userController = TextEditingController(text: conn.username);
    final passwordController = TextEditingController(text: conn.password ?? '');
    String selectedType = conn.type;
    String? selectedKeyId = conn.sshKeyId;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Text(t('edit_connection'), style: const TextStyle(color: Colors.white)),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: t('name'),
                      labelStyle: TextStyle(color: Colors.grey.shade400),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: selectedType,
                    dropdownColor: const Color(0xFF3A3A4E),
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: t('type'),
                      labelStyle: TextStyle(color: Colors.grey.shade400),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    ),
                    items: ['SSH', 'MySQL', 'PostgreSQL', 'MongoDB', 'Redis', 'SFTP', 'Telnet'].map((type) => DropdownMenuItem(
                      value: type,
                      child: Text(type),
                    )).toList(),
                    onChanged: (value) => setDialogState(() => selectedType = value!),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: hostController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: t('host'),
                      labelStyle: TextStyle(color: Colors.grey.shade400),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: portController,
                    style: const TextStyle(color: Colors.white),
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: t('port'),
                      labelStyle: TextStyle(color: Colors.grey.shade400),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: userController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: t('username'),
                      labelStyle: TextStyle(color: Colors.grey.shade400),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: passwordController,
                    style: const TextStyle(color: Colors.white),
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: t('password'),
                      labelStyle: TextStyle(color: Colors.grey.shade400),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('cancel'), style: TextStyle(color: Colors.grey.shade400)),
            ),
            ElevatedButton(
              onPressed: () {
                // 建立新的連線物件取代舊的
                final newConn = Connection(
                  name: nameController.text,
                  host: hostController.text,
                  port: int.tryParse(portController.text) ?? conn.port,
                  username: userController.text,
                  password: passwordController.text.isEmpty ? null : passwordController.text,
                  sshKeyId: selectedKeyId,
                  type: selectedType,
                  serverId: conn.serverId,
                );
                setState(() {
                  final index = group.connections.indexOf(conn);
                  if (index != -1) {
                    group.connections[index] = newConn;
                  }
                });
                _saveConnections();
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(t('saved')), backgroundColor: Colors.green),
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
              ),
              child: Text(t('save')),
            ),
          ],
        ),
      ),
    );
  }

  // 側邊欄複製連線
  void _duplicateSidebarConnection(Connection conn, ConnectionGroup group) {
    final newConn = Connection(
      name: '${conn.name} (Copy)',
      type: conn.type,
      host: conn.host,
      port: conn.port,
      username: conn.username,
      password: conn.password,
      sshKeyId: conn.sshKeyId,
    );
    setState(() {
      group.connections.add(newConn);
    });
    _saveConnections();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(t('saved')), backgroundColor: Colors.green),
    );
  }

  // 側邊欄刪除連線
  void _deleteSidebarConnection(Connection conn, ConnectionGroup group) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Text(t('delete'), style: const TextStyle(color: Colors.white)),
        content: Text(
          '${t("confirm_delete")} "${conn.name}"?',
          style: const TextStyle(color: Colors.white),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('cancel'), style: TextStyle(color: Colors.grey.shade400)),
          ),
          ElevatedButton(
            onPressed: () {
              setState(() {
                group.connections.remove(conn);
              });
              _saveConnections();
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(t('deleted')), backgroundColor: Colors.green),
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade600,
              foregroundColor: Colors.white,
            ),
            child: Text(t('delete')),
          ),
        ],
      ),
    );
  }

  void _editConnection(Connection conn, ConnectionGroup group, StateSetter setDialogState) {
    final nameController = TextEditingController(text: conn.name);
    final hostController = TextEditingController(text: conn.host);
    final portController = TextEditingController(text: conn.port.toString());
    final userController = TextEditingController(text: conn.username);
    final passwordController = TextEditingController(text: conn.password ?? '');
    String selectedType = conn.type;
    String? selectedSshKeyId = conn.sshKeyId;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setEditState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Text(t('edit_connection'), style: const TextStyle(color: Colors.white)),
          content: SizedBox(
            width: 450,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                // 連線類型
                DropdownButtonFormField<String>(
                  value: selectedType,
                  dropdownColor: const Color(0xFF3A3A4E),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: t('connection_type'),
                    labelStyle: TextStyle(color: Colors.white),
                  ),
                  items: ['SSH', 'MySQL', 'PostgreSQL', 'MongoDB', 'Redis', 'SFTP', 'Telnet']
                      .map((type) => DropdownMenuItem(
                            value: type,
                            child: Row(
                              children: [
                                Icon(
                                  type == 'SSH' ? Icons.terminal :
                                  type == 'MySQL' || type == 'PostgreSQL' ? Icons.storage :
                                  type == 'MongoDB' ? Icons.cloud :
                                  type == 'Redis' ? Icons.memory :
                                  type == 'SFTP' ? Icons.folder :
                                  Icons.computer,
                                  color: Colors.blue.shade400,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Text(type),
                              ],
                            ),
                          ))
                      .toList(),
                  onChanged: (value) => setEditState(() => selectedType = value ?? 'SSH'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: t('name'),
                    labelStyle: TextStyle(color: Colors.white),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: hostController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: t('host'),
                    labelStyle: TextStyle(color: Colors.white),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: portController,
                  style: const TextStyle(color: Colors.white),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: t('port'),
                    labelStyle: TextStyle(color: Colors.white),
                    hintText: selectedType == 'SSH' ? '22' :
                              selectedType == 'MySQL' ? '3306' :
                              selectedType == 'PostgreSQL' ? '5432' :
                              selectedType == 'MongoDB' ? '27017' :
                              selectedType == 'Redis' ? '6379' : '22',
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: userController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: t('username'),
                    labelStyle: TextStyle(color: Colors.white),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: passwordController,
                  style: const TextStyle(color: Colors.white),
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: t('password'),
                    labelStyle: TextStyle(color: Colors.white),
                  ),
                ),
                // SSH Key Selection (僅在 SSH 連線時顯示)
                if (selectedType == 'SSH') ...[
                  const SizedBox(height: 12),
                  FutureBuilder<List<Map<String, dynamic>>>(
                    future: _loadSSHKeysList(),
                    builder: (context, snapshot) {
                      final keys = snapshot.data ?? [];
                      // 驗證 selectedSshKeyId 是否存在於 keys 中
                      final validKeyIds = keys.map((k) => k['id']?.toString()).whereType<String>().toList();
                      debugPrint('[EditConn] SSH Keys loaded: ${keys.length}, selectedSshKeyId=$selectedSshKeyId (type: ${selectedSshKeyId.runtimeType})');
                      debugPrint('[EditConn] Valid key IDs: $validKeyIds');
                      debugPrint('[EditConn] conn.sshKeyId original: ${conn.sshKeyId} (type: ${conn.sshKeyId.runtimeType})');

                      // 不要自動重設 - 讓使用者手動選擇
                      // 如果 selectedSshKeyId 不在列表中但不為 null，顯示警告但不重設

                      return DropdownButtonFormField<String>(
                        value: (selectedSshKeyId != null && validKeyIds.contains(selectedSshKeyId))
                            ? selectedSshKeyId
                            : null,
                        dropdownColor: const Color(0xFF3A3A4E),
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: 'SSH 金鑰',
                          labelStyle: TextStyle(color: Colors.white),
                          suffixIcon: selectedSshKeyId != null
                              ? Icon(Icons.vpn_key, color: Colors.green.shade400, size: 20)
                              : null,
                        ),
                        items: [
                          const DropdownMenuItem<String>(
                            value: null,
                            child: Text('無 (使用密碼)', style: TextStyle(color: Colors.grey)),
                          ),
                          ...keys.map((key) => DropdownMenuItem<String>(
                            value: key['id']?.toString() ?? key['name'] as String,
                            child: Row(
                              children: [
                                Icon(Icons.vpn_key, size: 16, color: Colors.blue.shade400),
                                const SizedBox(width: 8),
                                Expanded(child: Text(key['name'] as String? ?? '未命名')),
                                if (key['hasPassphrase'] == true) ...[
                                  const SizedBox(width: 8),
                                  Icon(Icons.lock, size: 12, color: Colors.orange.shade400),
                                ],
                              ],
                            ),
                          )),
                        ],
                        onChanged: (value) {
                          debugPrint('[EditConn] SSH Key changed to: $value');
                          setEditState(() => selectedSshKeyId = value);
                        },
                      );
                    },
                  ),
                ],
              ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: () {
                final idx = group.connections.indexOf(conn);
                if (idx >= 0) {
                  setState(() {
                    group.connections[idx] = Connection(
                      name: nameController.text,
                      host: hostController.text,
                      port: int.tryParse(portController.text) ?? 22,
                      username: userController.text,
                      password: passwordController.text.isEmpty ? null : passwordController.text,
                      sshKeyId: selectedSshKeyId,
                      type: selectedType,
                      serverId: conn.serverId,  // 保留原本的 serverId
                    );
                  });
                  _saveConnections();
                  setDialogState(() {});
                }
                Navigator.pop(ctx);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
              ),
              child: Text(t('save'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _deleteConnection(Connection conn, ConnectionGroup group, StateSetter setDialogState) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Text(t('delete_connection'), style: const TextStyle(color: Colors.white)),
        content: Text(
          '${t('confirm_delete')} "${conn.name}"?',
          style: TextStyle(color: Colors.white),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton(
            onPressed: () async {
              // 記錄刪除的連線 key (即使伺服器刪除失敗也不會再顯示)
              // 確保 port 是字串格式以保持一致性
              final connKey = '${conn.name}:${conn.host}:${conn.port.toString()}';
              _deletedConnectionKeys.add(connKey);
              await _saveDeletedConnectionKeys();
              debugPrint('[Delete] 已記錄刪除: $connKey, 目前已刪除列表: $_deletedConnectionKeys');

              // 從伺服器刪除
              debugPrint('[Delete] 刪除連線: ${conn.name}, serverId: ${conn.serverId}');
              if (conn.serverId != null) {
                final syncService = SyncService();
                final success = await syncService.deleteConnection(conn.serverId!);
                debugPrint('[Delete] 伺服器刪除結果: $success');
                if (!success) {
                  debugPrint('[Delete] 伺服器刪除失敗，但本地已標記為刪除');
                }
              } else {
                debugPrint('[Delete] 警告: serverId 是 null，無法從伺服器刪除');
              }
              setState(() {
                group.connections.remove(conn);
              });
              await _saveConnectionsToLocal();
              setDialogState(() {});
              Navigator.pop(ctx);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: Text(t('delete'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // Handle shortcut keys, returns true if the shortcut was handled
  bool _handleShortcutKey(KeyDownEvent event) {
    final key = event.logicalKey;

    // Handle Ctrl key combinations (shortcuts)
    if (HardwareKeyboard.instance.isControlPressed) {
      // Ctrl+Shift+A - Toggle AI Panel
      if (HardwareKeyboard.instance.isShiftPressed && key == LogicalKeyboardKey.keyA) {
        setState(() => _showAIPanel = !_showAIPanel);
        return true;
      }
      // Ctrl+Plus - Zoom In
      if (key == LogicalKeyboardKey.equal || key == LogicalKeyboardKey.add) {
        _zoomIn();
        return true;
      }
      // Ctrl+Minus - Zoom Out
      if (key == LogicalKeyboardKey.minus) {
        _zoomOut();
        return true;
      }
      // Ctrl+0 - Reset Zoom
      if (key == LogicalKeyboardKey.digit0) {
        _resetZoom();
        return true;
      }
      // Ctrl+L - Clear screen
      if (key == LogicalKeyboardKey.keyL) {
        _clearTerminal();
        return true;
      }
    }

    // Let terminal handle all other keys
    return false;
  }

  void _onTerminalSelectionEnd() {
    if (!_copyOnSelect) return;

    // 使用延遲確保選取完成
    Future.delayed(const Duration(milliseconds: 50), () {
      final selection = _terminalController.selection;
      if (selection != null) {
        final selectedText = _terminal.buffer.getText(selection);
        if (selectedText.isNotEmpty) {
          Clipboard.setData(ClipboardData(text: selectedText));
          _showCopyNotification();
        }
      }
    });
  }

  Widget _buildFullscreenTerminal() {
    return Column(
      children: [
        // Tab Bar (全螢幕也顯示)
        Container(
          height: 36,
          color: const Color(0xFF1E1E2E),
          child: Row(
            children: [
              // Terminal Tabs + Add Button (一起滾動)
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      // Terminal Tabs
                      for (int index = 0; index < _terminalTabs.length; index++)
                        _buildTerminalTabItem(
                          _terminalTabs[index],
                          index,
                          index == _activeTerminalTabIndex,
                        ),
                      // Add Tab Button (緊跟在最後一個 tab 後面)
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        child: InkWell(
                          onTap: _addTab,
                          borderRadius: BorderRadius.circular(4),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            child: Icon(
                              Icons.add,
                              size: 16,
                              color: Colors.grey.shade400,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Exit Fullscreen Button
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => setState(() => _isFullscreen = false),
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Row(
                      children: [
                        Icon(Icons.fullscreen_exit, size: 16, color: Colors.grey.shade400),
                        const SizedBox(width: 4),
                        Text('ESC', style: TextStyle(color: Colors.grey.shade400, fontSize: 11)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
        // Terminal Area with AI panel (position depends on _aiPanelPosition)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: _buildTerminalWithAIPanel(),
          ),
        ),
      ],
    );
  }

  // 建構終端機視圖 (不含 AI 面板)
  Widget _buildTerminalView() {
    return RepaintBoundary(
      child: ClipRect(
        child: Listener(
        onPointerSignal: (event) {
          // Ctrl + 滾輪縮放
          if (event is PointerScrollEvent && HardwareKeyboard.instance.isControlPressed) {
            if (event.scrollDelta.dy < 0) {
              _zoomIn();
            } else if (event.scrollDelta.dy > 0) {
              _zoomOut();
            }
          }
        },
        child: Stack(
          children: [
            // Terminal 底層
            Listener(
              onPointerUp: (_) {
                Future.delayed(const Duration(milliseconds: 50), () {
                  _onTerminalSelectionEnd();
                });
              },
              child: Focus(
                onKeyEvent: (node, event) {
                  // 只攔截 Alt 快捷鍵，Ctrl 完全不攔截（讓 screen/nano/vim 等程式正常運作）
                  if (event is KeyDownEvent) {
                    final isAlt = HardwareKeyboard.instance.isAltPressed;
                    final isShift = HardwareKeyboard.instance.isShiftPressed;
                    final key = event.logicalKey;

                    // 檢查是否為字母鍵 (A-Z) 或數字鍵 (1-9)
                    final isLetterKey = key.keyId >= LogicalKeyboardKey.keyA.keyId &&
                                        key.keyId <= LogicalKeyboardKey.keyZ.keyId;
                    final isNumberKey = key.keyId >= LogicalKeyboardKey.digit1.keyId &&
                                        key.keyId <= LogicalKeyboardKey.digit9.keyId;

                    // 只攔截 Alt 組合鍵，讓 _globalKeyHandler 處理
                    if (isAlt && (isLetterKey || isNumberKey)) {
                      return KeyEventResult.handled;
                    }
                    // Alt+Shift 組合鍵
                    if (isAlt && isShift && isLetterKey) {
                      return KeyEventResult.handled;
                    }
                  }
                  return KeyEventResult.ignored;
                },
                child: TerminalView(
                  _terminal,
                  key: ValueKey('terminal_${_activeTerminalTabIndex}_${_terminalTabs.isNotEmpty ? _terminalTabs[_activeTerminalTabIndex].id : "default"}'),
                  controller: _terminalController,
                  focusNode: _terminalFocusNode,
                  autofocus: true,
                  readOnly: false,
                  hardwareKeyboardOnly: false,
                  theme: _themes[_currentTheme] ?? _themes['Dracula']!,
                  textStyle: TerminalStyle(
                    fontFamily: _currentFont,
                    fontSize: _fontSize,
                  ),
                  onSecondaryTapDown: (_, __) => _pasteFromClipboard(),
                  onKeyEvent: _handleTerminalKeyEvent,
                ),
              ),
            ),
            // 終端機指令搜尋 Overlay
            if (_showTerminalCommandSearch)
              _buildTerminalCommandSearchOverlay(),
            // IME 中文輸入 Overlay (Alt+I 開啟)
            if (_showImeInput)
              _buildImeInputOverlay(),
          ],
        ),
      ),
      ),
    );
  }

  // 根據 AI 面板位置建構佈局
  Widget _buildTerminalWithAIPanel() {
    final showAI = _terminalTabs.isNotEmpty && _terminalTabs[_activeTerminalTabIndex].showAIMode;
    final terminalWidget = Expanded(child: _buildTerminalView());
    debugPrint('[AI Panel Layout] showAI=$showAI, position=$_aiPanelPosition');

    // 如果 AI 模式關閉，只顯示終端機
    if (!showAI) {
      return _buildTerminalView();
    }

    // 浮動視窗模式 - 終端機全螢幕，AI 面板另開 overlay
    if (_aiPanelPosition == 'window') {
      return Stack(
        children: [
          _buildTerminalView(),
          // 浮動 AI 視窗
          Positioned(
            right: 20,
            bottom: 20,
            width: _aiPanelWidth,
            height: _aiPanelHeight + 100,
            child: Material(
              elevation: 8,
              borderRadius: BorderRadius.circular(12),
              color: const Color(0xFF1E1E2E),
              child: Column(
                children: [
                  // 標題列 (可拖動調整位置)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade800,
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(12),
                        topRight: Radius.circular(12),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.smart_toy, size: 16, color: Colors.blue.shade400),
                        const SizedBox(width: 8),
                        const Text('AI 助手', style: TextStyle(color: Colors.white, fontSize: 13)),
                        const Spacer(),
                        // 位置切換按鈕
                        IconButton(
                          icon: const Icon(Icons.swap_horiz, size: 16, color: Colors.white70),
                          onPressed: _cycleAIPanelPosition,
                          tooltip: '切換位置: ${_getAIPanelPositionLabel()}',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 16, color: Colors.white70),
                          onPressed: () {
                            setState(() {
                              _terminalTabs[_activeTerminalTabIndex].showAIMode = false;
                            });
                          },
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                        ),
                      ],
                    ),
                  ),
                  Expanded(child: _buildCLIStyleAIBar()),
                ],
              ),
            ),
          ),
        ],
      );
    }

    // 上下分割模式 (像 VSCode 的 panel)
    if (_aiPanelPosition == 'top' || _aiPanelPosition == 'bottom') {
      final aiPanel = Container(
        height: _aiPanelHeight,
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E2E),
          border: Border(
            top: _aiPanelPosition == 'bottom' ? BorderSide(color: Colors.blue.shade700, width: 2) : BorderSide.none,
            bottom: _aiPanelPosition == 'top' ? BorderSide(color: Colors.blue.shade700, width: 2) : BorderSide.none,
          ),
        ),
        child: _buildFullAIPanel(isHorizontal: true),
      );

      return Column(
        children: _aiPanelPosition == 'top'
            ? [aiPanel, terminalWidget]
            : [terminalWidget, aiPanel],
      );
    }

    // 左右分割模式 (像 VSCode 的 sidebar)
    if (_aiPanelPosition == 'left' || _aiPanelPosition == 'right') {
      final aiPanel = Container(
        width: _aiPanelWidth,
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E2E),
          border: Border(
            left: _aiPanelPosition == 'right' ? BorderSide(color: Colors.blue.shade700, width: 2) : BorderSide.none,
            right: _aiPanelPosition == 'left' ? BorderSide(color: Colors.blue.shade700, width: 2) : BorderSide.none,
          ),
        ),
        child: _buildFullAIPanel(isHorizontal: false),
      );

      return Row(
        children: _aiPanelPosition == 'left'
            ? [aiPanel, terminalWidget]
            : [terminalWidget, aiPanel],
      );
    }

    // 預設底部
    return Column(
      children: [
        terminalWidget,
        Container(
          height: _aiPanelHeight,
          decoration: BoxDecoration(
            color: const Color(0xFF1E1E2E),
            border: Border(top: BorderSide(color: Colors.blue.shade700, width: 2)),
          ),
          child: _buildFullAIPanel(isHorizontal: true),
        ),
      ],
    );
  }

  // 完整 AI 面板 (支援水平和垂直佈局)
  Widget _buildFullAIPanel({required bool isHorizontal}) {
    if (_terminalTabs.isEmpty) return const SizedBox();
    final currentTab = _terminalTabs[_activeTerminalTabIndex];

    // 權限圖示和顏色
    IconData permissionIcon;
    Color permissionColor;
    String permissionLabel;
    switch (_aiPermissionLevel) {
      case 'none':
        permissionIcon = Icons.block;
        permissionColor = Colors.red;
        permissionLabel = '禁用';
        break;
      case 'readonly':
        permissionIcon = Icons.visibility;
        permissionColor = Colors.orange;
        permissionLabel = '唯讀';
        break;
      case 'approval':
        permissionIcon = Icons.check_circle_outline;
        permissionColor = Colors.yellow;
        permissionLabel = '需確認';
        break;
      case 'full':
        permissionIcon = Icons.flash_on;
        permissionColor = Colors.green;
        permissionLabel = '完整';
        break;
      default:
        permissionIcon = Icons.check_circle_outline;
        permissionColor = Colors.yellow;
        permissionLabel = '需確認';
    }

    // 標題列 - 根據水平/垂直模式調整顯示
    final isCompactMode = !isHorizontal; // 左右模式使用精簡版

    Widget headerBar = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.grey.shade900,
        border: Border(bottom: BorderSide(color: Colors.grey.shade800)),
      ),
      child: Row(
        children: [
          Icon(Icons.smart_toy, size: 18, color: Colors.blue.shade400),
          const SizedBox(width: 6),
          // 模型選擇下拉選單
          Flexible(
            child: PopupMenuButton<String>(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.blue.shade900,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        isCompactMode ? _aiService.modelName.split(' ').last : _aiService.modelName,
                        style: TextStyle(color: Colors.blue.shade300, fontSize: 13, fontWeight: FontWeight.w500),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Icon(Icons.arrow_drop_down, size: 18, color: Colors.blue.shade300),
                  ],
                ),
              ),
              onSelected: (model) {
                _aiService.setModel(model);
                setState(() {});
              },
              itemBuilder: (context) => [
                PopupMenuItem(value: 'claude-3-5-sonnet-20241022', child: Text('Claude 3.5 Sonnet', style: TextStyle(fontSize: 15))),
                PopupMenuItem(value: 'claude-3-opus-20240229', child: Text('Claude 3 Opus', style: TextStyle(fontSize: 15))),
                PopupMenuItem(value: 'gpt-4o', child: Text('GPT-4o', style: TextStyle(fontSize: 15))),
                PopupMenuItem(value: 'gpt-4o-mini', child: Text('GPT-4o Mini', style: TextStyle(fontSize: 15))),
                PopupMenuItem(value: 'llama3.2', child: Text('Llama 3.2', style: TextStyle(fontSize: 15))),
              ],
            ),
          ),
          if (currentTab.aiProcessing) ...[
            const SizedBox(width: 6),
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.blue.shade400)),
          ],
          const Spacer(),
          // 權限選擇下拉選單 - 精簡模式只顯示圖示
          PopupMenuButton<String>(
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: isCompactMode ? 6 : 10, vertical: 4),
              decoration: BoxDecoration(
                color: permissionColor.withOpacity(0.2),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(permissionIcon, size: 16, color: permissionColor),
                  if (!isCompactMode) ...[
                    const SizedBox(width: 6),
                    Text(permissionLabel, style: TextStyle(color: permissionColor, fontSize: 14, fontWeight: FontWeight.w500)),
                  ],
                  Icon(Icons.arrow_drop_down, size: 18, color: permissionColor),
                ],
              ),
            ),
            tooltip: isCompactMode ? permissionLabel : null,
            onSelected: (level) {
              setState(() => _aiPermissionLevel = level);
              _saveSettings();
            },
            itemBuilder: (context) => [
              PopupMenuItem(value: 'none', child: Row(children: [
                Icon(Icons.block, size: 18, color: Colors.red),
                const SizedBox(width: 10),
                Text('禁用', style: TextStyle(fontSize: 15)),
              ])),
              PopupMenuItem(value: 'readonly', child: Row(children: [
                Icon(Icons.visibility, size: 18, color: Colors.orange),
                const SizedBox(width: 10),
                Text('唯讀', style: TextStyle(fontSize: 15)),
              ])),
              PopupMenuItem(value: 'approval', child: Row(children: [
                Icon(Icons.check_circle_outline, size: 18, color: Colors.yellow),
                const SizedBox(width: 10),
                Text('需確認', style: TextStyle(fontSize: 15)),
              ])),
              PopupMenuItem(value: 'full', child: Row(children: [
                Icon(Icons.flash_on, size: 18, color: Colors.green),
                const SizedBox(width: 10),
                Text('完整權限', style: TextStyle(fontSize: 15)),
              ])),
            ],
          ),
          const SizedBox(width: 4),
          // 位置切換
          PopupMenuButton<String>(
            child: Icon(Icons.dashboard_customize, size: 18, color: Colors.grey.shade400),
            tooltip: '面板位置',
            onSelected: (pos) {
              setState(() => _aiPanelPosition = pos);
              _saveAIPanelSettings();
            },
            itemBuilder: (context) => [
              PopupMenuItem(value: 'bottom', child: Text('下方', style: TextStyle(fontSize: 14))),
              PopupMenuItem(value: 'top', child: Text('上方', style: TextStyle(fontSize: 14))),
              PopupMenuItem(value: 'right', child: Text('右側', style: TextStyle(fontSize: 14))),
              PopupMenuItem(value: 'left', child: Text('左側', style: TextStyle(fontSize: 14))),
              PopupMenuItem(value: 'window', child: Text('浮動視窗', style: TextStyle(fontSize: 14))),
            ],
          ),
          const SizedBox(width: 2),
          // 關閉
          IconButton(
            icon: Icon(Icons.close, size: 18, color: Colors.grey.shade400),
            tooltip: '關閉',
            onPressed: () => setState(() {
              currentTab.aiProcessing = false;
              currentTab.pendingCommand = null;
              currentTab.showAIMode = false;
            }),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
          ),
        ],
      ),
    );

    // 訊息區域 - 使用 SelectionArea 允許跨訊息選取
    Widget messageArea = Expanded(
      child: currentTab.aiMessages.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.chat_bubble_outline, size: 40, color: Colors.grey.shade700),
                  const SizedBox(height: 12),
                  Text('輸入指令開始對話', style: TextStyle(color: Colors.grey.shade500, fontSize: 13)),
                  const SizedBox(height: 4),
                  Text('例如: 列出目前目錄的檔案', style: TextStyle(color: Colors.grey.shade600, fontSize: 11)),
                ],
              ),
            )
          : SelectionArea(
              child: ListView.builder(
                controller: currentTab.aiScrollController,
                padding: const EdgeInsets.all(12),
                itemCount: currentTab.aiMessages.length,
                itemBuilder: (context, index) {
                  final msg = currentTab.aiMessages[index];
                  return _buildAIMessageBubble(msg, currentTab);
                },
              ),
            ),
    );

    // 輸入區域
    Widget inputArea = Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.grey.shade900.withOpacity(0.5),
        border: Border(top: BorderSide(color: Colors.grey.shade800)),
      ),
      child: Row(
        children: [
          Expanded(
            child: RawKeyboardListener(
              focusNode: FocusNode(),
              onKey: (event) {
                if (event is RawKeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.enter &&
                    !HardwareKeyboard.instance.isShiftPressed) {
                  _sendAICommandToTerminal(currentTab);
                }
              },
              child: TextField(
                controller: currentTab.aiInputController,
                focusNode: currentTab.aiInputFocusNode,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                maxLines: 3,
                minLines: 1,
                textInputAction: TextInputAction.send,
                decoration: InputDecoration(
                  hintText: '輸入指令給 AI... (Enter 發送, Shift+Enter 換行)',
                  hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                  filled: true,
                  fillColor: Colors.black.withOpacity(0.4),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            decoration: BoxDecoration(
              color: currentTab.aiProcessing ? Colors.red.shade700 : Colors.blue.shade700,
              borderRadius: BorderRadius.circular(8),
            ),
            child: IconButton(
              icon: Icon(
                currentTab.aiProcessing ? Icons.stop : Icons.send,
                size: 20,
                color: Colors.white,
              ),
              tooltip: currentTab.aiProcessing ? '停止' : '發送',
              onPressed: currentTab.aiProcessing ? _stopAIProcessing : () => _sendAICommandToTerminal(currentTab),
              padding: const EdgeInsets.all(8),
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
            ),
          ),
        ],
      ),
    );

    return Column(
      children: [
        headerBar,
        messageArea,
        inputArea,
      ],
    );
  }

  // 垂直佈局的 AI 面板 (用於左右模式) - 保留向下兼容
  Widget _buildVerticalAIPanel() {
    return _buildFullAIPanel(isHorizontal: false);
  }

  // Claude Code 風格的 AI 輸入列
  Widget _buildCLIStyleAIBar() {
    if (_terminalTabs.isEmpty) return const SizedBox();
    final currentTab = _terminalTabs[_activeTerminalTabIndex];

    // 如果有待確認的指令，顯示確認執行介面
    if (currentTab.pendingCommand != null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E2E),
          border: Border(top: BorderSide(color: Colors.green.shade700, width: 2)),
        ),
        child: Row(
          children: [
            // 待確認指示
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.orange.shade700,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.warning_amber, size: 12, color: Colors.white),
                  const SizedBox(width: 4),
                  Text(
                    '待確認',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            // 待確認的指令
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  currentTab.pendingCommand!,
                  style: TextStyle(
                    color: Colors.green.shade400,
                    fontSize: 13,
                    fontFamily: _currentFont,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 8),
            // 執行按鈕
            ElevatedButton.icon(
              onPressed: () => _confirmAgentCommand(),
              icon: const Icon(Icons.play_arrow, size: 16, color: Colors.white),
              label: const Text('執行', style: TextStyle(color: Colors.white, fontSize: 12)),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green.shade600,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: Size.zero,
              ),
            ),
            const SizedBox(width: 8),
            // 取消按鈕
            ElevatedButton.icon(
              onPressed: () => _cancelAgentCommand(currentTab),
              icon: const Icon(Icons.close, size: 16, color: Colors.white),
              label: const Text('取消', style: TextStyle(color: Colors.white, fontSize: 12)),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade600,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: Size.zero,
              ),
            ),
          ],
        ),
      );
    }

    // 根據位置決定邊框方向
    Border panelBorder;
    switch (_aiPanelPosition) {
      case 'top':
        panelBorder = Border(bottom: BorderSide(color: Colors.grey.shade800));
        break;
      case 'left':
        panelBorder = Border(right: BorderSide(color: Colors.grey.shade800));
        break;
      case 'right':
        panelBorder = Border(left: BorderSide(color: Colors.grey.shade800));
        break;
      default: // bottom, window
        panelBorder = Border(top: BorderSide(color: Colors.grey.shade800));
    }

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        border: panelBorder,
      ),
      child: Row(
        children: [
          // 當前 AI 模型名稱（可下拉選擇）
          PopupMenuButton<String>(
            offset: const Offset(0, -200),
            onSelected: (model) async {
              await _aiService.setModel(model);
              setState(() {});
            },
            itemBuilder: (context) {
              return [
                // Llama 系列
                'llama3.3',
                'llama3.2',
                'llama3.1',
                'llama3',
                // Mistral 系列
                'mistral',
                'mistral-nemo',
                'mixtral',
                // 程式碼模型
                'codellama',
                'codegemma',
                'starcoder2',
                // DeepSeek 系列
                'deepseek-coder',
                'deepseek-coder-v2',
                // Qwen 系列
                'qwen2.5',
                'qwen2.5-coder',
                'qwq',
                // Gemma 系列
                'gemma2',
                'gemma',
                // Phi 系列
                'phi3',
                'phi3.5',
                // 其他
                'command-r',
                'yi',
                'solar',
                'openchat',
                'neural-chat',
                'dolphin-mixtral',
                'nous-hermes2',
              ].map((model) => PopupMenuItem<String>(
                value: model,
                child: Row(
                  children: [
                    Icon(
                      model == _aiService.modelName ? Icons.check : null,
                      size: 16,
                      color: Colors.green,
                    ),
                    const SizedBox(width: 8),
                    Text(model),
                  ],
                ),
              )).toList();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.purple.shade700.withOpacity(0.3),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: Colors.purple.shade600,
                  width: 0.5,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _aiService.modelName,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.arrow_drop_down, size: 16, color: Colors.white70),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          // 當前 AI 權限模式（可下拉選擇）
          PopupMenuButton<String>(
            offset: const Offset(0, -220),
            onSelected: (level) async {
              setState(() {
                _aiPermissionLevel = level;
              });
              // 保存到本地
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('ai_permission_level', level);
            },
            itemBuilder: (context) {
              final options = [
                {'value': 'full', 'label': '自動執行', 'desc': 'AI 指令自動執行', 'color': Colors.green},
                {'value': 'approval', 'label': '需確認', 'desc': '執行前需確認', 'color': Colors.orange},
                {'value': 'readonly', 'label': '唯讀', 'desc': '只能查詢', 'color': Colors.blue},
                {'value': 'none', 'label': '停用', 'desc': 'AI 功能停用', 'color': Colors.red},
              ];
              return options.map((opt) => PopupMenuItem<String>(
                value: opt['value'] as String,
                child: Row(
                  children: [
                    Icon(
                      opt['value'] == _aiPermissionLevel ? Icons.check : null,
                      size: 16,
                      color: opt['color'] as Color,
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(opt['label'] as String, style: TextStyle(fontWeight: FontWeight.w500)),
                        Text(opt['desc'] as String, style: TextStyle(fontSize: 11, color: Colors.grey)),
                      ],
                    ),
                  ],
                ),
              )).toList();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: _aiPermissionLevel == 'full'
                    ? Colors.green.shade700.withOpacity(0.3)
                    : _aiPermissionLevel == 'approval'
                        ? Colors.orange.shade700.withOpacity(0.3)
                        : _aiPermissionLevel == 'readonly'
                            ? Colors.blue.shade700.withOpacity(0.3)
                            : Colors.red.shade700.withOpacity(0.3),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: _aiPermissionLevel == 'full'
                      ? Colors.green.shade600
                      : _aiPermissionLevel == 'approval'
                          ? Colors.orange.shade600
                          : _aiPermissionLevel == 'readonly'
                              ? Colors.blue.shade600
                              : Colors.red.shade600,
                  width: 0.5,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _aiPermissionLevel == 'full'
                        ? '自動執行'
                        : _aiPermissionLevel == 'approval'
                            ? '需確認'
                            : _aiPermissionLevel == 'readonly'
                                ? '唯讀'
                                : '停用',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.arrow_drop_down, size: 14, color: Colors.white70),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          // 狀態訊息 (如果有的話)
          if (currentTab.currentAgentStep.isNotEmpty) ...[
            Expanded(
              child: Text(
                currentTab.currentAgentStep,
                style: TextStyle(
                  color: currentTab.currentAgentStep.startsWith('✓')
                      ? Colors.green.shade400
                      : currentTab.currentAgentStep.startsWith('✗')
                          ? Colors.red.shade400
                          : Colors.cyan.shade400,
                  fontSize: 13,
                  fontFamily: _currentFont,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ] else ...[
            // 輸入框
            Expanded(
              child: TextField(
                controller: currentTab.aiInputController,
                focusNode: currentTab.aiInputFocusNode,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontFamily: _currentFont,
                ),
                decoration: InputDecoration(
                  hintText: '輸入指令或問題...',
                  hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 14),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
                onSubmitted: (_) {
                  _sendAICommandToTerminal(currentTab);
                  // 保持焦點在輸入框
                  Future.microtask(() => currentTab.aiInputFocusNode.requestFocus());
                },
              ),
            ),
          ],
          // 發送/停止按鈕
          if (currentTab.aiProcessing)
            IconButton(
              icon: Icon(
                Icons.stop_circle,
                size: 20,
                color: Colors.red.shade400,
              ),
              tooltip: '停止 AI',
              onPressed: () {
                setState(() {
                  currentTab.aiProcessing = false;
                  currentTab.currentAgentStep = '已停止';
                  currentTab.pendingCommand = null;  // 清除待確認指令
                  currentTab.currentAgentTask = null;
                  currentTab.agentHistory = [];
                });
              },
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            )
          else
            IconButton(
              icon: Icon(
                Icons.send,
                size: 18,
                color: Colors.white,
              ),
              tooltip: '發送',
              onPressed: () => _sendAICommandToTerminal(currentTab),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
          // 刷新/重置按鈕
          IconButton(
            icon: Icon(
              Icons.refresh,
              size: 16,
              color: Colors.grey.shade400,
            ),
            tooltip: '重置 AI 狀態',
            onPressed: () {
              setState(() {
                currentTab.aiProcessing = false;
                currentTab.currentAgentStep = '';
                currentTab.currentAgentTask = null;
                currentTab.agentHistory = [];
                currentTab.pendingCommand = null;
                currentTab.aiInputController.clear();
              });
              // 顯示提示
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('AI 狀態已重置'),
                  duration: Duration(seconds: 1),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
          // AI 面板位置切換
          PopupMenuButton<String>(
            icon: Icon(Icons.dashboard_customize, size: 16, color: Colors.grey.shade500),
            tooltip: '面板位置: ${_getAIPanelPositionLabel()}',
            onSelected: (pos) {
              debugPrint('[AI Panel] Position selected: $pos');
              setState(() => _aiPanelPosition = pos);
              _saveAIPanelSettings();
            },
            itemBuilder: (context) => [
              PopupMenuItem(value: 'bottom', child: Row(children: [
                Icon(_aiPanelPosition == 'bottom' ? Icons.check : null, size: 16, color: Colors.green),
                const SizedBox(width: 8),
                const Text('下方'),
              ])),
              PopupMenuItem(value: 'top', child: Row(children: [
                Icon(_aiPanelPosition == 'top' ? Icons.check : null, size: 16, color: Colors.green),
                const SizedBox(width: 8),
                const Text('上方'),
              ])),
              PopupMenuItem(value: 'right', child: Row(children: [
                Icon(_aiPanelPosition == 'right' ? Icons.check : null, size: 16, color: Colors.green),
                const SizedBox(width: 8),
                const Text('右側'),
              ])),
              PopupMenuItem(value: 'left', child: Row(children: [
                Icon(_aiPanelPosition == 'left' ? Icons.check : null, size: 16, color: Colors.green),
                const SizedBox(width: 8),
                const Text('左側'),
              ])),
              PopupMenuItem(value: 'window', child: Row(children: [
                Icon(_aiPanelPosition == 'window' ? Icons.check : null, size: 16, color: Colors.green),
                const SizedBox(width: 8),
                const Text('浮動視窗'),
              ])),
            ],
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
          // 關閉 AI 模式
          IconButton(
            icon: Icon(Icons.close, size: 16, color: Colors.grey.shade500),
            tooltip: '關閉 AI 模式 (Alt+X)',
            onPressed: () {
              setState(() {
                _aiProcessing = false; // 同時停止處理
                currentTab.pendingCommand = null;  // 清除待確認指令
                currentTab.showAIMode = false;
              });
            },
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
        ],
      ),
    );
  }

  // 停止 AI 處理
  void _stopAIProcessing() {
    if (_terminalTabs.isEmpty) return;
    final currentTab = _terminalTabs[_activeTerminalTabIndex];
    setState(() {
      currentTab.aiProcessing = false;
      currentTab.currentAgentStep = '已停止';
      currentTab.pendingCommand = null;
      currentTab.currentAgentTask = null;
      // 清除 agent 歷史以防止卡住
      currentTab.agentHistory.clear();
      // 加入停止訊息到對話框
      currentTab.aiMessages.add(AIMessage(
        isUser: false,
        content: '⏹ 已停止處理',
        agentTool: 'stop',
      ));
    });
    // 記錄停止事件
    _saveAILog(type: 'stop', content: '用戶停止處理');
    debugPrint('[AI] Processing stopped by user');
  }

  // 發送 AI 指令並直接輸出到終端
  Future<void> _sendAICommandToTerminal(TerminalTab tab) async {
    debugPrint('[AI Debug] _sendAICommandToTerminal called');
    final text = tab.aiInputController.text.trim();
    debugPrint('[AI Debug] Input text: "$text"');

    if (text.isEmpty) {
      setState(() => tab.currentAgentStep = '請輸入指令');
      return;
    }
    if (tab.aiProcessing) {
      setState(() => tab.currentAgentStep = '正在處理中...');
      return;
    }

    debugPrint('[AI Debug] isAvailable=${_aiService.isAvailable}, hasPermission=${_aiService.hasPermission}');

    if (!_aiService.isAvailable) {
      String reason = '';
      if (!_aiService.hasPermission) {
        reason = '無權限 (tier: ${_aiService.tier})，請升級會員';
      } else {
        reason = '後端服務離線';
      }
      setState(() {
        tab.currentAgentStep = '服務不可用: $reason';
        // 加入錯誤訊息到對話框
        tab.aiMessages.add(AIMessage(isUser: false, content: '⚠ $reason'));
      });
      _scrollAIToBottom(tab);
      return;
    }

    setState(() {
      // 加入用戶輸入到對話框
      tab.aiMessages.add(AIMessage(isUser: true, content: text));
      tab.aiProcessing = true;
      tab.agentHistory = [];
      tab.currentAgentTask = text;
      tab.currentAgentStep = '處理中...';
    });
    tab.aiInputController.clear();
    _scrollAIToBottom(tab);
    debugPrint('[AI Debug] Calling _runAgentLoopTerminal...');

    // 記錄用戶請求
    await _saveAILog(type: 'request', content: text);

    // 執行 Agent 循環
    await _runAgentLoopTerminal(tab, text);
  }

  // Agent 循環 - 直接輸出到終端
  Future<void> _runAgentLoopTerminal(TerminalTab tab, String task) async {
    int stepCount = 0;
    const maxSteps = 50;  // 增加步數上限，讓複雜任務能完成

    while (stepCount < maxSteps && tab.aiProcessing) {
      stepCount++;

      final terminalContent = tab.terminal.buffer.getText();
      final contextLength = 2000;
      final context = terminalContent.length > contextLength
          ? terminalContent.substring(terminalContent.length - contextLength)
          : terminalContent;

      final result = await _aiService.runAgent(
        task: task,
        history: tab.agentHistory,
        context: context,
      );

      // 檢查用戶是否已按下停止
      if (!tab.aiProcessing) {
        debugPrint('[AI Agent] User stopped processing');
        return;
      }

      if (result.totalTokens != null) {
        _sessionTokensUsed += result.totalTokens!;
        // 更新持久化的 Token 用量
        await _updateTokenUsage(
          inputTokens: result.promptTokens ?? 0,
          outputTokens: result.completionTokens ?? 0,
        );
      }

      if (!result.success) {
        setState(() {
          tab.currentAgentStep = '✗ ${result.message ?? "Error"}';
          tab.aiProcessing = false;
        });

        // 記錄錯誤
        await _saveAILog(type: 'error', content: result.message ?? '任務執行失敗');

        // 顯示失敗通知
        _showAICompletionNotification(
          success: false,
          message: result.message ?? '任務執行失敗',
          details: result.step,
        );
        return;
      }

      if (result.tool == 'execute' && result.command != null) {
        final command = result.command!;
        final isDangerous = _isCommandDangerous(command);

        // 檢查是否重複指令（防止重複執行）
        final lastCommand = tab.agentHistory.isNotEmpty && tab.agentHistory.last['type'] == 'result'
            ? tab.agentHistory[tab.agentHistory.length - 2]['command']
            : null;
        if (lastCommand == command) {
          debugPrint('[AI Agent] 跳過重複指令: $command');
          tab.agentHistory.add({
            'type': 'skip',
            'message': '跳過重複指令',
          });
          // 計算連續跳過次數
          int skipCount = 0;
          for (int i = tab.agentHistory.length - 1; i >= 0; i--) {
            if (tab.agentHistory[i]['type'] == 'skip') {
              skipCount++;
            } else {
              break;
            }
          }
          // 如果連續跳過超過 3 次，停止循環
          if (skipCount >= 3) {
            debugPrint('[AI Agent] 連續跳過 $skipCount 次，停止循環');
            setState(() {
              tab.currentAgentStep = 'AI 無法理解請求';
              tab.aiProcessing = false;
            });
            _showAICompletionNotification(
              success: false,
              message: 'AI 無法完成此請求',
              details: '請嘗試更具體的描述，例如：「切換到桌面目錄」或「cd ~/Desktop」',
            );
            return;
          }
          continue;
        }

        // 根據權限等級決定是否執行
        if (_aiPermissionLevel == 'none') {
          // 無權限模式：完全禁止
          setState(() {
            tab.currentAgentStep = 'AI 已停用';
            tab.aiProcessing = false;
          });
          _showAICompletionNotification(
            success: false,
            message: 'AI 功能已停用',
            details: '請在設定中啟用 AI 權限',
          );
          return;
        } else if (_aiPermissionLevel == 'readonly') {
          // 只讀模式：不執行任何指令
          setState(() {
            tab.currentAgentStep = '只讀模式，無法執行指令';
            tab.aiProcessing = false;
          });
          _showAICompletionNotification(
            success: false,
            message: '只讀模式下無法執行指令',
            details: command,
          );
          return;
        } else if (_aiPermissionLevel == 'approval' || isDangerous) {
          // 需要確認模式：暫停並等待用戶確認
          setState(() {
            tab.currentAgentStep = '等待確認指令...';
            _pendingAgentCommand = command;
            _pendingAgentTab = tab;
            _pendingAgentTask = task;
            // 同時設定 tab.pendingCommand 讓 AI 面板顯示確認按鈕
            tab.pendingCommand = command;
            // 確保 AI 面板可見 (CLI 風格的 AI Bar)
            tab.showAIMode = true;
          });

          // 不再寫入終端，只在 AI 面板顯示確認 UI
          // （避免與 SSH 輸出混在一起）

          // 暫停 Agent 循環，等待用戶確認
          return;
        }

        // 完整權限模式：自動執行非危險指令
        setState(() {
          tab.currentAgentStep = result.step ?? '執行中...';
        });

        // 記錄執行指令
        await _saveAILog(type: 'execute', content: result.message ?? '執行指令', command: command);

        // 執行指令（shell 會 echo 命令本身）
        final output = await _executeAndCaptureOutput(tab, command);

        tab.agentHistory.add({
          'type': 'command',
          'command': command,
          'message': result.message,
          'step': result.step,
        });
        tab.agentHistory.add({
          'type': 'result',
          'output': output,
        });

        // 記錄執行結果
        await _saveAILog(type: 'result', content: '指令執行完成', command: command, result: output);

        await Future.delayed(const Duration(milliseconds: 300));

      } else if (result.tool == 'think') {
        // 更新 AI 狀態顯示
        setState(() {
          tab.currentAgentStep = result.message ?? '思考中...';
        });
        tab.agentHistory.add({
          'type': 'think',
          'message': result.message,
          'step': result.step,
        });

      } else if (result.tool == 'done') {
        // 完成
        final doneMessage = result.message ?? '任務完成';

        setState(() {
          tab.currentAgentStep = '✓ $doneMessage';
          tab.aiProcessing = false;
          // 將 AI 回應加入對話框
          tab.aiMessages.add(AIMessage(isUser: false, content: '✓ $doneMessage'));
        });
        _scrollAIToBottom(tab);

        // 記錄完成結語（使用 'complete' 類型標記任務完成）
        await _saveAILog(type: 'complete', content: '✓ $doneMessage');

        // AI 回應只顯示在對話框中，不寫入終端機

        // 顯示完成通知
        _showAICompletionNotification(
          success: true,
          message: doneMessage,
        );
        // 30秒後清除狀態
        Future.delayed(const Duration(seconds: 30), () {
          if (mounted) setState(() => tab.currentAgentStep = '');
        });
        return;
      }
    }

    setState(() {
      tab.aiProcessing = false;
      tab.currentAgentStep = '';
    });
  }

  // 確認執行待確認的 Agent 指令
  Future<void> _confirmAgentCommand() async {
    if (_pendingAgentCommand == null || _pendingAgentTab == null) return;

    final command = _pendingAgentCommand!;
    final tab = _pendingAgentTab!;
    final task = _pendingAgentTask ?? '';

    // 清除待確認狀態並確保 _aiProcessing 為 true
    setState(() {
      _pendingAgentCommand = null;
      _pendingAgentTab = null;
      _pendingAgentTask = null;
      tab.pendingCommand = null;  // 同時清除 AI 面板的待確認狀態
      _currentAgentStep = '執行中...';
      _aiProcessing = true;  // 確保繼續執行
    });

    // 執行指令
    final output = await _executeAndCaptureOutput(tab, command);

    _agentHistory.add({
      'type': 'command',
      'command': command,
    });
    _agentHistory.add({
      'type': 'result',
      'output': output,
    });

    // 繼續 Agent 循環
    await _runAgentLoopTerminal(tab, task);
  }

  // 取消待確認的 Agent 指令 (approval 模式用)
  void _cancelPendingAgentCommand() {
    if (_pendingAgentCommand == null) return;

    final tab = _pendingAgentTab;
    setState(() {
      _currentAgentStep = '使用者取消執行';
      _pendingAgentCommand = null;
      _pendingAgentTab = null;
      _pendingAgentTask = null;
      if (tab != null) tab.pendingCommand = null;  // 同時清除 AI 面板的待確認狀態
      _aiProcessing = false;
    });

    _showAICompletionNotification(
      success: false,
      message: '任務已取消',
    );

    // 30秒後清除狀態
    Future.delayed(const Duration(seconds: 30), () {
      if (mounted) setState(() => _currentAgentStep = '');
    });
  }

  // 顯示 AI 任務完成通知
  void _showAICompletionNotification({
    required bool success,
    required String message,
    String? details,
  }) {
    if (!mounted) return;

    // 使用 OverlayEntry 顯示右側通知
    late OverlayEntry overlayEntry;
    overlayEntry = OverlayEntry(
      builder: (context) => Positioned(
        right: 20,
        top: 80,
        child: Material(
          color: Colors.transparent,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 300),
            builder: (context, value, child) => Transform.translate(
              offset: Offset(50 * (1 - value), 0),
              child: Opacity(opacity: value, child: child),
            ),
            child: Container(
              width: 320,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E2E),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: success ? Colors.green.shade400 : Colors.red.shade400,
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: (success ? Colors.green : Colors.red).withOpacity(0.2),
                    blurRadius: 20,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(
                        success ? Icons.check_circle : Icons.error,
                        color: success ? Colors.green.shade400 : Colors.red.shade400,
                        size: 24,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        success ? 'AI 任務完成' : 'AI 任務失敗',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () => overlayEntry.remove(),
                        child: Icon(Icons.close, color: Colors.grey.shade500, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    style: TextStyle(color: Colors.grey.shade300, fontSize: 13),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (details != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.3),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        details,
                        style: TextStyle(
                          color: Colors.grey.shade400,
                          fontSize: 11,
                          fontFamily: 'monospace',
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    Overlay.of(context).insert(overlayEntry);

    // 5秒後自動移除
    Future.delayed(const Duration(seconds: 5), () {
      if (overlayEntry.mounted) {
        overlayEntry.remove();
      }
    });
  }

  // 寫入到終端
  void _writeToTerminal(TerminalTab tab, String text) {
    if (tab.sshSession != null) {
      // SSH - 只顯示在本地終端，不發送到遠端
      tab.terminal.write(text);
    } else if (tab.pty != null) {
      tab.terminal.write(text);
    } else {
      tab.terminal.write(text);
    }
  }

  Widget _buildMenuBar() {
    return Container(
      height: 32,
      color: const Color(0xFF2A2A3E),
      child: Row(
        children: [
          // Toggle Sidebar
          IconButton(
            icon: Icon(
              _sidebarExpanded ? Icons.menu_open : Icons.menu,
              size: 18,
            ),
            color: Colors.grey.shade400,
            onPressed: () => setState(() => _sidebarExpanded = !_sidebarExpanded),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 32),
          ),

          // Logo
          Icon(Icons.terminal, color: Colors.white, size: 18),
          const SizedBox(width: 8),

          // File Menu (檔案)
          _buildMenuButton(t('file'), [
            _MenuItem(t('new_connection'), Icons.add_link, () => _showNewConnectionDialog(), shortcut: 'Alt+N'),
            _MenuItem(t('disconnect'), Icons.link_off, () => _disconnect(), shortcut: 'Alt+D'),
            _MenuItem(t('reconnect'), Icons.refresh, () => _reconnect(), shortcut: 'Alt+R'),
            _MenuDivider(),
            _MenuItem(t('exit'), Icons.exit_to_app, () => _exitApp(), shortcut: 'Alt+F4'),
          ]),

          // Edit Menu (編輯)
          _buildMenuButton(t('edit'), [
            _MenuItem(t('copy'), Icons.copy, () => _copyToClipboard(), shortcut: 'Alt+Shift+C'),
            _MenuItem(t('paste'), Icons.paste, () => _pasteFromClipboard(), shortcut: 'Alt+Shift+V / 右鍵'),
            _MenuItem(t('select_all'), Icons.select_all, () => _selectAll(), shortcut: 'Alt+Shift+A'),
            _MenuDivider(),
            _MenuItem(t('clear_screen'), Icons.clear, () => _clearTerminal(), shortcut: 'Alt+L'),
            _MenuItem(t('clear_scrollback'), Icons.cleaning_services, () => _clearScrollback(), shortcut: 'Alt+Shift+K'),
            _MenuDivider(),
            _MenuItem(t('screenshot'), Icons.screenshot, () => _showScreenshotSettings(), shortcut: 'Alt+S'),
            _MenuItem(t('change_language'), Icons.translate, () => _showLanguageDialog(), shortcut: 'Alt+Shift+L'),
          ]),

          // View Menu (檢視)
          _buildMenuButton(t('view'), [
            _MenuItem(t('sessions'), Icons.dns, () => _showSessionsManager(), shortcut: 'Alt+Shift+S'),
            _MenuItem('模型日誌', Icons.history, () => _showAILogs(), shortcut: 'Alt+Shift+H'),
            _MenuDivider(),
            _MenuItem(t('encoding'), Icons.text_format, () => _showEncodingDialog(), shortcut: 'Alt+E'),
            _MenuDivider(),
            _MenuItem(t('zoom_in'), Icons.zoom_in, () => _zoomIn(), shortcut: 'Alt+='),
            _MenuItem(t('zoom_out'), Icons.zoom_out, () => _zoomOut(), shortcut: 'Alt+-'),
            _MenuItem(t('reset_zoom'), Icons.zoom_out_map, () => _resetZoom(), shortcut: 'Alt+O'),
            _MenuDivider(),
            _MenuItem(t('fullscreen'), Icons.fullscreen, () => _toggleFullscreen(), shortcut: 'F11'),
            _MenuItem(t('toggle_sidebar'), Icons.view_sidebar, () => setState(() => _sidebarExpanded = !_sidebarExpanded), shortcut: 'Alt+B'),
          ]),

          // Tools Menu (工具)
          _buildMenuButton(t('tools'), [
            // SSH/連線工具
            _MenuItem(t('ssh_keys'), Icons.vpn_key, () => _openSSHKeys(), shortcut: 'Alt+Y'),
            _MenuItem(t('file_transfer'), Icons.swap_horiz, () => _showFileTransfer(), shortcut: 'Alt+T'),
            _MenuItem(t('port_forwarding'), Icons.settings_ethernet, () => _showPortForwarding(), shortcut: 'Alt+F'),
            _MenuDivider(),
            // 遠端桌面
            _MenuItem(t('vnc_remote'), Icons.desktop_windows, () => _showRemoteConnectionDialog(null, defaultType: 'vnc', quickConnect: true), shortcut: 'Alt+Shift+V'),
            _MenuItem(t('rdp_remote'), Icons.computer, () => _showRemoteConnectionDialog(null, defaultType: 'rdp', quickConnect: true), shortcut: 'Alt+Shift+R'),
            _MenuDivider(),
            // 資料庫
            _MenuItem(t('database_editor'), Icons.table_view, () => _openDatabaseEditor(), shortcut: 'Alt+Shift+D'),
            _MenuItem(t('new_database'), Icons.add_chart, () => _showNewDatabaseDialog(), shortcut: 'Alt+Shift+B'),
            _MenuDivider(),
            // AI 設定
            _MenuItem(t('model_permissions'), Icons.admin_panel_settings, () => _showAISettings(), shortcut: 'Alt+Shift+M'),
            _MenuDivider(),
            _MenuItem('快捷鍵設定', Icons.keyboard, () => _showVisualKeyboardSettings()),
            _MenuItem(t('settings'), Icons.settings, () => _openSettings(), shortcut: 'Alt+,'),
          ]),

          // Help Menu (說明)
          _buildMenuButton(t('help'), [
            _MenuItem(t('browse_website'), Icons.language, () => _openWebsite(), shortcut: 'F1'),
            _MenuItem(t('technical_support'), Icons.support_agent, () => _openSupport()),
            _MenuItem(t('redeem_license_key'), Icons.vpn_key, () => _showHelp()),
            _MenuDivider(),
            _MenuItem(t('membership'), Icons.card_membership, () => _showMembershipInfo()),
            _MenuItem(t('check_updates'), Icons.system_update, () => _checkUpdates(), shortcut: 'Alt+Shift+U'),
            _MenuItem(t('upgrade_membership'), Icons.workspace_premium, () => _upgradeMembership()),
            _MenuDivider(),
            _MenuItem(t('about'), Icons.info_outline, () => _showAbout(), shortcut: 'F12'),
          ]),

          const Spacer(),

          // AI Toggle Button - 切換當前分頁的 AI 模式
          Builder(
              builder: (context) {
                final isAIMode = _terminalTabs.isNotEmpty && _terminalTabs[_activeTerminalTabIndex].showAIMode;
                return Container(
                  margin: const EdgeInsets.only(right: 12),
                  child: InkWell(
                    onTap: () {
                      debugPrint('[AI Button] Clicked! tabs=${_terminalTabs.length}, activeIndex=$_activeTerminalTabIndex');
                      if (_terminalTabs.isNotEmpty) {
                        final newMode = !_terminalTabs[_activeTerminalTabIndex].showAIMode;
                        debugPrint('[AI Button] Toggling showAIMode to $newMode');
                        setState(() {
                          _terminalTabs[_activeTerminalTabIndex].showAIMode = newMode;
                        });
                        debugPrint('[AI Button] After setState, showAIMode=${_terminalTabs[_activeTerminalTabIndex].showAIMode}');
                        // 自動聚焦到 AI 輸入框
                        if (newMode) {
                          Future.delayed(const Duration(milliseconds: 100), () {
                            debugPrint('[AI Button] Requesting focus on AI input');
                            _terminalTabs[_activeTerminalTabIndex].aiInputFocusNode.requestFocus();
                          });
                        }
                      }
                    },
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        gradient: isAIMode
                            ? LinearGradient(colors: [Colors.purple.shade400, Colors.blue.shade400])
                            : null,
                        color: isAIMode ? null : Colors.grey.shade800,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.auto_awesome,
                            size: 14,
                            color: isAIMode ? Colors.white : Colors.grey.shade400,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'AI',
                            style: GoogleFonts.firaCode(
                              color: isAIMode ? Colors.white : Colors.grey.shade400,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),

          // User Profile Dropdown (like Freepik)
          _buildUserProfileDropdown(),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget _buildUserProfileDropdown() {
    return PopupMenuButton<String>(
      tooltip: '',
      offset: const Offset(0, 32),
      color: const Color(0xFF2A2A3E),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.grey.shade800.withOpacity(0.5),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Avatar
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.blue.shade400, Colors.cyan.shade400],
                ),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Text(
                  widget.user.username.isNotEmpty ? widget.user.username[0].toUpperCase() : 'U',
                  style: GoogleFonts.firaCode(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Username
            Text(
              widget.user.username,
              style: GoogleFonts.notoSansTc(color: Colors.white, fontSize: 12),
            ),
            const SizedBox(width: 4),
            Icon(Icons.keyboard_arrow_down, size: 16, color: Colors.grey.shade400),
          ],
        ),
      ),
      itemBuilder: (context) => [
        // User Info Header
        PopupMenuItem<String>(
          enabled: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.user.username,
                style: GoogleFonts.notoSansTc(color: Colors.white, fontWeight: FontWeight.bold),
              ),
              Text(
                widget.user.email,
                style: TextStyle(color: Colors.white, fontSize: 11),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _getLicenseColor().withOpacity(0.2),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  widget.user.license.statusText,
                  style: TextStyle(color: _getLicenseColor(), fontSize: 11),
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        // Subscription
        PopupMenuItem<String>(
          value: 'subscription',
          child: Row(
            children: [
              Icon(Icons.card_membership, size: 16, color: Colors.cyan.shade400),
              const SizedBox(width: 12),
              Text(t('subscription'), style: const TextStyle(color: Colors.white, fontSize: 13)),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'settings',
          child: Row(
            children: [
              Icon(Icons.settings, size: 16, color: Colors.grey.shade400),
              const SizedBox(width: 12),
              Text(t('settings'), style: const TextStyle(color: Colors.white, fontSize: 13)),
            ],
          ),
        ),
        // Only show upgrade option if user is not premium
        if (widget.user.license.type != LicenseType.premium)
          PopupMenuItem<String>(
            value: 'upgrade',
            child: Row(
              children: [
                Icon(Icons.diamond, size: 16, color: Colors.amber.shade400),
                const SizedBox(width: 12),
                Text(t('upgrade_to_pro'), style: TextStyle(color: Colors.amber.shade400, fontSize: 13)),
              ],
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'logout',
          child: Row(
            children: [
              Icon(Icons.logout, size: 16, color: Colors.red.shade400),
              const SizedBox(width: 12),
              Text(t('logout'), style: TextStyle(color: Colors.red.shade400, fontSize: 13)),
            ],
          ),
        ),
      ],
      onSelected: (value) {
        switch (value) {
          case 'subscription':
            _showSubscriptionDialog();
            break;
          case 'settings':
            _openSettings();
            break;
          case 'upgrade':
            _showSubscriptionDialog();
            break;
          case 'logout':
            _logout();
            break;
        }
      },
    );
  }

  String _getShortcutLabel(String action) {
    return _shortcuts[action]?.label ?? '';
  }

  String _tooltipWithShortcut(String label, String action) {
    final shortcut = _getShortcutLabel(action);
    return shortcut.isNotEmpty ? '$label ($shortcut)' : label;
  }

  Widget _buildToolbar() {
    return Container(
      height: 40,
      color: const Color(0xFF252535),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          // Keyboard Shortcuts Settings
          _buildToolbarButton(
            icon: Icons.keyboard,
            tooltip: 'Keyboard Shortcuts',
            onPressed: _showKeyboardSettings,
            highlight: true,
          ),

          const SizedBox(width: 4),
          Container(width: 1, height: 24, color: Colors.grey.shade700),
          const SizedBox(width: 8),

          // Add Connection
          _buildToolbarButton(
            icon: Icons.add_circle_outline,
            tooltip: _tooltipWithShortcut(t('add_connection'), 'add_connection'),
            onPressed: _addConnection,
          ),

          // Current Connection Indicator
          if (_currentConnection != null)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.blue.shade400.withOpacity(0.2),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: Colors.blue.shade700),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: Colors.blue.shade400,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _currentConnection!,
                    style: GoogleFonts.firaCode(
                      color: Colors.white,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            )
          else
            _buildToolbarButton(
              icon: Icons.link,
              tooltip: 'No active connection',
              onPressed: null,
              disabled: true,
            ),

          // Disconnect - 檢查當前分頁的 SSH 連線或全域連線
          _buildToolbarButton(
            icon: Icons.link_off,
            tooltip: _tooltipWithShortcut('Disconnect', 'disconnect'),
            onPressed: (_hasActiveConnection()) ? _disconnect : null,
            disabled: !_hasActiveConnection(),
          ),

          // Reconnect
          _buildToolbarButton(
            icon: Icons.refresh,
            tooltip: '重新連線',
            onPressed: _lastConnectedConnection != null ? () => _connectTo(_lastConnectedConnection!) : null,
            disabled: _lastConnectedConnection == null,
          ),

          const SizedBox(width: 8),
          Container(width: 1, height: 24, color: Colors.grey.shade700),
          const SizedBox(width: 8),

          // Find
          _buildToolbarButton(
            icon: Icons.search,
            tooltip: _tooltipWithShortcut('Find', 'find'),
            onPressed: _showFindDialog,
          ),

          // Command Search
          _buildToolbarButton(
            icon: Icons.terminal,
            tooltip: '指令搜尋 (Alt+K)',
            onPressed: () {
              setState(() {
                _showTerminalCommandSearch = true;
                _terminalSearchQuery = '';
                _terminalSelectedIndex = 0;
                _terminalSearchController.clear();
              });
              Future.microtask(() => _terminalSearchFocusNode.requestFocus());
            },
          ),

          // Theme
          _buildToolbarButton(
            icon: Icons.palette_outlined,
            tooltip: _tooltipWithShortcut('Theme', 'theme'),
            onPressed: _showThemeSettings,
          ),

          // Font
          _buildToolbarButton(
            icon: Icons.font_download_outlined,
            tooltip: _tooltipWithShortcut('Font', 'font'),
            onPressed: _showFontSettings,
          ),

          const SizedBox(width: 8),
          Container(width: 1, height: 24, color: Colors.grey.shade700),
          const SizedBox(width: 8),

          // File Transfer
          _buildToolbarButton(
            icon: Icons.swap_horiz,
            tooltip: _tooltipWithShortcut('File Transfer', 'file_transfer'),
            onPressed: _showFileTransfer,
          ),

          const Spacer(),

          // Sidebar Groups
          _buildToolbarButton(
            icon: Icons.folder_outlined,
            tooltip: _tooltipWithShortcut('Sidebar Groups', 'sidebar_groups'),
            onPressed: _showSidebarGroups,
          ),

          // Screenshot
          _buildToolbarButton(
            icon: Icons.camera_alt_outlined,
            tooltip: _tooltipWithShortcut('Screenshot', 'screenshot'),
            onPressed: _takeScreenshot,
          ),

          // Fullscreen Toggle
          _buildToolbarButton(
            icon: _isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
            tooltip: _tooltipWithShortcut(_isFullscreen ? 'Exit Fullscreen' : 'Fullscreen', 'fullscreen'),
            onPressed: _toggleFullscreen,
          ),
        ],
      ),
    );
  }

  void _showKeyboardSettings() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.keyboard, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('keyboard_shortcuts'), style: GoogleFonts.notoSansTc(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 550,
            height: 550,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // === 連線管理 ===
                  _buildShortcutSectionHeader('連線管理'),
                  _buildShortcutRow(t('add_connection'), 'add_connection', setDialogState),
                  _buildShortcutRow(t('disconnect'), 'disconnect', setDialogState),
                  _buildShortcutRow('重新連線', 'reconnect', setDialogState),

                  // === 終端操作 ===
                  _buildShortcutSectionHeader('終端操作'),
                  _buildShortcutRow('複製', 'copy', setDialogState),
                  _buildShortcutRow('貼上', 'paste', setDialogState),
                  _buildShortcutRow('全選', 'select_all', setDialogState),
                  _buildShortcutRow('清除螢幕', 'clear_screen', setDialogState),
                  _buildShortcutRow('編碼', 'encoding', setDialogState),
                  _buildShortcutRow('清除滾動緩衝區', 'clear_scrollback', setDialogState),

                  // === 搜尋 ===
                  _buildShortcutSectionHeader('搜尋'),
                  _buildShortcutRow('文字搜尋', 'find', setDialogState),
                  _buildShortcutRow('指令搜尋', 'command_search', setDialogState),

                  // === 工具 ===
                  _buildShortcutSectionHeader('工具'),
                  _buildShortcutRow('檔案傳輸', 'file_transfer', setDialogState),
                  _buildShortcutRow('通訊轉發', 'port_forwarding', setDialogState),
                  _buildShortcutRow('SSH 金鑰', 'ssh_keys', setDialogState),
                  _buildShortcutRow('截圖', 'screenshot', setDialogState),
                  _buildShortcutRow('側邊欄群組', 'sidebar_groups', setDialogState),
                  _buildShortcutRow('開啟 AI', 'open_ai', setDialogState),

                  // === 視窗操作 ===
                  _buildShortcutSectionHeader('視窗操作'),
                  _buildShortcutRow(t('fullscreen'), 'fullscreen', setDialogState),
                  _buildShortcutRow('切換側邊欄', 'toggle_sidebar', setDialogState),
                  _buildShortcutRow('放大', 'zoom_in', setDialogState),
                  _buildShortcutRow('縮小', 'zoom_out', setDialogState),
                  _buildShortcutRow('重設縮放', 'zoom_reset', setDialogState),

                  // === 設定與外觀 ===
                  _buildShortcutSectionHeader('設定與外觀'),
                  _buildShortcutRow('設定', 'settings', setDialogState),
                  _buildShortcutRow('主題', 'theme', setDialogState),
                  _buildShortcutRow('語言', 'language', setDialogState),
                  _buildShortcutRow('工作階段', 'sessions', setDialogState),
                  _buildShortcutRow('模型日誌', 'model_logs', setDialogState),

                  // === 遠端桌面 ===
                  _buildShortcutSectionHeader('遠端桌面'),
                  _buildShortcutRow('VNC 遠端桌面', 'vnc_remote', setDialogState),
                  _buildShortcutRow('RDP 遠端桌面', 'rdp_remote', setDialogState),

                  // === 資料庫 ===
                  _buildShortcutSectionHeader('資料庫'),
                  _buildShortcutRow('資料庫編輯器', 'database_editor', setDialogState),
                  _buildShortcutRow('新增資料庫', 'new_database', setDialogState),
                  _buildShortcutRow('模型權限', 'model_permissions', setDialogState),

                  // === 其他 ===
                  _buildShortcutSectionHeader('其他'),
                  _buildShortcutRow('預覽網站', 'browse_website', setDialogState),

                  // === Terminal 切換 ===
                  _buildShortcutSectionHeader('Terminal 切換'),
                  _buildShortcutRow('Terminal 1', 'terminal_1', setDialogState),
                  _buildShortcutRow('Terminal 2', 'terminal_2', setDialogState),
                  _buildShortcutRow('Terminal 3', 'terminal_3', setDialogState),
                  _buildShortcutRow('Terminal 4', 'terminal_4', setDialogState),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                // Reset to defaults - 完整快捷鍵列表 (使用 Alt 避免與終端機衝突)
                setState(() {
                  _shortcuts = {
                    // === 連線管理 ===
                    'add_connection': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyN, label: 'Alt+N'),
                    'disconnect': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyD, label: 'Alt+D'),
                    'reconnect': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyR, label: 'Alt+R'),
                    'exit': ShortcutConfig(alt: true, key: LogicalKeyboardKey.f4, label: 'Alt+F4'),

                    // === 終端操作 ===
                    'copy': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyC, label: 'Ctrl+Shift+C'),
                    'paste': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyV, label: 'Ctrl+Shift+V'),
                    'select_all': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyA, label: 'Ctrl+Shift+A'),
                    'clear_screen': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyL, label: 'Alt+L'),
                    'encoding': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyE, label: 'Alt+E'),
                    'clear_scrollback': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyK, label: 'Ctrl+Shift+K'),

                    // === 搜尋 ===
                    'find': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyF, label: 'Ctrl+Shift+F'),
                    'command_search': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyK, label: 'Alt+K'),

                    // === 工具 ===
                    'file_transfer': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyT, label: 'Alt+T'),
                    'port_forwarding': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyF, label: 'Alt+F'),
                    'ssh_keys': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyY, label: 'Alt+Y'),
                    'screenshot': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyS, label: 'Alt+S'),
                    'sidebar_groups': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyG, label: 'Alt+G'),
                    'open_ai': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyX, label: 'Alt+X'),

                    // === 視窗操作 ===
                    'fullscreen': ShortcutConfig(key: LogicalKeyboardKey.f11, label: 'F11'),
                    'toggle_sidebar': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyB, label: 'Alt+B'),
                    'zoom_in': ShortcutConfig(ctrl: true, key: LogicalKeyboardKey.equal, label: 'Ctrl++'),
                    'zoom_out': ShortcutConfig(ctrl: true, key: LogicalKeyboardKey.minus, label: 'Ctrl+-'),
                    'zoom_reset': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyO, label: 'Alt+O'),

                    // === 設定與外觀 ===
                    'settings': ShortcutConfig(ctrl: true, key: LogicalKeyboardKey.comma, label: 'Ctrl+,'),
                    'theme': ShortcutConfig(alt: true, key: LogicalKeyboardKey.keyU, label: 'Alt+U'),
                    'language': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyL, label: 'Ctrl+Shift+L'),
                    'sessions': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyS, label: 'Ctrl+Shift+S'),
                    'model_logs': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyA, label: 'Ctrl+Shift+A'),

                    // === 遠端桌面 ===
                    'vnc_remote': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyV, label: 'Ctrl+Shift+V'),
                    'rdp_remote': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyR, label: 'Ctrl+Shift+R'),

                    // === 資料庫 ===
                    'database_editor': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyD, label: 'Ctrl+Shift+D'),
                    'new_database': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyB, label: 'Ctrl+Shift+B'),
                    'model_permissions': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyM, label: 'Ctrl+Shift+M'),

                    // === 其他 ===
                    'browse_website': ShortcutConfig(key: LogicalKeyboardKey.f1, label: 'F1'),
                    'check_updates': ShortcutConfig(ctrl: true, shift: true, key: LogicalKeyboardKey.keyU, label: 'Ctrl+Shift+U'),
                    'about': ShortcutConfig(key: LogicalKeyboardKey.f12, label: 'F12'),

                    // === Terminal 切換 ===
                    'terminal_1': ShortcutConfig(ctrl: true, key: LogicalKeyboardKey.digit1, label: 'Ctrl+1'),
                    'terminal_2': ShortcutConfig(ctrl: true, key: LogicalKeyboardKey.digit2, label: 'Ctrl+2'),
                    'terminal_3': ShortcutConfig(ctrl: true, key: LogicalKeyboardKey.digit3, label: 'Ctrl+3'),
                    'terminal_4': ShortcutConfig(ctrl: true, key: LogicalKeyboardKey.digit4, label: 'Ctrl+4'),
                  };
                });
                await _saveShortcuts();
                setDialogState(() {});
              },
              child: Text('重設為預設值', style: TextStyle(color: Colors.white)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('close'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildShortcutSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 16,
            decoration: BoxDecoration(
              color: Colors.blue.shade400,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: TextStyle(
              color: Colors.blue.shade300,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShortcutRow(String label, String action, StateSetter setDialogState) {
    final config = _shortcuts[action];
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: TextStyle(color: Colors.white)),
          ),
          InkWell(
            onTap: () => _recordShortcut(action, setDialogState),
            borderRadius: BorderRadius.circular(4),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF3A3A4E),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: Colors.grey.shade700),
              ),
              child: Text(
                config?.label ?? 'Not Set',
                style: GoogleFonts.firaCode(
                  color: Colors.purple.shade300,
                  fontSize: 12,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _recordShortcut(String action, StateSetter setDialogState) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Text('Press a key combination', style: GoogleFonts.notoSansTc(color: Colors.white)),
        content: Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent) {
              final ctrl = HardwareKeyboard.instance.isControlPressed;
              final shift = HardwareKeyboard.instance.isShiftPressed;
              final alt = HardwareKeyboard.instance.isAltPressed;

              // Ignore modifier-only key presses
              if (event.logicalKey == LogicalKeyboardKey.control ||
                  event.logicalKey == LogicalKeyboardKey.controlLeft ||
                  event.logicalKey == LogicalKeyboardKey.controlRight ||
                  event.logicalKey == LogicalKeyboardKey.shift ||
                  event.logicalKey == LogicalKeyboardKey.shiftLeft ||
                  event.logicalKey == LogicalKeyboardKey.shiftRight ||
                  event.logicalKey == LogicalKeyboardKey.alt ||
                  event.logicalKey == LogicalKeyboardKey.altLeft ||
                  event.logicalKey == LogicalKeyboardKey.altRight) {
                return KeyEventResult.ignored;
              }

              // Build label
              String label = '';
              if (ctrl) label += 'Ctrl+';
              if (shift) label += 'Shift+';
              if (alt) label += 'Alt+';
              label += event.logicalKey.keyLabel;

              final newConfig = ShortcutConfig(
                ctrl: ctrl,
                shift: shift,
                alt: alt,
                key: event.logicalKey,
                label: label,
              );

              setState(() {
                _shortcuts[action] = newConfig;
              });
              _saveShortcuts();
              setDialogState(() {});
              Navigator.pop(context);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Container(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.keyboard, size: 48, color: Colors.purple.shade400),
                const SizedBox(height: 16),
                Text(
                  'Press any key combination...',
                  style: TextStyle(color: Colors.white),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  /// 視覺化鍵盤快捷鍵設定
  void _showVisualKeyboardSettings() {
    String? selectedAction;  // 當前選中要設定的功能
    bool ctrlMod = false;    // Ctrl 修飾鍵
    bool shiftMod = false;   // Shift 修飾鍵
    bool altMod = false;     // Alt 修飾鍵

    // 快捷鍵動作名稱對照
    final actionNames = {
      'add_connection': '新增連線',
      'disconnect': '中斷連線',
      'reconnect': '重新連線',
      'exit': '退出',
      'copy': '複製',
      'paste': '貼上',
      'select_all': '全選',
      'clear_screen': '清除螢幕',
      'encoding': '編碼',
      'clear_scrollback': '清除滾動緩衝區',
      'find': '文字搜尋',
      'command_search': '指令搜尋',
      'file_transfer': '檔案傳輸',
      'port_forwarding': '通訊轉發',
      'ssh_keys': 'SSH 金鑰',
      'screenshot': '截圖',
      'sidebar_groups': '側邊欄群組',
      'open_ai': '開啟 AI',
      'fullscreen': '全螢幕',
      'toggle_sidebar': '切換側邊欄',
      'zoom_in': '放大',
      'zoom_out': '縮小',
      'zoom_reset': '重設縮放',
      'settings': '設定',
      'theme': '主題',
      'language': '語言',
      'sessions': '工作階段',
      'model_logs': '模型日誌',
      'vnc_remote': 'VNC 遠端',
      'rdp_remote': 'RDP 遠端',
      'database_editor': '資料庫編輯器',
      'new_database': '新增資料庫',
      'model_permissions': '模型權限',
      'browse_website': '預覽網站',
      'check_updates': '檢查更新',
      'about': '關於',
      'terminal_1': 'Terminal 1',
      'terminal_2': 'Terminal 2',
      'terminal_3': 'Terminal 3',
      'terminal_4': 'Terminal 4',
    };

    // 功能分類
    final actionCategories = {
      '連線管理': ['add_connection', 'disconnect', 'reconnect', 'exit'],
      '終端操作': ['copy', 'paste', 'select_all', 'clear_screen', 'encoding', 'clear_scrollback'],
      '搜尋': ['find', 'command_search'],
      '工具': ['file_transfer', 'port_forwarding', 'ssh_keys', 'screenshot', 'sidebar_groups', 'open_ai'],
      '視窗': ['fullscreen', 'toggle_sidebar', 'zoom_in', 'zoom_out', 'zoom_reset'],
      '設定': ['settings', 'theme', 'language', 'sessions', 'model_logs'],
      '遠端': ['vnc_remote', 'rdp_remote'],
      '資料庫': ['database_editor', 'new_database', 'model_permissions'],
      '其他': ['browse_website', 'check_updates', 'about', 'terminal_1', 'terminal_2', 'terminal_3', 'terminal_4'],
    };

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          // 獲取選中功能的快捷鍵
          ShortcutConfig? selectedConfig = selectedAction != null ? _shortcuts[selectedAction] : null;

          // 檢查按鍵是否應該亮起（當前選中功能的快捷鍵）
          bool isKeyHighlighted(String keyName, {bool isCtrl = false, bool isShift = false, bool isAlt = false}) {
            if (selectedConfig == null) return false;

            String configKeyName = _getKeyName(selectedConfig!.key);

            // 檢查修飾鍵
            if (isCtrl) return selectedConfig!.ctrl;
            if (isShift) return selectedConfig!.shift;
            if (isAlt) return selectedConfig!.alt;

            // 檢查主按鍵
            return configKeyName == keyName;
          }

          // 設定快捷鍵
          void setShortcut(String keyName, LogicalKeyboardKey logicalKey) {
            if (selectedAction == null) {
              _showOverlayToast('請先在左側選擇要設定的功能', Icons.info);
              return;
            }

            // 建立新的快捷鍵配置
            String label = '';
            if (ctrlMod) label += 'Ctrl+';
            if (shiftMod) label += 'Shift+';
            if (altMod) label += 'Alt+';
            label += keyName;

            final newConfig = ShortcutConfig(
              ctrl: ctrlMod,
              shift: shiftMod,
              alt: altMod,
              key: logicalKey,
              label: label,
            );

            setState(() {
              _shortcuts[selectedAction!] = newConfig;
            });
            _saveShortcuts();
            setDialogState(() {});
            _showOverlayToast('已設定 ${actionNames[selectedAction]}: $label', Icons.check);
          }

          // 建立按鍵 Widget
          Widget buildKey(String label, String keyName, LogicalKeyboardKey? logicalKey, {double width = 40, bool isModifier = false, bool isCtrl = false, bool isShift = false, bool isAlt = false}) {
            final isHighlighted = isKeyHighlighted(keyName, isCtrl: isCtrl, isShift: isShift, isAlt: isAlt);
            final isModSelected = (isCtrl && ctrlMod) || (isShift && shiftMod) || (isAlt && altMod);

            return GestureDetector(
              onTap: () {
                if (isModifier) {
                  // 切換修飾鍵
                  setDialogState(() {
                    if (isCtrl) ctrlMod = !ctrlMod;
                    if (isShift) shiftMod = !shiftMod;
                    if (isAlt) altMod = !altMod;
                  });
                } else if (logicalKey != null) {
                  // 設定快捷鍵
                  setShortcut(keyName, logicalKey);
                }
              },
              child: Container(
                width: width,
                height: 36,
                margin: const EdgeInsets.all(1.5),
                decoration: BoxDecoration(
                  gradient: isHighlighted
                      ? LinearGradient(
                          colors: [Colors.purple.shade500, Colors.blue.shade500],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        )
                      : (isModSelected
                          ? LinearGradient(colors: [Colors.orange.shade600, Colors.orange.shade400])
                          : null),
                  color: (isHighlighted || isModSelected) ? null : const Color(0xFF3A3A4E),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: isHighlighted ? Colors.purple.shade300 : (isModSelected ? Colors.orange : Colors.grey.shade700),
                    width: (isHighlighted || isModSelected) ? 2 : 1,
                  ),
                  boxShadow: isHighlighted
                      ? [BoxShadow(color: Colors.purple.withOpacity(0.6), blurRadius: 10, spreadRadius: 1)]
                      : (isModSelected ? [BoxShadow(color: Colors.orange.withOpacity(0.4), blurRadius: 6)] : null),
                ),
                child: Center(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: (isHighlighted || isModSelected) ? Colors.white : Colors.grey.shade500,
                      fontSize: label.length > 3 ? 8 : 11,
                      fontWeight: (isHighlighted || isModSelected) ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                ),
              ),
            );
          }

          // 建立功能按鈕
          Widget buildActionButton(String action) {
            final name = actionNames[action] ?? action;
            final config = _shortcuts[action];
            final isSelected = selectedAction == action;

            return GestureDetector(
              onTap: () {
                setDialogState(() {
                  selectedAction = isSelected ? null : action;
                });
              },
              child: Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  gradient: isSelected
                      ? LinearGradient(colors: [Colors.purple.shade600, Colors.blue.shade600])
                      : null,
                  color: isSelected ? null : const Color(0xFF2A2A3E),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: isSelected ? Colors.purple.shade400 : Colors.grey.shade700,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        style: TextStyle(
                          color: isSelected ? Colors.white : Colors.grey.shade300,
                          fontSize: 12,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (config != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: isSelected ? Colors.white.withOpacity(0.2) : Colors.grey.shade800,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          config.label,
                          style: TextStyle(
                            color: isSelected ? Colors.white : Colors.purple.shade300,
                            fontSize: 10,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          }

          return AlertDialog(
            backgroundColor: const Color(0xFF1E1E2E),
            title: Row(
              children: [
                Icon(Icons.keyboard, color: Colors.purple.shade400),
                const SizedBox(width: 12),
                Text('快捷鍵設定', style: GoogleFonts.notoSansTc(color: Colors.white)),
              ],
            ),
            content: SizedBox(
              width: 900,
              height: 500,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 左側：功能列表
                  Container(
                    width: 220,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF252538),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '點擊功能查看快捷鍵',
                          style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
                        ),
                        const SizedBox(height: 8),
                        Expanded(
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: actionCategories.entries.map((category) {
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8, bottom: 4),
                                      child: Text(
                                        category.key,
                                        style: TextStyle(
                                          color: Colors.blue.shade300,
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    ...category.value.map((action) => buildActionButton(action)),
                                  ],
                                );
                              }).toList(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(width: 16),

                  // 右側：鍵盤
                  Expanded(
                    child: Column(
                      children: [
                        // 當前選中的快捷鍵顯示
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF252538),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: selectedAction != null
                              ? Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      '${actionNames[selectedAction] ?? selectedAction}: ',
                                      style: TextStyle(color: Colors.grey.shade300, fontSize: 14),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          colors: [Colors.purple.shade600, Colors.blue.shade600],
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        selectedConfig?.label ?? '未設定',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                          fontFamily: 'monospace',
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              : Text(
                                  '← 點擊左側功能查看對應的快捷鍵',
                                  style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
                                  textAlign: TextAlign.center,
                                ),
                        ),

                        // 鍵盤布局
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF252538),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                // F 鍵列
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    buildKey('Esc', 'Escape', LogicalKeyboardKey.escape, width: 36),
                                    const SizedBox(width: 16),
                                    buildKey('F1', 'F1', LogicalKeyboardKey.f1, width: 36),
                                    buildKey('F2', 'F2', LogicalKeyboardKey.f2, width: 36),
                                    buildKey('F3', 'F3', LogicalKeyboardKey.f3, width: 36),
                                    buildKey('F4', 'F4', LogicalKeyboardKey.f4, width: 36),
                                    const SizedBox(width: 8),
                                    buildKey('F5', 'F5', LogicalKeyboardKey.f5, width: 36),
                                    buildKey('F6', 'F6', LogicalKeyboardKey.f6, width: 36),
                                    buildKey('F7', 'F7', LogicalKeyboardKey.f7, width: 36),
                                    buildKey('F8', 'F8', LogicalKeyboardKey.f8, width: 36),
                                    const SizedBox(width: 8),
                                    buildKey('F9', 'F9', LogicalKeyboardKey.f9, width: 36),
                                    buildKey('F10', 'F10', LogicalKeyboardKey.f10, width: 36),
                                    buildKey('F11', 'F11', LogicalKeyboardKey.f11, width: 36),
                                    buildKey('F12', 'F12', LogicalKeyboardKey.f12, width: 36),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                // 數字列
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    buildKey('`', 'Backquote', LogicalKeyboardKey.backquote, width: 36),
                                    buildKey('1', 'Digit 1', LogicalKeyboardKey.digit1, width: 36),
                                    buildKey('2', 'Digit 2', LogicalKeyboardKey.digit2, width: 36),
                                    buildKey('3', 'Digit 3', LogicalKeyboardKey.digit3, width: 36),
                                    buildKey('4', 'Digit 4', LogicalKeyboardKey.digit4, width: 36),
                                    buildKey('5', 'Digit 5', LogicalKeyboardKey.digit5, width: 36),
                                    buildKey('6', 'Digit 6', LogicalKeyboardKey.digit6, width: 36),
                                    buildKey('7', 'Digit 7', LogicalKeyboardKey.digit7, width: 36),
                                    buildKey('8', 'Digit 8', LogicalKeyboardKey.digit8, width: 36),
                                    buildKey('9', 'Digit 9', LogicalKeyboardKey.digit9, width: 36),
                                    buildKey('0', 'Digit 0', LogicalKeyboardKey.digit0, width: 36),
                                    buildKey('-', 'Minus', LogicalKeyboardKey.minus, width: 36),
                                    buildKey('=', 'Equal', LogicalKeyboardKey.equal, width: 36),
                                    buildKey('⌫', 'Backspace', LogicalKeyboardKey.backspace, width: 60),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                // QWERTY 第一列
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    buildKey('Tab', 'Tab', LogicalKeyboardKey.tab, width: 54),
                                    buildKey('Q', 'Q', LogicalKeyboardKey.keyQ, width: 36),
                                    buildKey('W', 'W', LogicalKeyboardKey.keyW, width: 36),
                                    buildKey('E', 'E', LogicalKeyboardKey.keyE, width: 36),
                                    buildKey('R', 'R', LogicalKeyboardKey.keyR, width: 36),
                                    buildKey('T', 'T', LogicalKeyboardKey.keyT, width: 36),
                                    buildKey('Y', 'Y', LogicalKeyboardKey.keyY, width: 36),
                                    buildKey('U', 'U', LogicalKeyboardKey.keyU, width: 36),
                                    buildKey('I', 'I', LogicalKeyboardKey.keyI, width: 36),
                                    buildKey('O', 'O', LogicalKeyboardKey.keyO, width: 36),
                                    buildKey('P', 'P', LogicalKeyboardKey.keyP, width: 36),
                                    buildKey('[', 'Bracket Left', LogicalKeyboardKey.bracketLeft, width: 36),
                                    buildKey(']', 'Bracket Right', LogicalKeyboardKey.bracketRight, width: 36),
                                    buildKey('\\', 'Backslash', LogicalKeyboardKey.backslash, width: 42),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                // QWERTY 第二列
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    buildKey('Caps', 'Caps Lock', LogicalKeyboardKey.capsLock, width: 62),
                                    buildKey('A', 'A', LogicalKeyboardKey.keyA, width: 36),
                                    buildKey('S', 'S', LogicalKeyboardKey.keyS, width: 36),
                                    buildKey('D', 'D', LogicalKeyboardKey.keyD, width: 36),
                                    buildKey('F', 'F', LogicalKeyboardKey.keyF, width: 36),
                                    buildKey('G', 'G', LogicalKeyboardKey.keyG, width: 36),
                                    buildKey('H', 'H', LogicalKeyboardKey.keyH, width: 36),
                                    buildKey('J', 'J', LogicalKeyboardKey.keyJ, width: 36),
                                    buildKey('K', 'K', LogicalKeyboardKey.keyK, width: 36),
                                    buildKey('L', 'L', LogicalKeyboardKey.keyL, width: 36),
                                    buildKey(';', 'Semicolon', LogicalKeyboardKey.semicolon, width: 36),
                                    buildKey("'", 'Quote', LogicalKeyboardKey.quote, width: 36),
                                    buildKey('Enter', 'Enter', LogicalKeyboardKey.enter, width: 70),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                // QWERTY 第三列
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    buildKey('Shift', 'Shift', null, width: 80, isModifier: true, isShift: true),
                                    buildKey('Z', 'Z', LogicalKeyboardKey.keyZ, width: 36),
                                    buildKey('X', 'X', LogicalKeyboardKey.keyX, width: 36),
                                    buildKey('C', 'C', LogicalKeyboardKey.keyC, width: 36),
                                    buildKey('V', 'V', LogicalKeyboardKey.keyV, width: 36),
                                    buildKey('B', 'B', LogicalKeyboardKey.keyB, width: 36),
                                    buildKey('N', 'N', LogicalKeyboardKey.keyN, width: 36),
                                    buildKey('M', 'M', LogicalKeyboardKey.keyM, width: 36),
                                    buildKey(',', 'Comma', LogicalKeyboardKey.comma, width: 36),
                                    buildKey('.', 'Period', LogicalKeyboardKey.period, width: 36),
                                    buildKey('/', 'Slash', LogicalKeyboardKey.slash, width: 36),
                                    buildKey('Shift', 'Shift', null, width: 80, isModifier: true, isShift: true),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                // 最底列
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    buildKey('Ctrl', 'Control', null, width: 54, isModifier: true, isCtrl: true),
                                    buildKey('Win', 'Meta', LogicalKeyboardKey.meta, width: 44),
                                    buildKey('Alt', 'Alt', null, width: 44, isModifier: true, isAlt: true),
                                    buildKey('Space', 'Space', LogicalKeyboardKey.space, width: 220),
                                    buildKey('Alt', 'Alt', null, width: 44, isModifier: true, isAlt: true),
                                    buildKey('Win', 'Meta', LogicalKeyboardKey.meta, width: 44),
                                    buildKey('Ctrl', 'Control', null, width: 54, isModifier: true, isCtrl: true),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  _showKeyboardSettings();
                },
                child: Text('詳細設定', style: TextStyle(color: Colors.blue.shade400)),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t('close'), style: TextStyle(color: Colors.white)),
              ),
            ],
          );
        },
      ),
    );
  }

  String _getKeyName(LogicalKeyboardKey key) {
    final keyLabel = key.keyLabel;
    if (keyLabel.isNotEmpty) return keyLabel;

    // 特殊鍵處理
    if (key == LogicalKeyboardKey.f1) return 'F1';
    if (key == LogicalKeyboardKey.f2) return 'F2';
    if (key == LogicalKeyboardKey.f3) return 'F3';
    if (key == LogicalKeyboardKey.f4) return 'F4';
    if (key == LogicalKeyboardKey.f5) return 'F5';
    if (key == LogicalKeyboardKey.f6) return 'F6';
    if (key == LogicalKeyboardKey.f7) return 'F7';
    if (key == LogicalKeyboardKey.f8) return 'F8';
    if (key == LogicalKeyboardKey.f9) return 'F9';
    if (key == LogicalKeyboardKey.f10) return 'F10';
    if (key == LogicalKeyboardKey.f11) return 'F11';
    if (key == LogicalKeyboardKey.f12) return 'F12';
    if (key == LogicalKeyboardKey.digit0) return 'Digit 0';
    if (key == LogicalKeyboardKey.digit1) return 'Digit 1';
    if (key == LogicalKeyboardKey.digit2) return 'Digit 2';
    if (key == LogicalKeyboardKey.digit3) return 'Digit 3';
    if (key == LogicalKeyboardKey.digit4) return 'Digit 4';
    if (key == LogicalKeyboardKey.digit5) return 'Digit 5';
    if (key == LogicalKeyboardKey.digit6) return 'Digit 6';
    if (key == LogicalKeyboardKey.digit7) return 'Digit 7';
    if (key == LogicalKeyboardKey.digit8) return 'Digit 8';
    if (key == LogicalKeyboardKey.digit9) return 'Digit 9';
    if (key == LogicalKeyboardKey.minus) return 'Minus';
    if (key == LogicalKeyboardKey.equal) return 'Equal';
    if (key == LogicalKeyboardKey.comma) return 'Comma';

    return key.debugName ?? 'Unknown';
  }

  Widget _buildToolbarButton({
    required IconData icon,
    required String tooltip,
    VoidCallback? onPressed,
    bool disabled = false,
    bool highlight = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: disabled ? null : onPressed,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          width: 32,
          height: 32,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            color: highlight ? Colors.purple.shade900.withOpacity(0.5) : null,
          ),
          child: Icon(
            icon,
            size: 18,
            color: disabled
                ? Colors.grey.shade700
                : (highlight ? Colors.purple.shade300 : Colors.grey.shade400),
          ),
        ),
      ),
    );
  }

  /// 建構終端分頁項目
  Widget _buildTerminalTabItem(TerminalTab tab, int index, bool isActive) {
    return GestureDetector(
      onTap: () {
        setState(() {
          _activeTerminalTabIndex = index;
          _currentTabIndex = 0; // 切換到終端分頁
        });
        tab.focusNode.requestFocus();
      },
      onSecondaryTapDown: (details) {
        _showTabContextMenu(context, details.globalPosition, tab, index);
      },
      child: Container(
        padding: const EdgeInsets.only(left: 12, right: 4, top: 6, bottom: 6),
        decoration: BoxDecoration(
          color: isActive ? themeCardBackground : Colors.transparent,
          border: Border(
            bottom: BorderSide(
              color: isActive ? tab.tabColor : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Tab color indicator
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: tab.tabColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            // 圖示：AI 模式 / 連線 / 終端
            Icon(
              tab.showAIMode
                  ? Icons.auto_awesome
                  : (tab.isConnected ? Icons.cloud_done : Icons.terminal),
              size: 14,
              color: tab.showAIMode
                  ? Colors.purple.shade400
                  : (isActive ? tab.tabColor : themeTextSecondary),
            ),
            const SizedBox(width: 6),
            Text(
              tab.showAIMode ? 'AI' : (tab.connectedHost ?? tab.name),
              style: TextStyle(
                color: tab.showAIMode
                    ? Colors.purple.shade300
                    : (isActive ? themeTextPrimary : themeTextSecondary),
                fontSize: 12,
              ),
            ),
            const SizedBox(width: 8),
            // Close button (只有當分頁數 > 1 時顯示)
            if (_terminalTabs.length > 1)
              InkWell(
                onTap: () => _closeTerminalTab(index),
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    Icons.close,
                    size: 14,
                    color: isActive ? themeTextSecondary : themeTextMuted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showTabContextMenu(BuildContext context, Offset position, TerminalTab tab, int index) {
    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(position.dx, position.dy, position.dx, position.dy),
      color: themeCardBackground,
      items: [
        PopupMenuItem(
          value: 'rename',
          child: Row(
            children: [
              Icon(Icons.edit, size: 16, color: themeTextPrimary),
              const SizedBox(width: 8),
              Text('重新命名', style: TextStyle(color: themeTextPrimary)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'color',
          child: Row(
            children: [
              Icon(Icons.palette, size: 16, color: themeTextPrimary),
              const SizedBox(width: 8),
              Text('變更顏色', style: TextStyle(color: themeTextPrimary)),
            ],
          ),
        ),
        if (_terminalTabs.length > 1) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'close',
            child: Row(
              children: [
                Icon(Icons.close, size: 16, color: themeError),
                const SizedBox(width: 8),
                Text('關閉分頁', style: TextStyle(color: themeError)),
              ],
            ),
          ),
        ],
      ],
    ).then((value) {
      if (value == 'rename') {
        _showRenameTabDialog(tab, index);
      } else if (value == 'color') {
        _showTabColorPicker(tab, index);
      } else if (value == 'close') {
        _closeTerminalTab(index);
      }
    });
  }

  void _showRenameTabDialog(TerminalTab tab, int index) {
    final controller = TextEditingController(text: tab.name);
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: themeCardBackground,
        title: Text('重新命名分頁', style: TextStyle(color: themeTextPrimary)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(color: themeTextPrimary),
          decoration: InputDecoration(
            hintText: '輸入分頁名稱',
            hintStyle: TextStyle(color: themeTextMuted),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: themeBorder),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: themePrimary),
            ),
          ),
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) {
              setState(() {
                tab.name = value.trim();
              });
            }
            Navigator.pop(context);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('取消', style: TextStyle(color: themeTextSecondary)),
          ),
          TextButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                setState(() {
                  tab.name = controller.text.trim();
                });
              }
              Navigator.pop(context);
            },
            child: Text('確定', style: TextStyle(color: themePrimary)),
          ),
        ],
      ),
    );
  }

  void _showTabColorPicker(TerminalTab tab, int index) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: themeCardBackground,
        title: Text('選擇分頁顏色', style: TextStyle(color: themeTextPrimary)),
        content: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: TerminalTab.availableColors.map((color) {
            final isSelected = tab.tabColor.value == color.value;
            return InkWell(
              onTap: () {
                setState(() {
                  tab.tabColor = color;
                });
                Navigator.pop(context);
              },
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: isSelected
                      ? Border.all(color: Colors.white, width: 3)
                      : null,
                  boxShadow: isSelected
                      ? [BoxShadow(color: color.withOpacity(0.5), blurRadius: 8)]
                      : null,
                ),
                child: isSelected
                    ? const Icon(Icons.check, color: Colors.white, size: 18)
                    : null,
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildTab(String title, IconData icon, int index, {VoidCallback? onClose}) {
    final isSelected = _currentTabIndex == index;
    return InkWell(
      onTap: () => setState(() => _currentTabIndex = index),
      child: Container(
        padding: EdgeInsets.only(left: 16, right: onClose != null ? 4 : 16, top: 6, bottom: 6),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF2A2A3E) : Colors.transparent,
          border: Border(
            bottom: BorderSide(
              color: isSelected ? Colors.blue.shade400 : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 14, color: isSelected ? Colors.blue.shade400 : Colors.grey.shade500),
            const SizedBox(width: 6),
            Text(
              title,
              style: TextStyle(
                color: isSelected ? Colors.white : Colors.grey.shade500,
                fontSize: 12,
              ),
            ),
            if (onClose != null) ...[
              const SizedBox(width: 8),
              InkWell(
                onTap: onClose,
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    Icons.close,
                    size: 14,
                    color: isSelected ? Colors.grey.shade400 : Colors.grey.shade600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // 浮動視窗位置
  double _floatingWindowX = 20;
  double _floatingWindowY = 20;

  // 主內容區域 (AI 面板在最高層級，但側邊欄永遠在最左)
  Widget _buildMainContentWithAI() {
    final showAI = _terminalTabs.isNotEmpty && _terminalTabs[_activeTerminalTabIndex].showAIMode;

    // Terminal 內容區 (分頁 + 終端)
    Widget terminalContent = Expanded(
      child: Column(
        children: [
          // Tab Bar
          Container(
            height: 36,
            color: themeBackground,
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (int index = 0; index < _terminalTabs.length; index++)
                          _buildTerminalTabItem(_terminalTabs[index], index, index == _activeTerminalTabIndex && _currentTabIndex == 0),
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          child: InkWell(
                            onTap: _addTab,
                            borderRadius: BorderRadius.circular(4),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              child: Icon(Icons.add, size: 16, color: themeTextSecondary),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showDatabasePanel)
                  _buildTab('Database', Icons.storage, 1, onClose: () {
                    _dbService.disconnect();
                    setState(() {
                      _showDatabasePanel = false;
                      _currentTabIndex = 0;
                      _lastQueryResult = null;
                      _databases = [];
                      _tables = [];
                      _currentConnection = null;
                      _sidebarExpanded = true;
                    });
                  }),
              ],
            ),
          ),
          // Tab Content
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: _currentTabIndex == 0 ? _buildPureTerminalView() : _buildDatabasePanel(),
            ),
          ),
        ],
      ),
    );

    // 分隔線
    Widget hDivider = MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      child: GestureDetector(
        onVerticalDragUpdate: (d) => setState(() => _aiPanelHeight = (_aiPanelHeight + (_aiPanelPosition == 'top' ? d.delta.dy : -d.delta.dy)).clamp(_minAiPanelHeight, _maxAiPanelHeight)),
        onVerticalDragEnd: (_) => _saveAIPanelSettings(),
        child: Container(height: 5, color: Colors.grey.shade800, child: Center(child: Container(width: 40, height: 3, decoration: BoxDecoration(color: Colors.grey.shade600, borderRadius: BorderRadius.circular(2))))),
      ),
    );

    Widget vDivider = MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        onHorizontalDragUpdate: (d) => setState(() => _aiPanelWidth = (_aiPanelWidth + (_aiPanelPosition == 'left' ? d.delta.dx : -d.delta.dx)).clamp(_minAiPanelWidth, _maxAiPanelWidth)),
        onHorizontalDragEnd: (_) => _saveAIPanelSettings(),
        child: Container(width: 5, color: Colors.grey.shade800, child: Center(child: Container(width: 3, height: 40, decoration: BoxDecoration(color: Colors.grey.shade600, borderRadius: BorderRadius.circular(2))))),
      ),
    );

    // AI 面板
    Widget aiPanel = Container(
      width: (_aiPanelPosition == 'left' || _aiPanelPosition == 'right') ? _aiPanelWidth : null,
      height: (_aiPanelPosition == 'top' || _aiPanelPosition == 'bottom') ? _aiPanelHeight : null,
      color: const Color(0xFF1E1E2E),
      child: _buildFullAIPanel(isHorizontal: _aiPanelPosition == 'top' || _aiPanelPosition == 'bottom'),
    );

    // 主內容區 (不含側邊欄)
    Widget mainContent;

    if (!showAI) {
      // AI 關閉時，只顯示終端內容
      mainContent = terminalContent;
    } else if (_aiPanelPosition == 'window') {
      // 浮動視窗模式
      mainContent = Stack(
        children: [
          terminalContent,
          Positioned(
            left: _floatingWindowX,
            top: _floatingWindowY,
            width: _aiPanelWidth,
            height: _aiPanelHeight + 150,
            child: Material(
              elevation: 12,
              borderRadius: BorderRadius.circular(12),
              color: const Color(0xFF1E1E2E),
              child: Column(
                children: [
                  GestureDetector(
                    onPanUpdate: (d) => setState(() {
                      _floatingWindowX = (_floatingWindowX + d.delta.dx).clamp(0.0, MediaQuery.of(context).size.width - _aiPanelWidth);
                      _floatingWindowY = (_floatingWindowY + d.delta.dy).clamp(0.0, MediaQuery.of(context).size.height - 200);
                    }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade800,
                        borderRadius: const BorderRadius.only(topLeft: Radius.circular(12), topRight: Radius.circular(12)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.drag_indicator, size: 16, color: Colors.grey.shade500),
                          const SizedBox(width: 8),
                          const Text('AI 助手', style: TextStyle(color: Colors.white, fontSize: 13)),
                          const Spacer(),
                          IconButton(icon: Icon(Icons.swap_horiz, size: 16, color: Colors.grey.shade400), onPressed: _cycleAIPanelPosition, padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 24, minHeight: 24)),
                          IconButton(icon: const Icon(Icons.close, size: 16, color: Colors.white70), onPressed: () => setState(() => _terminalTabs[_activeTerminalTabIndex].showAIMode = false), padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 24, minHeight: 24)),
                        ],
                      ),
                    ),
                  ),
                  Expanded(child: ClipRRect(borderRadius: const BorderRadius.only(bottomLeft: Radius.circular(12), bottomRight: Radius.circular(12)), child: _buildFullAIPanel(isHorizontal: false))),
                ],
              ),
            ),
          ),
        ],
      );
    } else if (_aiPanelPosition == 'top') {
      mainContent = Column(children: [aiPanel, hDivider, terminalContent]);
    } else if (_aiPanelPosition == 'bottom') {
      mainContent = Column(children: [terminalContent, hDivider, aiPanel]);
    } else if (_aiPanelPosition == 'left') {
      // AI 在左側，但在側邊欄右邊
      mainContent = Row(children: [aiPanel, vDivider, terminalContent]);
    } else if (_aiPanelPosition == 'right') {
      mainContent = Row(children: [terminalContent, vDivider, aiPanel]);
    } else {
      mainContent = Column(children: [terminalContent, hDivider, aiPanel]);
    }

    // 最終佈局：側邊欄永遠在最左 + 主內容區
    return Row(
      children: [
        _buildSidebar(),
        Expanded(child: mainContent),
      ],
    );
  }

  // Terminal 與 AI 面板並排 (AI 在 terminal 框外) - 保留備用
  Widget _buildTerminalWithAIPanelOutside() {
    final showAI = _terminalTabs.isNotEmpty && _terminalTabs[_activeTerminalTabIndex].showAIMode;

    // Terminal 區域 (帶 padding 和框架)
    Widget terminalSection = Expanded(
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: _buildPureTerminalView(),
      ),
    );

    // 如果 AI 模式關閉，只顯示終端機
    if (!showAI) {
      return terminalSection;
    }

    // 浮動視窗模式 - 可拖曳
    if (_aiPanelPosition == 'window') {
      return Stack(
        children: [
          terminalSection,
          Positioned(
            left: _floatingWindowX,
            top: _floatingWindowY,
            width: _aiPanelWidth,
            height: _aiPanelHeight + 150,
            child: Material(
              elevation: 12,
              borderRadius: BorderRadius.circular(12),
              color: const Color(0xFF1E1E2E),
              child: Column(
                children: [
                  // 可拖曳的標題列
                  GestureDetector(
                    onPanUpdate: (details) {
                      setState(() {
                        _floatingWindowX += details.delta.dx;
                        _floatingWindowY += details.delta.dy;
                        // 限制在可視範圍內
                        _floatingWindowX = _floatingWindowX.clamp(0, MediaQuery.of(context).size.width - _aiPanelWidth);
                        _floatingWindowY = _floatingWindowY.clamp(0, MediaQuery.of(context).size.height - 200);
                      });
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade800,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(12),
                          topRight: Radius.circular(12),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.drag_indicator, size: 16, color: Colors.grey.shade500),
                          const SizedBox(width: 4),
                          Icon(Icons.smart_toy, size: 16, color: Colors.blue.shade400),
                          const SizedBox(width: 8),
                          const Text('AI 助手', style: TextStyle(color: Colors.white, fontSize: 13)),
                          const Spacer(),
                          IconButton(
                            icon: Icon(Icons.swap_horiz, size: 16, color: Colors.grey.shade400),
                            onPressed: _cycleAIPanelPosition,
                            tooltip: '切換位置',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, size: 16, color: Colors.white70),
                            onPressed: () => setState(() {
                              _terminalTabs[_activeTerminalTabIndex].showAIMode = false;
                            }),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: const BorderRadius.only(
                        bottomLeft: Radius.circular(12),
                        bottomRight: Radius.circular(12),
                      ),
                      child: _buildFullAIPanel(isHorizontal: false),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    // 可拖動分隔線
    Widget horizontalDivider = MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      child: GestureDetector(
        onVerticalDragUpdate: (details) {
          setState(() {
            if (_aiPanelPosition == 'bottom') {
              _aiPanelHeight = (_aiPanelHeight - details.delta.dy).clamp(_minAiPanelHeight, _maxAiPanelHeight);
            } else {
              _aiPanelHeight = (_aiPanelHeight + details.delta.dy).clamp(_minAiPanelHeight, _maxAiPanelHeight);
            }
          });
        },
        onVerticalDragEnd: (_) => _saveAIPanelSettings(),
        child: Container(
          height: 6,
          color: Colors.grey.shade800,
          child: Center(child: Container(width: 40, height: 3, decoration: BoxDecoration(color: Colors.grey.shade500, borderRadius: BorderRadius.circular(2)))),
        ),
      ),
    );

    Widget verticalDivider = MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        onHorizontalDragUpdate: (details) {
          setState(() {
            if (_aiPanelPosition == 'right') {
              _aiPanelWidth = (_aiPanelWidth - details.delta.dx).clamp(_minAiPanelWidth, _maxAiPanelWidth);
            } else {
              _aiPanelWidth = (_aiPanelWidth + details.delta.dx).clamp(_minAiPanelWidth, _maxAiPanelWidth);
            }
          });
        },
        onHorizontalDragEnd: (_) => _saveAIPanelSettings(),
        child: Container(
          width: 6,
          color: Colors.grey.shade800,
          child: Center(child: Container(width: 3, height: 40, decoration: BoxDecoration(color: Colors.grey.shade500, borderRadius: BorderRadius.circular(2)))),
        ),
      ),
    );

    // AI 面板
    Widget aiPanel = Container(
      width: (_aiPanelPosition == 'left' || _aiPanelPosition == 'right') ? _aiPanelWidth : null,
      height: (_aiPanelPosition == 'top' || _aiPanelPosition == 'bottom') ? _aiPanelHeight : null,
      color: const Color(0xFF1E1E2E),
      child: _buildFullAIPanel(isHorizontal: _aiPanelPosition == 'top' || _aiPanelPosition == 'bottom'),
    );

    // 上下分割
    if (_aiPanelPosition == 'top') {
      return Column(children: [aiPanel, horizontalDivider, terminalSection]);
    }
    if (_aiPanelPosition == 'bottom') {
      return Column(children: [terminalSection, horizontalDivider, aiPanel]);
    }

    // 左右分割
    if (_aiPanelPosition == 'left') {
      return Row(children: [aiPanel, verticalDivider, terminalSection]);
    }
    if (_aiPanelPosition == 'right') {
      return Row(children: [terminalSection, verticalDivider, aiPanel]);
    }

    // 預設底部
    return Column(children: [terminalSection, horizontalDivider, aiPanel]);
  }

  // 純終端機視圖 (不含 AI)
  Widget _buildPureTerminalView() {
    return Stack(
      children: [
        Listener(
          onPointerSignal: (event) {
            if (event is PointerScrollEvent && HardwareKeyboard.instance.isControlPressed) {
              if (event.scrollDelta.dy < 0) _zoomIn();
              else if (event.scrollDelta.dy > 0) _zoomOut();
            }
          },
          child: Listener(
            onPointerUp: (_) => Future.delayed(const Duration(milliseconds: 50), () => _onTerminalSelectionEnd()),
            child: Focus(
              onKeyEvent: (node, event) {
                // 只攔截 Alt 快捷鍵，Ctrl 完全不攔截（讓 screen/nano/vim 等程式正常運作）
                if (event is KeyDownEvent) {
                  final isAlt = HardwareKeyboard.instance.isAltPressed;
                  final isShift = HardwareKeyboard.instance.isShiftPressed;
                  final key = event.logicalKey;
                  final isLetterKey = key.keyId >= LogicalKeyboardKey.keyA.keyId && key.keyId <= LogicalKeyboardKey.keyZ.keyId;
                  final isNumberKey = key.keyId >= LogicalKeyboardKey.digit1.keyId && key.keyId <= LogicalKeyboardKey.digit9.keyId;
                  // 只攔截 Alt 組合鍵
                  if (isAlt && (isLetterKey || isNumberKey)) return KeyEventResult.handled;
                  if (isAlt && isShift && isLetterKey) return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: TerminalView(
                _terminal,
                key: ValueKey('terminal_${_activeTerminalTabIndex}_${_terminalTabs.isNotEmpty ? _terminalTabs[_activeTerminalTabIndex].id : "default"}'),
                controller: _terminalController,
                focusNode: _terminalFocusNode,
                autofocus: true,
                readOnly: false,
                hardwareKeyboardOnly: false,
                theme: _themes[_currentTheme] ?? _themes['Dracula']!,
                textStyle: TerminalStyle(fontFamily: _currentFont, fontSize: _fontSize),
                onSecondaryTapDown: (_, __) => _pasteFromClipboard(),
                onKeyEvent: _handleTerminalKeyEvent,
              ),
            ),
          ),
        ),
        if (_showTerminalCommandSearch) _buildTerminalCommandSearchOverlay(),
      ],
    );
  }

  Widget _buildTerminalArea() {
    final showAI = _terminalTabs.isNotEmpty && _terminalTabs[_activeTerminalTabIndex].showAIMode;

    // 終端機視圖
    Widget terminalView = Stack(
      children: [
        Listener(
          onPointerSignal: (event) {
            // Ctrl + 滾輪縮放
            if (event is PointerScrollEvent && HardwareKeyboard.instance.isControlPressed) {
              if (event.scrollDelta.dy < 0) {
                _zoomIn();
              } else if (event.scrollDelta.dy > 0) {
                _zoomOut();
              }
            }
          },
          child: Listener(
            onPointerUp: (_) {
              // 滑鼠放開時檢查是否有選取並自動複製
              Future.delayed(const Duration(milliseconds: 50), () {
                _onTerminalSelectionEnd();
              });
            },
            child: Focus(
              onKeyEvent: (node, event) {
                // 只攔截 Alt 快捷鍵，Ctrl 完全不攔截（讓 screen/nano/vim 等程式正常運作）
                if (event is KeyDownEvent) {
                  final isAlt = HardwareKeyboard.instance.isAltPressed;
                  final isShift = HardwareKeyboard.instance.isShiftPressed;
                  final key = event.logicalKey;

                  // 檢查是否為字母鍵 (A-Z) 或數字鍵 (1-9)
                  final isLetterKey = key.keyId >= LogicalKeyboardKey.keyA.keyId &&
                                      key.keyId <= LogicalKeyboardKey.keyZ.keyId;
                  final isNumberKey = key.keyId >= LogicalKeyboardKey.digit1.keyId &&
                                      key.keyId <= LogicalKeyboardKey.digit9.keyId;

                  // 只攔截 Alt 組合鍵
                  if (isAlt && (isLetterKey || isNumberKey)) {
                    return KeyEventResult.handled;
                  }
                  if (isAlt && isShift && isLetterKey) {
                    return KeyEventResult.handled;
                  }
                }
                return KeyEventResult.ignored;
              },
              child: TerminalView(
                _terminal,
                key: ValueKey('terminal_area_${_activeTerminalTabIndex}_${_terminalTabs.isNotEmpty ? _terminalTabs[_activeTerminalTabIndex].id : "default"}'),
                controller: _terminalController,
                focusNode: _terminalFocusNode,
                autofocus: true,
                readOnly: false,
                hardwareKeyboardOnly: false,
                theme: _themes[_currentTheme] ?? _themes['Dracula']!,
                textStyle: TerminalStyle(
                  fontFamily: _currentFont,
                  fontSize: _fontSize,
                ),
                onSecondaryTapDown: (_, __) => _pasteFromClipboard(),
                onKeyEvent: _handleTerminalKeyEvent,
              ),
            ),
          ),
        ),
        // 終端機指令搜尋 Overlay
        if (_showTerminalCommandSearch)
          _buildTerminalCommandSearchOverlay(),
      ],
    );

    // 如果 AI 模式關閉，只顯示終端機
    if (!showAI) {
      return terminalView;
    }

    // 浮動視窗模式
    if (_aiPanelPosition == 'window') {
      return Stack(
        children: [
          terminalView,
          Positioned(
            right: 20,
            bottom: 20,
            width: _aiPanelWidth,
            height: _aiPanelHeight + 100,
            child: Material(
              elevation: 8,
              borderRadius: BorderRadius.circular(12),
              color: const Color(0xFF1E1E2E),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: _buildFullAIPanel(isHorizontal: false),
              ),
            ),
          ),
        ],
      );
    }

    // 可拖動的水平分隔線 (上下模式)
    Widget horizontalDivider = MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      child: GestureDetector(
        onVerticalDragUpdate: (details) {
          setState(() {
            if (_aiPanelPosition == 'bottom') {
              _aiPanelHeight = (_aiPanelHeight - details.delta.dy).clamp(_minAiPanelHeight, _maxAiPanelHeight);
            } else {
              _aiPanelHeight = (_aiPanelHeight + details.delta.dy).clamp(_minAiPanelHeight, _maxAiPanelHeight);
            }
          });
        },
        onVerticalDragEnd: (_) => _saveAIPanelSettings(),
        child: Container(
          height: 6,
          color: Colors.transparent,
          child: Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade600,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );

    // 可拖動的垂直分隔線 (左右模式)
    Widget verticalDivider = MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        onHorizontalDragUpdate: (details) {
          setState(() {
            if (_aiPanelPosition == 'right') {
              _aiPanelWidth = (_aiPanelWidth - details.delta.dx).clamp(_minAiPanelWidth, _maxAiPanelWidth);
            } else {
              _aiPanelWidth = (_aiPanelWidth + details.delta.dx).clamp(_minAiPanelWidth, _maxAiPanelWidth);
            }
          });
        },
        onHorizontalDragEnd: (_) => _saveAIPanelSettings(),
        child: Container(
          width: 6,
          color: Colors.transparent,
          child: Center(
            child: Container(
              width: 4,
              height: 40,
              decoration: BoxDecoration(
                color: Colors.grey.shade600,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );

    // 上下分割模式
    if (_aiPanelPosition == 'top' || _aiPanelPosition == 'bottom') {
      final aiPanel = Container(
        height: _aiPanelHeight,
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E2E),
        ),
        child: _buildFullAIPanel(isHorizontal: true),
      );

      return Column(
        children: _aiPanelPosition == 'top'
            ? [aiPanel, horizontalDivider, Expanded(child: terminalView)]
            : [Expanded(child: terminalView), horizontalDivider, aiPanel],
      );
    }

    // 左右分割模式
    if (_aiPanelPosition == 'left' || _aiPanelPosition == 'right') {
      final aiPanel = Container(
        width: _aiPanelWidth,
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E2E),
        ),
        child: _buildFullAIPanel(isHorizontal: false),
      );

      return Row(
        children: _aiPanelPosition == 'left'
            ? [aiPanel, verticalDivider, Expanded(child: terminalView)]
            : [Expanded(child: terminalView), verticalDivider, aiPanel],
      );
    }

    // 預設底部
    return Column(
      children: [
        Expanded(child: terminalView),
        horizontalDivider,
        Container(
          height: _aiPanelHeight,
          decoration: BoxDecoration(
            color: const Color(0xFF1E1E2E),
          ),
          child: _buildFullAIPanel(isHorizontal: true),
        ),
      ],
    );
  }

  // Windows 底部輸入框 - 使用 EditableText 避免 Flutter bug
  String _winInputText = '';

  Widget _buildWindowsInputBar() {
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        border: Border(
          top: BorderSide(color: Colors.grey.shade800, width: 1),
        ),
      ),
      child: Row(
        children: [
          const SizedBox(width: 12),
          Text('> ', style: TextStyle(color: Colors.green.shade400, fontSize: 14, fontFamily: _currentFont)),
          Expanded(
            child: Focus(
              focusNode: _winImeFocusNode,
              autofocus: true,
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent || event is KeyRepeatEvent) {
                  final key = event.logicalKey;

                  if (key == LogicalKeyboardKey.enter) {
                    // 送出指令
                    if (_winInputText.isNotEmpty) {
                      _sendTextToTerminal(_winInputText);
                    }
                    _sendTextToTerminal('\n');
                    setState(() => _winInputText = '');
                    return KeyEventResult.handled;
                  } else if (key == LogicalKeyboardKey.backspace) {
                    if (_winInputText.isNotEmpty) {
                      setState(() {
                        _winInputText = _winInputText.substring(0, _winInputText.length - 1);
                      });
                    }
                    return KeyEventResult.handled;
                  } else if (event.character != null && event.character!.isNotEmpty) {
                    // 普通字元
                    final char = event.character!;
                    if (char.codeUnitAt(0) >= 32) { // 可見字元
                      setState(() => _winInputText += char);
                      return KeyEventResult.handled;
                    }
                  }
                }
                return KeyEventResult.ignored;
              },
              child: GestureDetector(
                onTap: () => _winImeFocusNode.requestFocus(),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    _winInputText.isEmpty ? '輸入指令...' : _winInputText,
                    style: TextStyle(
                      color: _winInputText.isEmpty ? Colors.grey.shade600 : Colors.white,
                      fontSize: 14,
                      fontFamily: _currentFont,
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.send, size: 18),
            color: Colors.blue.shade400,
            onPressed: () {
              if (_winInputText.isNotEmpty) {
                _sendTextToTerminal(_winInputText);
              }
              _sendTextToTerminal('\n');
              setState(() => _winInputText = '');
              _winImeFocusNode.requestFocus();
            },
          ),
        ],
      ),
    );
  }

  // Windows IME 輸入層 - 簡化版
  Widget _buildWindowsIMELayer() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        debugPrint('[Windows IME] Tap detected, requesting focus');
        _winImeFocusNode.requestFocus();
      },
      child: ColoredBox(
        color: Colors.transparent,
        child: TextField(
          controller: _winImeController,
          focusNode: _winImeFocusNode,
          autofocus: true,
          style: const TextStyle(
            color: Colors.transparent,
            fontSize: 16,
          ),
          cursorColor: Colors.transparent,
          cursorWidth: 0,
          decoration: const InputDecoration(
            border: InputBorder.none,
            isDense: true,
            contentPadding: EdgeInsets.zero,
          ),
          maxLines: 1,
          onChanged: (text) {
            debugPrint('[Windows IME] onChanged: "$text"');
            final composing = _winImeController.value.composing;

            if (composing.isValid && composing.start != composing.end) {
              final composingText = text.substring(composing.start, composing.end);
              debugPrint('[Windows IME] Composing: "$composingText"');
              setState(() => _winImeComposing = composingText);
            } else {
              setState(() => _winImeComposing = '');
              if (text.isNotEmpty) {
                debugPrint('[Windows IME] Sending: "$text"');
                _sendTextToTerminal(text);
                _winImeController.clear();
              }
            }
          },
          onSubmitted: (text) {
            debugPrint('[Windows IME] onSubmitted: "$text"');
            if (text.isNotEmpty) {
              _sendTextToTerminal(text);
            }
            _sendTextToTerminal('\n');
            _winImeController.clear();
            _winImeFocusNode.requestFocus();
          },
        ),
      ),
    );
  }

  // Windows 專用: Terminal + 透明 IME 輸入層
  Widget _buildWindowsTerminalWithIME() {
    return Stack(
      children: [
        // 底層: Terminal (只處理顯示，hardwareKeyboardOnly 處理英文)
        GestureDetector(
          onTap: () {
            _winImeFocusNode.requestFocus();
          },
          child: TerminalView(
            _terminal,
            key: ValueKey('terminal_win_${_activeTerminalTabIndex}_${_terminalTabs.isNotEmpty ? _terminalTabs[_activeTerminalTabIndex].id : "default"}'),
            controller: _terminalController,
            focusNode: _terminalFocusNode,
            autofocus: false,
            readOnly: true, // Windows: 終端機只顯示
            hardwareKeyboardOnly: true,
            theme: _themes[_currentTheme] ?? _themes['Dracula']!,
            textStyle: TerminalStyle(
              fontFamily: _currentFont,
              fontSize: _fontSize,
            ),
            onSecondaryTapDown: (_, __) => _pasteFromClipboard(),
            onKeyEvent: _handleTerminalKeyEvent,
          ),
        ),
        // 上層: 透明輸入框捕獲 IME 和所有按鍵
        Positioned.fill(
          child: GestureDetector(
            onTap: () => _winImeFocusNode.requestFocus(),
            behavior: HitTestBehavior.translucent,
            child: RawKeyboardListener(
              focusNode: FocusNode(),
              onKey: (event) {
                if (event is! RawKeyDownEvent) return;

                // 處理特殊鍵 (不影響 TextField 的文字輸入)
                final key = event.logicalKey;
                if (key == LogicalKeyboardKey.arrowUp) {
                  _sendTextToTerminal('\x1b[A');
                } else if (key == LogicalKeyboardKey.arrowDown) {
                  _sendTextToTerminal('\x1b[B');
                } else if (key == LogicalKeyboardKey.arrowRight) {
                  _sendTextToTerminal('\x1b[C');
                } else if (key == LogicalKeyboardKey.arrowLeft) {
                  _sendTextToTerminal('\x1b[D');
                } else if (key == LogicalKeyboardKey.home) {
                  _sendTextToTerminal('\x1b[H');
                } else if (key == LogicalKeyboardKey.end) {
                  _sendTextToTerminal('\x1b[F');
                } else if (key == LogicalKeyboardKey.escape) {
                  _sendTextToTerminal('\x1b');
                } else if (key == LogicalKeyboardKey.tab) {
                  _sendTextToTerminal('\t');
                } else if (key == LogicalKeyboardKey.delete) {
                  _sendTextToTerminal('\x1b[3~');
                }
              },
              child: TextField(
                controller: _winImeController,
                focusNode: _winImeFocusNode,
                autofocus: true,
                style: TextStyle(
                  color: Colors.transparent,
                  fontSize: 1,
                  height: 0.01,
                ),
                cursorColor: Colors.transparent,
                cursorWidth: 0,
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
                maxLines: 1,
                onChanged: (text) {
                  // 檢查是否正在 IME 組字
                  final composing = _winImeController.value.composing;
                  if (composing.isValid && composing.start != composing.end) {
                    setState(() {
                      _winImeComposing = text.substring(composing.start, composing.end);
                    });
                  } else {
                    setState(() => _winImeComposing = '');
                    // 非組字狀態，有新文字就送出
                    if (text.isNotEmpty) {
                      _sendTextToTerminal(text);
                      _winImeController.clear();
                    }
                  }
                },
                onSubmitted: (text) {
                  // Enter 鍵
                  if (text.isNotEmpty) {
                    _sendTextToTerminal(text);
                  }
                  _sendTextToTerminal('\n');
                  _winImeController.clear();
                  _winImeFocusNode.requestFocus();
                },
              ),
            ),
          ),
        ),
        // 組字提示 (右下角小框)
        if (_winImeComposing.isNotEmpty)
          Positioned(
            right: 10,
            bottom: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF2A2A3E),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: Colors.blue.shade400),
              ),
              child: Text(
                _winImeComposing,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: _fontSize,
                  fontFamily: _currentFont,
                ),
              ),
            ),
          ),
      ],
    );
  }

  // 發送文字到終端 (PTY/SSH)
  void _sendTextToTerminal(String text) {
    if (text.isEmpty || _terminalTabs.isEmpty) return;

    final tab = _terminalTabs[_activeTerminalTabIndex];
    final bytes = const Utf8Encoder().convert(text);

    if (tab.sshSession != null) {
      tab.sshSession!.write(bytes);
    } else if (tab.pty != null) {
      tab.pty!.write(bytes);
    } else if (_shellProcess != null) {
      _shellProcess!.stdin.add(bytes);
      tab.terminal.write(text); // 手動 echo
    }
  }

  // IME 中文輸入 Overlay (Alt+I 開啟)
  Widget _buildImeInputOverlay() {
    return Positioned(
      left: 20,
      right: 20,
      bottom: 20,
      child: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF2A2A3E),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.blue.shade400),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.3),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.keyboard, color: Colors.blue.shade400, size: 16),
                  const SizedBox(width: 8),
                  Text(
                    '中文輸入 (Alt+I 關閉)',
                    style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(Icons.close, size: 16, color: Colors.grey.shade500),
                    onPressed: () => setState(() => _showImeInput = false),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _imeController,
                      focusNode: _imeFocusNode,
                      style: TextStyle(color: Colors.white, fontSize: 16, fontFamily: _currentFont),
                      decoration: InputDecoration(
                        hintText: '輸入中文後按 Enter 發送...',
                        hintStyle: TextStyle(color: Colors.grey.shade600),
                        filled: true,
                        fillColor: const Color(0xFF1E1E2E),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      onSubmitted: (_) {
                        _sendImeText(sendEnter: true);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () => _sendImeText(sendEnter: true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blue.shade600,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                    child: const Text('發送', style: TextStyle(color: Colors.white)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // 隱藏的 IME 輸入框 - 用於捕獲鍵盤輸入（包含中文輸入法）
  Widget _buildHiddenImeInput() {
    return Focus(
      onKeyEvent: (node, event) {
        // 處理特殊按鍵（在 IME 輸入前攔截）
        if (event is KeyDownEvent || event is KeyRepeatEvent) {
          final key = event.logicalKey;

          // Ctrl 組合鍵
          if (HardwareKeyboard.instance.isControlPressed) {
            String? controlChar;
            if (key == LogicalKeyboardKey.keyC) {
              controlChar = '\x03'; // Ctrl+C
            } else if (key == LogicalKeyboardKey.keyD) {
              controlChar = '\x04'; // Ctrl+D
            } else if (key == LogicalKeyboardKey.keyZ) {
              controlChar = '\x1A'; // Ctrl+Z
            } else if (key == LogicalKeyboardKey.keyL) {
              controlChar = '\x0C'; // Ctrl+L (clear)
            } else if (key == LogicalKeyboardKey.keyA) {
              controlChar = '\x01'; // Ctrl+A
            } else if (key == LogicalKeyboardKey.keyE) {
              controlChar = '\x05'; // Ctrl+E
            } else if (key == LogicalKeyboardKey.keyU) {
              controlChar = '\x15'; // Ctrl+U
            } else if (key == LogicalKeyboardKey.keyK) {
              controlChar = '\x0B'; // Ctrl+K
            } else if (key == LogicalKeyboardKey.keyW) {
              controlChar = '\x17'; // Ctrl+W
            }

            if (controlChar != null) {
              _sendRawToTerminal(controlChar);
              return KeyEventResult.handled;
            }
          }

          // 方向鍵和特殊鍵
          String? escapeSeq;
          if (key == LogicalKeyboardKey.arrowUp) {
            escapeSeq = '\x1b[A';
          } else if (key == LogicalKeyboardKey.arrowDown) {
            escapeSeq = '\x1b[B';
          } else if (key == LogicalKeyboardKey.arrowRight) {
            escapeSeq = '\x1b[C';
          } else if (key == LogicalKeyboardKey.arrowLeft) {
            escapeSeq = '\x1b[D';
          } else if (key == LogicalKeyboardKey.home) {
            escapeSeq = '\x1b[H';
          } else if (key == LogicalKeyboardKey.end) {
            escapeSeq = '\x1b[F';
          } else if (key == LogicalKeyboardKey.delete) {
            escapeSeq = '\x1b[3~';
          } else if (key == LogicalKeyboardKey.pageUp) {
            escapeSeq = '\x1b[5~';
          } else if (key == LogicalKeyboardKey.pageDown) {
            escapeSeq = '\x1b[6~';
          } else if (key == LogicalKeyboardKey.insert) {
            escapeSeq = '\x1b[2~';
          } else if (key == LogicalKeyboardKey.tab) {
            escapeSeq = '\t';
          } else if (key == LogicalKeyboardKey.escape) {
            escapeSeq = '\x1b';
          } else if (key == LogicalKeyboardKey.backspace) {
            escapeSeq = '\x7f';
          } else if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
            escapeSeq = '\r';
          }

          // F1-F12 keys
          if (key == LogicalKeyboardKey.f1) escapeSeq = '\x1bOP';
          if (key == LogicalKeyboardKey.f2) escapeSeq = '\x1bOQ';
          if (key == LogicalKeyboardKey.f3) escapeSeq = '\x1bOR';
          if (key == LogicalKeyboardKey.f4) escapeSeq = '\x1bOS';
          if (key == LogicalKeyboardKey.f5) escapeSeq = '\x1b[15~';
          if (key == LogicalKeyboardKey.f6) escapeSeq = '\x1b[17~';
          if (key == LogicalKeyboardKey.f7) escapeSeq = '\x1b[18~';
          if (key == LogicalKeyboardKey.f8) escapeSeq = '\x1b[19~';
          if (key == LogicalKeyboardKey.f9) escapeSeq = '\x1b[20~';
          if (key == LogicalKeyboardKey.f10) escapeSeq = '\x1b[21~';
          if (key == LogicalKeyboardKey.f11) escapeSeq = '\x1b[23~';
          if (key == LogicalKeyboardKey.f12) escapeSeq = '\x1b[24~';

          if (escapeSeq != null) {
            _sendRawToTerminal(escapeSeq);
            _imeController.clear();
            return KeyEventResult.handled;
          }
        }

        return KeyEventResult.ignored;
      },
      child: TextField(
        controller: _imeController,
        focusNode: _imeFocusNode,
        autofocus: false,
        enableInteractiveSelection: false,
        showCursor: false,
        decoration: const InputDecoration(
          border: InputBorder.none,
          contentPadding: EdgeInsets.zero,
        ),
        style: const TextStyle(fontSize: 1, color: Colors.transparent),
        onChanged: (text) {
          _handleImeInput(text);
        },
      ),
    );
  }

  // 處理 IME 輸入（含注音/拼音組字偵測）
  void _handleImeInput(String text) {
    // 取消之前的防抖計時器
    _imeDebounceTimer?.cancel();

    if (text.isEmpty) {
      _lastImeText = '';
      return;
    }

    // 偵測是否包含注音符號（正在組字中）
    // 注音符號範圍：\u3100-\u312F，聲調：\u02CA\u02CB\u02C7\u02D9
    final bopomofoPattern = RegExp(r'[\u3100-\u312F\u02CA\u02CB\u02C7\u02D9]');
    final hasBopomofo = bopomofoPattern.hasMatch(text);

    if (hasBopomofo) {
      // 還在組字中，等待完成
      _lastImeText = text;
      return;
    }

    // 計算新增的文字
    String newChars = '';
    if (text.length > _lastImeText.length && text.startsWith(_lastImeText.replaceAll(bopomofoPattern, ''))) {
      // 新增字元
      newChars = text.substring(_lastImeText.replaceAll(bopomofoPattern, '').length);
    } else {
      // 完全不同的輸入（可能是組字完成）
      newChars = text;
    }

    if (newChars.isNotEmpty) {
      // 使用短暫延遲確保組字完成
      _imeDebounceTimer = Timer(const Duration(milliseconds: 50), () {
        // 再次檢查是否還在組字
        final currentText = _imeController.text;
        if (!bopomofoPattern.hasMatch(currentText) && currentText.isNotEmpty) {
          _sendRawToTerminal(currentText);
          _imeController.clear();
          _lastImeText = '';
        }
      });
    }

    _lastImeText = text;
  }

  // 直接發送原始字元到終端
  void _sendRawToTerminal(String text) {
    if (text.isEmpty || _terminalTabs.isEmpty) return;

    final tab = _terminalTabs[_activeTerminalTabIndex];
    final bytes = const Utf8Encoder().convert(text);

    if (tab.sshSession != null) {
      tab.sshSession!.write(bytes);
    } else if (tab.pty != null) {
      tab.pty!.write(bytes);
    } else if (_shellProcess != null) {
      _shellProcess!.stdin.add(bytes);
      tab.terminal.write(text);
    }
  }

  // 終端機指令搜尋 Overlay
  Widget _buildTerminalCommandSearchOverlay() {
    final filteredCommands = _terminalSearchQuery.isEmpty
        ? _linuxCommands.take(10).toList()
        : _linuxCommands.where((cmd) {
            final query = _terminalSearchQuery.toLowerCase();
            return cmd['cmd']!.toLowerCase().contains(query) ||
                   cmd['desc']!.toLowerCase().contains(query);
          }).take(10).toList();

    // 行內樣式 - 底部輸入框 + 上方下拉選單
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Material(
        color: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 指令建議列表 (從下往上顯示)
            if (filteredCommands.isNotEmpty)
              Container(
                constraints: const BoxConstraints(maxHeight: 250),
                margin: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1E2E),
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(8),
                    topRight: Radius.circular(8),
                  ),
                  border: Border.all(color: Colors.blue.shade700),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.3),
                      blurRadius: 8,
                      offset: const Offset(0, -4),
                    ),
                  ],
                ),
                child: ListView.builder(
                  shrinkWrap: true,
                  reverse: true,  // 從下往上顯示
                  itemCount: filteredCommands.length,
                  itemBuilder: (context, index) {
                    final realIndex = filteredCommands.length - 1 - index;
                    final cmd = filteredCommands[realIndex];
                    final isSelected = realIndex == _terminalSelectedIndex;
                    return InkWell(
                      onTap: () => _insertCommandToTerminal(cmd['cmd']!),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: isSelected ? Colors.blue.shade700.withOpacity(0.3) : Colors.transparent,
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: isSelected ? Colors.blue.shade700 : const Color(0xFF2A2A3E),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                cmd['cmd']!,
                                style: TextStyle(
                                  color: isSelected ? Colors.white : Colors.blue.shade300,
                                  fontFamily: _currentFont,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                cmd['desc']!,
                                style: TextStyle(
                                  color: Colors.grey.shade500,
                                  fontSize: 11,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (isSelected)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.blue.shade600,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text('Enter', style: TextStyle(color: Colors.white, fontSize: 9)),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            // 輸入框
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF252538),
                border: Border.all(color: Colors.blue.shade700, width: 2),
                borderRadius: filteredCommands.isEmpty
                    ? BorderRadius.circular(8)
                    : const BorderRadius.only(
                        bottomLeft: Radius.circular(8),
                        bottomRight: Radius.circular(8),
                      ),
              ),
              child: Row(
                children: [
                  Icon(Icons.search, color: Colors.blue.shade400, size: 18),
                  const SizedBox(width: 8),
                  Text('~', style: TextStyle(color: Colors.blue.shade400, fontSize: 16, fontWeight: FontWeight.bold, fontFamily: _currentFont)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Focus(
                      onKeyEvent: (node, event) {
                        if (event is KeyDownEvent) {
                          if (event.logicalKey == LogicalKeyboardKey.escape) {
                            setState(() => _showTerminalCommandSearch = false);
                            _terminalFocusNode.requestFocus();
                            return KeyEventResult.handled;
                          } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                            setState(() {
                              if (filteredCommands.isNotEmpty) {
                                _terminalSelectedIndex = (_terminalSelectedIndex + 1) % filteredCommands.length;
                              }
                            });
                            return KeyEventResult.handled;
                          } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                            setState(() {
                              if (filteredCommands.isNotEmpty) {
                                _terminalSelectedIndex = (_terminalSelectedIndex - 1 + filteredCommands.length) % filteredCommands.length;
                              }
                            });
                            return KeyEventResult.handled;
                          } else if (event.logicalKey == LogicalKeyboardKey.enter) {
                            if (filteredCommands.isNotEmpty) {
                              debugPrint('[CommandSearch] Enter pressed, inserting: ${filteredCommands[_terminalSelectedIndex]['cmd']}');
                              _insertCommandToTerminal(filteredCommands[_terminalSelectedIndex]['cmd']!);
                            }
                            return KeyEventResult.handled;
                          }
                        }
                        return KeyEventResult.ignored;
                      },
                      child: TextField(
                        controller: _terminalSearchController,
                        focusNode: _terminalSearchFocusNode,
                        autofocus: true,
                        style: TextStyle(color: Colors.white, fontSize: 14, fontFamily: _currentFont),
                        onChanged: (value) {
                          setState(() {
                            _terminalSearchQuery = value;
                            _terminalSelectedIndex = 0;
                          });
                        },
                        onSubmitted: (value) {
                          // 處理按下 Enter 的情況（作為備用）
                          if (filteredCommands.isNotEmpty) {
                            debugPrint('[CommandSearch] onSubmitted, inserting: ${filteredCommands[_terminalSelectedIndex]['cmd']}');
                            _insertCommandToTerminal(filteredCommands[_terminalSelectedIndex]['cmd']!);
                          }
                        },
                        decoration: InputDecoration(
                          hintText: '輸入指令搜尋 (如: ps, grep, find)...',
                          hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 快捷鍵提示
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildMiniShortcut('↑↓'),
                      const SizedBox(width: 4),
                      _buildMiniShortcut('Enter'),
                      const SizedBox(width: 4),
                      _buildMiniShortcut('ESC'),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }

  Widget _buildMiniShortcut(String key) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: Colors.grey.shade700),
      ),
      child: Text(key, style: TextStyle(color: Colors.grey.shade500, fontSize: 9)),
    );
  }

  // 快捷鍵提示
  Widget _buildShortcutHint(String key, String action) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: themeBackground,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: themeBorder),
          ),
          child: Text(key, style: TextStyle(color: themeTextMuted, fontSize: 10, fontFamily: _currentFont)),
        ),
        const SizedBox(width: 4),
        Text(action, style: TextStyle(color: themeTextMuted, fontSize: 11)),
      ],
    );
  }

  // 插入指令到終端
  void _insertCommandToTerminal(String command) {
    setState(() => _showTerminalCommandSearch = false);

    // 發送指令到終端（但不執行，只是輸入）
    final currentTab = _terminalTabs.isNotEmpty ? _terminalTabs[_activeTerminalTabIndex] : null;
    if (currentTab != null) {
      final bytes = const Utf8Encoder().convert(command);
      if (currentTab.sshSession != null) {
        currentTab.sshSession!.write(bytes);
      } else if (currentTab.pty != null) {
        currentTab.pty!.write(bytes);
      }
    } else {
      // 單終端模式
      final bytes = const Utf8Encoder().convert(command);
      if (_sshSession != null) {
        _sshSession!.write(bytes);
      } else if (_pty != null) {
        _pty!.write(bytes);
      }
    }

    // 恢復終端焦點
    if (currentTab != null) {
      currentTab.focusNode.requestFocus();
    } else {
      _terminalFocusNode.requestFocus();
    }
  }

  // AI 提示標籤 (放在 _buildTabAIView 之前)
  Widget _buildAIHintChip(String text) {
    final currentTab = _terminalTabs.isNotEmpty ? _terminalTabs[_activeTerminalTabIndex] : null;
    return InkWell(
      onTap: () {
        if (currentTab != null) {
          currentTab.aiInputController.text = text;
          currentTab.aiInputFocusNode.requestFocus();
        }
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: themeCardBackground,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: themeBorder),
        ),
        child: Text(
          text,
          style: TextStyle(color: themeTextSecondary, fontSize: 12),
        ),
      ),
    );
  }

  // AI 分頁視圖 (Claude Code CLI 風格)
  Widget _buildTabAIView() {
    if (_terminalTabs.isEmpty) return const SizedBox();
    final currentTab = _terminalTabs[_activeTerminalTabIndex];

    return Container(
      decoration: BoxDecoration(
        color: themeBackground,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          // Header - CLI 風格
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: themeSurfaceVariant,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(8),
                topRight: Radius.circular(8),
              ),
              border: Border(
                bottom: BorderSide(color: themeBorder, width: 1),
              ),
            ),
            child: Row(
              children: [
                // Agent 標題
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [themePrimary, themeAccent],
                        ),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Icon(Icons.auto_awesome, size: 14, color: Colors.white),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Tiprow Agent',
                      style: TextStyle(
                        color: themeTextPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFamily: _currentFont,
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                // 狀態指示
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _aiService.isAvailable
                        ? themeSuccess.withOpacity(0.15)
                        : themeError.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: _aiService.isAvailable ? themeSuccess : themeError,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _aiService.isAvailable ? _aiService.modelName : 'Offline',
                        style: TextStyle(
                          color: _aiService.isAvailable ? themeSuccess : themeError,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                // Token 使用量
                if (_sessionTokensUsed > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: themeTextMuted.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.token, size: 12, color: themeTextMuted),
                        const SizedBox(width: 4),
                        Text(
                          _formatTokenCount(_sessionTokensUsed),
                          style: TextStyle(
                            color: themeTextMuted,
                            fontSize: 10,
                            fontFamily: _currentFont,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                // AI 思考中動畫
                if (_aiProcessing) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: themePrimary.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CubeLoadingAnimation(size: 14, color: themePrimary),
                        const SizedBox(width: 6),
                        Text(
                          '思考中...',
                          style: TextStyle(
                            color: themePrimary,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const Spacer(),
                // 返回終端按鈕
                InkWell(
                  onTap: () {
                    setState(() {
                      currentTab.showAIMode = false;
                    });
                  },
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: themeBackground,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: themeBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.keyboard_return, size: 12, color: themeTextMuted),
                        const SizedBox(width: 4),
                        Text('Terminal', style: TextStyle(color: themeTextMuted, fontSize: 11)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // 設定按鈕
                InkWell(
                  onTap: _showAISettings,
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(Icons.settings, size: 16, color: themeTextMuted),
                  ),
                ),
                // 清除對話按鈕
                InkWell(
                  onTap: () {
                    setState(() {
                      currentTab.aiMessages.clear();
                      currentTab.pendingCommand = null;
                    });
                  },
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(Icons.delete_outline, size: 16, color: themeTextMuted),
                  ),
                ),
              ],
            ),
          ),

          // 對話區域 - CLI 風格
          Expanded(
            child: currentTab.aiMessages.isEmpty
                ? Container(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 歡迎訊息 - CLI 風格
                        Row(
                          children: [
                            Text(
                              '╭─',
                              style: TextStyle(color: themePrimary, fontSize: 14, fontFamily: _currentFont),
                            ),
                            Text(
                              ' Tiprow Agent ',
                              style: TextStyle(color: themePrimary, fontSize: 14, fontFamily: _currentFont, fontWeight: FontWeight.bold),
                            ),
                            Text(
                              '─────────────────────────',
                              style: TextStyle(color: themeBorder, fontSize: 14, fontFamily: _currentFont),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '│  AI 終端助手已就緒',
                                style: TextStyle(color: themeTextSecondary, fontSize: 13, fontFamily: _currentFont),
                              ),
                              Text(
                                '│  無需安裝任何套件，直接使用自然語言操作',
                                style: TextStyle(color: themeTextMuted, fontSize: 12, fontFamily: _currentFont),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '│  功能:',
                                style: TextStyle(color: themeTextSecondary, fontSize: 13, fontFamily: _currentFont),
                              ),
                              Text(
                                '│    • 自然語言轉換指令',
                                style: TextStyle(color: themeTextMuted, fontSize: 12, fontFamily: _currentFont),
                              ),
                              Text(
                                '│    • 錯誤分析與修復建議',
                                style: TextStyle(color: themeTextMuted, fontSize: 12, fontFamily: _currentFont),
                              ),
                              Text(
                                '│    • 系統管理輔助',
                                style: TextStyle(color: themeTextMuted, fontSize: 12, fontFamily: _currentFont),
                              ),
                              Text(
                                '│    • 按 ~ 快速搜尋 Linux 指令',
                                style: TextStyle(color: themeTextMuted, fontSize: 12, fontFamily: _currentFont),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Text(
                              '╰─',
                              style: TextStyle(color: themePrimary, fontSize: 14, fontFamily: _currentFont),
                            ),
                            Text(
                              '──────────────────────────────',
                              style: TextStyle(color: themeBorder, fontSize: 14, fontFamily: _currentFont),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        // 快速指令提示
                        Text(
                          '試試看:',
                          style: TextStyle(color: themeTextMuted, fontSize: 12),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _buildAIHintChip('列出所有檔案'),
                            _buildAIHintChip('查看系統資訊'),
                            _buildAIHintChip('搜尋錯誤日誌'),
                            _buildAIHintChip('這個錯誤怎麼解決'),
                            _buildAIHintChip('檢查硬碟空間'),
                            _buildAIHintChip('查看執行中的服務'),
                          ],
                        ),
                      ],
                    ),
                  )
                : SelectionArea(
                    child: ListView.builder(
                      controller: currentTab.aiScrollController,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      itemCount: currentTab.aiMessages.length,
                      itemBuilder: (context, index) {
                        final msg = currentTab.aiMessages[index];
                        return _buildAIMessageBubble(msg, currentTab);
                      },
                    ),
                  ),
          ),

          // 輸入區域 - 根據是否有待確認指令顯示不同介面
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: themeSurfaceVariant,
              borderRadius: const BorderRadius.only(
                bottomLeft: Radius.circular(8),
                bottomRight: Radius.circular(8),
              ),
              border: Border(
                top: BorderSide(color: themeBorder, width: 1),
              ),
            ),
            child: currentTab.pendingCommand != null
                // 待確認執行介面
                ? Focus(
                    autofocus: true,
                    onKeyEvent: (node, event) {
                      if (event is KeyDownEvent) {
                        if (event.logicalKey == LogicalKeyboardKey.enter) {
                          _confirmExecuteAICommand(currentTab);
                          return KeyEventResult.handled;
                        } else if (event.logicalKey == LogicalKeyboardKey.escape) {
                          _cancelAICommand(currentTab);
                          return KeyEventResult.handled;
                        }
                      }
                      return KeyEventResult.ignored;
                    },
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: themeSuccess.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: themeSuccess.withOpacity(0.3)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.play_circle_outline, size: 20, color: themeSuccess),
                              const SizedBox(width: 8),
                              Text(
                                '確認執行指令?',
                                style: TextStyle(
                                  color: themeSuccess,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: themeBackground,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              currentTab.pendingCommand!,
                              style: TextStyle(
                                color: themeSuccess,
                                fontSize: 13,
                                fontFamily: _currentFont,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: InkWell(
                                  onTap: () => _confirmExecuteAICommand(currentTab),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 10),
                                    decoration: BoxDecoration(
                                      color: themeSuccess,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        const Icon(Icons.check, size: 18, color: Colors.white),
                                        const SizedBox(width: 6),
                                        const Text(
                                          '執行',
                                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.white.withOpacity(0.2),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: const Text(
                                            'Enter',
                                            style: TextStyle(color: Colors.white, fontSize: 11),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: InkWell(
                                  onTap: () => _cancelAICommand(currentTab),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 10),
                                    decoration: BoxDecoration(
                                      color: themeError.withOpacity(0.1),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: themeError.withOpacity(0.3)),
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(Icons.close, size: 18, color: themeError),
                                        const SizedBox(width: 6),
                                        Text(
                                          '取消',
                                          style: TextStyle(color: themeError, fontWeight: FontWeight.w600),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: themeError.withOpacity(0.1),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            'Esc',
                                            style: TextStyle(color: themeError, fontSize: 11),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  )
                // 正常輸入框 (支援 ~ 觸發指令搜尋)
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 指令搜尋下拉選單
                      if (_showCommandSearch) ...[
                        Container(
                          constraints: const BoxConstraints(maxHeight: 250),
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: themeCardBackground,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: themePrimary.withOpacity(0.5)),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.3),
                                blurRadius: 8,
                                offset: const Offset(0, -4),
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // 標題
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: themePrimary.withOpacity(0.1),
                                  borderRadius: const BorderRadius.only(
                                    topLeft: Radius.circular(12),
                                    topRight: Radius.circular(12),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(Icons.terminal, size: 16, color: themePrimary),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Linux 指令搜尋',
                                      style: TextStyle(
                                        color: themePrimary,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      '↑↓ 選擇  Enter 確認  Esc 取消',
                                      style: TextStyle(
                                        color: themeTextMuted,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              // 指令列表
                              Flexible(
                                child: Builder(
                                  builder: (context) {
                                    final filteredCommands = _getFilteredCommands(_commandSearchQuery);
                                    if (filteredCommands.isEmpty) {
                                      return Container(
                                        padding: const EdgeInsets.all(16),
                                        child: Text(
                                          '找不到符合的指令',
                                          style: TextStyle(color: themeTextMuted, fontSize: 13),
                                        ),
                                      );
                                    }
                                    return ListView.builder(
                                      shrinkWrap: true,
                                      padding: const EdgeInsets.symmetric(vertical: 4),
                                      itemCount: filteredCommands.length,
                                      itemBuilder: (context, index) {
                                        final cmd = filteredCommands[index];
                                        final isSelected = index == _selectedCommandIndex;
                                        return InkWell(
                                          onTap: () => _selectCommand(currentTab, cmd['cmd']!),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                            decoration: BoxDecoration(
                                              color: isSelected ? themePrimary.withOpacity(0.2) : null,
                                            ),
                                            child: Row(
                                              children: [
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                  decoration: BoxDecoration(
                                                    color: themeBackground,
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: Text(
                                                    cmd['cmd']!,
                                                    style: TextStyle(
                                                      color: themeSuccess,
                                                      fontSize: 13,
                                                      fontFamily: _currentFont,
                                                      fontWeight: FontWeight.w500,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                                Expanded(
                                                  child: Text(
                                                    cmd['desc']!,
                                                    style: TextStyle(
                                                      color: themeTextSecondary,
                                                      fontSize: 12,
                                                    ),
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                if (isSelected)
                                                  Icon(Icons.keyboard_return, size: 14, color: themePrimary),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      // 輸入框
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          // 完整權限指示器 (左側)
                          if (_aiPermissionLevel == 'full')
                            Tooltip(
                              message: '完整權限模式 - AI 指令將自動執行',
                              child: Container(
                                margin: const EdgeInsets.only(right: 10, bottom: 4),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [themeSuccess.withOpacity(0.3), themeSuccess.withOpacity(0.2)],
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: themeSuccess, width: 1),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.bolt, color: themeSuccess, size: 18),
                                    const SizedBox(width: 4),
                                    Text(
                                      '自動',
                                      style: GoogleFonts.notoSansTc(
                                        color: themeSuccess,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          Expanded(
                            child: Focus(
                              onKeyEvent: (node, event) {
                                if (event is KeyDownEvent) {
                                  // 處理指令搜尋中的按鍵
                                  if (_showCommandSearch) {
                                    final filteredCommands = _getFilteredCommands(_commandSearchQuery);
                                    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                                      setState(() {
                                        _selectedCommandIndex = (_selectedCommandIndex - 1).clamp(0, filteredCommands.length - 1);
                                      });
                                      return KeyEventResult.handled;
                                    } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                                      setState(() {
                                        _selectedCommandIndex = (_selectedCommandIndex + 1).clamp(0, filteredCommands.length - 1);
                                      });
                                      return KeyEventResult.handled;
                                    } else if (event.logicalKey == LogicalKeyboardKey.enter) {
                                      if (filteredCommands.isNotEmpty) {
                                        _selectCommand(currentTab, filteredCommands[_selectedCommandIndex]['cmd']!);
                                      }
                                      return KeyEventResult.handled;
                                    } else if (event.logicalKey == LogicalKeyboardKey.escape) {
                                      setState(() {
                                        _showCommandSearch = false;
                                        _commandSearchQuery = '';
                                        _selectedCommandIndex = 0;
                                      });
                                      return KeyEventResult.handled;
                                    } else if (event.logicalKey == LogicalKeyboardKey.tab) {
                                      if (filteredCommands.isNotEmpty) {
                                        _selectCommand(currentTab, filteredCommands[_selectedCommandIndex]['cmd']!);
                                      }
                                      return KeyEventResult.handled;
                                    }
                                  }
                                  // 正常 Enter 發送訊息
                                  if (event.logicalKey == LogicalKeyboardKey.enter && !_showCommandSearch) {
                                    final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;
                                    if (!isShiftPressed && !_aiProcessing) {
                                      _sendTabAIMessage(currentTab);
                                      return KeyEventResult.handled;
                                    }
                                  }
                                }
                                return KeyEventResult.ignored;
                              },
                              child: TextField(
                                controller: currentTab.aiInputController,
                                focusNode: currentTab.aiInputFocusNode,
                                style: TextStyle(color: themeTextPrimary, fontSize: 14, fontFamily: _currentFont),
                                maxLines: 4,
                                minLines: 1,
                                onChanged: (value) {
                                  // 偵測 ~ 觸發指令搜尋 - 只有在開頭第一個字符時才觸發
                                  if (value == '~') {
                                    // ~ 是第一個字符，觸發搜尋模式
                                    setState(() {
                                      currentTab.aiInputController.text = '';
                                      _showCommandSearch = true;
                                      _commandSearchQuery = '';
                                      _selectedCommandIndex = 0;
                                    });
                                  } else if (_showCommandSearch) {
                                    // 在搜尋模式中，更新搜尋關鍵字
                                    setState(() {
                                      _commandSearchQuery = value;
                                      _selectedCommandIndex = 0;
                                    });
                                  }
                                },
                                decoration: InputDecoration(
                                  hintText: _showCommandSearch
                                      ? '搜尋指令...'
                                      : (_aiPermissionLevel == 'full'
                                          ? '輸入問題或指令... (完整權限 - 自動執行)'
                                          : '輸入問題或指令... (~ 搜尋指令)'),
                                  hintStyle: TextStyle(
                                    color: _aiPermissionLevel == 'full' && !_showCommandSearch
                                        ? themeSuccess.withOpacity(0.7)
                                        : themeTextMuted,
                                    fontSize: 14,
                                  ),
                                  filled: true,
                                  fillColor: themeBackground,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(color: themeBorder),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: _showCommandSearch
                                          ? themePrimary
                                          : (_aiPermissionLevel == 'full' ? themeSuccess.withOpacity(0.5) : themeBorder),
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(color: themePrimary, width: 2),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                  prefixIcon: Padding(
                                    padding: const EdgeInsets.only(left: 12, right: 8),
                                    child: Icon(
                                      _showCommandSearch ? Icons.search : Icons.chat_bubble_outline,
                                      size: 18,
                                      color: _showCommandSearch ? themePrimary : themeTextMuted,
                                    ),
                                  ),
                                  prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [themeAccent, themePrimary],
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: IconButton(
                              icon: _aiProcessing
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.send_rounded, size: 20),
                              color: Colors.white,
                              onPressed: _aiProcessing ? null : () => _sendTabAIMessage(currentTab),
                              padding: const EdgeInsets.all(10),
                              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  // AI 訊息 - Claude Code CLI 風格
  Widget _buildAIMessageBubble(AIMessage msg, TerminalTab tab) {
    // Terminal-like display style

    // 使用者輸入 - Simple prompt style
    if (msg.isUser) {
      return Container(
        margin: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '❯ ',
              style: TextStyle(
                color: themePrimary,
                fontSize: 14,
                fontFamily: _currentFont,
                fontWeight: FontWeight.bold,
              ),
            ),
            Expanded(
              child: SelectableText(
                msg.content,
                style: TextStyle(
                  color: themeTextPrimary,
                  fontSize: 14,
                  fontFamily: _currentFont,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Agent 執行步驟 - Terminal style
    if (msg.agentTool == 'execute' && msg.command != null) {
      return Container(
        margin: const EdgeInsets.only(bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 步驟說明 (如果有)
            if (msg.agentStep != null && msg.agentStep!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Row(
                  children: [
                    if (msg.isExecuting)
                      SizedBox(
                        width: 10,
                        height: 10,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: themeTextMuted,
                        ),
                      )
                    else
                      Text('●', style: TextStyle(color: themeSuccess, fontSize: 8)),
                    const SizedBox(width: 6),
                    Text(
                      msg.agentStep!,
                      style: TextStyle(
                        color: themeTextMuted,
                        fontSize: 12,
                        fontFamily: _currentFont,
                      ),
                    ),
                  ],
                ),
              ),
            // 指令
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '\$ ',
                  style: TextStyle(
                    color: themeSuccess,
                    fontSize: 14,
                    fontFamily: _currentFont,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Expanded(
                  child: SelectableText(
                    msg.command!,
                    style: TextStyle(
                      color: themeTextPrimary,
                      fontSize: 14,
                      fontFamily: _currentFont,
                    ),
                  ),
                ),
                InkWell(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: msg.command!));
                    _showCopyNotification();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(Icons.copy, size: 12, color: themeTextMuted),
                  ),
                ),
              ],
            ),
            // 輸出結果
            if (msg.commandOutput != null && msg.commandOutput!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 16, top: 2),
                child: SelectableText(
                  msg.commandOutput!,
                  style: TextStyle(
                    color: themeTextMuted,
                    fontSize: 12,
                    fontFamily: _currentFont,
                    height: 1.3,
                  ),
                  maxLines: 20,
                ),
              ),
            // 等待確認的操作按鈕
            if (!msg.isExecuting && msg.commandOutput == null && tab.pendingCommand == msg.command)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    InkWell(
                      onTap: () => _executeAgentCommand(tab, msg.command!),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: themeSuccess,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text('執行 (Y)', style: TextStyle(color: Colors.white, fontSize: 12)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => _cancelAgentCommand(tab),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          border: Border.all(color: themeError.withOpacity(0.5)),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text('取消 (N)', style: TextStyle(color: themeError, fontSize: 12)),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    // Agent 思考步驟 - Simple italic text
    if (msg.agentTool == 'think') {
      return Container(
        margin: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '◐ ',
              style: TextStyle(
                color: themeTextMuted,
                fontSize: 12,
                fontFamily: _currentFont,
              ),
            ),
            Expanded(
              child: SelectableText(
                msg.content,
                style: TextStyle(
                  color: themeTextMuted,
                  fontSize: 13,
                  fontFamily: _currentFont,
                  fontStyle: FontStyle.italic,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Agent 完成
    if (msg.agentTool == 'done') {
      return Container(
        margin: const EdgeInsets.only(bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '✓ ',
                  style: TextStyle(
                    color: themeSuccess,
                    fontSize: 14,
                    fontFamily: _currentFont,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  '完成',
                  style: TextStyle(
                    color: themeSuccess,
                    fontSize: 13,
                    fontFamily: _currentFont,
                  ),
                ),
              ],
            ),
            if (msg.content.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: SelectableText(
                  msg.content,
                  style: TextStyle(
                    color: themeTextSecondary,
                    fontSize: 13,
                    fontFamily: _currentFont,
                    height: 1.4,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    // Agent 錯誤
    if (msg.agentTool == 'error') {
      return Container(
        margin: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '✗ ',
              style: TextStyle(
                color: themeError,
                fontSize: 14,
                fontFamily: _currentFont,
                fontWeight: FontWeight.bold,
              ),
            ),
            Expanded(
              child: SelectableText(
                msg.content,
                style: TextStyle(
                  color: themeError,
                  fontSize: 13,
                  fontFamily: _currentFont,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 普通 AI 回應 (舊格式相容)
    final isExecuted = msg.content.startsWith('✓');
    final isCancelled = msg.content.startsWith('✗');

    if (isExecuted) {
      return Container(
        margin: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '✓ ',
              style: TextStyle(
                color: themeSuccess,
                fontSize: 14,
                fontFamily: _currentFont,
              ),
            ),
            Expanded(
              child: SelectableText(
                msg.content.substring(2),
                style: TextStyle(
                  color: themeSuccess,
                  fontSize: 13,
                  fontFamily: _currentFont,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (isCancelled) {
      return Container(
        margin: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '✗ ',
              style: TextStyle(
                color: themeError,
                fontSize: 14,
                fontFamily: _currentFont,
              ),
            ),
            Expanded(
              child: SelectableText(
                msg.content.length > 2 ? msg.content.substring(2) : '已取消',
                style: TextStyle(
                  color: themeError,
                  fontSize: 13,
                  fontFamily: _currentFont,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 一般文字回應 - Plain terminal text
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      child: SelectableText(
        msg.content,
        style: TextStyle(
          color: themeTextSecondary,
          fontSize: 13,
          fontFamily: _currentFont,
          height: 1.4,
        ),
      ),
    );
  }

  // 自動捲動 AI 對話到底部
  void _scrollAIToBottom(TerminalTab tab) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (tab.aiScrollController.hasClients) {
        tab.aiScrollController.animateTo(
          tab.aiScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // 格式化 Token 數量顯示 (中文格式)
  String _formatTokenCount(int count) {
    if (count >= 10000000) {
      return '${(count / 10000000).toStringAsFixed(0)} 千萬';
    } else if (count >= 10000) {
      return '${(count / 10000).toStringAsFixed(0)} 萬';
    } else if (count >= 1000) {
      return '${(count / 1000).toStringAsFixed(0)} 千';
    }
    return count.toString();
  }

  // 取得過濾後的指令列表
  List<Map<String, String>> _getFilteredCommands(String query) {
    if (query.isEmpty) {
      return _linuxCommands.take(20).toList();  // 顯示前 20 個
    }
    final lowerQuery = query.toLowerCase();
    return _linuxCommands.where((cmd) {
      return cmd['cmd']!.toLowerCase().contains(lowerQuery) ||
             cmd['desc']!.toLowerCase().contains(lowerQuery);
    }).take(15).toList();  // 最多顯示 15 個結果
  }

  // 處理指令選擇
  void _selectCommand(TerminalTab tab, String command) {
    setState(() {
      tab.aiInputController.text = command;
      tab.aiInputController.selection = TextSelection.fromPosition(
        TextPosition(offset: command.length),
      );
      _showCommandSearch = false;
      _commandSearchQuery = '';
      _selectedCommandIndex = 0;
    });
    tab.aiInputFocusNode.requestFocus();
  }

  // Agent 執行歷史
  List<Map<String, dynamic>> _agentHistory = [];
  String? _currentAgentTask;
  bool _agentAutoExecute = true;  // 自動執行模式

  // 發送 Tab AI 訊息 - Agent 模式
  Future<void> _sendTabAIMessage(TerminalTab tab) async {
    final text = tab.aiInputController.text.trim();
    if (text.isEmpty) return;

    print('[Agent] Starting task: $text');

    setState(() {
      tab.aiMessages.add(AIMessage(isUser: true, content: text));
      _aiProcessing = true;
      _agentHistory = [];
      _currentAgentTask = text;
    });
    tab.aiInputController.clear();
    _scrollAIToBottom(tab);

    // 記錄用戶請求到模型日誌
    await _saveAILog(type: 'request', content: text);

    // 開始 Agent 循環
    await _runAgentLoop(tab, text);
  }

  // Agent 循環執行
  Future<void> _runAgentLoop(TerminalTab tab, String task) async {
    int stepCount = 0;
    const maxSteps = 50;  // 增加步數上限，讓複雜任務能完成

    while (stepCount < maxSteps && _aiProcessing) {
      stepCount++;

      // 取得終端內容作為上下文
      final terminalContent = tab.terminal.buffer.getText();
      final contextLength = 2000;
      final context = terminalContent.length > contextLength
          ? terminalContent.substring(terminalContent.length - contextLength)
          : terminalContent;

      print('[Agent] Step $stepCount - Calling agent...');
      final result = await _aiService.runAgent(
        task: task,
        history: _agentHistory,
        context: context,
      );

      // 檢查用戶是否已按下停止
      if (!_aiProcessing) {
        debugPrint('[AI Agent] User stopped processing');
        return;
      }

      // 追蹤 Token 用量
      if (result.totalTokens != null) {
        _sessionTokensUsed += result.totalTokens!;
        // 更新持久化的 Token 用量
        await _updateTokenUsage(
          inputTokens: result.promptTokens ?? 0,
          outputTokens: result.completionTokens ?? 0,
        );
      }

      if (!result.success) {
        setState(() {
          _aiProcessing = false;
          tab.aiMessages.add(AIMessage(
            isUser: false,
            content: result.message ?? 'Agent error',
            agentTool: 'error',
          ));
        });
        _scrollAIToBottom(tab);
        return;
      }

      print('[Agent] Tool: ${result.tool}, Command: ${result.command}, Step: ${result.step}');

      if (result.tool == 'execute' && result.command != null) {
        final command = result.command!;
        final isDangerous = _isCommandDangerous(command);

        // 無權限模式 - 完全禁止
        if (_aiPermissionLevel == 'none') {
          setState(() {
            _aiProcessing = false;
            tab.aiMessages.add(AIMessage(
              isUser: false,
              content: 'AI 功能已停用',
              agentTool: 'error',
            ));
          });
          _scrollAIToBottom(tab);
          return;
        }

        // 只讀模式 - 不能執行指令
        if (_aiPermissionLevel == 'readonly') {
          setState(() {
            _aiProcessing = false;
            tab.aiMessages.add(AIMessage(
              isUser: false,
              content: '只讀模式下無法執行指令\n建議指令: $command',
              agentTool: 'error',
            ));
          });
          _scrollAIToBottom(tab);
          return;
        }

        // 如果是 approval 模式或危險指令，等待用戶確認
        if (_aiPermissionLevel == 'approval' || isDangerous) {
          setState(() {
            tab.aiMessages.add(AIMessage(
              isUser: false,
              content: isDangerous ? '⚠️ 危險指令需要確認: ${result.message ?? ''}' : (result.message ?? ''),
              command: command,
              agentTool: 'execute',
              agentStep: result.step,
              isExecuting: false,  // 等待確認，不是執行中
            ));
            // 設定待確認指令，暫停 Agent
            tab.pendingCommand = command;
            _aiProcessing = false;  // 暫停處理，等待用戶確認
          });
          _scrollAIToBottom(tab);

          // 記錄到歷史（等用戶確認後再繼續）
          _agentHistory.add({
            'type': 'command',
            'command': command,
            'message': result.message,
            'step': result.step,
          });
          return;  // 暫停循環，等待用戶按下執行
        }

        // Full 模式且非危險指令 - 直接執行
        final messageIndex = tab.aiMessages.length;
        setState(() {
          tab.aiMessages.add(AIMessage(
            isUser: false,
            content: result.message ?? '',
            command: command,
            agentTool: 'execute',
            agentStep: result.step,
            isExecuting: true,
          ));
        });
        _scrollAIToBottom(tab);

        // 記錄到歷史
        _agentHistory.add({
          'type': 'command',
          'command': command,
          'message': result.message,
          'step': result.step,
        });

        // 執行指令並捕獲輸出
        final output = await _executeAndCaptureOutput(tab, command);

        // 更新 UI 顯示結果
        setState(() {
          if (messageIndex < tab.aiMessages.length) {
            tab.aiMessages[messageIndex] = tab.aiMessages[messageIndex].copyWith(
              isExecuting: false,
              commandOutput: output,
            );
          }
        });
        _scrollAIToBottom(tab);

        // 記錄輸出到歷史
        _agentHistory.add({
          'type': 'result',
          'output': output,
        });

        // 短暫延遲讓 UI 更新
        await Future.delayed(const Duration(milliseconds: 500));

      } else if (result.tool == 'think') {
        // 添加思考訊息
        setState(() {
          tab.aiMessages.add(AIMessage(
            isUser: false,
            content: result.message ?? '',
            agentTool: 'think',
            agentStep: result.step,
          ));
        });
        _scrollAIToBottom(tab);

        // 記錄到歷史
        _agentHistory.add({
          'type': 'think',
          'message': result.message,
          'step': result.step,
        });

      } else if (result.tool == 'done') {
        // 任務完成
        final doneMessage = result.message ?? '任務完成';
        setState(() {
          _aiProcessing = false;
          _currentAgentStep = '✓ $doneMessage';
          tab.aiMessages.add(AIMessage(
            isUser: false,
            content: result.message ?? 'Task completed.',
            agentTool: 'done',
            agentStep: result.step,
          ));
        });
        _scrollAIToBottom(tab);

        // AI 輸出只顯示在對話框，不寫入終端機
        // (terminal 只用於執行指令)

        // 記錄完成結語到模型日誌
        await _saveAILog(type: 'complete', content: '✓ $doneMessage');

        // 30秒後清除狀態
        Future.delayed(const Duration(seconds: 30), () {
          if (mounted) setState(() => _currentAgentStep = '');
        });
        return;

      } else {
        // 未知工具，當作思考處理
        setState(() {
          tab.aiMessages.add(AIMessage(
            isUser: false,
            content: result.message ?? '',
            agentTool: 'think',
          ));
        });
        _scrollAIToBottom(tab);
      }
    }

    // 達到最大步數
    if (stepCount >= maxSteps) {
      setState(() {
        _aiProcessing = false;
        tab.aiMessages.add(AIMessage(
          isUser: false,
          content: '已達到最大步數限制 ($maxSteps)，任務暫停。',
          agentTool: 'error',
        ));
      });
      _scrollAIToBottom(tab);
    }
  }

  // 執行 Agent 待確認的指令
  Future<void> _executeAgentCommand(TerminalTab tab, String command) async {
    if (tab.pendingCommand == null) return;

    // 找到對應的訊息並更新為執行中
    final msgIndex = tab.aiMessages.indexWhere(
      (m) => m.command == command && m.agentTool == 'execute' && m.commandOutput == null
    );

    setState(() {
      tab.pendingCommand = null;
      _aiProcessing = true;
      if (msgIndex >= 0) {
        tab.aiMessages[msgIndex] = tab.aiMessages[msgIndex].copyWith(isExecuting: true);
      }
    });

    // 執行並捕獲輸出
    final output = await _executeAndCaptureOutput(tab, command);

    // 更新訊息顯示結果
    setState(() {
      if (msgIndex >= 0) {
        tab.aiMessages[msgIndex] = tab.aiMessages[msgIndex].copyWith(
          isExecuting: false,
          commandOutput: output,
        );
      }
    });
    _scrollAIToBottom(tab);

    // 記錄輸出到歷史
    _agentHistory.add({
      'type': 'result',
      'output': output,
    });

    // 繼續 Agent 循環
    if (_currentAgentTask != null) {
      await _runAgentLoop(tab, _currentAgentTask!);
    }
  }

  // 取消 Agent 指令
  void _cancelAgentCommand(TerminalTab tab) {
    setState(() {
      tab.pendingCommand = null;
      _aiProcessing = false;
      _currentAgentTask = null;
      _agentHistory = [];
      tab.aiMessages.add(AIMessage(
        isUser: false,
        content: '任務已取消',
        agentTool: 'error',
      ));
    });
    _scrollAIToBottom(tab);
  }

  // 執行指令並捕獲輸出
  Future<String> _executeAndCaptureOutput(TerminalTab tab, String command) async {
    debugPrint('[AI Execute] ========== 執行指令 ==========');
    debugPrint('[AI Execute] 指令: $command');
    debugPrint('[AI Execute] 全局 _sshSession: ${_sshSession != null}');
    debugPrint('[AI Execute] 全局 _pty: ${_pty != null}');
    debugPrint('[AI Execute] 全局 _shellProcess: ${_shellProcess != null}');
    debugPrint('[AI Execute] tab.sshSession: ${tab.sshSession != null}');
    debugPrint('[AI Execute] tab.pty: ${tab.pty != null}');
    debugPrint('[AI Execute] tab.shellProcess: ${tab.shellProcess != null}');
    debugPrint('[AI Execute] _currentConnection: $_currentConnection');
    debugPrint('[AI Execute] ================================');

    // 記錄執行前的終端內容長度
    final beforeContent = tab.terminal.buffer.getText();
    final beforeLength = beforeContent.length;

    // 發送指令到終端 (Windows PTY 需要 \r，SSH 使用 \n)
    // 重要：只使用當前 Tab 的 session，不使用全局狀態，避免跨 Tab 干擾
    final lineEnding = Platform.isWindows ? '\r' : '\n';
    final bytes = const Utf8Encoder().convert('$command$lineEnding');

    // 只使用當前 Tab 的連線，不使用全局狀態
    // 優先順序：tab SSH > tab PTY > tab shellProcess
    if (tab.sshSession != null) {
      // 當前 Tab 有 SSH 連線
      debugPrint('[AI Execute] 使用 tab.sshSession 發送指令');
      tab.sshSession!.write(bytes);
    } else if (tab.pty != null) {
      // 當前 Tab 有本地 PTY
      debugPrint('[AI Execute] 使用 tab.pty 發送指令');
      tab.pty!.write(bytes);
    } else if (tab.shellProcess != null) {
      // 當前 Tab 有 shellProcess (Windows fallback)
      debugPrint('[AI Execute] 使用 tab.shellProcess 發送指令');
      tab.shellProcess!.stdin.write('$command$lineEnding');
      await tab.shellProcess!.stdin.flush();
    } else {
      // 當前 Tab 沒有任何連線
      debugPrint('[AI Execute] 錯誤: 當前 Tab 沒有可用的 shell');
      tab.terminal.write('\r\n\x1B[31m[AI 錯誤] 無法執行指令 - 終端未連接\x1B[0m\r\n');
      tab.terminal.write('\x1B[33m請先連接到 SSH 或啟動本地 Shell\x1B[0m\r\n');
      return '錯誤: 終端未連接';
    }

    // 根據平台和指令類型調整等待時間
    int baseWaitTime = Platform.isWindows ? 1500 : 800;  // Windows 需要更長時間

    // 根據指令類型調整
    if (command.contains('grep') || command.contains('find') || command.contains('cat') ||
        command.contains('Get-') || command.contains('Select-')) {
      baseWaitTime += 500;
    } else if (command.contains('pip') || command.contains('npm') || command.contains('apt') ||
               command.contains('choco') || command.contains('winget')) {
      baseWaitTime = 5000;
    } else if (command.contains('systemctl') || command.contains('service') ||
               command.contains('Start-') || command.contains('Stop-')) {
      baseWaitTime = 2500;
    }

    // 智能等待：檢測輸出是否穩定
    String lastOutput = '';
    int stableCount = 0;
    const maxWaitLoops = 20;  // 最多等待 20 * 200ms = 4 秒

    await Future.delayed(Duration(milliseconds: baseWaitTime));

    for (int i = 0; i < maxWaitLoops; i++) {
      final currentContent = tab.terminal.buffer.getText();
      final currentOutput = currentContent.length > beforeLength
          ? currentContent.substring(beforeLength)
          : '';

      if (currentOutput == lastOutput && currentOutput.isNotEmpty) {
        stableCount++;
        if (stableCount >= 2) {
          // 輸出穩定了，可以繼續
          break;
        }
      } else {
        stableCount = 0;
        lastOutput = currentOutput;
      }

      await Future.delayed(const Duration(milliseconds: 200));
    }

    // 捕獲最終輸出
    final afterContent = tab.terminal.buffer.getText();
    String output = '';

    if (afterContent.length > beforeLength) {
      output = afterContent.substring(beforeLength);
      // 限制輸出長度
      if (output.length > 1500) {
        output = output.substring(0, 1500) + '\n... (truncated)';
      }
    }

    return output.trim();
  }

  // 確認執行 AI 指令
  void _confirmExecuteAICommand(TerminalTab tab) {
    if (tab.pendingCommand == null) return;

    final command = tab.pendingCommand!;

    // 發送指令到終端 (保持在 AI 模式，Windows PTY 需要 \r)
    final lineEnding = Platform.isWindows ? '\r' : '\n';
    final bytes = const Utf8Encoder().convert('$command$lineEnding');
    if (tab.sshSession != null) {
      tab.sshSession!.write(bytes);
    } else if (tab.pty != null) {
      tab.pty!.write(bytes);
    }

    // 記錄已執行
    setState(() {
      tab.aiMessages.add(AIMessage(
        isUser: false,
        content: '✓ 已執行: $command',
      ));
      tab.pendingCommand = null;  // 清除待確認指令
    });
    _scrollAIToBottom(tab);  // 自動捲動
  }

  // 取消執行 AI 指令
  void _cancelAICommand(TerminalTab tab) {
    setState(() {
      tab.aiMessages.add(AIMessage(
        isUser: false,
        content: '✗ 已取消執行',
      ));
      tab.pendingCommand = null;
    });
    _scrollAIToBottom(tab);  // 自動捲動
  }

  // 執行 Tab AI 指令 (從訊息氣泡點擊)
  void _executeTabAICommand(String command, TerminalTab tab) {
    // 發送指令到終端 (保持在 AI 模式，Windows PTY 需要 \r)
    final lineEnding = Platform.isWindows ? '\r' : '\n';
    final bytes = const Utf8Encoder().convert('$command$lineEnding');
    if (tab.sshSession != null) {
      tab.sshSession!.write(bytes);
    } else if (tab.pty != null) {
      tab.pty!.write(bytes);
    }

    // 記錄已執行並清除待確認指令
    setState(() {
      tab.aiMessages.add(AIMessage(
        isUser: false,
        content: '✓ 已執行: $command',
      ));
      tab.pendingCommand = null;
    });
    _scrollAIToBottom(tab);  // 自動捲動
  }

  KeyEventResult _handleKeyEvent(KeyEvent event) {
    final key = event.logicalKey;
    final isCtrl = HardwareKeyboard.instance.isControlPressed;
    final isAlt = HardwareKeyboard.instance.isAltPressed;

    // Ctrl combinations
    if (isCtrl) {
      if (key == LogicalKeyboardKey.keyC) {
        // 如果有選取文字，則複製；否則發送 SIGINT
        final selection = _terminalController.selection;
        if (selection != null) {
          final selectedText = _terminal.buffer.getText(selection);
          if (selectedText.isNotEmpty) {
            Clipboard.setData(ClipboardData(text: selectedText));
            _showCopyNotification();
            _terminalController.clearSelection();
            return KeyEventResult.handled;
          }
        }
        // 沒有選取，發送 Ctrl+C (SIGINT)
        _sendToTerminal('\x03');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyD) {
        _sendToTerminal('\x04');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyZ) {
        _sendToTerminal('\x1a');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyL) {
        _sendToTerminal('\x0c');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyA) {
        _sendToTerminal('\x01');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyE) {
        _sendToTerminal('\x05');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyU) {
        _sendToTerminal('\x15');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyK) {
        _sendToTerminal('\x0b');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyW) {
        _sendToTerminal('\x17');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyV) {
        _pasteFromClipboard();
        return KeyEventResult.handled;
      }
    }

    // Special keys
    if (key == LogicalKeyboardKey.enter) {
      _sendToTerminal('\r');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace) {
      _sendToTerminal('\x7f');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab) {
      _sendToTerminal('\t');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _sendToTerminal('\x1b');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete) {
      _sendToTerminal('\x1b[3~');
      return KeyEventResult.handled;
    }

    // Arrow keys
    if (key == LogicalKeyboardKey.arrowUp) {
      _sendToTerminal('\x1b[A');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _sendToTerminal('\x1b[B');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _sendToTerminal('\x1b[C');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _sendToTerminal('\x1b[D');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      _sendToTerminal('\x1b[H');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      _sendToTerminal('\x1b[F');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      _sendToTerminal('\x1b[5~');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      _sendToTerminal('\x1b[6~');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.insert) {
      _sendToTerminal('\x1b[2~');
      return KeyEventResult.handled;
    }

    // Function keys
    if (key == LogicalKeyboardKey.f1) {
      _sendToTerminal('\x1bOP');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f2) {
      _sendToTerminal('\x1bOQ');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f3) {
      _sendToTerminal('\x1bOR');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f4) {
      _sendToTerminal('\x1bOS');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f5) {
      _sendToTerminal('\x1b[15~');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f6) {
      _sendToTerminal('\x1b[17~');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f7) {
      _sendToTerminal('\x1b[18~');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f8) {
      _sendToTerminal('\x1b[19~');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f9) {
      _sendToTerminal('\x1b[20~');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f10) {
      _sendToTerminal('\x1b[21~');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f11) {
      _sendToTerminal('\x1b[23~');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f12) {
      _sendToTerminal('\x1b[24~');
      return KeyEventResult.handled;
    }

    // Let EditableText handle all text input (including ASCII, CJK)
    // Only special keys are handled here
    return KeyEventResult.ignored;
  }

  void _handleSpecialKey(RawKeyDownEvent event) {
    final key = event.logicalKey;

    // Ctrl+C - 如果有選取文字則複製，否則發送 SIGINT
    if (event.isControlPressed && key == LogicalKeyboardKey.keyC) {
      final selection = _terminalController.selection;
      if (selection != null) {
        final selectedText = _terminal.buffer.getText(selection);
        if (selectedText.isNotEmpty) {
          Clipboard.setData(ClipboardData(text: selectedText));
          _showCopyNotification();
          _terminalController.clearSelection();
          return;
        }
      }
      _sendToTerminal('\x03');
      return;
    }
    // Ctrl+D
    if (event.isControlPressed && key == LogicalKeyboardKey.keyD) {
      _sendToTerminal('\x04');
      return;
    }
    // Ctrl+Z
    if (event.isControlPressed && key == LogicalKeyboardKey.keyZ) {
      _sendToTerminal('\x1a');
      return;
    }
    // Ctrl+L (清屏)
    if (event.isControlPressed && key == LogicalKeyboardKey.keyL) {
      _sendToTerminal('\x0c');
      return;
    }
    // Tab
    if (key == LogicalKeyboardKey.tab) {
      _sendToTerminal('\t');
      return;
    }
    // Backspace
    if (key == LogicalKeyboardKey.backspace) {
      _sendToTerminal('\x7f');
      return;
    }
    // Delete
    if (key == LogicalKeyboardKey.delete) {
      _sendToTerminal('\x1b[3~');
      return;
    }
    // 方向鍵
    if (key == LogicalKeyboardKey.arrowUp) {
      _sendToTerminal('\x1b[A');
      return;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _sendToTerminal('\x1b[B');
      return;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _sendToTerminal('\x1b[C');
      return;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _sendToTerminal('\x1b[D');
      return;
    }
    // Home/End
    if (key == LogicalKeyboardKey.home) {
      _sendToTerminal('\x1b[H');
      return;
    }
    if (key == LogicalKeyboardKey.end) {
      _sendToTerminal('\x1b[F');
      return;
    }
    // Escape
    if (key == LogicalKeyboardKey.escape) {
      _sendToTerminal('\x1b');
      return;
    }
  }

  void _sendToTerminal(String text) {
    final bytes = const Utf8Encoder().convert(text);
    if (_sshSession != null) {
      _sshSession!.write(bytes);
    } else if (_pty != null) {
      _pty!.write(bytes);
    } else if (_shellProcess != null) {
      _shellProcess!.stdin.add(bytes);
      // 非 PTY 模式需要手動 echo
      if (!text.startsWith('\x1b') && !text.startsWith('\x03') && !text.startsWith('\x04')) {
        _terminal.write(text);
      }
    }
  }

  void _sendImeText({bool sendEnter = true}) {
    final text = _imeController.text;
    debugPrint('[IME] _sendImeText called, text: "$text", sendEnter: $sendEnter');

    if (text.isNotEmpty && _terminalTabs.isNotEmpty) {
      final tab = _terminalTabs[_activeTerminalTabIndex];
      // 準備要發送的文字 (加上換行符執行命令)
      final textToSend = sendEnter ? '$text\n' : text;
      final bytes = const Utf8Encoder().convert(textToSend);

      debugPrint('[IME] Sending ${bytes.length} bytes to terminal');
      debugPrint('[IME] tab.sshSession: ${tab.sshSession != null}, tab.pty: ${tab.pty != null}');

      // 發送文字到終端 (使用當前分頁的 session)
      if (tab.sshSession != null) {
        // SSH 連線模式
        debugPrint('[IME] Sending via SSH session');
        tab.sshSession!.write(bytes);
      } else if (tab.pty != null) {
        // PTY 模式
        debugPrint('[IME] Sending via PTY');
        tab.pty!.write(bytes);
      } else if (_shellProcess != null) {
        // Shell Process 模式 (舊的後備方案)
        debugPrint('[IME] Sending via Shell Process');
        _shellProcess!.stdin.add(bytes);
        // 手動 echo (非 PTY 模式)
        tab.terminal.write(textToSend);
      } else {
        debugPrint('[IME] ERROR: No active session to send text!');
        _showOverlayToast('無法發送：終端未連線', Icons.error, isSuccess: false);
      }
      _imeController.clear();
    }
    // 保持 IME 輸入框開啟，方便連續輸入
    _imeFocusNode.requestFocus();
  }

  Widget _buildDatabasePanel() {
    return Container(
      color: const Color(0xFF1E1E2E),
      child: Row(
        children: [
          // 左側：資料庫和資料表列表
          Container(
            width: 200,
            decoration: const BoxDecoration(
              color: Color(0xFF252535),
              border: Border(right: BorderSide(color: Color(0xFF3A3A4E))),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 資料庫標題
                Container(
                  padding: const EdgeInsets.all(12),
                  color: const Color(0xFF2A2A3E),
                  child: Row(
                    children: [
                      Icon(Icons.storage, size: 16, color: Colors.white),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _dbService.currentDatabase ?? '資料庫',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh, size: 14),
                        color: Colors.grey.shade500,
                        onPressed: () async {
                          _databases = await _dbService.getDatabases();
                          if (_dbService.currentDatabase != null) {
                            _tables = await _dbService.getTables();
                          }
                          setState(() {});
                        },
                        tooltip: '重新整理',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                      ),
                    ],
                  ),
                ),
                // 資料庫列表
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text('資料庫', style: TextStyle(color: Colors.white, fontSize: 11)),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: _databases.length,
                    itemBuilder: (context, index) {
                      final db = _databases[index];
                      final isSelected = db == _dbService.currentDatabase;
                      return ListTile(
                        dense: true,
                        visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                        leading: Icon(Icons.folder, size: 14, color: isSelected ? Colors.cyan.shade400 : Colors.grey.shade600),
                        title: Text(db, style: TextStyle(color: isSelected ? Colors.white : Colors.grey.shade400, fontSize: 11)),
                        selected: isSelected,
                        selectedTileColor: Colors.cyan.withOpacity(0.1),
                        onTap: () async {
                          try {
                            await _dbService.useDatabase(db);
                            _tables = await _dbService.getTables();
                            setState(() {});
                          } catch (e) {
                            _showOverlayToast('錯誤: $e', Icons.error);
                          }
                        },
                      );
                    },
                  ),
                ),
                const Divider(color: Color(0xFF3A3A4E), height: 1),
                // 資料表列表
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text('資料表', style: TextStyle(color: Colors.white, fontSize: 11)),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: _tables.length,
                    itemBuilder: (context, index) {
                      final table = _tables[index];
                      return ListTile(
                        dense: true,
                        visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                        leading: Icon(Icons.table_chart, size: 14, color: Colors.grey.shade600),
                        title: Text(table, style: TextStyle(color: Colors.white, fontSize: 11)),
                        onTap: () async {
                          // 點擊資料表直接查詢內容
                          _sqlController.text = 'SELECT * FROM `$table` LIMIT 100';
                          final result = await _dbService.executeQuery(_sqlController.text);
                          setState(() {
                            _currentTableName = table;
                            _lastQueryResult = result;
                            _originalRows = result.rows.map((r) => List<String>.from(r)).toList();
                            _editedCells.remove(table);  // 清除該表的編輯記錄
                          });
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          // 右側：SQL 編輯器和結果
          Expanded(
            child: Column(
              children: [
                // SQL 輸入區
                Container(
                  height: 100,
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: Color(0xFF252535),
                    border: Border(bottom: BorderSide(color: Color(0xFF3A3A4E))),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _sqlController,
                          maxLines: null,
                          expands: true,
                          style: GoogleFonts.firaCode(color: Colors.white, fontSize: 12),
                          decoration: InputDecoration(
                            hintText: 'SELECT * FROM table_name...',
                            hintStyle: TextStyle(color: Colors.grey.shade700),
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: const EdgeInsets.all(8),
                          ),
                        ),
                      ),
                      Column(
                        children: [
                          ElevatedButton.icon(
                            onPressed: () async {
                              if (_sqlController.text.isEmpty) return;
                              final result = await _dbService.executeQuery(_sqlController.text);
                              setState(() {
                                _lastQueryResult = result;
                                // 如果是 SELECT 語句，嘗試解析表名
                                final sql = _sqlController.text.toUpperCase();
                                if (sql.contains('SELECT') && sql.contains('FROM')) {
                                  final match = RegExp(r'FROM\s+`?(\w+)`?', caseSensitive: false)
                                      .firstMatch(_sqlController.text);
                                  if (match != null) {
                                    _currentTableName = match.group(1);
                                    _originalRows = result.rows.map((r) => List<String>.from(r)).toList();
                                  }
                                }
                              });
                            },
                            icon: const Icon(Icons.play_arrow, size: 14),
                            label: const Text('執行', style: TextStyle(fontSize: 11)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.blue.shade600,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            ),
                          ),
                          const SizedBox(height: 4),
                          if (_hasUnsavedDatabaseChanges)
                            ElevatedButton.icon(
                              onPressed: _saveDatabaseChanges,
                              icon: const Icon(Icons.save, size: 14),
                              label: const Text('儲存', style: TextStyle(fontSize: 11)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.orange.shade600,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              ),
                            )
                          else
                            TextButton(
                              onPressed: () {
                                _sqlController.clear();
                                setState(() {
                                  _lastQueryResult = null;
                                  _currentTableName = null;
                                  _originalRows = null;
                                });
                              },
                              child: Text('清除', style: TextStyle(color: Colors.white, fontSize: 10)),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                // 結果訊息
                if (_lastQueryResult != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    color: _lastQueryResult!.success ? Colors.blue.withOpacity(0.1) : Colors.red.withOpacity(0.1),
                    child: Row(
                      children: [
                        Icon(
                          _lastQueryResult!.success ? Icons.check_circle : Icons.error,
                          size: 14,
                          color: _lastQueryResult!.success ? Colors.blue.shade400 : Colors.red.shade400,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _lastQueryResult!.message,
                            style: TextStyle(
                              color: _lastQueryResult!.success ? Colors.blue.shade400 : Colors.red.shade400,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        if (_lastQueryResult!.rows.isNotEmpty)
                          Text(
                            '${_lastQueryResult!.rows.length} 筆資料',
                            style: TextStyle(color: Colors.white, fontSize: 11),
                          ),
                      ],
                    ),
                  ),
                // 結果表格
                Expanded(
                  child: _lastQueryResult == null
                      ? Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.table_chart, size: 48, color: Colors.grey.shade700),
                              const SizedBox(height: 16),
                              Text('點擊左側資料表或輸入 SQL 查詢', style: TextStyle(color: Colors.grey.shade600)),
                            ],
                          ),
                        )
                      : (_lastQueryResult!.rows.isEmpty || _lastQueryResult!.columns.isEmpty)
                          ? Center(
                              child: Text(
                                _lastQueryResult!.success
                                    ? (_lastQueryResult!.rows.isEmpty ? '查詢成功，無結果' : '查詢成功，${_lastQueryResult!.affectedRows} 筆受影響')
                                    : _lastQueryResult!.message,
                                style: TextStyle(color: _lastQueryResult!.success ? Colors.grey.shade500 : Colors.red.shade400),
                              ),
                            )
                          : Scrollbar(
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: SingleChildScrollView(
                                  child: DataTable(
                                    headingRowHeight: 36,
                                    dataRowMinHeight: 32,
                                    dataRowMaxHeight: 32,
                                    columnSpacing: 24,
                                    headingRowColor: WidgetStateProperty.all(const Color(0xFF2A2A3E)),
                                    dataRowColor: WidgetStateProperty.all(Colors.transparent),
                                    border: TableBorder.all(color: const Color(0xFF3A3A4E), width: 0.5),
                                    columns: _lastQueryResult!.columns.map((col) {
                                      return DataColumn(
                                        label: Text(col, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                                      );
                                    }).toList(),
                                    rows: _lastQueryResult!.rows.asMap().entries.map((entry) {
                                      final rowIndex = entry.key;
                                      final row = entry.value;
                                      return DataRow(
                                        cells: row.asMap().entries.map((cellEntry) {
                                          final colIndex = cellEntry.key;
                                          final cell = cellEntry.value;
                                          final colName = _lastQueryResult!.columns[colIndex];

                                          // 檢查此儲存格是否被編輯過
                                          final isEdited = _currentTableName != null &&
                                              _editedCells[_currentTableName]?[rowIndex]?[colName] != null;
                                          final displayValue = isEdited
                                              ? _editedCells[_currentTableName]![rowIndex]![colName]!
                                              : cell;

                                          return DataCell(
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 4),
                                              decoration: isEdited
                                                  ? BoxDecoration(
                                                      color: Colors.orange.withOpacity(0.2),
                                                      border: Border.all(color: Colors.orange, width: 1),
                                                    )
                                                  : null,
                                              child: Text(
                                                displayValue.length > 50 ? '${displayValue.substring(0, 50)}...' : displayValue,
                                                style: TextStyle(
                                                  color: isEdited ? Colors.orange.shade300 : Colors.white,
                                                  fontSize: 11,
                                                ),
                                              ),
                                            ),
                                            onTap: () => _editDatabaseCell(rowIndex, colIndex, colName, cell),
                                          );
                                        }).toList(),
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ),
                            ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 編輯資料庫儲存格
  void _editDatabaseCell(int rowIndex, int colIndex, String colName, String currentValue) {
    if (_currentTableName == null) {
      _showOverlayToast('請先選擇資料表', Icons.warning);
      return;
    }

    final controller = TextEditingController(text: currentValue);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.edit, color: Colors.blue.shade400, size: 20),
            const SizedBox(width: 8),
            Text('編輯 $colName', style: const TextStyle(color: Colors.white, fontSize: 14)),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: TextField(
            controller: controller,
            maxLines: 5,
            autofocus: true,
            style: GoogleFonts.firaCode(color: Colors.white, fontSize: 12),
            decoration: InputDecoration(
              hintText: '輸入新值...',
              hintStyle: TextStyle(color: Colors.grey.shade600),
              filled: true,
              fillColor: const Color(0xFF1E1E2E),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade700),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.blue.shade400),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('取消', style: TextStyle(color: Colors.grey.shade400)),
          ),
          ElevatedButton(
            onPressed: () {
              final newValue = controller.text;
              if (newValue != currentValue) {
                setState(() {
                  _editedCells[_currentTableName!] ??= {};
                  _editedCells[_currentTableName!]![rowIndex] ??= {};
                  _editedCells[_currentTableName!]![rowIndex]![colName] = newValue;
                });
              }
              Navigator.pop(context);
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.blue.shade600),
            child: const Text('確定', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // 儲存資料庫變更
  Future<void> _saveDatabaseChanges() async {
    if (_currentTableName == null || _editedCells[_currentTableName] == null) {
      _showOverlayToast('沒有變更需要儲存', Icons.info);
      return;
    }

    final edits = _editedCells[_currentTableName]!;
    if (edits.isEmpty) {
      _showOverlayToast('沒有變更需要儲存', Icons.info);
      return;
    }

    // 取得主鍵欄位（假設第一欄是主鍵）
    final columns = _lastQueryResult?.columns ?? [];
    if (columns.isEmpty || _originalRows == null) {
      _showOverlayToast('無法取得表格結構', Icons.error);
      return;
    }

    final primaryKey = columns.first;
    int successCount = 0;
    int errorCount = 0;

    for (final entry in edits.entries) {
      final rowIndex = entry.key;
      final cellEdits = entry.value;

      if (rowIndex >= _originalRows!.length) continue;

      final originalRow = _originalRows![rowIndex];
      final primaryKeyValue = originalRow[0];

      for (final cellEntry in cellEdits.entries) {
        final colName = cellEntry.key;
        final newValue = cellEntry.value;

        // 生成 UPDATE SQL
        final sql = "UPDATE `$_currentTableName` SET `$colName` = '${newValue.replaceAll("'", "''")}' WHERE `$primaryKey` = '${primaryKeyValue.replaceAll("'", "''")}'";

        _terminal.write('\x1B[90m[SQL] $sql\x1B[0m\r\n');

        final result = await _dbService.executeQuery(sql);
        if (result.success) {
          successCount++;
        } else {
          errorCount++;
          _terminal.write('\x1B[31m[錯誤] ${result.message}\x1B[0m\r\n');
        }
      }
    }

    // 清除編輯記錄
    _editedCells.remove(_currentTableName);

    // 重新載入資料
    if (_currentTableName != null) {
      final result = await _dbService.executeQuery('SELECT * FROM `$_currentTableName` LIMIT 100');
      setState(() {
        _lastQueryResult = result;
        _originalRows = result.rows.map((r) => List<String>.from(r)).toList();
      });
    }

    if (errorCount == 0) {
      _showOverlayToast('已儲存 $successCount 筆變更', Icons.check_circle);
    } else {
      _showOverlayToast('成功 $successCount 筆，失敗 $errorCount 筆', Icons.warning, isSuccess: false);
    }
  }

  // 檢查是否有未儲存的變更
  bool get _hasUnsavedDatabaseChanges {
    if (_currentTableName == null) return false;
    final edits = _editedCells[_currentTableName];
    return edits != null && edits.isNotEmpty;
  }

  Widget _buildSidebar() {
    if (!_sidebarExpanded) {
      return Container(
        width: 48,
        color: const Color(0xFF252535),
        child: Column(
          children: [
            const SizedBox(height: 8),
            IconButton(
              icon: const Icon(Icons.add, size: 20),
              color: Colors.blue.shade400,
              onPressed: _addConnection,
              tooltip: t('add_connection'),
            ),
            const Divider(color: Colors.grey, height: 24),
            ...['all', 'servers', 'databases', 'cloud', 'local'].map((cat) {
              return IconButton(
                icon: Icon(_getCategoryIcon(cat), size: 20),
                color: _selectedCategory == cat
                    ? Colors.blue.shade400
                    : Colors.grey.shade500,
                onPressed: () => setState(() => _selectedCategory = cat),
                tooltip: t(cat),
              );
            }),
          ],
        ),
      );
    }

    return Container(
      width: 180,
      color: const Color(0xFF252535),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Text(
                  t('connections'),
                  style: GoogleFonts.notoSansTc(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.add, size: 18),
                  color: Colors.blue.shade400,
                  onPressed: _addConnection,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  tooltip: t('add_connection'),
                ),
              ],
            ),
          ),

          // Categories
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                _buildCategoryItem('all', Icons.folder, t('all')),
                const SizedBox(height: 4),
                ..._connectionGroups.map((group) => _buildGroupItem(group)),
                const SizedBox(height: 8),
                // Remote Connections Section (RDP/VNC)
                _buildRemoteSection(),
              ],
            ),
          ),

        ],
      ),
    );
  }

  Widget _buildCategoryItem(String id, IconData icon, String title) {
    final isSelected = _selectedCategory == id;
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      decoration: BoxDecoration(
        color: isSelected ? Colors.blue.withOpacity(0.1) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
      ),
      child: ListTile(
        dense: true,
        leading: Icon(icon, size: 18, color: isSelected ? Colors.blue.shade400 : Colors.grey.shade500),
        title: Text(
          title,
          style: TextStyle(
            color: isSelected ? Colors.white : Colors.grey.shade400,
            fontSize: 12,
          ),
        ),
        onTap: () => setState(() => _selectedCategory = id),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _buildGroupItem(ConnectionGroup group) {
    return DragTarget<Map<String, dynamic>>(
      onWillAcceptWithDetails: (details) {
        final fromGroup = details.data['fromGroup'] as ConnectionGroup;
        return fromGroup != group;
      },
      onAcceptWithDetails: (details) {
        final conn = details.data['conn'] as Connection;
        final fromGroup = details.data['fromGroup'] as ConnectionGroup;
        setState(() {
          fromGroup.connections.remove(conn);
          group.connections.add(conn);
        });
        _saveConnections();
      },
      builder: (context, candidateData, rejectedData) {
        final isHovering = candidateData.isNotEmpty;
        return Theme(
          data: Theme.of(context).copyWith(
            dividerColor: Colors.transparent,
          ),
          child: Container(
            decoration: isHovering ? BoxDecoration(
              color: group.color.withOpacity(0.2),
              borderRadius: BorderRadius.circular(4),
            ) : null,
            child: ExpansionTile(
              leading: Icon(group.icon, size: 18, color: group.color),
              title: Text(
                group.name,
                style: TextStyle(color: Colors.white, fontSize: 12),
              ),
              tilePadding: const EdgeInsets.only(left: 8, right: 8),
              childrenPadding: EdgeInsets.zero,
              iconColor: group.color,
              collapsedIconColor: group.color.withOpacity(0.7),
              shape: const RoundedRectangleBorder(),
              collapsedShape: const RoundedRectangleBorder(),
        children: group.connections.isEmpty
            ? const <Widget>[]
            : group.connections.map((conn) {
                return Draggable<Map<String, dynamic>>(
                  data: {'conn': conn, 'fromGroup': group},
                  feedback: Material(
                    color: Colors.transparent,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF3A3A4E),
                        borderRadius: BorderRadius.circular(4),
                        boxShadow: [BoxShadow(color: Colors.black45, blurRadius: 8)],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(_getConnectionTypeIcon(conn.type), size: 14, color: _getConnectionTypeColor(conn.type)),
                          const SizedBox(width: 8),
                          Text(conn.name, style: const TextStyle(color: Colors.white, fontSize: 12)),
                        ],
                      ),
                    ),
                  ),
                  childWhenDragging: Opacity(
                    opacity: 0.3,
                    child: ListTile(
                      dense: true,
                      visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                      contentPadding: const EdgeInsets.only(left: 8, right: 8),
                      leading: Icon(_getConnectionTypeIcon(conn.type), size: 14, color: _getConnectionTypeColor(conn.type)),
                      minLeadingWidth: 14,
                      title: Text(conn.name, style: const TextStyle(color: Colors.white, fontSize: 12)),
                    ),
                  ),
                  child: GestureDetector(
                    onSecondaryTapDown: (details) {
                      _showConnectionContextMenu(context, details.globalPosition, conn, group);
                    },
                    child: ListTile(
                      dense: true,
                      visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                      contentPadding: const EdgeInsets.only(left: 8, right: 8),
                      leading: Icon(
                        _getConnectionTypeIcon(conn.type),
                        size: 14,
                        color: _getConnectionTypeColor(conn.type),
                      ),
                      minLeadingWidth: 14,
                      title: Text(
                        conn.name,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        conn.type,
                        style: TextStyle(color: Colors.grey.shade500, fontSize: 10),
                      ),
                      onTap: () => _connectTo(conn),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        );
      },
    );
  }

  Widget _buildRemoteSection() {
    final rdpConnections = _remoteConnections.where((c) => c.type == 'rdp').toList();
    final vncConnections = _remoteConnections.where((c) => c.type == 'vnc').toList();

    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        leading: Icon(Icons.desktop_windows, size: 18, color: Colors.purple.shade300),
        title: Text(
          t('remote'),
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
        tilePadding: const EdgeInsets.only(left: 8, right: 8),
        childrenPadding: EdgeInsets.zero,
        iconColor: Colors.purple.shade300,
        collapsedIconColor: Colors.purple.shade300.withOpacity(0.7),
        shape: const RoundedRectangleBorder(),
        collapsedShape: const RoundedRectangleBorder(),
        initiallyExpanded: true,
        children: [
          // RDP Connections
          if (rdpConnections.isNotEmpty)
            ExpansionTile(
              leading: Icon(Icons.computer, size: 16, color: Colors.blue.shade300),
              title: Text('RDP (${rdpConnections.length})', style: TextStyle(color: Colors.white, fontSize: 11)),
              tilePadding: const EdgeInsets.only(left: 20, right: 8),
              childrenPadding: EdgeInsets.zero,
              iconColor: Colors.blue.shade300,
              collapsedIconColor: Colors.blue.shade300.withOpacity(0.7),
              shape: const RoundedRectangleBorder(),
              collapsedShape: const RoundedRectangleBorder(),
              initiallyExpanded: true,
              children: rdpConnections.map((conn) => _buildRemoteConnectionItem(conn)).toList(),
            ),

          // VNC Connections
          if (vncConnections.isNotEmpty)
            ExpansionTile(
              leading: Icon(Icons.screen_share, size: 16, color: Colors.green.shade300),
              title: Text('VNC (${vncConnections.length})', style: TextStyle(color: Colors.white, fontSize: 11)),
              tilePadding: const EdgeInsets.only(left: 20, right: 8),
              childrenPadding: EdgeInsets.zero,
              iconColor: Colors.green.shade300,
              collapsedIconColor: Colors.green.shade300.withOpacity(0.7),
              shape: const RoundedRectangleBorder(),
              collapsedShape: const RoundedRectangleBorder(),
              initiallyExpanded: true,
              children: vncConnections.map((conn) => _buildRemoteConnectionItem(conn)).toList(),
            ),

          // 沒有連線時顯示提示
          if (rdpConnections.isEmpty && vncConnections.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Text(
                '點擊 + 新增遠端連線',
                style: TextStyle(color: Colors.grey.shade500, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRemoteConnectionItem(RemoteConnection conn) {
    return ListTile(
      dense: true,
      visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
      contentPadding: const EdgeInsets.only(left: 40, right: 8),
      title: Text(
        conn.name,
        style: TextStyle(color: Colors.white, fontSize: 11),
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${conn.host}:${conn.port}',
        style: TextStyle(color: Colors.grey.shade500, fontSize: 10),
        overflow: TextOverflow.ellipsis,
      ),
      trailing: PopupMenuButton<String>(
        icon: Icon(Icons.more_vert, size: 16, color: Colors.grey.shade400),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
        color: const Color(0xFF2A2A3E),
        onSelected: (value) async {
          if (value == 'edit') {
            _showEditRemoteConnectionDialog(conn);
          } else if (value == 'delete') {
            await _deleteRemoteConnection(conn.id);
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 'edit',
            child: Row(
              children: [
                Icon(Icons.edit, size: 16, color: Colors.white),
                const SizedBox(width: 8),
                Text(t('edit'), style: TextStyle(color: Colors.white, fontSize: 12)),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'delete',
            child: Row(
              children: [
                Icon(Icons.delete, size: 16, color: Colors.red.shade300),
                const SizedBox(width: 8),
                Text(t('delete'), style: TextStyle(color: Colors.white, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
      onTap: () => _connectRemote(conn),
    );
  }

  Future<void> _connectRemote(RemoteConnection conn) async {
    _showOverlayToast('正在連線到 ${conn.name}...', Icons.hourglass_empty);
    debugPrint('[Remote] Connecting to remote: ${conn.name} (id: ${conn.id}, type: ${conn.type})');

    // Get connection details with password
    final fullConn = await _remoteService.connect(conn.id);
    if (fullConn == null) {
      debugPrint('[Remote] Failed to get connection details from server');
      _showOverlayToast('無法取得連線資訊，請檢查後端服務', Icons.error);
      return;
    }

    debugPrint('[Remote] Got full connection: type=${fullConn.type}, host=${fullConn.host}:${fullConn.port}');
    debugPrint('[Remote] Username: ${fullConn.username}, hasPassword: ${fullConn.password != null && fullConn.password!.isNotEmpty}');

    if (fullConn.type == 'rdp') {
      // 使用 RDP 連線畫面
      _showOverlayToast('正在啟動 RDP...', Icons.desktop_windows);
      if (mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) => RDPConnectionScreen(
              host: fullConn.host,
              port: fullConn.port,
              username: fullConn.username,
              password: fullConn.password,
              domain: fullConn.domain,
              connectionName: fullConn.name,
              fullscreen: fullConn.fullscreen,
              screenWidth: fullConn.screenWidth,
              screenHeight: fullConn.screenHeight,
              colorDepth: fullConn.colorDepth,
              useWebAccount: fullConn.useWebAccount,
            ),
          ),
        );
        _showOverlayToast('RDP 連線畫面已開啟', Icons.check);
      }
    } else if (fullConn.type == 'vnc') {
      // 使用內建 VNC 檢視器
      _showOverlayToast('正在啟動 VNC...', Icons.screen_share);
      if (mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) => VNCViewerScreen(
              host: fullConn.host,
              port: fullConn.port,
              password: fullConn.password,
              connectionName: fullConn.name,
            ),
          ),
        );
        _showOverlayToast('VNC 連線已開啟', Icons.check);
      }
    }
  }

  Future<void> _deleteRemoteConnection(int id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Text(t('confirm_delete'), style: TextStyle(color: Colors.white)),
        content: Text(t('delete_remote_confirm'), style: TextStyle(color: Colors.grey.shade300)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: Text(t('delete'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final success = await _remoteService.deleteConnection(id);
      if (success) {
        await _loadRemoteConnections();
        _showOverlayToast('已刪除遠端連線', Icons.check);
      } else {
        _showOverlayToast('刪除失敗', Icons.error);
      }
    }
  }

  void _showAddRemoteConnectionDialog() {
    _showRemoteConnectionDialog(null);
  }

  void _showEditRemoteConnectionDialog(RemoteConnection conn) {
    _showRemoteConnectionDialog(conn);
  }

  void _showRemoteConnectionDialog(RemoteConnection? existingConn, {String? defaultType, bool quickConnect = false}) {
    final isEdit = existingConn != null;
    final nameController = TextEditingController(text: existingConn?.name ?? '');
    final hostController = TextEditingController(text: existingConn?.host ?? '');
    final defaultPort = (defaultType ?? existingConn?.type ?? 'rdp') == 'rdp' ? '3389' : '5900';
    final portController = TextEditingController(text: existingConn?.port.toString() ?? defaultPort);
    final usernameController = TextEditingController(text: existingConn?.username ?? '');
    final passwordController = TextEditingController();
    final domainController = TextEditingController(text: existingConn?.domain ?? '');
    String selectedType = defaultType ?? existingConn?.type ?? 'rdp';
    int colorDepth = existingConn?.colorDepth ?? 32;
    int screenWidth = existingConn?.screenWidth ?? 1920;
    int screenHeight = existingConn?.screenHeight ?? 1080;
    bool fullscreen = existingConn?.fullscreen ?? false;
    bool useWebAccount = existingConn?.useWebAccount ?? false;
    bool saveConnection = true; // 預設儲存連線

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Text(
            isEdit ? t('edit_remote') : t('add_remote'),
            style: GoogleFonts.notoSansTc(color: Colors.white),
          ),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Type Selection
                  Row(
                    children: [
                      Expanded(
                        child: RadioListTile<String>(
                          title: Row(
                            children: [
                              Icon(Icons.computer, size: 18, color: Colors.white),
                              const SizedBox(width: 8),
                              Text('RDP', style: TextStyle(color: Colors.white, fontSize: 13)),
                            ],
                          ),
                          value: 'rdp',
                          groupValue: selectedType,
                          onChanged: (v) {
                            setDialogState(() {
                              selectedType = v!;
                              portController.text = v == 'rdp' ? '3389' : '5900';
                            });
                          },
                          activeColor: Colors.blue.shade300,
                          dense: true,
                        ),
                      ),
                      Expanded(
                        child: RadioListTile<String>(
                          title: Row(
                            children: [
                              Icon(Icons.screen_share, size: 18, color: Colors.white),
                              const SizedBox(width: 8),
                              Text('VNC', style: TextStyle(color: Colors.white, fontSize: 13)),
                            ],
                          ),
                          value: 'vnc',
                          groupValue: selectedType,
                          onChanged: (v) {
                            setDialogState(() {
                              selectedType = v!;
                              portController.text = v == 'rdp' ? '3389' : '5900';
                            });
                          },
                          activeColor: Colors.green.shade300,
                          dense: true,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Name
                  TextField(
                    controller: nameController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: t('connection_name'),
                      labelStyle: TextStyle(color: Colors.grey.shade400),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: Colors.grey.shade600),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: Colors.purple.shade300),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Host and Port
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: hostController,
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            labelText: t('host'),
                            labelStyle: TextStyle(color: Colors.grey.shade400),
                            hintText: '192.168.1.100',
                            hintStyle: TextStyle(color: Colors.grey.shade600),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: Colors.grey.shade600),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 1,
                        child: TextField(
                          controller: portController,
                          style: const TextStyle(color: Colors.white),
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: t('port'),
                            labelStyle: TextStyle(color: Colors.grey.shade400),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: Colors.grey.shade600),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Username
                  TextField(
                    controller: usernameController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: t('username'),
                      labelStyle: TextStyle(color: Colors.grey.shade400),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: Colors.grey.shade600),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Password
                  TextField(
                    controller: passwordController,
                    style: const TextStyle(color: Colors.white),
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: isEdit ? t('password_new') : t('password'),
                      labelStyle: TextStyle(color: Colors.grey.shade400),
                      hintText: isEdit ? t('leave_empty_keep') : null,
                      hintStyle: TextStyle(color: Colors.grey.shade600),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: Colors.grey.shade600),
                      ),
                    ),
                  ),

                  // RDP specific options
                  if (selectedType == 'rdp') ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: domainController,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        labelText: t('domain'),
                        labelStyle: TextStyle(color: Colors.grey.shade400),
                        hintText: 'WORKGROUP',
                        hintStyle: TextStyle(color: Colors.grey.shade600),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: Colors.grey.shade600),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            value: colorDepth,
                            decoration: InputDecoration(
                              labelText: t('color_depth'),
                              labelStyle: TextStyle(color: Colors.grey.shade400),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(color: Colors.grey.shade600),
                              ),
                            ),
                            dropdownColor: const Color(0xFF2A2A3E),
                            style: const TextStyle(color: Colors.white),
                            items: [16, 24, 32].map((d) => DropdownMenuItem(
                              value: d,
                              child: Text('$d bit'),
                            )).toList(),
                            onChanged: (v) => setDialogState(() => colorDepth = v!),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: CheckboxListTile(
                            title: Text(t('fullscreen'), style: TextStyle(color: Colors.white, fontSize: 13)),
                            value: fullscreen,
                            onChanged: (v) => setDialogState(() => fullscreen = v!),
                            activeColor: Colors.purple.shade300,
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      title: Text('使用 Web 帳戶登入遠端電腦', style: TextStyle(color: Colors.white, fontSize: 13)),
                      subtitle: Text('適用於 Azure AD 或 Microsoft 帳戶', style: TextStyle(color: Colors.grey.shade500, fontSize: 11)),
                      value: useWebAccount,
                      onChanged: (v) => setDialogState(() => useWebAccount = v!),
                      activeColor: Colors.purple.shade300,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ],
                  // 儲存連線選項
                  if (!isEdit) ...[
                    const Divider(color: Colors.grey),
                    CheckboxListTile(
                      title: Text('儲存連線', style: TextStyle(color: Colors.white, fontSize: 13)),
                      subtitle: Text('將連線資訊儲存到側邊欄', style: TextStyle(color: Colors.grey.shade500, fontSize: 11)),
                      value: saveConnection,
                      onChanged: (v) => setDialogState(() => saveConnection = v!),
                      activeColor: Colors.purple.shade300,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: () async {
                if (nameController.text.isEmpty || hostController.text.isEmpty) {
                  _showOverlayToast(t('fill_required_fields'), Icons.warning);
                  return;
                }

                final connectionData = {
                  'name': nameController.text,
                  'type': selectedType,
                  'host': hostController.text,
                  'port': int.tryParse(portController.text) ?? (selectedType == 'rdp' ? 3389 : 5900),
                  'username': usernameController.text.isEmpty ? null : usernameController.text,
                  'password': passwordController.text.isEmpty ? null : passwordController.text,
                  'domain': domainController.text.isEmpty ? null : domainController.text,
                  'color_depth': colorDepth,
                  'screen_width': screenWidth,
                  'screen_height': screenHeight,
                  'fullscreen': fullscreen,
                  'use_web_account': useWebAccount,
                };

                final newConn = RemoteConnection(
                  id: 0,
                  name: connectionData['name'] as String,
                  type: connectionData['type'] as String,
                  host: connectionData['host'] as String,
                  port: connectionData['port'] as int,
                  username: connectionData['username'] as String?,
                  password: connectionData['password'] as String?,
                  domain: connectionData['domain'] as String?,
                  colorDepth: colorDepth,
                  screenWidth: screenWidth,
                  screenHeight: screenHeight,
                  fullscreen: fullscreen,
                  useWebAccount: useWebAccount,
                );

                // 如果需要儲存連線
                if (saveConnection && !isEdit) {
                  // 檢查是否已登入
                  final token = await _authService.getToken();
                  print('[Remote] Saving connection, token exists: ${token != null}');
                  if (token == null) {
                    _showOverlayToast('請先登入以儲存連線', Icons.warning);
                  } else {
                    // 確保 remote service 有最新的 token
                    _remoteService.setAuthToken(token);

                    print('[Remote] Creating connection: ${newConn.name}');
                    final created = await _remoteService.createConnection(newConn);
                    print('[Remote] Create result: ${created != null ? 'success' : 'failed'}');

                    if (created != null) {
                      await _loadRemoteConnections();
                      _showOverlayToast(t('remote_added'), Icons.check);
                    } else {
                      // 儲存失敗但仍可繼續連線
                      _showOverlayToast('儲存失敗，請檢查網路連線', Icons.warning);
                    }
                  }
                }

                // 編輯模式：更新連線
                if (isEdit) {
                  final success = await _remoteService.updateConnection(existingConn.id, connectionData);
                  if (success) {
                    Navigator.pop(context);
                    await _loadRemoteConnections();
                    _showOverlayToast(t('remote_updated'), Icons.check);
                  } else {
                    _showOverlayToast(t('operation_failed'), Icons.error);
                  }
                  return;
                }

                // quickConnect 模式：直接連線
                if (quickConnect) {
                  Navigator.pop(context);
                  if (selectedType == 'rdp') {
                    if (mounted) {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (context) => RDPConnectionScreen(
                            host: newConn.host,
                            port: newConn.port,
                            username: newConn.username,
                            password: newConn.password,
                            domain: newConn.domain,
                            connectionName: newConn.name,
                            fullscreen: newConn.fullscreen,
                            screenWidth: newConn.screenWidth,
                            screenHeight: newConn.screenHeight,
                            colorDepth: newConn.colorDepth,
                            useWebAccount: newConn.useWebAccount,
                          ),
                        ),
                      );
                    }
                  } else if (selectedType == 'vnc') {
                    if (mounted) {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (context) => VNCViewerScreen(
                            host: newConn.host,
                            port: newConn.port,
                            password: newConn.password,
                            connectionName: newConn.name,
                          ),
                        ),
                      );
                    }
                  }
                  return;
                }

                // 只儲存不連線
                Navigator.pop(context);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.purple.shade400,
                foregroundColor: Colors.white,
              ),
              child: Text(isEdit ? t('save') : t('add')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrialReminder() {
    return Positioned(
      right: 16,
      bottom: 16,
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 280,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF2A2A3E),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.orange.withOpacity(0.5)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.3),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.access_time, color: Colors.white, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    t('trial_reminder'),
                    style: GoogleFonts.notoSansTc(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 16),
                    color: Colors.grey.shade500,
                    onPressed: () => setState(() => _showTrialReminder = false),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              RichText(
                text: TextSpan(
                  style: GoogleFonts.notoSansTc(color: Colors.grey.shade400, fontSize: 13),
                  children: [
                    TextSpan(text: '${t('trial_days_remaining')}: '),
                    TextSpan(
                      text: '${widget.user.remainingDays} ${t('days')}',
                      style: TextStyle(
                        color: Colors.orange.shade400,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () {
                        // TODO: Open upgrade page
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.orange.shade400,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                      child: Text(t('upgrade_now'), style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => setState(() => _showTrialReminder = false),
                    child: Text(
                      t('dismiss'),
                      style: TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _getLicenseColor() {
    switch (widget.user.license.type) {
      case LicenseType.premium:
        return Colors.blue.shade400;
      case LicenseType.pro:
        return Colors.purple.shade400;
      case LicenseType.basic:
        return Colors.green.shade400;
      case LicenseType.trial:
        return Colors.orangeAccent;
      case LicenseType.expired:
        return Colors.red;
      case LicenseType.none:
        return Colors.grey;
    }
  }

  IconData _getCategoryIcon(String cat) {
    switch (cat) {
      case 'all':
        return Icons.folder;
      case 'servers':
        return Icons.dns;
      case 'databases':
        return Icons.storage;
      case 'cloud':
        return Icons.cloud;
      case 'local':
        return Icons.computer;
      default:
        return Icons.folder;
    }
  }

  IconData _getConnectionTypeIcon(String type) {
    switch (type) {
      case 'SSH':
        return Icons.terminal;
      case 'SFTP':
        return Icons.folder_open;
      case 'FTP':
        return Icons.cloud_upload;
      case 'MySQL':
      case 'MariaDB':
        return Icons.storage;
      case 'PostgreSQL':
        return Icons.table_chart;
      case 'MongoDB':
        return Icons.cloud;
      case 'Redis':
        return Icons.memory;
      case 'Telnet':
        return Icons.computer;
      case 'Rlogin':
        return Icons.login;
      case 'Serial':
        return Icons.usb;
      case 'VNC':
        return Icons.desktop_windows;
      case 'RDP':
        return Icons.laptop_windows;
      default:
        return Icons.link;
    }
  }

  Color _getConnectionTypeColor(String type) {
    switch (type) {
      case 'SSH':
        return Colors.green.shade400;
      case 'SFTP':
        return Colors.blue.shade400;
      case 'FTP':
        return Colors.cyan.shade400;
      case 'MySQL':
      case 'MariaDB':
        return Colors.orange.shade400;
      case 'PostgreSQL':
        return Colors.blue.shade600;
      case 'MongoDB':
        return Colors.green.shade600;
      case 'Redis':
        return Colors.red.shade400;
      case 'Telnet':
        return Colors.grey.shade400;
      case 'Rlogin':
        return Colors.amber.shade400;
      case 'Serial':
        return Colors.teal.shade400;
      case 'VNC':
        return Colors.purple.shade400;
      case 'RDP':
        return Colors.blue.shade300;
      default:
        return Colors.grey.shade400;
    }
  }

  // Menu Bar Builder
  Widget _buildMenuButton(String title, List<dynamic> items) {
    return PopupMenuButton<VoidCallback>(
      tooltip: '',
      offset: const Offset(0, 32),
      color: const Color(0xFF2A2A3E),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        child: Text(
          title,
          style: GoogleFonts.notoSansTc(color: Colors.grey.shade300, fontSize: 12),
        ),
      ),
      itemBuilder: (context) {
        List<PopupMenuEntry<VoidCallback>> menuItems = [];
        for (var item in items) {
          if (item is _MenuDivider) {
            // 不添加分隔線
            continue;
          } else {
            final menuItem = item as _MenuItem;
            menuItems.add(PopupMenuItem<VoidCallback>(
              value: menuItem.onTap,
              height: 36,
              child: Row(
                children: [
                  Icon(menuItem.icon, size: 16, color: Colors.grey.shade400),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      menuItem.title,
                      style: GoogleFonts.notoSansTc(color: Colors.white, fontSize: 12),
                    ),
                  ),
                  if (menuItem.shortcut != null)
                    Text(
                      menuItem.shortcut!,
                      style: GoogleFonts.firaCode(color: Colors.grey.shade500, fontSize: 10),
                    ),
                ],
              ),
            ));
          }
        }
        return menuItems;
      },
      onSelected: (callback) => callback(),
    );
  }

  // Menu Actions
  void _newTab() {
    _terminal.write('\r\n[New Tab - Coming Soon]\r\n');
  }

  void _newWindow() {
    _terminal.write('\r\n[New Window - Coming Soon]\r\n');
  }

  void _exitApp() {
    _pty?.kill();
    _shellProcess?.kill();
    exit(0);
  }

  // File Menu Actions
  void _showNewConnectionDialog() {
    _showAddConnectionDialog();
  }

  void _showAddConnectionDialog() {
    final nameController = TextEditingController();
    final hostController = TextEditingController();
    final portController = TextEditingController(text: '22');
    final userController = TextEditingController();
    final passwordController = TextEditingController();
    String connectionType = 'SSH';
    bool showPassword = false;
    String? selectedSshKeyId;

    // Serial port settings
    String serialPort = 'COM1';
    int baudRate = 9600;
    int dataBits = 8;
    int stopBits = 1;
    String parity = 'None';
    String flowControl = 'None';

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.add_link, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('new_connection'), style: const TextStyle(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 450,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Connection Type
                  Text(t('connection_type'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: connectionType,
                    dropdownColor: const Color(0xFF3A3A4E),
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    ),
                    items: ['SSH', 'Telnet', 'Rlogin', 'SFTP', 'FTP', 'Serial', 'Local Shell'].map((type) =>
                      DropdownMenuItem(value: type, child: Row(
                        children: [
                          Icon(_getConnectionTypeIcon(type), size: 16, color: _getConnectionTypeColor(type)),
                          const SizedBox(width: 8),
                          Text(type),
                        ],
                      ))
                    ).toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() {
                          connectionType = value;
                          if (value == 'SSH') portController.text = '22';
                          if (value == 'Telnet') portController.text = '23';
                          if (value == 'Rlogin') portController.text = '513';
                          if (value == 'SFTP') portController.text = '22';
                          if (value == 'FTP') portController.text = '21';
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 16),

                  // Connection Name
                  Text(t('name'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: nameController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'My Server',
                      hintStyle: TextStyle(color: Colors.grey.shade600),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Host
                  Text(t('host'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: hostController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: '192.168.1.1 or hostname',
                      hintStyle: TextStyle(color: Colors.grey.shade600),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Port
                  Text(t('port'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: portController,
                    style: const TextStyle(color: Colors.white),
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Username
                  Text(t('username'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: userController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'root',
                      hintStyle: TextStyle(color: Colors.grey.shade600),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Password
                  Text(t('password'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: passwordController,
                    style: const TextStyle(color: Colors.white),
                    obscureText: !showPassword,
                    decoration: InputDecoration(
                      hintText: '••••••••',
                      hintStyle: TextStyle(color: Colors.grey.shade600),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                      suffixIcon: IconButton(
                        icon: Icon(
                          showPassword ? Icons.visibility_off : Icons.visibility,
                          color: Colors.grey.shade500,
                          size: 20,
                        ),
                        onPressed: () => setDialogState(() => showPassword = !showPassword),
                      ),
                    ),
                  ),

                  // SSH Key Selection (僅在 SSH 連線時顯示)
                  if (connectionType == 'SSH') ...[
                    const SizedBox(height: 16),
                    Text('SSH 金鑰 (選填)', style: TextStyle(color: Colors.white, fontSize: 12)),
                    const SizedBox(height: 8),
                    FutureBuilder<List<Map<String, dynamic>>>(
                      future: _loadSSHKeysList(),
                      builder: (context, snapshot) {
                        final keys = snapshot.data ?? [];
                        return DropdownButtonFormField<String>(
                          value: selectedSshKeyId,
                          dropdownColor: const Color(0xFF3A3A4E),
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            hintText: '使用密碼認證',
                            hintStyle: TextStyle(color: Colors.grey.shade600),
                            enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                            focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                          ),
                          items: [
                            const DropdownMenuItem<String>(
                              value: null,
                              child: Text('無 (使用密碼)', style: TextStyle(color: Colors.grey)),
                            ),
                            ...keys.map((key) => DropdownMenuItem<String>(
                              value: key['id']?.toString() ?? key['name'] as String,
                              child: Row(
                                children: [
                                  Icon(Icons.vpn_key, size: 16, color: Colors.blue.shade400),
                                  const SizedBox(width: 8),
                                  Text(key['name'] as String),
                                  if (key['hasPassphrase'] == true) ...[
                                    const SizedBox(width: 8),
                                    Icon(Icons.lock, size: 12, color: Colors.orange.shade400),
                                  ],
                                ],
                              ),
                            )),
                          ],
                          onChanged: (value) {
                            setDialogState(() => selectedSshKeyId = value);
                          },
                        );
                      },
                    ),
                  ],

                  // Serial Port Settings (僅在 Serial 連線時顯示)
                  if (connectionType == 'Serial') ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade900.withOpacity(0.3),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.teal.shade400.withOpacity(0.5)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.usb, size: 16, color: Colors.teal.shade400),
                              const SizedBox(width: 8),
                              Text('串口設定', style: TextStyle(color: Colors.teal.shade400, fontWeight: FontWeight.bold)),
                            ],
                          ),
                          const SizedBox(height: 12),

                          // Serial Port (COM1, COM2, etc.)
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('串口', style: TextStyle(color: Colors.white, fontSize: 12)),
                                    const SizedBox(height: 4),
                                    DropdownButtonFormField<String>(
                                      value: serialPort,
                                      dropdownColor: const Color(0xFF3A3A4E),
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                                        focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.teal.shade400)),
                                      ),
                                      items: ['COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9', 'COM10'].map((p) =>
                                        DropdownMenuItem(value: p, child: Text(p))
                                      ).toList(),
                                      onChanged: (v) => setDialogState(() => serialPort = v!),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('波特率', style: TextStyle(color: Colors.white, fontSize: 12)),
                                    const SizedBox(height: 4),
                                    DropdownButtonFormField<int>(
                                      value: baudRate,
                                      dropdownColor: const Color(0xFF3A3A4E),
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                                        focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.teal.shade400)),
                                      ),
                                      items: [300, 1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200, 230400, 460800, 921600].map((b) =>
                                        DropdownMenuItem(value: b, child: Text('$b'))
                                      ).toList(),
                                      onChanged: (v) => setDialogState(() => baudRate = v!),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          // Data bits, Stop bits
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('數據位', style: TextStyle(color: Colors.white, fontSize: 12)),
                                    const SizedBox(height: 4),
                                    DropdownButtonFormField<int>(
                                      value: dataBits,
                                      dropdownColor: const Color(0xFF3A3A4E),
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                                        focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.teal.shade400)),
                                      ),
                                      items: [5, 6, 7, 8].map((d) =>
                                        DropdownMenuItem(value: d, child: Text('$d'))
                                      ).toList(),
                                      onChanged: (v) => setDialogState(() => dataBits = v!),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('停止位', style: TextStyle(color: Colors.white, fontSize: 12)),
                                    const SizedBox(height: 4),
                                    DropdownButtonFormField<int>(
                                      value: stopBits,
                                      dropdownColor: const Color(0xFF3A3A4E),
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                                        focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.teal.shade400)),
                                      ),
                                      items: [1, 2].map((s) =>
                                        DropdownMenuItem(value: s, child: Text('$s'))
                                      ).toList(),
                                      onChanged: (v) => setDialogState(() => stopBits = v!),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          // Parity, Flow Control
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('奇偶校驗', style: TextStyle(color: Colors.white, fontSize: 12)),
                                    const SizedBox(height: 4),
                                    DropdownButtonFormField<String>(
                                      value: parity,
                                      dropdownColor: const Color(0xFF3A3A4E),
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                                        focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.teal.shade400)),
                                      ),
                                      items: ['None', 'Odd', 'Even', 'Mark', 'Space'].map((p) =>
                                        DropdownMenuItem(value: p, child: Text(p))
                                      ).toList(),
                                      onChanged: (v) => setDialogState(() => parity = v!),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('流控制', style: TextStyle(color: Colors.white, fontSize: 12)),
                                    const SizedBox(height: 4),
                                    DropdownButtonFormField<String>(
                                      value: flowControl,
                                      dropdownColor: const Color(0xFF3A3A4E),
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                                        focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.teal.shade400)),
                                      ),
                                      items: ['None', 'Hardware (RTS/CTS)', 'Software (XON/XOFF)'].map((f) =>
                                        DropdownMenuItem(value: f, child: Text(f, style: TextStyle(fontSize: 12)))
                                      ).toList(),
                                      onChanged: (v) => setDialogState(() => flowControl = v!),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: () {
                if (nameController.text.trim().isEmpty || hostController.text.trim().isEmpty) {
                  return;
                }
                // Add connection to first group or create default group
                if (_connectionGroups.isEmpty) {
                  setState(() {
                    _connectionGroups.add(ConnectionGroup(
                      name: 'Default',
                      icon: Icons.folder,
                      connections: [],
                    ));
                  });
                }
                setState(() {
                  _connectionGroups[0].connections.add(Connection(
                    name: nameController.text.trim(),
                    host: hostController.text.trim(),
                    port: int.tryParse(portController.text) ?? 22,
                    username: userController.text.trim(),
                    password: passwordController.text.isEmpty ? null : passwordController.text,
                    sshKeyId: selectedSshKeyId,
                    type: connectionType,
                  ));
                });
                _saveConnections();
                Navigator.pop(context);
                _showOverlayToast(t('connection_added'), Icons.check_circle);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
              ),
              child: Text(t('add'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _saveSettings() async {
    // Save to local storage
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('font_size', _fontSize);
      await prefs.setString('font', _currentFont);
      await prefs.setString('theme', _currentTheme);
      await prefs.setBool('copy_on_select', _copyOnSelect);
      if (_screenshotSavePath.isNotEmpty) {
        await prefs.setString('screenshot_path', _screenshotSavePath);
      }
    } catch (e) {
      // Ignore save errors
    }

    // Save to backend (雲端同步)
    _saveSettingsToBackend();
  }

  Future<void> _saveSettingsToBackend() async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        print('[Settings] No auth token, skipping backend save');
        return;
      }

      final language = LocalizationService.currentLanguage.name;
      final settingsData = {
        'theme': _currentTheme,
        'font_family': _currentFont,
        'font_size': _fontSize,
        'copy_on_select': _copyOnSelect,
        'language': language,
      };

      print('[Settings] Saving to backend: $settingsData');

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/sync/settings'),
        headers: ApiConfig.authHeaders(token),
        body: jsonEncode(settingsData),
      ).timeout(const Duration(seconds: 5));

      print('[Settings] Backend response: ${response.statusCode} - ${response.body}');
    } catch (e) {
      print('[Settings] Error saving to backend: $e');
    }
  }

  /// 檢查是否有活動連線（包括當前分頁的 SSH 連線、全域 SSH、PTY 或 shell）
  bool _hasActiveConnection() {
    // 檢查當前分頁的 SSH 連線
    if (_terminalTabs.isNotEmpty && _activeTerminalTabIndex < _terminalTabs.length) {
      final currentTab = _terminalTabs[_activeTerminalTabIndex];
      if (currentTab.sshSession != null) return true;
      if (currentTab.pty != null) return true;
    }
    // 檢查全域連線
    if (_sshSession != null) return true;
    if (_pty != null) return true;
    if (_shellProcess != null) return true;
    if (_currentConnection != null) return true;
    return false;
  }

  void _disconnect() {
    if (_pty != null) {
      _pty!.kill();
      _pty = null;
    }
    if (_shellProcess != null) {
      _shellProcess!.kill();
      _shellProcess = null;
    }
    // 斷開當前分頁的 SSH 連線
    if (_terminalTabs.isNotEmpty && _activeTerminalTabIndex < _terminalTabs.length) {
      final currentTab = _terminalTabs[_activeTerminalTabIndex];
      if (currentTab.sshSession != null) {
        currentTab.sshSession!.close();
        currentTab.sshSession = null;
      }
      if (currentTab.pty != null) {
        currentTab.pty!.kill();
        currentTab.pty = null;
      }
    }
    // 斷開全域 SSH 連線
    if (_sshSession != null) {
      _sshSession!.close();
      _sshSession = null;
    }
    _currentConnection = null;
    _terminal.write('\r\n\x1B[33m[${t('disconnected')}]\x1B[0m\r\n');
    _showOverlayToast(t('disconnected'), Icons.link_off);
  }

  void _reconnect() {
    _disconnect();
    Future.delayed(const Duration(milliseconds: 500), () {
      _startShell();
      _terminal.write('\r\n\x1B[32m[${t('reconnected')}]\x1B[0m\r\n');
      _showOverlayToast(t('reconnected'), Icons.refresh);
    });
  }

  void _print() {
    _showOverlayToast(t('print_coming_soon'), Icons.print);
  }

  void _printPreview() {
    _showOverlayToast(t('print_preview_coming_soon'), Icons.preview);
  }

  void _pageSetup() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.settings_applications, color: Colors.white),
            const SizedBox(width: 12),
            Text(t('page_setup'), style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.aspect_ratio, color: Colors.grey),
              title: Text(t('page_size'), style: const TextStyle(color: Colors.white)),
              subtitle: Text('A4', style: TextStyle(color: Colors.white)),
            ),
            ListTile(
              leading: const Icon(Icons.crop_rotate, color: Colors.grey),
              title: Text(t('orientation'), style: const TextStyle(color: Colors.white)),
              subtitle: Text(t('portrait'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('close'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // Edit Menu Actions
  void _copyToClipboard() {
    final selection = _terminalController.selection;
    if (selection != null) {
      final text = _terminal.buffer.getText(selection);
      if (text.isNotEmpty) {
        Clipboard.setData(ClipboardData(text: text));
        _showCopyNotification();
      }
    }
  }

  void _showCopyNotification() {
    _showOverlayToast(t('copied'), Icons.content_copy);
  }

  void _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) {
      final text = data!.text!;
      final bytes = const Utf8Encoder().convert(text);

      // 處理當前分頁
      if (_terminalTabs.isNotEmpty && _activeTerminalTabIndex < _terminalTabs.length) {
        final currentTab = _terminalTabs[_activeTerminalTabIndex];

        // 優先使用當前分頁的 SSH 連線
        if (currentTab.sshSession != null) {
          currentTab.sshSession!.write(bytes);
          return;
        }

        // 使用當前分頁的 PTY
        if (currentTab.pty != null) {
          currentTab.pty!.write(bytes);
          return;
        }
      }

      // 備用：使用全域的 SSH 或 PTY (for backwards compatibility)
      if (_sshSession != null) {
        _sshSession!.write(bytes);
      } else if (_pty != null) {
        _pty!.write(bytes);
      } else if (_shellProcess != null) {
        _shellProcess!.stdin.add(bytes);
      }
    }
  }

  void _selectAll() {
    // Select all text in terminal buffer
    _showOverlayToast(t('select_all'), Icons.select_all);
  }

  void _clearTerminal() {
    _terminal.buffer.clear();
    _terminal.buffer.setCursor(0, 0);
  }

  void _clearScrollback() {
    _terminal.buffer.clear();
    _terminal.buffer.setCursor(0, 0);
    _showOverlayToast(t('scrollback_cleared'), Icons.cleaning_services);
  }

  void _showHostKeys() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.key, color: Colors.white),
            const SizedBox(width: 12),
            Text(t('host_keys'), style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t('known_hosts'), style: TextStyle(color: Colors.white, fontSize: 12)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1E2E),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  t('no_known_hosts'),
                  style: TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('close'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _showSSHWizard() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.auto_fix_high, color: Colors.white),
            const SizedBox(width: 12),
            Text(t('ssh_wizard'), style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 450,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t('ssh_wizard_desc'), style: TextStyle(color: Colors.white, fontSize: 13)),
              const SizedBox(height: 20),
              _buildWizardStep(1, t('wizard_step_1'), Icons.person, true),
              _buildWizardStep(2, t('wizard_step_2'), Icons.dns, false),
              _buildWizardStep(3, t('wizard_step_3'), Icons.vpn_key, false),
              _buildWizardStep(4, t('wizard_step_4'), Icons.check_circle, false),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _showAddConnectionDialog();
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.purple.shade400),
            child: Text(t('start_wizard'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Widget _buildWizardStep(int step, String title, IconData icon, bool isActive) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: isActive ? Colors.purple.shade400 : Colors.grey.shade700,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text('$step', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ),
          const SizedBox(width: 12),
          Icon(icon, color: isActive ? Colors.purple.shade400 : Colors.grey.shade500, size: 20),
          const SizedBox(width: 8),
          Text(title, style: TextStyle(color: isActive ? Colors.white : Colors.grey.shade500)),
        ],
      ),
    );
  }

  void _showLanguageDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.translate, color: Colors.white),
            const SizedBox(width: 12),
            Text(t('change_language'), style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildLanguageOption('English', AppLanguage.en, '🇺🇸'),
            _buildLanguageOption('中文', AppLanguage.zh, '🇹🇼'),
            _buildLanguageOption('日本語', AppLanguage.ja, '🇯🇵'),
          ],
        ),
      ),
    );
  }

  Widget _buildLanguageOption(String name, AppLanguage lang, String flag) {
    final isSelected = LocalizationService.currentLanguage == lang;
    return ListTile(
      leading: Text(flag, style: const TextStyle(fontSize: 24)),
      title: Text(name, style: TextStyle(color: Colors.white)),
      trailing: isSelected ? Icon(Icons.check, color: Colors.white) : null,
      onTap: () {
        _setLanguage(lang);
        Navigator.pop(context);
      },
    );
  }

  // View Menu Actions

  // AI 紀錄相關方法 - 按專案/對話分組
  Future<void> _loadAILogs() async {
    print('[AILog] Loading logs from SharedPreferences...');
    final prefs = await SharedPreferences.getInstance();
    final logsJson = prefs.getString('ai_logs_v2');
    print('[AILog] Raw logs JSON: ${logsJson != null ? "${logsJson.length} chars" : "null"}');
    if (logsJson != null) {
      try {
        _aiLogs = List<Map<String, dynamic>>.from(jsonDecode(logsJson));
        print('[AILog] Loaded ${_aiLogs.length} sessions');
      } catch (e) {
        print('[AILog] Error parsing logs: $e');
        _aiLogs = [];
      }
    } else {
      print('[AILog] No logs found in SharedPreferences');
      _aiLogs = [];
    }
  }

  Future<void> _saveAILog({
    required String type, // 'request', 'response', 'execute', 'error', 'result'
    required String content,
    String? command,
    String? result,
  }) async {
    print('[AILog] Saving log: type=$type, content=${content.substring(0, content.length > 50 ? 50 : content.length)}...');

    final now = DateTime.now();
    final logEntry = {
      'timestamp': now.toIso8601String(),
      'type': type,
      'content': content,
      if (command != null) 'command': command,
      if (result != null) 'result': result,
    };

    // 如果是 request 類型，開始新的對話專案
    if (type == 'request') {
      // 創建新的專案/對話
      final sessionTitle = content.length > 30 ? '${content.substring(0, 30)}...' : content;
      _currentAISessionId = '${now.millisecondsSinceEpoch}';
      _currentAISessionTitle = sessionTitle;

      final newSession = {
        'id': _currentAISessionId,
        'title': sessionTitle,
        'date': '${now.year}/${now.month.toString().padLeft(2, '0')}/${now.day.toString().padLeft(2, '0')}',
        'time': '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
        'entries': [logEntry],
      };
      _aiLogs.insert(0, newSession);
    } else {
      // 添加到當前專案
      if (_aiLogs.isNotEmpty && _currentAISessionId != null) {
        // 找到當前專案並添加日誌
        final currentSession = _aiLogs.firstWhere(
          (s) => s['id'] == _currentAISessionId,
          orElse: () => _aiLogs.first,
        );
        if (currentSession['entries'] is List) {
          (currentSession['entries'] as List).add(logEntry);
        }
      } else if (_aiLogs.isNotEmpty) {
        // 沒有當前專案，添加到最新的專案
        if (_aiLogs.first['entries'] is List) {
          (_aiLogs.first['entries'] as List).add(logEntry);
        }
      }
    }

    print('[AILog] Total sessions in memory: ${_aiLogs.length}');

    // 只保留最近 50 個專案
    if (_aiLogs.length > 50) {
      _aiLogs = _aiLogs.sublist(0, 50);
    }

    // 保存到本地
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = jsonEncode(_aiLogs);
      await prefs.setString('ai_logs_v2', jsonStr);
      print('[AILog] Saved ${_aiLogs.length} sessions to SharedPreferences');
    } catch (e) {
      print('[AILog] Error saving logs: $e');
    }
  }

  Future<void> _clearAILogs() async {
    _aiLogs.clear();
    _currentAISessionId = null;
    _currentAISessionTitle = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('ai_logs_v2');
  }

  void _showAILogs() async {
    await _loadAILogs();
    Set<String> expandedSessions = {};

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.folder_open, color: Colors.amber.shade400),
              const SizedBox(width: 12),
              Text('模型日誌', style: TextStyle(color: Colors.white)),
              const Spacer(),
              IconButton(
                icon: Icon(Icons.delete_outline, color: Colors.red.shade300, size: 20),
                tooltip: '清除所有紀錄',
                onPressed: () async {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: const Color(0xFF2A2A3E),
                      title: Text('確認清除', style: TextStyle(color: Colors.white)),
                      content: Text('確定要清除所有模型日誌嗎？', style: TextStyle(color: Colors.white)),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: Text('取消', style: TextStyle(color: Colors.grey)),
                        ),
                        ElevatedButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                          child: Text('清除', style: TextStyle(color: Colors.white)),
                        ),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    await _clearAILogs();
                    setDialogState(() {});
                    _showOverlayToast('模型日誌已清除', Icons.delete);
                  }
                },
              ),
            ],
          ),
          content: SizedBox(
            width: 800,
            height: 650,
            child: _aiLogs.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.folder_off, size: 64, color: Colors.grey.shade600),
                        const SizedBox(height: 16),
                        Text('尚無對話紀錄', style: TextStyle(color: Colors.grey.shade500)),
                        const SizedBox(height: 8),
                        Text('與 AI 對話後會自動記錄', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                      ],
                    ),
                  )
                : ListView.builder(
                    itemCount: _aiLogs.length,
                    itemBuilder: (context, index) {
                      final session = _aiLogs[index];
                      final sessionId = session['id'] ?? '$index';
                      final title = session['title'] ?? '未命名對話';
                      final date = session['date'] ?? '';
                      final time = session['time'] ?? '';
                      final entries = session['entries'] as List? ?? [];
                      final isExpanded = expandedSessions.contains(sessionId);

                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1E2E),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isExpanded ? Colors.blue.shade700 : Colors.grey.shade800,
                          ),
                        ),
                        child: Column(
                          children: [
                            // 專案標題 (可點擊展開/收起)
                            InkWell(
                              onTap: () {
                                setDialogState(() {
                                  if (isExpanded) {
                                    expandedSessions.remove(sessionId);
                                  } else {
                                    expandedSessions.add(sessionId);
                                  }
                                });
                              },
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Row(
                                  children: [
                                    Icon(
                                      isExpanded ? Icons.folder_open : Icons.folder,
                                      size: 20,
                                      color: Colors.amber.shade400,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            title,
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 15,
                                              fontWeight: FontWeight.w500,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '$date $time  •  ${entries.length} 項紀錄',
                                            style: TextStyle(
                                              color: Colors.grey.shade500,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      isExpanded ? Icons.expand_less : Icons.expand_more,
                                      color: Colors.grey.shade500,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            // 展開的日誌內容
                            if (isExpanded && entries.isNotEmpty)
                              Container(
                                decoration: BoxDecoration(
                                  color: const Color(0xFF252538),
                                  borderRadius: const BorderRadius.only(
                                    bottomLeft: Radius.circular(8),
                                    bottomRight: Radius.circular(8),
                                  ),
                                ),
                                child: Column(
                                  children: entries.map<Widget>((entry) {
                                    final type = entry['type'] ?? 'unknown';
                                    final content = entry['content'] ?? '';
                                    final command = entry['command'];
                                    final result = entry['result'];
                                    final timestamp = DateTime.tryParse(entry['timestamp'] ?? '');
                                    final timeStr = timestamp != null
                                        ? '${timestamp.hour.toString().padLeft(2, '0')}:${timestamp.minute.toString().padLeft(2, '0')}:${timestamp.second.toString().padLeft(2, '0')}'
                                        : '';

                                    IconData icon;
                                    Color iconColor;
                                    String typeLabel;
                                    switch (type) {
                                      case 'request':
                                        icon = Icons.person;
                                        iconColor = Colors.blue.shade400;
                                        typeLabel = '提問';
                                        break;
                                      case 'response':
                                        icon = Icons.check_circle;
                                        iconColor = Colors.green.shade400;
                                        typeLabel = '完成';
                                        break;
                                      case 'execute':
                                        icon = Icons.play_arrow;
                                        iconColor = Colors.orange.shade400;
                                        typeLabel = '執行';
                                        break;
                                      case 'error':
                                        icon = Icons.error;
                                        iconColor = Colors.red.shade400;
                                        typeLabel = '錯誤';
                                        break;
                                      case 'result':
                                        icon = Icons.output;
                                        iconColor = Colors.teal.shade400;
                                        typeLabel = '結果';
                                        break;
                                      case 'complete':
                                        icon = Icons.task_alt;
                                        iconColor = Colors.green.shade300;
                                        typeLabel = '結語';
                                        break;
                                      default:
                                        icon = Icons.info;
                                        iconColor = Colors.grey;
                                        typeLabel = '其他';
                                    }

                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      decoration: BoxDecoration(
                                        border: Border(
                                          top: BorderSide(color: Colors.grey.shade800, width: 0.5),
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                decoration: BoxDecoration(
                                                  color: iconColor.withOpacity(0.2),
                                                  borderRadius: BorderRadius.circular(4),
                                                ),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Icon(icon, size: 14, color: iconColor),
                                                    const SizedBox(width: 6),
                                                    Text(
                                                      typeLabel,
                                                      style: TextStyle(color: iconColor, fontSize: 12, fontWeight: FontWeight.bold),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const Spacer(),
                                              Text(timeStr, style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                                            ],
                                          ),
                                          if (command != null) ...[
                                            const SizedBox(height: 8),
                                            Container(
                                              padding: const EdgeInsets.all(10),
                                              decoration: BoxDecoration(
                                                color: Colors.black26,
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Row(
                                                children: [
                                                  Icon(Icons.terminal, size: 16, color: Colors.cyan.shade300),
                                                  const SizedBox(width: 10),
                                                  Expanded(
                                                    child: Text(
                                                      command,
                                                      style: TextStyle(
                                                        color: Colors.cyan.shade300,
                                                        fontFamily: 'monospace',
                                                        fontSize: 13,
                                                      ),
                                                    ),
                                                  ),
                                                  InkWell(
                                                    onTap: () {
                                                      Clipboard.setData(ClipboardData(text: command));
                                                      _showOverlayToast('已複製指令', Icons.copy);
                                                    },
                                                    child: Icon(Icons.copy, size: 16, color: Colors.grey.shade500),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ] else if (type == 'request') ...[
                                            const SizedBox(height: 6),
                                            Text(
                                              content,
                                              style: TextStyle(color: Colors.white70, fontSize: 14),
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                          if (result != null && result.toString().trim().isNotEmpty) ...[
                                            const SizedBox(height: 8),
                                            Container(
                                              padding: const EdgeInsets.all(10),
                                              decoration: BoxDecoration(
                                                color: Colors.black38,
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                result.toString(),
                                                style: TextStyle(color: Colors.grey.shade400, fontFamily: 'monospace', fontSize: 12),
                                                maxLines: 8,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          actions: [
            Text(
              '共 ${_aiLogs.length} 個對話專案',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
            ),
            const Spacer(),
            ElevatedButton(
              onPressed: () => Navigator.pop(context),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.blue.shade600),
              child: Text('關閉', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _showEncodingDialog() {
    final encodings = ['UTF-8', 'UTF-16', 'ASCII', 'Big5', 'GB2312', 'Shift_JIS', 'ISO-8859-1', 'KOI8-R'];
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.text_format, color: Colors.white),
            const SizedBox(width: 12),
            Text(t('encoding'), style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 300,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: encodings.map((enc) => ListTile(
              title: Text(enc, style: const TextStyle(color: Colors.white)),
              onTap: () {
                _setEncoding(enc);
                Navigator.pop(context);
              },
            )).toList(),
          ),
        ),
      ),
    );
  }

  void _zoomIn() {
    setState(() {
      if (_fontSize < 24) _fontSize += 1;
    });
    _saveSettings();
  }

  void _zoomOut() {
    setState(() {
      if (_fontSize > 8) _fontSize -= 1;
    });
    _saveSettings();
  }

  void _resetZoom() {
    setState(() {
      _fontSize = 14;
    });
    _saveSettings();
  }

  // Tools Menu Actions
  void _openDatabaseEditor() {
    // 收集所有資料庫類型的連線
    final dbTypes = {'MySQL', 'PostgreSQL', 'MariaDB', 'SQLite', 'MongoDB', 'Redis'};
    final dbConnections = <Connection>[];
    for (final group in _connectionGroups) {
      for (final conn in group.connections) {
        if (dbTypes.contains(conn.type)) {
          dbConnections.add(conn);
        }
      }
    }

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.table_view, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('database_editor'), style: const TextStyle(color: Colors.white)),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.add, color: Colors.white),
                tooltip: t('new_database'),
                onPressed: () {
                  Navigator.pop(context);
                  _showNewDatabaseDialog();
                },
              ),
            ],
          ),
          content: SizedBox(
            width: 600,
            height: 400,
            child: dbConnections.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.storage, size: 48, color: Colors.grey.shade600),
                        const SizedBox(height: 16),
                        Text(t('no_database_connections'), style: TextStyle(color: Colors.white)),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: () {
                            Navigator.pop(context);
                            _showNewDatabaseDialog();
                          },
                          icon: const Icon(Icons.add),
                          label: Text(t('new_database')),
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.cyan.shade400),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    itemCount: dbConnections.length,
                    itemBuilder: (context, index) {
                      final conn = dbConnections[index];
                      return ListTile(
                        leading: Icon(
                          conn.type == 'MongoDB' ? Icons.dns :
                          conn.type == 'Redis' ? Icons.memory :
                          Icons.storage,
                          color: conn.type == 'MySQL' ? Colors.blue :
                                 conn.type == 'PostgreSQL' ? Colors.indigo :
                                 conn.type == 'MongoDB' ? Colors.green :
                                 conn.type == 'Redis' ? Colors.red :
                                 Colors.purple,
                        ),
                        title: Text(conn.name, style: const TextStyle(color: Colors.white)),
                        subtitle: Text(
                          '${conn.type} - ${conn.host}:${conn.port}',
                          style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.play_arrow, color: Colors.green),
                              tooltip: t('connect'),
                              onPressed: () {
                                Navigator.pop(context);
                                _connectToDatabase(conn);
                              },
                            ),
                            IconButton(
                              icon: Icon(Icons.delete, color: Colors.red.shade300),
                              tooltip: t('delete'),
                              onPressed: () {
                                _deleteDatabaseConnection(conn);
                                setDialogState(() {
                                  dbConnections.remove(conn);
                                });
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('close'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _connectToDatabase(Connection conn) {
    // 根據資料庫類型連線
    _showOverlayToast('連線到 ${conn.name}...', Icons.sync);
    // TODO: 實作資料庫連線邏輯
  }

  void _deleteDatabaseConnection(Connection conn) {
    // 從所有群組中刪除此連線
    for (final group in _connectionGroups) {
      group.connections.removeWhere((c) => c == conn);
    }
    setState(() {});
    _saveConnections();
    _showOverlayToast('已刪除 ${conn.name}', Icons.delete);
  }

  void _showNewDatabaseDialog() {
    final hostController = TextEditingController();
    final portController = TextEditingController(text: '3306');
    final userController = TextEditingController();
    final passController = TextEditingController();
    String dbType = 'MySQL';

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.add_chart, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('new_database'), style: const TextStyle(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Database Type
                  Text(t('database_type'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: dbType,
                    dropdownColor: const Color(0xFF3A3A4E),
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      border: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
                    ),
                    items: ['MySQL', 'PostgreSQL', 'MariaDB', 'SQLite', 'MongoDB', 'Redis']
                        .map((t) => DropdownMenuItem(value: t, child: Text(t, style: const TextStyle(color: Colors.white))))
                        .toList(),
                    onChanged: (v) => setDialogState(() => dbType = v!),
                  ),
                  const SizedBox(height: 16),
                  // Host
                  _buildTextFieldWithLabel(t('host'), hostController, 'localhost'),
                  const SizedBox(height: 12),
                  // Port
                  _buildTextFieldWithLabel(t('port'), portController, '3306'),
                  const SizedBox(height: 12),
                  // Username
                  _buildTextFieldWithLabel(t('username'), userController, 'root'),
                  const SizedBox(height: 12),
                  // Password
                  _buildTextFieldWithLabel(t('password'), passController, '', isPassword: true),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: () {
                if (hostController.text.isEmpty) {
                  _showOverlayToast(t('host_required'), Icons.error);
                  return;
                }

                // 找到資料庫分類
                final dbGroup = _connectionGroups.firstWhere(
                  (g) => g.name == t('databases'),
                  orElse: () {
                    final newGroup = ConnectionGroup(
                      name: t('databases'),
                      icon: Icons.storage,
                      color: const Color(0xFF9C27B0),
                      connections: [],
                    );
                    _connectionGroups.add(newGroup);
                    return newGroup;
                  },
                );

                // 新增資料庫連線
                final conn = Connection(
                  name: '${dbType}@${hostController.text}',
                  host: hostController.text,
                  port: int.tryParse(portController.text) ?? 3306,
                  username: userController.text,
                  password: passController.text.isEmpty ? null : passController.text,
                  type: dbType,
                );

                setState(() {
                  dbGroup.connections.add(conn);
                });

                _saveConnections();
                Navigator.pop(context);
                _showOverlayToast(t('database_added'), Icons.check_circle);
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.blue.shade600),
              child: Text(t('add'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextFieldWithLabel(String label, TextEditingController controller, String hint, {bool isPassword = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: Colors.white, fontSize: 12)),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          obscureText: isPassword,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: Colors.grey.shade600),
            enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade700)),
            focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          ),
        ),
      ],
    );
  }


  void _showFileTransfer() async {
    // 檢查是否有 SSH 連線（優先使用當前 Tab 的連線）
    final currentTab = _terminalTabs.isNotEmpty && _activeTerminalTabIndex < _terminalTabs.length ? _terminalTabs[_activeTerminalTabIndex] : null;
    final sshClient = currentTab?.sshClient ?? _sshClient;

    if (sshClient == null) {
      _showOverlayToast('請先建立 SSH 連線', Icons.warning);
      return;
    }

    // 遠端檔案瀏覽狀態
    String currentPath = '/';
    List<Map<String, dynamic>> remoteFiles = [];
    bool isLoading = true;
    bool isLoadingPath = true;  // 路徑讀取中
    String? selectedFile;
    String? errorMessage;
    SftpClient? sftpClient;
    final pathController = TextEditingController(text: '讀取路徑中...');

    // 非同步取得當前路徑
    Future<void> fetchCurrentPath(StateSetter setDialogState) async {
      try {
        final result = await sshClient.run('pwd');
        final pwd = String.fromCharCodes(result).trim();
        if (pwd.isNotEmpty && pwd.startsWith('/')) {
          currentPath = pwd;
          setDialogState(() {
            pathController.text = pwd;
            isLoadingPath = false;
          });
        } else {
          setDialogState(() {
            pathController.text = '/';
            currentPath = '/';
            isLoadingPath = false;
          });
        }
      } catch (e) {
        print('[FileTransfer] 無法取得 pwd: $e');
        setDialogState(() {
          pathController.text = '/';
          currentPath = '/';
          isLoadingPath = false;
        });
      }
    }

    // 載入遠端目錄
    Future<void> loadRemoteDirectory(String path, StateSetter setDialogState) async {
      setDialogState(() {
        isLoading = true;
        errorMessage = null;
        selectedFile = null;
      });

      try {
        sftpClient ??= await sshClient.sftp();
        final items = await sftpClient!.listdir(path);
        final files = <Map<String, dynamic>>[];

        for (final item in items) {
          if (item.filename == '.' || item.filename == '..') continue;
          files.add({
            'name': item.filename,
            'isDir': item.attr.isDirectory,
            'size': item.attr.size ?? 0,
            'path': path == '/' ? '/${item.filename}' : '$path/${item.filename}',
          });
        }

        // 排序：目錄優先，然後按名稱排序
        files.sort((a, b) {
          if (a['isDir'] && !b['isDir']) return -1;
          if (!a['isDir'] && b['isDir']) return 1;
          return (a['name'] as String).compareTo(b['name'] as String);
        });

        setDialogState(() {
          currentPath = path;
          pathController.text = path;
          remoteFiles = files;
          isLoading = false;
        });
      } catch (e) {
        setDialogState(() {
          errorMessage = '無法載入目錄: $e';
          isLoading = false;
        });
      }
    }

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          // 首次載入：先取得路徑，再載入目錄
          if (isLoadingPath && remoteFiles.isEmpty && errorMessage == null) {
            fetchCurrentPath(setDialogState).then((_) {
              loadRemoteDirectory(currentPath, setDialogState);
            });
          }

          return AlertDialog(
            backgroundColor: const Color(0xFF2A2A3E),
            title: Row(
              children: [
                Icon(Icons.swap_horiz, color: Colors.white),
                const SizedBox(width: 12),
                Text(t('file_transfer'), style: const TextStyle(color: Colors.white)),
              ],
            ),
            content: SizedBox(
              width: 700,
              height: 500,
              child: Row(
                children: [
                  // 左側：上傳區域
                  Expanded(
                    flex: 2,
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E1E2E),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.grey.shade700),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          children: [
                            // 標題
                            Row(
                              children: [
                                Icon(Icons.cloud_upload, color: Colors.blue.shade300, size: 20),
                                const SizedBox(width: 8),
                                Text('上傳檔案', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                              ],
                            ),
                            const SizedBox(height: 16),
                            // 上傳目標路徑輸入框
                            Row(
                              children: [
                                Text('上傳目標路徑:', style: TextStyle(color: Colors.grey.shade400, fontSize: 12)),
                                if (isLoadingPath) ...[
                                  const SizedBox(width: 8),
                                  SizedBox(
                                    width: 12,
                                    height: 12,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.blue.shade300,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text('讀取中...', style: TextStyle(color: Colors.blue.shade300, fontSize: 11)),
                                ],
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: pathController,
                                    enabled: !isLoadingPath,
                                    style: TextStyle(
                                      color: isLoadingPath ? Colors.grey : Colors.white,
                                      fontSize: 12,
                                      fontFamily: 'monospace',
                                    ),
                                    decoration: InputDecoration(
                                      hintText: '/path/to/upload',
                                      hintStyle: TextStyle(color: Colors.grey.shade600),
                                      filled: true,
                                      fillColor: const Color(0xFF2A2A3E),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(4),
                                        borderSide: BorderSide(color: Colors.grey.shade600),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(4),
                                        borderSide: BorderSide(color: Colors.grey.shade600),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(4),
                                        borderSide: BorderSide(color: Colors.blue.shade400),
                                      ),
                                    ),
                                    onSubmitted: (value) {
                                      if (value.isNotEmpty && !isLoadingPath) {
                                        currentPath = value;
                                        loadRemoteDirectory(value, setDialogState);
                                      }
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  onPressed: () {
                                    final newPath = pathController.text.trim();
                                    if (newPath.isNotEmpty) {
                                      currentPath = newPath;
                                      loadRemoteDirectory(newPath, setDialogState);
                                    }
                                  },
                                  icon: Icon(Icons.check, color: Colors.green.shade400, size: 20),
                                  tooltip: '前往此路徑',
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.green.shade900.withOpacity(0.3),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            // 提示文字
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.orange.shade900.withOpacity(0.2),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: Colors.orange.shade700.withOpacity(0.5)),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.info_outline, color: Colors.orange.shade400, size: 14),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '輸入終端機的當前目錄 (用 pwd 查看)',
                                      style: TextStyle(color: Colors.orange.shade300, fontSize: 11),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            // 上傳按鈕
                            Icon(Icons.cloud_upload, size: 40, color: Colors.blue.shade400.withOpacity(0.5)),
                            const SizedBox(height: 12),
                            ElevatedButton.icon(
                              onPressed: () async {
                                final uploadPath = pathController.text.trim();
                                if (uploadPath.isEmpty) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('請輸入上傳目標路徑'), backgroundColor: Colors.red),
                                  );
                                  return;
                                }
                                await _uploadFileViaSFTP(sshClient, uploadPath, setDialogState);
                                // 上傳完成後重新載入目錄
                                loadRemoteDirectory(uploadPath, setDialogState);
                              },
                              icon: const Icon(Icons.upload_file, color: Colors.white, size: 18),
                              label: Text('選擇檔案上傳', style: TextStyle(color: Colors.white)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.blue.shade600,
                                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                              ),
                            ),
                            const Spacer(),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // 右側：遠端檔案瀏覽器 (下載)
                  Expanded(
                    flex: 3,
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E1E2E),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.grey.shade700),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 標題列
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: Colors.green.shade700.withOpacity(0.3),
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(7)),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.cloud_download, color: Colors.green.shade300, size: 20),
                                const SizedBox(width: 8),
                                Text('遠端檔案瀏覽器', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                              ],
                            ),
                          ),
                          // 路徑導航列
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            decoration: BoxDecoration(
                              border: Border(bottom: BorderSide(color: Colors.grey.shade700)),
                            ),
                            child: Row(
                              children: [
                                // 上一層按鈕
                                IconButton(
                                  onPressed: currentPath == '/' ? null : () {
                                    final parent = currentPath.substring(0, currentPath.lastIndexOf('/'));
                                    loadRemoteDirectory(parent.isEmpty ? '/' : parent, setDialogState);
                                  },
                                  icon: Icon(Icons.arrow_upward, color: currentPath == '/' ? Colors.grey.shade600 : Colors.white, size: 18),
                                  tooltip: '上一層',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                ),
                                // 首頁按鈕
                                IconButton(
                                  onPressed: () => loadRemoteDirectory('/', setDialogState),
                                  icon: Icon(Icons.home, color: Colors.white, size: 18),
                                  tooltip: '根目錄',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                ),
                                // 重新整理
                                IconButton(
                                  onPressed: () => loadRemoteDirectory(currentPath, setDialogState),
                                  icon: Icon(Icons.refresh, color: Colors.white, size: 18),
                                  tooltip: '重新整理',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                ),
                                const SizedBox(width: 8),
                                // 當前路徑（可編輯）
                                Expanded(
                                  child: TextField(
                                    controller: pathController,
                                    style: TextStyle(color: Colors.grey.shade300, fontSize: 12, fontFamily: 'monospace'),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                      filled: true,
                                      fillColor: const Color(0xFF2A2A3E),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(4),
                                        borderSide: BorderSide.none,
                                      ),
                                      hintText: '輸入路徑...',
                                      hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                                    ),
                                    onSubmitted: (path) {
                                      if (path.isNotEmpty) {
                                        loadRemoteDirectory(path, setDialogState);
                                      }
                                    },
                                  ),
                                ),
                                // 前往按鈕
                                IconButton(
                                  onPressed: () {
                                    final path = pathController.text.trim();
                                    if (path.isNotEmpty) {
                                      loadRemoteDirectory(path, setDialogState);
                                    }
                                  },
                                  icon: Icon(Icons.arrow_forward, color: Colors.white, size: 18),
                                  tooltip: '前往',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                ),
                              ],
                            ),
                          ),
                          // 快速路徑
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.2),
                            ),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  _buildQuickPathButton('/home', Icons.person, setDialogState, loadRemoteDirectory),
                                  _buildQuickPathButton('/opt', Icons.folder, setDialogState, loadRemoteDirectory),
                                  _buildQuickPathButton('/var/www', Icons.web, setDialogState, loadRemoteDirectory),
                                  _buildQuickPathButton('/var/log', Icons.article, setDialogState, loadRemoteDirectory),
                                  _buildQuickPathButton('/tmp', Icons.folder_open, setDialogState, loadRemoteDirectory),
                                  _buildQuickPathButton('/etc', Icons.settings, setDialogState, loadRemoteDirectory),
                                ],
                              ),
                            ),
                          ),
                          // 檔案列表
                          Expanded(
                            child: isLoading
                                ? Center(child: CircularProgressIndicator(color: Colors.green.shade300))
                                : errorMessage != null
                                    ? Center(
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Icon(Icons.error_outline, color: Colors.red.shade300, size: 40),
                                            const SizedBox(height: 8),
                                            Text(errorMessage!, style: TextStyle(color: Colors.red.shade300, fontSize: 12)),
                                            const SizedBox(height: 8),
                                            TextButton(
                                              onPressed: () => loadRemoteDirectory(currentPath, setDialogState),
                                              child: Text('重試', style: TextStyle(color: Colors.blue.shade300)),
                                            ),
                                          ],
                                        ),
                                      )
                                    : remoteFiles.isEmpty
                                        ? Center(
                                            child: Text('此目錄是空的', style: TextStyle(color: Colors.grey.shade500)),
                                          )
                                        : ListView.builder(
                                            itemCount: remoteFiles.length,
                                            itemBuilder: (context, index) {
                                              final file = remoteFiles[index];
                                              final isDir = file['isDir'] as bool;
                                              final name = file['name'] as String;
                                              final path = file['path'] as String;
                                              final size = file['size'] as int;
                                              final isSelected = selectedFile == path;

                                              return InkWell(
                                                onTap: () {
                                                  if (isDir) {
                                                    loadRemoteDirectory(path, setDialogState);
                                                  } else {
                                                    setDialogState(() => selectedFile = path);
                                                  }
                                                },
                                                onDoubleTap: () {
                                                  if (isDir) {
                                                    loadRemoteDirectory(path, setDialogState);
                                                  } else {
                                                    // 雙擊下載
                                                    sftpClient?.close();
                                                    sftpClient = null;
                                                    Navigator.pop(context);
                                                    _downloadFileViaSFTP(sshClient, path, setDialogState);
                                                  }
                                                },
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                                  color: isSelected ? Colors.green.withOpacity(0.3) : Colors.transparent,
                                                  child: Row(
                                                    children: [
                                                      Icon(
                                                        isDir ? Icons.folder : _getFileIcon(name),
                                                        color: isDir ? Colors.amber : Colors.grey.shade400,
                                                        size: 20,
                                                      ),
                                                      const SizedBox(width: 12),
                                                      Expanded(
                                                        child: Text(
                                                          name,
                                                          style: TextStyle(
                                                            color: Colors.white,
                                                            fontSize: 13,
                                                            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                                          ),
                                                          overflow: TextOverflow.ellipsis,
                                                        ),
                                                      ),
                                                      if (!isDir)
                                                        Text(
                                                          _formatFileSize(size),
                                                          style: TextStyle(color: Colors.grey.shade500, fontSize: 11),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                          ),
                          // 底部操作列
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              border: Border(top: BorderSide(color: Colors.grey.shade700)),
                            ),
                            child: Row(
                              children: [
                                if (selectedFile != null) ...[
                                  Expanded(
                                    child: Text(
                                      selectedFile!.split('/').last,
                                      style: TextStyle(color: Colors.grey.shade300, fontSize: 12),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ] else ...[
                                  Expanded(
                                    child: Text(
                                      '選擇檔案或雙擊下載',
                                      style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                                    ),
                                  ),
                                ],
                                ElevatedButton.icon(
                                  onPressed: selectedFile == null ? null : () {
                                    final path = selectedFile!;
                                    sftpClient?.close();
                                    sftpClient = null;
                                    Navigator.pop(context);
                                    _downloadFileViaSFTP(sshClient, path, setDialogState);
                                  },
                                  icon: const Icon(Icons.download, color: Colors.white, size: 16),
                                  label: Text('下載', style: TextStyle(color: Colors.white, fontSize: 12)),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: selectedFile == null ? Colors.grey.shade700 : Colors.green.shade600,
                                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  sftpClient?.close();
                  Navigator.pop(context);
                },
                child: Text(t('close'), style: TextStyle(color: Colors.white)),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildQuickPathButton(String path, IconData icon, StateSetter setDialogState, Function(String, StateSetter) loadRemoteDirectory) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: TextButton.icon(
        onPressed: () => loadRemoteDirectory(path, setDialogState),
        icon: Icon(icon, size: 14, color: Colors.grey.shade400),
        label: Text(path, style: TextStyle(color: Colors.grey.shade300, fontSize: 11)),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }

  IconData _getFileIcon(String filename) {
    final ext = filename.split('.').last.toLowerCase();
    switch (ext) {
      case 'txt':
      case 'log':
      case 'md':
        return Icons.description;
      case 'py':
      case 'js':
      case 'ts':
      case 'dart':
      case 'java':
      case 'c':
      case 'cpp':
      case 'h':
      case 'go':
      case 'rs':
        return Icons.code;
      case 'json':
      case 'xml':
      case 'yaml':
      case 'yml':
      case 'toml':
        return Icons.data_object;
      case 'jpg':
      case 'jpeg':
      case 'png':
      case 'gif':
      case 'bmp':
      case 'svg':
        return Icons.image;
      case 'mp4':
      case 'avi':
      case 'mov':
      case 'mkv':
        return Icons.movie;
      case 'mp3':
      case 'wav':
      case 'flac':
        return Icons.audio_file;
      case 'zip':
      case 'tar':
      case 'gz':
      case 'rar':
      case '7z':
        return Icons.archive;
      case 'pdf':
        return Icons.picture_as_pdf;
      case 'doc':
      case 'docx':
        return Icons.article;
      case 'xls':
      case 'xlsx':
        return Icons.table_chart;
      case 'sh':
      case 'bash':
        return Icons.terminal;
      default:
        return Icons.insert_drive_file;
    }
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  Future<void> _uploadFileViaSFTP(SSHClient sshClient, String uploadDir, StateSetter setDialogState) async {
    try {
      // 開啟檔案選擇器
      final result = await FilePicker.platform.pickFiles();
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      if (file.path == null) {
        _showOverlayToast('無法讀取檔案', Icons.error);
        return;
      }

      _showOverlayToast('正在上傳 ${file.name}...', Icons.upload);

      // 建立 SFTP 連線
      final sftp = await sshClient.sftp();

      // 讀取本地檔案
      final localFile = File(file.path!);
      final fileData = await localFile.readAsBytes();

      // 上傳到指定目錄
      final remotePath = uploadDir == '/' ? '/${file.name}' : '$uploadDir/${file.name}';
      final remoteFile = await sftp.open(remotePath, mode: SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.truncate);
      await remoteFile.writeBytes(fileData);
      await remoteFile.close();

      sftp.close();

      _showOverlayToast('上傳成功: ${file.name}', Icons.check_circle);
      _terminal.write('\r\n[檔案已上傳到 $remotePath]\r\n');
    } catch (e) {
      _showOverlayToast('上傳失敗: $e', Icons.error);
    }
  }

  Future<void> _downloadFileViaSFTP(SSHClient sshClient, String remotePath, StateSetter setDialogState) async {
    try {
      _showOverlayToast('正在下載...', Icons.download);

      // 建立 SFTP 連線
      final sftp = await sshClient.sftp();

      // 讀取遠端檔案
      final remoteFile = await sftp.open(remotePath, mode: SftpFileOpenMode.read);
      final fileData = await remoteFile.readBytes();
      await remoteFile.close();

      sftp.close();

      // 選擇儲存位置
      final fileName = remotePath.split('/').last;
      final savePath = await FilePicker.platform.saveFile(
        dialogTitle: '儲存檔案',
        fileName: fileName,
      );

      if (savePath == null) {
        _showOverlayToast('已取消', Icons.info);
        return;
      }

      // 儲存檔案
      final localFile = File(savePath);
      await localFile.writeAsBytes(fileData);

      _showOverlayToast('下載成功: $fileName', Icons.check_circle);
      _terminal.write('\r\n[檔案已下載到 $savePath]\r\n');
    } catch (e) {
      _showOverlayToast('下載失敗: $e', Icons.error);
    }
  }

  void _showPortForwarding() {
    // 檢查是否有 SSH 連線（檢查 tab 和全域的 sshClient）
    final currentTab = _terminalTabs.isNotEmpty ? _terminalTabs[_activeTerminalTabIndex] : null;
    final sshClient = currentTab?.sshClient ?? _sshClient;

    // Debug: 顯示連線狀態
    print('[PortForward] currentTab: ${currentTab?.name}');
    print('[PortForward] currentTab.sshClient: ${currentTab?.sshClient}');
    print('[PortForward] _sshClient: $_sshClient');
    print('[PortForward] final sshClient: $sshClient');

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.settings_ethernet, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('port_forwarding'), style: const TextStyle(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 連線狀態
                if (sshClient == null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.shade900.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.red.shade400),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.warning, color: Colors.red.shade400, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '需要 SSH 連線才能使用通訊轉發功能',
                            style: TextStyle(color: Colors.red.shade300, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.green.shade900.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.green.shade400),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.check_circle, color: Colors.green.shade400, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '已連線至 ${currentTab?.connectedHost ?? "SSH"}',
                            style: TextStyle(color: Colors.green.shade300, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),

                // 現有轉發列表
                if (_portForwards.isNotEmpty) ...[
                  Text('目前轉發', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  const SizedBox(height: 8),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 150),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _portForwards.length,
                      itemBuilder: (context, index) {
                        final pf = _portForwards[index];
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E1E2E),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                pf.type == 'local' ? Icons.arrow_forward : Icons.arrow_back,
                                color: pf.type == 'local' ? Colors.blue.shade400 : Colors.orange.shade400,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      pf.type == 'local' ? '本地轉發 (Local)' : '遠端轉發 (Remote)',
                                      style: TextStyle(color: Colors.white70, fontSize: 11),
                                    ),
                                    Text(
                                      'localhost:${pf.localPort} → ${pf.remoteHost}:${pf.remotePort}',
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: pf.isActive ? Colors.green.shade700 : Colors.grey.shade700,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  pf.isActive ? '運行中' : '已停止',
                                  style: const TextStyle(color: Colors.white, fontSize: 10),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                icon: Icon(Icons.close, color: Colors.red.shade400, size: 18),
                                onPressed: () {
                                  pf.close();
                                  setState(() {
                                    _portForwards.removeAt(index);
                                  });
                                  setDialogState(() {});
                                },
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // 新增轉發按鈕
                if (sshClient != null)
                  Center(
                    child: ElevatedButton.icon(
                      onPressed: () => _showAddPortForwardDialog(sshClient, setDialogState),
                      icon: const Icon(Icons.add, color: Colors.white),
                      label: Text(t('add_tunnel'), style: const TextStyle(color: Colors.white)),
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.orange.shade400),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('close'), style: const TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddPortForwardDialog(SSHClient sshClient, StateSetter parentSetState) {
    final localPortController = TextEditingController(text: '8080');
    final remoteHostController = TextEditingController(text: 'localhost');
    final remotePortController = TextEditingController(text: '80');
    String forwardType = 'local';
    String? errorMessage;
    bool isLoading = false;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.add_circle, color: Colors.orange.shade400),
              const SizedBox(width: 12),
              const Text('新增通道', style: TextStyle(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 轉發類型選擇
                const Text('轉發類型', style: TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => setDialogState(() => forwardType = 'local'),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: forwardType == 'local' ? Colors.blue.shade400.withOpacity(0.2) : const Color(0xFF1E1E2E),
                            border: Border.all(color: forwardType == 'local' ? Colors.blue.shade400 : Colors.grey.shade700),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Column(
                            children: [
                              Icon(Icons.arrow_forward, color: forwardType == 'local' ? Colors.blue.shade400 : Colors.grey.shade500),
                              const SizedBox(height: 4),
                              Text('本地轉發', style: TextStyle(color: forwardType == 'local' ? Colors.blue.shade300 : Colors.grey.shade400, fontSize: 12)),
                              Text('Local → Remote', style: TextStyle(color: Colors.grey.shade600, fontSize: 10)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: InkWell(
                        onTap: () => setDialogState(() => forwardType = 'remote'),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: forwardType == 'remote' ? Colors.orange.shade400.withOpacity(0.2) : const Color(0xFF1E1E2E),
                            border: Border.all(color: forwardType == 'remote' ? Colors.orange.shade400 : Colors.grey.shade700),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Column(
                            children: [
                              Icon(Icons.arrow_back, color: forwardType == 'remote' ? Colors.orange.shade400 : Colors.grey.shade500),
                              const SizedBox(height: 4),
                              Text('遠端轉發', style: TextStyle(color: forwardType == 'remote' ? Colors.orange.shade300 : Colors.grey.shade400, fontSize: 12)),
                              Text('Remote → Local', style: TextStyle(color: Colors.grey.shade600, fontSize: 10)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // 本地端口
                const Text('本地端口', style: TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: localPortController,
                  style: const TextStyle(color: Colors.white),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    hintText: '例: 8080',
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                    filled: true,
                    fillColor: const Color(0xFF1E1E2E),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: Colors.grey.shade700),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
                const SizedBox(height: 12),

                // 遠端主機
                const Text('遠端主機', style: TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: remoteHostController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: '例: localhost 或 192.168.1.100',
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                    filled: true,
                    fillColor: const Color(0xFF1E1E2E),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: Colors.grey.shade700),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
                const SizedBox(height: 12),

                // 遠端端口
                const Text('遠端端口', style: TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: remotePortController,
                  style: const TextStyle(color: Colors.white),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    hintText: '例: 80, 3306, 5432',
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                    filled: true,
                    fillColor: const Color(0xFF1E1E2E),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: Colors.grey.shade700),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),

                // 錯誤訊息
                if (errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.red.shade900.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.error, color: Colors.red.shade400, size: 16),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            errorMessage!,
                            style: TextStyle(color: Colors.red.shade300, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消', style: TextStyle(color: Colors.white70)),
            ),
            ElevatedButton(
              onPressed: isLoading ? null : () async {
                final localPort = int.tryParse(localPortController.text);
                final remoteHost = remoteHostController.text.trim();
                final remotePort = int.tryParse(remotePortController.text);

                if (localPort == null || localPort < 1 || localPort > 65535) {
                  setDialogState(() => errorMessage = '本地端口必須是 1-65535 之間的數字');
                  return;
                }
                if (remoteHost.isEmpty) {
                  setDialogState(() => errorMessage = '請輸入遠端主機');
                  return;
                }
                if (remotePort == null || remotePort < 1 || remotePort > 65535) {
                  setDialogState(() => errorMessage = '遠端端口必須是 1-65535 之間的數字');
                  return;
                }

                setDialogState(() {
                  isLoading = true;
                  errorMessage = null;
                });

                try {
                  if (forwardType == 'local') {
                    // 本地轉發：監聽本地端口，轉發到遠端
                    final serverSocket = await ServerSocket.bind(InternetAddress.loopbackIPv4, localPort);

                    final portForward = _PortForward(
                      id: DateTime.now().millisecondsSinceEpoch.toString(),
                      type: 'local',
                      localPort: localPort,
                      remoteHost: remoteHost,
                      remotePort: remotePort,
                      serverSocket: serverSocket,
                    );

                    // 處理連線
                    serverSocket.listen((Socket clientSocket) async {
                      try {
                        final channel = await sshClient.forwardLocal(remoteHost, remotePort);
                        // 雙向轉發資料
                        clientSocket.listen(
                          (data) => channel.sink.add(data),
                          onDone: () => channel.sink.close(),
                          onError: (_) => channel.sink.close(),
                        );
                        channel.stream.listen(
                          (data) => clientSocket.add(data),
                          onDone: () => clientSocket.close(),
                          onError: (_) => clientSocket.close(),
                        );
                      } catch (e) {
                        debugPrint('Forward error: $e');
                        clientSocket.close();
                      }
                    });

                    setState(() {
                      _portForwards.add(portForward);
                    });

                    _showOverlayToast('本地轉發已建立: localhost:$localPort → $remoteHost:$remotePort', Icons.check_circle);
                  } else {
                    // 遠端轉發
                    final remoteForward = await sshClient.forwardRemote(
                      host: remoteHost,
                      port: remotePort,
                    );

                    if (remoteForward == null) {
                      throw Exception('無法建立遠端轉發');
                    }

                    final portForward = _PortForward(
                      id: DateTime.now().millisecondsSinceEpoch.toString(),
                      type: 'remote',
                      localPort: localPort,
                      remoteHost: remoteHost,
                      remotePort: remotePort,
                      remoteForward: remoteForward,
                    );

                    // 處理來自遠端的連線
                    remoteForward.connections.listen((connection) async {
                      try {
                        final localSocket = await Socket.connect(InternetAddress.loopbackIPv4, localPort);
                        // 雙向轉發
                        connection.stream.listen(
                          (data) => localSocket.add(data),
                          onDone: () => localSocket.close(),
                          onError: (_) => localSocket.close(),
                        );
                        localSocket.listen(
                          (data) => connection.sink.add(data),
                          onDone: () => connection.sink.close(),
                          onError: (_) => connection.sink.close(),
                        );
                      } catch (e) {
                        debugPrint('Remote forward error: $e');
                      }
                    });

                    setState(() {
                      _portForwards.add(portForward);
                    });

                    _showOverlayToast('遠端轉發已建立: $remoteHost:$remotePort → localhost:$localPort', Icons.check_circle);
                  }

                  Navigator.pop(context);
                  parentSetState(() {});
                } catch (e) {
                  setDialogState(() {
                    isLoading = false;
                    errorMessage = '建立通道失敗: $e';
                  });
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.blue),
              child: isLoading
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('建立', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _showVNCRemote() {
    final hostController = TextEditingController();
    final portController = TextEditingController(text: '5900');
    final passController = TextEditingController();
    String connectionMode = 'active'; // active or passive

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.desktop_windows, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('vnc_remote'), style: const TextStyle(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 450,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t('vnc_desc'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 16),

                  // Connection Mode
                  Text(t('connection_mode'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () => setDialogState(() => connectionMode = 'active'),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: connectionMode == 'active' ? Colors.blue.shade400.withOpacity(0.2) : const Color(0xFF1E1E2E),
                              border: Border.all(color: connectionMode == 'active' ? Colors.blue.shade400 : Colors.grey.shade700),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              children: [
                                Icon(Icons.arrow_forward, color: connectionMode == 'active' ? Colors.blue.shade400 : Colors.grey.shade500),
                                const SizedBox(height: 4),
                                Text(t('active_mode'), style: TextStyle(color: connectionMode == 'active' ? Colors.white : Colors.grey.shade400, fontSize: 12)),
                                Text(t('active_mode_desc'), style: TextStyle(color: Colors.grey.shade600, fontSize: 10)),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: InkWell(
                          onTap: () => setDialogState(() => connectionMode = 'passive'),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: connectionMode == 'passive' ? Colors.blue.shade400.withOpacity(0.2) : const Color(0xFF1E1E2E),
                              border: Border.all(color: connectionMode == 'passive' ? Colors.blue.shade400 : Colors.grey.shade700),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              children: [
                                Icon(Icons.arrow_back, color: connectionMode == 'passive' ? Colors.blue.shade400 : Colors.grey.shade500),
                                const SizedBox(height: 4),
                                Text(t('passive_mode'), style: TextStyle(color: connectionMode == 'passive' ? Colors.white : Colors.grey.shade400, fontSize: 12)),
                                Text(t('passive_mode_desc'), style: TextStyle(color: Colors.grey.shade600, fontSize: 10)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  if (connectionMode == 'active') ...[
                    _buildTextFieldWithLabel(t('host'), hostController, '192.168.1.100'),
                    const SizedBox(height: 12),
                    _buildTextFieldWithLabel(t('port'), portController, '5900'),
                    const SizedBox(height: 12),
                    _buildTextFieldWithLabel(t('password'), passController, '', isPassword: true),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E1E2E),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        children: [
                          Icon(Icons.hearing, size: 48, color: Colors.white),
                          const SizedBox(height: 12),
                          Text(t('passive_listening'), style: TextStyle(color: Colors.white, fontSize: 14)),
                          const SizedBox(height: 8),
                          Text(t('passive_listening_desc'), textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(context);
                if (connectionMode == 'active') {
                  // 建立臨時 Connection 並啟動 VNC
                  final conn = Connection(
                    name: 'VNC-${hostController.text}',
                    host: hostController.text.trim(),
                    port: int.tryParse(portController.text) ?? 5900,
                    username: '',
                    password: passController.text.isNotEmpty ? passController.text : null,
                    type: 'VNC',
                  );
                  await _launchVNCConnection(conn);
                } else {
                  _showOverlayToast(t('vnc_listening'), Icons.hearing);
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: connectionMode == 'active' ? Colors.blue.shade400 : Colors.green.shade400,
              ),
              child: Text(connectionMode == 'active' ? t('connect') : t('start_listening'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _showRDPRemote() {
    final hostController = TextEditingController();
    final portController = TextEditingController(text: '3389');
    final userController = TextEditingController();
    final passController = TextEditingController();
    String connectionMode = 'active';

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.computer, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('rdp_remote'), style: const TextStyle(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 450,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t('rdp_desc'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 16),

                  // Connection Mode
                  Text(t('connection_mode'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () => setDialogState(() => connectionMode = 'active'),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: connectionMode == 'active' ? Colors.orange.shade400.withOpacity(0.2) : const Color(0xFF1E1E2E),
                              border: Border.all(color: connectionMode == 'active' ? Colors.orange.shade400 : Colors.grey.shade700),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              children: [
                                Icon(Icons.arrow_forward, color: connectionMode == 'active' ? Colors.orange.shade400 : Colors.grey.shade500),
                                const SizedBox(height: 4),
                                Text(t('active_mode'), style: TextStyle(color: connectionMode == 'active' ? Colors.white : Colors.grey.shade400, fontSize: 12)),
                                Text(t('active_mode_desc'), style: TextStyle(color: Colors.grey.shade600, fontSize: 10)),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: InkWell(
                          onTap: () => setDialogState(() => connectionMode = 'passive'),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: connectionMode == 'passive' ? Colors.blue.shade400.withOpacity(0.2) : const Color(0xFF1E1E2E),
                              border: Border.all(color: connectionMode == 'passive' ? Colors.blue.shade400 : Colors.grey.shade700),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              children: [
                                Icon(Icons.arrow_back, color: connectionMode == 'passive' ? Colors.blue.shade400 : Colors.grey.shade500),
                                const SizedBox(height: 4),
                                Text(t('passive_mode'), style: TextStyle(color: connectionMode == 'passive' ? Colors.white : Colors.grey.shade400, fontSize: 12)),
                                Text(t('passive_mode_desc'), style: TextStyle(color: Colors.grey.shade600, fontSize: 10)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  if (connectionMode == 'active') ...[
                    _buildTextFieldWithLabel(t('host'), hostController, '192.168.1.100'),
                    const SizedBox(height: 12),
                    _buildTextFieldWithLabel(t('port'), portController, '3389'),
                    const SizedBox(height: 12),
                    _buildTextFieldWithLabel(t('username'), userController, 'Administrator'),
                    const SizedBox(height: 12),
                    _buildTextFieldWithLabel(t('password'), passController, '', isPassword: true),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E1E2E),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        children: [
                          Icon(Icons.hearing, size: 48, color: Colors.white),
                          const SizedBox(height: 12),
                          Text(t('passive_listening'), style: TextStyle(color: Colors.white, fontSize: 14)),
                          const SizedBox(height: 8),
                          Text(t('passive_listening_rdp_desc'), textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(context);
                if (connectionMode == 'active') {
                  // 建立臨時 Connection 並啟動 RDP
                  final conn = Connection(
                    name: 'RDP-${hostController.text}',
                    host: hostController.text.trim(),
                    port: int.tryParse(portController.text) ?? 3389,
                    username: userController.text.trim(),
                    password: passController.text.isNotEmpty ? passController.text : null,
                    type: 'RDP',
                  );
                  await _launchRDPConnection(conn);
                } else {
                  _showOverlayToast(t('rdp_listening'), Icons.hearing);
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: connectionMode == 'active' ? Colors.orange.shade400 : Colors.green.shade400,
              ),
              child: Text(connectionMode == 'active' ? t('connect') : t('start_listening'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _showKeyboardShortcuts() {
    final shortcuts = [
      ('Alt+N', t('new_connection')),
      ('Alt+D', t('disconnect')),
      ('Alt+R', t('reconnect')),
      ('Ctrl+Shift+C', t('copy')),
      ('Ctrl+Shift+V', t('paste')),
      ('Ctrl+Shift+A', t('select_all')),
      ('Alt+L', t('clear_screen')),
      ('Alt+Y', t('ssh_keys')),
      ('Alt+T', t('file_transfer')),
      ('Alt+B', t('toggle_sidebar')),
      ('Alt+X', t('open_ai')),
      ('Ctrl++', t('zoom_in')),
      ('Ctrl+-', t('zoom_out')),
      ('Ctrl+Shift+V', t('vnc_remote')),
      ('Ctrl+Shift+R', t('rdp_remote')),
      ('F11', t('fullscreen')),
      ('F1', t('browse_website')),
    ];

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.keyboard, color: Colors.white),
            const SizedBox(width: 12),
            Text(t('keyboard_shortcuts'), style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: shortcuts.map((s) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E1E2E),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: Colors.grey.shade700),
                      ),
                      child: Text(s.$1, style: GoogleFonts.firaCode(color: Colors.white, fontSize: 12)),
                    ),
                    const SizedBox(width: 16),
                    Expanded(child: Text(s.$2, style: TextStyle(color: Colors.white))),
                  ],
                ),
              )).toList(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('close'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _openSSHKeys() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.vpn_key, color: Colors.white),
            const SizedBox(width: 12),
            Text('SSH 金鑰', style: GoogleFonts.notoSansTc(color: Colors.white)),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(context);
                _importSSHKey();
              },
              icon: const Icon(Icons.file_upload, size: 16),
              label: const Text('匯入'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.orange.shade400,
                side: BorderSide(color: Colors.orange.shade400),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(context);
                _showGenerateSSHKeyDialog();
              },
              icon: const Icon(Icons.add, size: 16),
              label: const Text('產生金鑰'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 500,
          height: 300,
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _loadSSHKeysList(),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final keys = snapshot.data ?? [];
              if (keys.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.vpn_key_off, size: 48, color: Colors.grey.shade600),
                      const SizedBox(height: 16),
                      Text('尚無 SSH 金鑰', style: TextStyle(color: Colors.white)),
                      const SizedBox(height: 8),
                      Text('點擊「產生金鑰」建立您的第一個 SSH 金鑰',
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                    ],
                  ),
                );
              }
              return ListView.builder(
                itemCount: keys.length,
                itemBuilder: (context, index) {
                  final key = keys[index];
                  return ListTile(
                    leading: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: Colors.blue.shade400.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.vpn_key, color: Colors.white, size: 18),
                    ),
                    title: Text(key['name'] ?? '', style: const TextStyle(color: Colors.white)),
                    subtitle: Text(
                      '${key['type']?.toUpperCase() ?? 'ED25519'} • ${key['hasPassphrase'] == true ? '已保護' : '無密碼'}',
                      style: TextStyle(color: Colors.white, fontSize: 11),
                    ),
                    onTap: () {
                      Navigator.pop(context);
                      _showPublicKeyDialog(key);
                    },
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.visibility, size: 16),
                          color: Colors.blue.shade400,
                          onPressed: () {
                            Navigator.pop(context);
                            _showPublicKeyDialog(key);
                          },
                          tooltip: '查看公鑰',
                        ),
                        IconButton(
                          icon: const Icon(Icons.file_download, size: 16),
                          color: Colors.orange.shade400,
                          onPressed: () => _exportSSHKey(key),
                          tooltip: '匯出',
                        ),
                        IconButton(
                          icon: const Icon(Icons.copy, size: 16),
                          color: Colors.grey.shade400,
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: key['publicKey'] ?? ''));
                            _showOverlayToast('公鑰已複製', Icons.check);
                          },
                          tooltip: '複製公鑰',
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete, size: 16),
                          color: Colors.red.shade400,
                          onPressed: () async {
                            final confirm = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                backgroundColor: const Color(0xFF2A2A3E),
                                title: Text('確認刪除', style: TextStyle(color: Colors.white)),
                                content: Text('確定要刪除金鑰「${key['name']}」嗎？此操作無法復原。',
                                  style: TextStyle(color: Colors.white)),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: Text('取消', style: TextStyle(color: Colors.white)),
                                  ),
                                  ElevatedButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                                    child: const Text('刪除'),
                                  ),
                                ],
                              ),
                            );
                            if (confirm == true) {
                              await _deleteSSHKeyByData(key);
                              Navigator.pop(context);
                              _openSSHKeys(); // 重新開啟
                            }
                          },
                          tooltip: '刪除',
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('關閉', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Future<List<Map<String, dynamic>>> _loadSSHKeysList() async {
    final syncService = SyncService();

    // 只從 server 載入，不合併本地數據（防止看到其他用戶的資料）
    try {
      final serverKeys = await syncService.getSSHKeys();
      print('[TerminalScreen] Loaded ${serverKeys.length} SSH keys from server for user: ${widget.user.email}');
      return serverKeys;
    } catch (e) {
      print('[TerminalScreen] Error loading SSH keys from server: $e');
      return [];
    }
  }

  void _showGenerateSSHKeyDialog() {
    final nameController = TextEditingController();
    final passphraseController = TextEditingController();
    String selectedType = 'ed25519';
    bool isGenerating = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.vpn_key, color: Colors.white),
              const SizedBox(width: 12),
              Text('產生 SSH 金鑰', style: GoogleFonts.notoSansTc(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('金鑰名稱', style: TextStyle(color: Colors.white, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: nameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'my-server-key',
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey.shade600),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.blue.shade400),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                ),
                const SizedBox(height: 16),
                Text('金鑰類型', style: TextStyle(color: Colors.white, fontSize: 12)),
                const SizedBox(height: 4),
                DropdownButtonFormField<String>(
                  value: selectedType,
                  dropdownColor: const Color(0xFF3A3A4E),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey.shade600),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.blue.shade400),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'ed25519', child: Text('ED25519 (建議)')),
                    DropdownMenuItem(value: 'rsa', child: Text('RSA (4096 bits)')),
                    DropdownMenuItem(value: 'ecdsa', child: Text('ECDSA')),
                  ],
                  onChanged: (value) {
                    setDialogState(() => selectedType = value!);
                  },
                ),
                const SizedBox(height: 16),
                Text('密碼短語 (選填)', style: TextStyle(color: Colors.white, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: passphraseController,
                  obscureText: true,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: '留空表示無密碼保護',
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey.shade600),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.blue.shade400),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                ),
                const SizedBox(height: 8),
                Text('密碼短語可保護您的私鑰', style: TextStyle(color: Colors.white, fontSize: 11)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('取消', style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: isGenerating
                  ? null
                  : () async {
                      if (nameController.text.trim().isEmpty) {
                        _showOverlayToast('請輸入金鑰名稱', Icons.warning);
                        return;
                      }
                      setDialogState(() => isGenerating = true);

                      try {
                        // 產生 SSH 金鑰
                        final keyData = await _generateSSHKey(
                          nameController.text.trim(),
                          selectedType,
                          passphraseController.text,
                        );

                        if (keyData != null) {
                          // 儲存金鑰
                          await _saveSSHKey(keyData);
                          Navigator.pop(context);
                          // 顯示公鑰
                          _showPublicKeyDialog(keyData);
                        } else {
                          _showOverlayToast('金鑰產生失敗', Icons.error);
                        }
                      } catch (e) {
                        _showOverlayToast('錯誤: $e', Icons.error);
                      }

                      setDialogState(() => isGenerating = false);
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
              ),
              child: isGenerating
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                    )
                  : const Text('產生'),
            ),
          ],
        ),
      ),
    );
  }

  Future<Map<String, dynamic>?> _generateSSHKey(String name, String type, String passphrase) async {
    try {
      // 取得應用程式資料目錄
      final appDir = Platform.isWindows
          ? '${Platform.environment['USERPROFILE']}\\.ssh'
          : '${Platform.environment['HOME']}/.ssh';

      // 確保 .ssh 目錄存在
      final sshDir = Directory(appDir);
      if (!await sshDir.exists()) {
        await sshDir.create(recursive: true);
      }

      final keyPath = '$appDir/$name';
      final pubKeyPath = '$keyPath.pub';

      // 刪除已存在的金鑰
      final keyFile = File(keyPath);
      final pubKeyFile = File(pubKeyPath);
      if (await keyFile.exists()) await keyFile.delete();
      if (await pubKeyFile.exists()) await pubKeyFile.delete();

      // 產生 SSH 金鑰
      final args = [
        '-t', type,
        '-f', keyPath,
        '-N', passphrase,
        '-C', name,
      ];

      if (type == 'rsa') {
        args.addAll(['-b', '4096']);
      }

      final result = await Process.run('ssh-keygen', args);

      if (result.exitCode == 0) {
        // 讀取公鑰
        final publicKey = await pubKeyFile.readAsString();

        return {
          'name': name,
          'type': type,
          'hasPassphrase': passphrase.isNotEmpty,
          'passphrase': passphrase.isNotEmpty ? passphrase : null,  // 儲存 passphrase
          'publicKey': publicKey.trim(),
          'privateKeyPath': keyPath,
          'createdAt': DateTime.now().toIso8601String(),
        };
      } else {
        _terminal.write('ssh-keygen 錯誤: ${result.stderr}\r\n');
        return null;
      }
    } catch (e) {
      _terminal.write('產生金鑰錯誤: $e\r\n');
      return null;
    }
  }

  Future<void> _saveSSHKey(Map<String, dynamic> keyData) async {
    // 1. 保存到本地
    final prefs = await SharedPreferences.getInstance();
    final keysJson = prefs.getString('ssh_keys');
    List<Map<String, dynamic>> keys = [];

    if (keysJson != null) {
      final List<dynamic> decoded = jsonDecode(keysJson);
      keys = decoded.map((e) => Map<String, dynamic>.from(e)).toList();
    }

    keys.add(keyData);
    await prefs.setString('ssh_keys', jsonEncode(keys));
    print('[SSH] Saved to local: ${keyData['name']}');

    // 2. 上傳到 server
    try {
      final syncService = SyncService();

      // 讀取私鑰內容（如果只有路徑的話）
      String privateKeyContent = keyData['privateKey'] ?? '';
      if (privateKeyContent.isEmpty && keyData['privateKeyPath'] != null) {
        try {
          final keyFile = File(keyData['privateKeyPath']);
          if (await keyFile.exists()) {
            privateKeyContent = await keyFile.readAsString();
          }
        } catch (e) {
          print('[SSH] Error reading private key file: $e');
        }
      }

      final success = await syncService.saveSSHKey(
        name: keyData['name'] ?? '',
        keyType: keyData['type'] ?? 'ed25519',
        publicKey: keyData['publicKey'] ?? '',
        privateKey: privateKeyContent,
        hasPassphrase: keyData['hasPassphrase'] ?? false,
        passphrase: keyData['passphrase'],  // 傳送 passphrase
      );

      print('[SSH] hasPassphrase: ${keyData['hasPassphrase']}');

      if (success) {
        print('[SSH] Uploaded to server: ${keyData['name']}');
      } else {
        print('[SSH] Failed to upload to server: ${keyData['name']}');
      }
    } catch (e) {
      print('[SSH] Error uploading to server: $e');
    }
  }

  /// 根據金鑰 ID 或名稱載入 SSH 金鑰資料
  Future<Map<String, dynamic>?> _loadSSHKeyById(String keyId) async {
    print('[SSH] _loadSSHKeyById called with keyId: "$keyId"');

    Map<String, dynamic>? result;
    String? matchedKeyName;

    // 1. 先從本地儲存查找（優先，因為本地有 passphrase）
    try {
      final prefs = await SharedPreferences.getInstance();
      final keysJson = prefs.getString('ssh_keys');
      print('[SSH] Local keys JSON exists: ${keysJson != null}');
      if (keysJson != null) {
        final List<dynamic> localKeys = jsonDecode(keysJson);
        print('[SSH] Local keys count: ${localKeys.length}');
        for (final localKey in localKeys) {
          final localKeyName = localKey['name']?.toString() ?? '';
          final localKeyServerId = localKey['serverId']?.toString() ?? localKey['id']?.toString() ?? '';
          print('[SSH] Checking local key: $localKeyName (serverId: $localKeyServerId), hasPassphrase: ${localKey['passphrase'] != null}');
          // 匹配名稱或伺服器 ID
          if (localKeyName == keyId || localKeyServerId == keyId) {
            print('[SSH] Found matching local key: $localKeyName with passphrase: ${localKey['passphrase'] != null}');
            result = Map<String, dynamic>.from(localKey);
            matchedKeyName = localKeyName;
            break;
          }
        }
      }
    } catch (e) {
      print('[SSH] Error loading from local: $e');
    }

    // 2. 如果本地沒有，從伺服器載入金鑰
    if (result == null) {
      try {
        final syncService = SyncService();
        final serverKeys = await syncService.getSSHKeys();
        print('[SSH] Server keys found: ${serverKeys.length}');

        for (final key in serverKeys) {
          final keyIdStr = key['id']?.toString() ?? '';
          final keyName = key['name']?.toString() ?? '';

          // 支援以 ID 或 name 匹配
          if (keyIdStr == keyId || keyName == keyId) {
            print('[SSH] Found matching server key: $keyName, serverPassphrase: ${key['passphrase'] != null}');
            result = Map<String, dynamic>.from(key);
            matchedKeyName = keyName;
            break;
          }
        }
      } catch (e) {
        print('[SSH] Error loading key from server: $e');
      }
    }

    if (result != null) {
      print('[SSH] Final key data - name: $matchedKeyName, hasPassphrase: ${result['passphrase'] != null}');
    } else {
      print('[SSH] No matching key found for: "$keyId"');
    }

    return result;
  }

  /// 彈出對話框要求輸入 SSH 金鑰的 passphrase
  Future<String?> _showPassphraseDialog(String keyName) async {
    final controller = TextEditingController();

    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.lock, color: Colors.white),
            const SizedBox(width: 12),
            Text('輸入金鑰密碼', style: TextStyle(color: Colors.white)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '金鑰「$keyName」需要密碼短語 (Passphrase)',
              style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              obscureText: true,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Passphrase',
                hintStyle: TextStyle(color: Colors.grey.shade600),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: Colors.grey.shade600),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: Colors.blue.shade400),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              ),
              onSubmitted: (value) => Navigator.pop(ctx, value),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue.shade600,
            ),
            child: Text('解鎖', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteSSHKey(int index) async {
    final prefs = await SharedPreferences.getInstance();
    final keysJson = prefs.getString('ssh_keys');

    // 確保 SyncService 有 auth token
    final token = await _authService.getToken();
    final syncService = SyncService();
    if (token != null) {
      syncService.setAuthToken(token);
    }

    if (keysJson != null) {
      final List<dynamic> decoded = jsonDecode(keysJson);
      final keys = decoded.map((e) => Map<String, dynamic>.from(e)).toList();

      if (index >= 0 && index < keys.length) {
        final keyData = keys[index];

        // 1. 從伺服器刪除
        final serverId = keyData['serverId'] ?? keyData['id'];
        if (serverId != null && token != null) {
          try {
            final serverKeyId = serverId is int ? serverId : int.tryParse(serverId.toString());
            if (serverKeyId != null) {
              final success = await syncService.deleteSSHKey(serverKeyId);
              print('[SSH] Delete from server: $success (id: $serverKeyId)');
            }
          } catch (e) {
            print('[SSH] Error deleting from server: $e');
          }
        } else if (token != null) {
          // 如果沒有 serverId，用名稱來刪除
          try {
            final keyName = keyData['name'] as String?;
            if (keyName != null) {
              await _deleteSSHKeyByName(keyName);
            }
          } catch (e) {
            print('[SSH] Error deleting by name: $e');
          }
        }

        // 2. 刪除本地金鑰檔案
        final keyPath = keyData['privateKeyPath'] as String?;
        if (keyPath != null) {
          try {
            final keyFile = File(keyPath);
            final pubKeyFile = File('$keyPath.pub');
            if (await keyFile.exists()) await keyFile.delete();
            if (await pubKeyFile.exists()) await pubKeyFile.delete();
          } catch (e) {
            // 忽略檔案刪除錯誤
          }
        }

        // 3. 從本地儲存刪除
        keys.removeAt(index);
        await prefs.setString('ssh_keys', jsonEncode(keys));
        print('[SSH] Deleted key at index $index');
      }
    }
  }

  // 用名稱刪除伺服器上的 SSH 金鑰
  Future<void> _deleteSSHKeyByName(String keyName) async {
    try {
      final authService = AuthService();
      final token = await authService.getToken();
      if (token == null) return;

      final response = await http.delete(
        Uri.parse('${ApiConfig.baseUrl}/sync/ssh-keys/by-name/$keyName'),
        headers: ApiConfig.authHeaders(token),
      ).timeout(const Duration(seconds: 10));

      print('[SSH] Delete by name response: ${response.statusCode}');
    } catch (e) {
      print('[SSH] Error deleting by name: $e');
    }
  }

  // 使用 key 資料刪除 SSH 金鑰（直接從 server 資料刪除，不依賴本地儲存）
  Future<void> _deleteSSHKeyByData(Map<String, dynamic> keyData) async {
    // 確保 SyncService 有 auth token
    final token = await _authService.getToken();
    final syncService = SyncService();
    if (token != null) {
      syncService.setAuthToken(token);
    } else {
      print('[SSH] No auth token for deletion!');
      return;
    }

    // 1. 從伺服器刪除
    final serverId = keyData['serverId'] ?? keyData['id'];
    if (serverId != null) {
      try {
        final serverKeyId = serverId is int ? serverId : int.tryParse(serverId.toString());
        if (serverKeyId != null) {
          final success = await syncService.deleteSSHKey(serverKeyId);
          print('[SSH] Delete from server by ID: $success (id: $serverKeyId)');
          if (success) {
            _showOverlayToast('SSH 金鑰已刪除', Icons.check_circle);
            return;
          }
        }
      } catch (e) {
        print('[SSH] Error deleting from server by ID: $e');
      }
    }

    // 如果沒有 serverId，用名稱來刪除
    final keyName = keyData['name'] as String?;
    if (keyName != null) {
      try {
        await _deleteSSHKeyByName(keyName);
        _showOverlayToast('SSH 金鑰已刪除', Icons.check_circle);
      } catch (e) {
        print('[SSH] Error deleting by name: $e');
      }
    }
  }

  void _importSSHKey() {
    final nameController = TextEditingController();
    final privateKeyController = TextEditingController();
    final publicKeyController = TextEditingController();
    final passphraseController = TextEditingController();
    String? selectedFilePath;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.file_upload, color: Colors.white),
            const SizedBox(width: 12),
            Text('匯入 SSH 金鑰', style: GoogleFonts.notoSansTc(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 500,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 選擇檔案按鈕
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.blue.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blue.shade400),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Icon(Icons.folder_open, color: Colors.blue.shade400),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              selectedFilePath ?? '選擇私鑰檔案...',
                              style: TextStyle(color: Colors.white, fontSize: 12),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ElevatedButton.icon(
                            icon: const Icon(Icons.file_open, size: 16),
                            label: const Text('選擇檔案'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.blue.shade600,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () async {
                              final result = await FilePicker.platform.pickFiles(
                                type: FileType.any,
                                allowMultiple: false,
                              );
                              if (result != null && result.files.isNotEmpty) {
                                final file = result.files.first;
                                selectedFilePath = file.path;
                                if (file.path != null) {
                                  final content = await File(file.path!).readAsString();
                                  privateKeyController.text = content;
                                  // 自動填入名稱
                                  if (nameController.text.isEmpty) {
                                    nameController.text = file.name.replaceAll(RegExp(r'\.(pem|key|pub)$'), '');
                                  }
                                  // 嘗試讀取對應的公鑰
                                  final pubKeyPath = '${file.path}.pub';
                                  if (await File(pubKeyPath).exists()) {
                                    publicKeyController.text = await File(pubKeyPath).readAsString();
                                  }
                                }
                                setDialogState(() {});
                              }
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text('金鑰名稱', style: TextStyle(color: Colors.white, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: nameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'imported-key',
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey.shade600),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.orange.shade400),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                ),
                const SizedBox(height: 16),
                Text('金鑰密碼 (Passphrase)', style: TextStyle(color: Colors.white, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: passphraseController,
                  obscureText: true,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: '留空表示無密碼',
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey.shade600),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.orange.shade400),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                ),
                const SizedBox(height: 16),
                Text('私鑰 (Private Key)', style: TextStyle(color: Colors.white, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: privateKeyController,
                  style: GoogleFonts.firaCode(color: Colors.white, fontSize: 11),
                  maxLines: 6,
                  decoration: InputDecoration(
                    hintText: '-----BEGIN OPENSSH PRIVATE KEY-----\n...\n-----END OPENSSH PRIVATE KEY-----',
                    hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey.shade600),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.orange.shade400),
                    ),
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
                const SizedBox(height: 16),
                Text('公鑰 (Public Key) - 可選', style: TextStyle(color: Colors.white, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: publicKeyController,
                  style: GoogleFonts.firaCode(color: Colors.white, fontSize: 11),
                  maxLines: 3,
                  decoration: InputDecoration(
                    hintText: 'ssh-ed25519 AAAA... comment (可選)',
                    hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey.shade600),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.orange.shade400),
                    ),
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('取消', style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton(
            onPressed: () async {
              if (nameController.text.trim().isEmpty) {
                _showOverlayToast('請輸入金鑰名稱', Icons.warning);
                return;
              }
              if (privateKeyController.text.trim().isEmpty || publicKeyController.text.trim().isEmpty) {
                _showOverlayToast('請輸入私鑰和公鑰', Icons.warning);
                return;
              }

              try {
                // 儲存金鑰到檔案
                final appDir = Platform.isWindows
                    ? '${Platform.environment['USERPROFILE']}\\.ssh'
                    : '${Platform.environment['HOME']}/.ssh';

                final sshDir = Directory(appDir);
                if (!await sshDir.exists()) {
                  await sshDir.create(recursive: true);
                }

                final keyName = nameController.text.trim();
                final keyPath = '$appDir/$keyName';

                // 寫入私鑰
                await File(keyPath).writeAsString(privateKeyController.text.trim());
                // 寫入公鑰
                await File('$keyPath.pub').writeAsString(publicKeyController.text.trim());

                // 設定私鑰權限 (Unix only)
                if (!Platform.isWindows) {
                  await Process.run('chmod', ['600', keyPath]);
                }

                // 判斷金鑰類型
                String keyType = 'unknown';
                final pubKey = publicKeyController.text.trim();
                if (pubKey.startsWith('ssh-ed25519')) {
                  keyType = 'ed25519';
                } else if (pubKey.startsWith('ssh-rsa')) {
                  keyType = 'rsa';
                } else if (pubKey.startsWith('ecdsa-')) {
                  keyType = 'ecdsa';
                }

                final passphrase = passphraseController.text.trim();
                final keyData = {
                  'name': keyName,
                  'type': keyType,
                  'hasPassphrase': passphrase.isNotEmpty,
                  'passphrase': passphrase.isNotEmpty ? passphrase : null,  // 儲存 passphrase
                  'publicKey': pubKey,
                  'privateKeyPath': keyPath,
                  'createdAt': DateTime.now().toIso8601String(),
                  'imported': true,
                };

                await _saveSSHKey(keyData);
                Navigator.pop(context);
                _showOverlayToast('金鑰「$keyName」已匯入', Icons.check_circle);
                _openSSHKeys();
              } catch (e) {
                _showOverlayToast('匯入失敗: $e', Icons.error);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange.shade400,
              foregroundColor: Colors.black,
            ),
            child: const Text('匯入'),
          ),
        ],
      ),
      ),
    );
  }

  void _exportSSHKey(Map<String, dynamic> keyData) async {
    final keyPath = keyData['privateKeyPath'] as String?;
    if (keyPath == null) {
      _showOverlayToast('找不到金鑰檔案路徑', Icons.error);
      return;
    }

    try {
      final privateKeyFile = File(keyPath);
      final publicKeyFile = File('$keyPath.pub');

      String privateKey = '';
      String publicKey = keyData['publicKey'] ?? '';

      if (await privateKeyFile.exists()) {
        privateKey = await privateKeyFile.readAsString();
      }
      if (publicKey.isEmpty && await publicKeyFile.exists()) {
        publicKey = await publicKeyFile.readAsString();
      }

      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.file_download, color: Colors.white),
              const SizedBox(width: 12),
              Text('匯出金鑰: ${keyData['name']}', style: GoogleFonts.notoSansTc(color: Colors.white, fontSize: 16)),
            ],
          ),
          content: SizedBox(
            width: 550,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('公鑰 (Public Key)', style: TextStyle(color: Colors.white, fontSize: 12)),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: publicKey));
                          _showOverlayToast('公鑰已複製', Icons.check);
                        },
                        icon: const Icon(Icons.copy, size: 14),
                        label: const Text('複製'),
                        style: TextButton.styleFrom(foregroundColor: Colors.white),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E2E),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey.shade700),
                    ),
                    child: SelectableText(
                      publicKey,
                      style: GoogleFonts.firaCode(color: Colors.white, fontSize: 10),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Text('私鑰 (Private Key)', style: TextStyle(color: Colors.white, fontSize: 12)),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.red.shade900.withOpacity(0.5),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text('機密', style: TextStyle(color: Colors.red.shade300, fontSize: 10)),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: privateKey));
                          _showOverlayToast('私鑰已複製（請妥善保管！）', Icons.warning);
                        },
                        icon: const Icon(Icons.copy, size: 14),
                        label: const Text('複製'),
                        style: TextButton.styleFrom(foregroundColor: Colors.orange.shade400),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    constraints: const BoxConstraints(maxHeight: 150),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E2E),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.red.shade700.withOpacity(0.5)),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        privateKey,
                        style: GoogleFonts.firaCode(color: Colors.orange.shade300, fontSize: 10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.red.shade900.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.warning, color: Colors.red.shade300, size: 16),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '私鑰是機密資料，請勿分享給他人！',
                            style: TextStyle(color: Colors.red.shade200, fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(context),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
              ),
              child: const Text('關閉'),
            ),
          ],
        ),
      );
    } catch (e) {
      _showOverlayToast('匯出失敗: $e', Icons.error);
    }
  }

  void _showPublicKeyDialog(Map<String, dynamic> keyData) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.check_circle, color: Colors.white),
            const SizedBox(width: 12),
            Text('金鑰已產生', style: GoogleFonts.notoSansTc(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 550,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('公鑰 (Public Key)', style: TextStyle(color: Colors.white, fontSize: 12)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1E2E),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade700),
                ),
                child: SelectableText(
                  keyData['publicKey'] ?? '',
                  style: GoogleFonts.firaCode(color: Colors.white, fontSize: 11),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blue.shade900.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, color: Colors.white, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '將此公鑰加入伺服器的 ~/.ssh/authorized_keys 檔案中',
                        style: TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: keyData['publicKey'] ?? ''));
              _showOverlayToast('公鑰已複製到剪貼簿', Icons.check);
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.copy, size: 16),
                const SizedBox(width: 4),
                Text('複製公鑰', style: TextStyle(color: Colors.white)),
              ],
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _openSSHKeys(); // 重新開啟金鑰列表
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue.shade600,
              foregroundColor: Colors.white,
            ),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (context) => SettingsScreen(user: widget.user)),
    );
  }

  void _setLanguage(AppLanguage lang) async {
    await LocalizationService.setLanguage(lang);
    setState(() {});
  }

  void _setEncoding(String encoding) {
    // For now, just display the encoding change
    _terminal.write('\r\n[Encoding set to $encoding]\r\n');
    // TODO: Implement actual encoding change for shell process
  }

  // Help Menu Actions
  void _openWebsite() async {
    final uri = Uri.parse('https://techgenius.tiprow.ngrok.app/');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _openSupport() async {
    final uri = Uri.parse('https://techgenius.tiprow.ngrok.app/support');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _checkUpdates() async {
    // 先顯示檢查中
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: Colors.white),
            const SizedBox(width: 16),
            Text('正在檢查更新...', style: TextStyle(color: Colors.white)),
          ],
        ),
      ),
    );

    // 重新檢查更新
    await _checkForUpdates();

    // 關閉檢查中對話框
    if (mounted) Navigator.pop(context);

    // 顯示結果
    if (mounted) {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.system_update, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('check_updates'), style: const TextStyle(color: Colors.white)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _hasUpdate ? Icons.new_releases : Icons.check_circle,
                color: _hasUpdate ? Colors.orange : Colors.green,
                size: 48,
              ),
              const SizedBox(height: 16),
              Text(
                _hasUpdate
                    ? '發現新版本 v$_latestVersion！'
                    : '目前已是最新版本 v$_currentVersion',
                style: TextStyle(color: Colors.white, fontSize: 16),
              ),
              if (_hasUpdate) ...[
                const SizedBox(height: 8),
                Text(
                  '目前版本: v$_currentVersion',
                  style: TextStyle(color: Colors.grey, fontSize: 14),
                ),
              ],
            ],
          ),
          actions: [
            if (_hasUpdate && _updateUrl != null)
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  _downloadAndInstallUpdate();
                },
                child: Text('立即更新', style: TextStyle(color: Colors.blue)),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('close'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
    }
  }

  /// 下載並安裝更新
  Future<void> _downloadAndInstallUpdate() async {
    if (_updateUrl == null) return;

    // 顯示下載進度對話框
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: const Color(0xFF2A2A3E),
            title: Row(
              children: [
                const Icon(Icons.download, color: Colors.white),
                const SizedBox(width: 12),
                const Text('下載更新', style: TextStyle(color: Colors.white)),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(color: Colors.blue),
                const SizedBox(height: 16),
                const Text('正在下載更新檔案...', style: TextStyle(color: Colors.white)),
                const SizedBox(height: 8),
                Text('請稍候，下載完成後將自動安裝', style: TextStyle(color: Colors.grey, fontSize: 12)),
              ],
            ),
          );
        },
      ),
    );

    try {
      // 取得暫存目錄
      final tempDir = await getTemporaryDirectory();

      // 判斷檔案類型
      final isExe = _updateUrl!.toLowerCase().endsWith('.exe');
      final downloadPath = isExe
          ? '${tempDir.path}/Tiprow-Setup.exe'
          : '${tempDir.path}/tiprow_update.zip';

      // 下載檔案
      final response = await http.get(Uri.parse(_updateUrl!));
      if (response.statusCode == 200) {
        final file = File(downloadPath);
        await file.writeAsBytes(response.bodyBytes);

        // 關閉對話框
        if (mounted) Navigator.pop(context);

        if (isExe) {
          // EXE 安裝程式：直接執行
          if (mounted) {
            showDialog(
              context: context,
              builder: (context) => AlertDialog(
                backgroundColor: const Color(0xFF2A2A3E),
                title: const Text('準備更新', style: TextStyle(color: Colors.white)),
                content: const Text('更新檔案已下載完成。\n點擊「立即更新」將執行安裝程式。', style: TextStyle(color: Colors.white)),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消', style: TextStyle(color: Colors.grey)),
                  ),
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(context);
                      // 執行安裝程式並退出
                      await Process.start(downloadPath, [], mode: ProcessStartMode.detached);
                      exit(0);
                    },
                    child: const Text('立即更新', style: TextStyle(color: Colors.blue)),
                  ),
                ],
              ),
            );
          }
        } else {
          // ZIP 格式：解壓縮並更新
          final extractPath = '${tempDir.path}/tiprow_update';
          final bytes = await file.readAsBytes();
          final archive = ZipDecoder().decodeBytes(bytes);

          // 清理舊的解壓目錄
          final extractDir = Directory(extractPath);
          if (await extractDir.exists()) {
            await extractDir.delete(recursive: true);
          }
          await extractDir.create(recursive: true);

          // 解壓所有檔案
          for (final archiveFile in archive) {
            final filename = '$extractPath/${archiveFile.name}';
            if (archiveFile.isFile) {
              final outFile = File(filename);
              await outFile.create(recursive: true);
              await outFile.writeAsBytes(archiveFile.content as List<int>);
            } else {
              await Directory(filename).create(recursive: true);
            }
          }

          // 取得目前程式路徑
          final exePath = Platform.resolvedExecutable;
          final appDir = File(exePath).parent.path;

          // 建立更新腳本
          final updaterPath = '${tempDir.path}/tiprow_updater.bat';
          final updaterScript = '''
@echo off
echo Waiting for Tiprow to close...
timeout /t 2 /nobreak >nul
echo Updating Tiprow...
xcopy /E /Y /I "$extractPath\\Release\\*" "$appDir\\"
echo Update complete! Starting Tiprow...
start "" "$exePath"
del "%~f0"
''';
          await File(updaterPath).writeAsString(updaterScript);

          // 顯示確認訊息
          if (mounted) {
            showDialog(
              context: context,
              builder: (context) => AlertDialog(
                backgroundColor: const Color(0xFF2A2A3E),
                title: const Text('準備更新', style: TextStyle(color: Colors.white)),
                content: const Text('更新檔案已下載完成。\n點擊「立即更新」後程式將重新啟動。', style: TextStyle(color: Colors.white)),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消', style: TextStyle(color: Colors.grey)),
                  ),
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(context);
                      // 執行更新腳本並退出
                      await Process.start('cmd', ['/c', updaterPath], mode: ProcessStartMode.detached);
                      exit(0);
                    },
                    child: const Text('立即更新', style: TextStyle(color: Colors.blue)),
                  ),
                ],
              ),
            );
          }
        }
      } else {
        throw Exception('下載失敗: ${response.statusCode}');
      }
    } catch (e) {
      if (mounted) Navigator.pop(context);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('更新失敗: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _upgradeMembership() async {
    final uri = Uri.parse('https://techgenius.tiprow.ngrok.app/#pricing');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _showSubscriptionDialog() {
    final user = widget.user;
    final license = user.license;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: const Color(0xFF2A2A3E),
            title: Row(
              children: [
                Icon(Icons.card_membership, color: Colors.white),
                const SizedBox(width: 12),
                Text(t('subscription'), style: const TextStyle(color: Colors.white)),
              ],
            ),
            content: SizedBox(
              width: 480,
              child: FutureBuilder<Map<String, dynamic>?>(
                future: _aiService.getUsage(),
                builder: (context, snapshot) {
                  final usageData = snapshot.data;
                  final dailyUsage = usageData?['daily'] as Map<String, dynamic>?;
                  final hourlyUsage = usageData?['hourly'] as Map<String, dynamic>?;
                  final totalUsage = usageData?['total'] as Map<String, dynamic>?;
                  final modelsList = usageData?['by_model'] as List<dynamic>? ?? [];
                  final mostUsedModel = usageData?['most_used_model'] as String?;

                  final dailyUsed = dailyUsage?['requests'] ?? 0;
                  final dailyLimit = dailyUsage?['limit'] ?? 500;
                  final dailyTokens = dailyUsage?['tokens'] ?? 0;
                  final remainingRequests = (dailyLimit - dailyUsed).clamp(0, dailyLimit);
                  final dailyPercent = (dailyUsed / dailyLimit).clamp(0.0, 1.0);

                  return SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Current Plan
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E1E2E),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: _getLicenseColor().withOpacity(0.2),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(
                                  license.type == LicenseType.premium ? Icons.workspace_premium : Icons.timer,
                                  color: _getLicenseColor(),
                                  size: 28,
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      license.type == LicenseType.premium ? 'Pro Plan' : 'Trial Plan',
                                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                                    ),
                                    const SizedBox(height: 4),
                                    if (license.expiresAt != null)
                                      Text(
                                        license.type == LicenseType.premium
                                            ? '訂閱到期: ${license.expiresAt!.year}/${license.expiresAt!.month}/${license.expiresAt!.day}'
                                            : '試用到期: ${license.expiresAt!.year}/${license.expiresAt!.month}/${license.expiresAt!.day}',
                                        style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // 今日 Token 用量（從後台同步）
                        Builder(builder: (context) {
                          final usedPercent = _aiService.usedPercentage;
                          final remainPercent = (100 - usedPercent).clamp(0, 100);
                          final isNearLimit = _aiService.isNearLimit;
                          final isOverLimit = _aiService.isOverLimit;

                          return Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E1E2E),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isOverLimit
                                    ? Colors.red.shade700
                                    : isNearLimit
                                        ? Colors.orange.shade700
                                        : Colors.grey.shade700,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('今日 Token 用量', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                    Text(
                                      '${remainPercent.toStringAsFixed(1)}% 剩餘',
                                      style: TextStyle(
                                        color: isOverLimit
                                            ? Colors.red.shade400
                                            : isNearLimit
                                                ? Colors.orange.shade400
                                                : Colors.green.shade400,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                // 進度條
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: usedPercent / 100,
                                    backgroundColor: Colors.grey.shade800,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      isOverLimit
                                          ? Colors.red.shade400
                                          : isNearLimit
                                              ? Colors.orange.shade400
                                              : Colors.green.shade400,
                                    ),
                                    minHeight: 8,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '已使用: ${TokenLimits.formatNumber(_aiService.totalUsed)}',
                                      style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
                                    ),
                                    Text(
                                      '每日限額: ${TokenLimits.formatNumber(_aiService.totalLimit)}',
                                      style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                // Input/Output 分開顯示
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '輸入: ${TokenLimits.formatNumber(_aiService.inputUsed)} / ${TokenLimits.formatNumber(_aiService.inputLimit)}',
                                      style: TextStyle(color: Colors.cyan.shade400, fontSize: 10),
                                    ),
                                    Text(
                                      '輸出: ${TokenLimits.formatNumber(_aiService.outputUsed)} / ${TokenLimits.formatNumber(_aiService.outputLimit)}',
                                      style: TextStyle(color: Colors.purple.shade400, fontSize: 10),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        }),
                        const SizedBox(height: 16),

                        // 常用模型
                        if (mostUsedModel != null)
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E1E2E),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.star, color: Colors.amber.shade400, size: 16),
                                    const SizedBox(width: 8),
                                    Text('常用模型', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(mostUsedModel, style: TextStyle(color: Colors.cyan.shade400, fontSize: 14)),
                              ],
                            ),
                          ),
                        if (mostUsedModel != null) const SizedBox(height: 16),

                        // 每個模型的使用量
                        if (modelsList.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E1E2E),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('各模型使用統計', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                const SizedBox(height: 12),
                                ...modelsList.take(5).map((model) {
                                  final modelName = model['model'] as String? ?? 'unknown';
                                  final requests = model['requests'] as int? ?? 0;
                                  final tokens = model['tokens'] as int? ?? 0;
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          flex: 2,
                                          child: Text(
                                            modelName,
                                            style: TextStyle(color: Colors.grey.shade300, fontSize: 12),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        Expanded(
                                          child: Text(
                                            '$requests 次',
                                            style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
                                            textAlign: TextAlign.right,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Text(
                                            _formatTokens(tokens),
                                            style: TextStyle(color: Colors.cyan.shade400, fontSize: 11),
                                            textAlign: TextAlign.right,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }),
                              ],
                            ),
                          ),

                        // 總使用量
                        if (totalUsage != null) ...[
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E1E2E),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.grey.shade700),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceAround,
                              children: [
                                _buildUsageStat('累計請求', '${totalUsage['requests']} 次'),
                                Container(width: 1, height: 30, color: Colors.grey.shade700),
                                _buildUsageStat('累計 Token', _formatTokens(totalUsage['tokens'] ?? 0)),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
            actions: [
              // Cancel Subscription
              if (license.type == LicenseType.premium)
                TextButton(
                  onPressed: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        backgroundColor: const Color(0xFF2A2A3E),
                        title: Text(t('cancel_subscription'), style: TextStyle(color: Colors.white)),
                        content: Text(
                          t('cancel_subscription_confirm'),
                          style: TextStyle(color: Colors.white),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: Text(t('no'), style: TextStyle(color: Colors.white)),
                          ),
                          ElevatedButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                            child: Text(t('yes_cancel'), style: TextStyle(color: Colors.white)),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true) {
                      // Call backend to cancel subscription
                      _showOverlayToast(t('subscription_cancelled'), Icons.check);
                      Navigator.pop(context);
                    }
                  },
                  child: Text(t('cancel_subscription'), style: TextStyle(color: Colors.red.shade400)),
                ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t('close'), style: TextStyle(color: Colors.white)),
              ),
              if (license.type != LicenseType.premium)
                ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    _upgradeMembership();
                  },
                  icon: Icon(Icons.workspace_premium, color: Colors.white),
                  label: Text(t('upgrade_to_pro'), style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.amber.shade600),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildUsageStat(String label, String value) {
    return Column(
      children: [
        Text(value, style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(label, style: TextStyle(color: Colors.grey.shade500, fontSize: 11)),
      ],
    );
  }

  String _formatTokens(int tokens) {
    if (tokens >= 10000000) {
      return '${(tokens / 10000000).toStringAsFixed(0)} 千萬';
    } else if (tokens >= 10000) {
      return '${(tokens / 10000).toStringAsFixed(0)} 萬';
    } else if (tokens >= 1000) {
      return '${(tokens / 1000).toStringAsFixed(0)} 千';
    }
    return tokens.toString();
  }

  void _showMembershipInfo() {
    final user = widget.user;
    final license = user.license;

    String membershipType;
    String membershipColor;
    List<String> features;

    switch (license.type) {
      case LicenseType.premium:
        membershipType = t('pro_plan');
        membershipColor = 'Pro';
        features = [
          '✓ Unlimited terminal sessions',
          '✓ AI Assistant integration',
          '✓ SSH key management',
          '✓ Database editor',
          '✓ File transfer',
          '✓ Port forwarding',
          '✓ Custom themes',
          '✓ Priority support',
        ];
        break;
      case LicenseType.trial:
        membershipType = 'Trial (${user.remainingDays} ${t('days')})';
        membershipColor = 'Trial';
        features = [
          '✓ Limited terminal sessions',
          '✓ AI Assistant (trial)',
          '✓ Basic SSH connections',
          '✗ Database editor',
          '✗ File transfer',
          '✗ Port forwarding',
        ];
        break;
      default:
        membershipType = t('free_plan');
        membershipColor = 'Free';
        features = [
          '✓ Basic terminal',
          '✗ AI Assistant',
          '✗ SSH connections',
          '✗ Database editor',
          '✗ File transfer',
        ];
    }

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.card_membership, color: Colors.white),
            const SizedBox(width: 12),
            Text(t('membership_info'), style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Membership Type Badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: license.type == LicenseType.premium
                        ? [Colors.amber.shade400, Colors.orange.shade400]
                        : license.type == LicenseType.trial
                            ? [Colors.blue.shade400, Colors.cyan.shade400]
                            : [Colors.grey.shade600, Colors.grey.shade500],
                  ),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  membershipType,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // User Info
              _buildMembershipRow(t('email'), user.email),
              _buildMembershipRow(t('username'), user.username),
              if (license.expiresAt != null)
                _buildMembershipRow(t('expiry_date'), license.expiresAt!.toString().substring(0, 10)),

              const SizedBox(height: 20),

              // Features
              Text(
                t('features'),
                style: TextStyle(
                  color: Colors.grey.shade400,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              ...features.map((f) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  f,
                  style: TextStyle(
                    color: f.startsWith('✓') ? Colors.blue.shade400 : Colors.grey.shade500,
                    fontSize: 13,
                  ),
                ),
              )),
            ],
          ),
        ),
        actions: [
          if (license.type != LicenseType.premium)
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(context);
                _upgradeMembership();
              },
              icon: const Icon(Icons.upgrade),
              label: Text(t('upgrade_now')),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade600,
                foregroundColor: Colors.white,
              ),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('close'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Widget _buildMembershipRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(
            '$label: ',
            style: TextStyle(color: Colors.white, fontSize: 13),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  // AI Panel 可拖動分隔線
  Widget _buildAIPanelDivider() {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      child: GestureDetector(
        onVerticalDragUpdate: (details) {
          setState(() {
            _aiPanelHeight = (_aiPanelHeight - details.delta.dy)
                .clamp(_minAiPanelHeight, _maxAiPanelHeight);
          });
        },
        child: Container(
          height: 8,
          decoration: BoxDecoration(
            color: const Color(0xFF252538),
            border: Border(
              top: BorderSide(color: Colors.purple.shade400.withOpacity(0.5), width: 2),
            ),
          ),
          child: Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade600,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Docked AI Panel (底部固定面板)
  Widget _buildDockedAIPanel() {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF1E1E2E),
      ),
      child: Column(
        children: [
          // AI Header
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: const BoxDecoration(
              color: Color(0xFF252538),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Colors.purple.shade400, Colors.blue.shade400],
                    ),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Icon(Icons.auto_awesome, size: 14, color: Colors.white),
                ),
                const SizedBox(width: 8),
                Text(
                  'AI Assistant',
                  style: GoogleFonts.notoSansTc(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: _aiService.isAvailable
                        ? Colors.green.shade900.withOpacity(0.4)
                        : Colors.red.shade900.withOpacity(0.4),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: _aiService.isAvailable ? Colors.green.shade400 : Colors.red.shade400,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _aiService.isAvailable ? _aiService.modelName : 'Offline',
                        style: TextStyle(
                          color: _aiService.isAvailable ? Colors.green.shade300 : Colors.red.shade300,
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.settings_outlined, size: 16),
                  color: Colors.grey.shade500,
                  onPressed: _showAISettings,
                  tooltip: t('settings'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  color: Colors.grey.shade500,
                  onPressed: () => setState(() => _showAIPanel = false),
                  tooltip: t('close'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                ),
              ],
            ),
          ),

          // Messages
          Expanded(
            child: _aiMessages.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.chat_bubble_outline, size: 32, color: Colors.grey.shade600),
                        const SizedBox(height: 12),
                        Text(
                          t('ai_help'),
                          style: const TextStyle(color: Colors.white, fontSize: 14),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          t('ai_example'),
                          style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _aiMessages.length,
                    itemBuilder: (context, index) {
                      final msg = _aiMessages[index];
                      return _buildAIMessage(msg);
                    },
                  ),
          ),

          // Input area
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: Color(0xFF252538),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 權限等級標籤
                Row(
                  children: [
                    _buildAIPermissionBadge(),
                    const Spacer(),
                  ],
                ),
                const SizedBox(height: 8),
                // 輸入區
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // 完整權限指示器 (左側)
                    if (_aiPermissionLevel == 'full')
                      Tooltip(
                        message: '完整權限模式 - AI 指令將自動執行',
                        child: Container(
                          margin: const EdgeInsets.only(right: 8, bottom: 2),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [Colors.green.shade700.withOpacity(0.4), Colors.green.shade600.withOpacity(0.3)],
                            ),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.green.shade400, width: 1),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.bolt, color: Colors.green.shade300, size: 18),
                              const SizedBox(width: 4),
                              Text(
                                '自動',
                                style: GoogleFonts.notoSansTc(
                                  color: Colors.green.shade300,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                Expanded(
                  child: Focus(
                    onKeyEvent: (node, event) {
                      if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.enter) {
                        final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;
                        if (!isShiftPressed && !_aiProcessing) {
                          // Enter without Shift = send message
                          _sendAIMessage(_aiInputController.text);
                          return KeyEventResult.handled;
                        }
                        // Shift+Enter = allow newline (default behavior)
                      }
                      return KeyEventResult.ignored;
                    },
                    child: TextField(
                      controller: _aiInputController,
                      enabled: !_aiProcessing,
                      style: GoogleFonts.notoSansTc(color: Colors.white, fontSize: 13),
                      maxLines: 2,
                      minLines: 1,
                      decoration: InputDecoration(
                        hintText: _aiProcessing
                            ? 'AI 處理中...'
                            : (_aiPermissionLevel == 'full'
                                ? '${t('ask_ai')} (完整權限 - 指令將自動執行)'
                                : t('ask_ai')),
                        hintStyle: TextStyle(
                          color: _aiProcessing
                              ? Colors.orange.shade400.withOpacity(0.7)
                              : (_aiPermissionLevel == 'full'
                                  ? Colors.green.shade400.withOpacity(0.7)
                                  : Colors.grey.shade600),
                          fontSize: 13,
                        ),
                        filled: true,
                        fillColor: const Color(0xFF1E1E2E),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Colors.grey.shade800, width: 1),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Colors.blue.shade400, width: 1),
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Colors.blue.shade500, Colors.purple.shade500],
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: IconButton(
                    icon: _aiProcessing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send_rounded, size: 20),
                    color: Colors.white,
                    onPressed: _aiProcessing ? null : () => _sendAIMessage(_aiInputController.text),
                    padding: const EdgeInsets.all(10),
                    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                  ),
                ),
                // Stop/Reset button when processing
                if (_aiProcessing)
                  Container(
                    margin: const EdgeInsets.only(left: 4),
                    decoration: BoxDecoration(
                      color: Colors.red.shade700,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: IconButton(
                      icon: const Icon(Icons.stop_rounded, size: 20),
                      color: Colors.white,
                      onPressed: () {
                        setState(() {
                          _aiProcessing = false;
                          _aiMessages.add(AIMessage(
                            isUser: false,
                            content: 'Request cancelled',
                          ));
                        });
                      },
                      padding: const EdgeInsets.all(10),
                      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                      tooltip: 'Cancel request',
                    ),
                  ),
              ],
            ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Floating AI Panel (overlay style like Freepik) - Legacy
  Widget _buildFloatingAIPanel() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 20,
      child: Center(
        child: Material(
          elevation: 12,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            width: 650,
            constraints: const BoxConstraints(maxHeight: 500),
            decoration: BoxDecoration(
              color: const Color(0xFF1E1E2E),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: const Color(0xFF3A3A5E),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.4),
                  blurRadius: 24,
                  spreadRadius: 4,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // AI Header
                Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: const BoxDecoration(
                    color: Color(0xFF252538),
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(16),
                      topRight: Radius.circular(16),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Colors.purple.shade400, Colors.blue.shade400],
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.auto_awesome, size: 16, color: Colors.white),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'AI Assistant',
                        style: GoogleFonts.notoSansTc(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: _aiService.isAvailable
                              ? Colors.green.shade900.withOpacity(0.4)
                              : Colors.red.shade900.withOpacity(0.4),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: _aiService.isAvailable ? Colors.blue.shade400 : Colors.red.shade400,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              _aiService.isAvailable ? _aiService.modelName : 'Offline',
                              style: TextStyle(
                                color: _aiService.isAvailable ? Colors.green.shade300 : Colors.red.shade300,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.settings_outlined, size: 18),
                        color: Colors.grey.shade500,
                        onPressed: _showAISettings,
                        tooltip: t('settings'),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        color: Colors.grey.shade500,
                        onPressed: () => setState(() => _showAIPanel = false),
                        tooltip: t('close'),
                      ),
                    ],
                  ),
                ),

                // Messages
                Flexible(
                  child: _aiMessages.isEmpty
                      ? Container(
                          padding: const EdgeInsets.symmetric(vertical: 40),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF2A2A3E),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(Icons.chat_bubble_outline, size: 32, color: Colors.grey.shade600),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                t('ai_help'),
                                style: TextStyle(color: Colors.white, fontSize: 13),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                t('ai_example'),
                                style: TextStyle(color: Colors.white, fontSize: 11),
                              ),
                            ],
                          ),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.all(16),
                          itemCount: _aiMessages.length,
                          itemBuilder: (context, index) {
                            final msg = _aiMessages[index];
                            return _buildAIMessage(msg);
                          },
                        ),
                ),

                // Input area
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF252538),
                    borderRadius: const BorderRadius.only(
                      bottomLeft: Radius.circular(16),
                      bottomRight: Radius.circular(16),
                    ),
                  ),
                  child: Row(
                    children: [
                      // 完整權限指示器 (左側)
                      if (_aiPermissionLevel == 'full')
                        Tooltip(
                          message: '完整權限模式 - AI 指令將自動執行',
                          child: Container(
                            margin: const EdgeInsets.only(right: 10, bottom: 2),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [Colors.green.shade700.withOpacity(0.4), Colors.green.shade600.withOpacity(0.3)],
                              ),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.green.shade400, width: 1),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.bolt, color: Colors.green.shade300, size: 18),
                                const SizedBox(width: 4),
                                Text(
                                  '自動',
                                  style: GoogleFonts.notoSansTc(
                                    color: Colors.green.shade300,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Expanded(
                        child: Focus(
                          onKeyEvent: (node, event) {
                            if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.enter) {
                              final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;
                              if (!isShiftPressed && !_aiProcessing) {
                                _sendAIMessage(_aiInputController.text);
                                return KeyEventResult.handled;
                              }
                            }
                            return KeyEventResult.ignored;
                          },
                          child: TextField(
                            controller: _aiInputController,
                            enabled: !_aiProcessing,
                            style: GoogleFonts.notoSansTc(color: Colors.white, fontSize: 13),
                            maxLines: 2,
                            minLines: 1,
                            decoration: InputDecoration(
                              hintText: _aiProcessing
                                  ? 'AI 處理中...'
                                  : (_aiPermissionLevel == 'full'
                                      ? '${t('ask_ai')} (完整權限 - 指令將自動執行)'
                                      : t('ask_ai')),
                              hintStyle: TextStyle(
                                color: _aiProcessing
                                    ? Colors.orange.shade400.withOpacity(0.7)
                                    : (_aiPermissionLevel == 'full'
                                        ? Colors.green.shade400.withOpacity(0.7)
                                        : Colors.grey.shade600),
                                fontSize: 13,
                              ),
                              filled: true,
                              fillColor: const Color(0xFF1E1E2E),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide.none,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: Colors.grey.shade800, width: 1),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: Colors.blue.shade400, width: 1),
                              ),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Colors.blue.shade500, Colors.purple.shade500],
                          ),
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.blue.shade500.withOpacity(0.3),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: IconButton(
                          icon: _aiProcessing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.send_rounded, size: 20),
                          color: Colors.white,
                          onPressed: _aiProcessing ? null : () => _sendAIMessage(_aiInputController.text),
                          padding: const EdgeInsets.all(12),
                          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // AI Panel (legacy - not used in floating mode)
  Widget _buildAIPanel() {
    return Container(
      height: 200,
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A2E),
        border: Border(
          top: BorderSide(color: Colors.purple.shade400.withOpacity(0.5), width: 2),
        ),
      ),
      child: Column(
        children: [
          // AI Header
          Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Colors.purple.shade900.withOpacity(0.5), Colors.blue.shade900.withOpacity(0.5)],
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.auto_awesome, size: 16, color: Colors.purple.shade300),
                const SizedBox(width: 8),
                Text(
                  'AI Assistant',
                  style: GoogleFonts.firaCode(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: _aiService.isAvailable ? Colors.blue.withOpacity(0.2) : Colors.red.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _aiService.isAvailable ? _aiService.modelName : 'Offline',
                    style: TextStyle(
                      color: _aiService.isAvailable ? Colors.green.shade300 : Colors.red.shade300,
                      fontSize: 10,
                    ),
                  ),
                ),
                const Spacer(),
                // Settings button
                IconButton(
                  icon: const Icon(Icons.settings, size: 16),
                  color: Colors.grey.shade400,
                  onPressed: _showAISettings,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  tooltip: 'AI Settings',
                ),
                // Close button
                IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  color: Colors.grey.shade400,
                  onPressed: () => setState(() => _showAIPanel = false),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                ),
              ],
            ),
          ),

          // Messages
          Expanded(
            child: _aiMessages.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.chat_bubble_outline, size: 32, color: Colors.grey.shade600),
                        const SizedBox(height: 8),
                        Text(
                          'Ask AI to help you with terminal commands',
                          style: TextStyle(color: Colors.white, fontSize: 12),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Example: "list all files" or "install nodejs"',
                          style: TextStyle(color: Colors.white, fontSize: 11),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(8),
                    itemCount: _aiMessages.length,
                    itemBuilder: (context, index) {
                      final msg = _aiMessages[index];
                      return _buildAIMessage(msg);
                    },
                  ),
          ),

          // Input
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFF252535),
              border: Border(top: BorderSide(color: Colors.grey.shade800)),
            ),
            child: Row(
              children: [
                // Model Selection
                FutureBuilder<List<String>>(
                  future: _aiService.getAvailableModels(),
                  builder: (context, snapshot) {
                    final models = snapshot.data ?? [_aiService.modelName];
                    return SizedBox(
                      height: 36,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1E2E),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.grey.shade700),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: models.contains(_aiService.modelName) ? _aiService.modelName : models.first,
                            dropdownColor: const Color(0xFF2A2A3E),
                            style: GoogleFonts.firaCode(color: Colors.purple.shade300, fontSize: 11),
                            icon: Icon(Icons.arrow_drop_down, color: Colors.grey.shade500, size: 16),
                            isDense: true,
                            items: models.map((m) => DropdownMenuItem(
                              value: m,
                              child: Text(m, style: GoogleFonts.firaCode(fontSize: 11)),
                            )).toList(),
                            onChanged: (value) {
                              if (value != null) {
                                _aiService.setModel(value);
                                setState(() {});
                              }
                            },
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(width: 8),
                // 完整權限指示器 (左側) - Compact 版
                if (_aiPermissionLevel == 'full')
                  Tooltip(
                    message: '完整權限模式',
                    child: Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Colors.green.shade700.withOpacity(0.4), Colors.green.shade600.withOpacity(0.3)],
                        ),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.green.shade400, width: 1),
                      ),
                      child: Icon(Icons.bolt, color: Colors.green.shade300, size: 16),
                    ),
                  ),
                // Input Field
                Expanded(
                  child: SizedBox(
                    height: 36,
                    child: TextField(
                      controller: _aiInputController,
                      enabled: !_aiProcessing,
                      style: GoogleFonts.notoSansTc(color: Colors.white, fontSize: 12),
                      decoration: InputDecoration(
                        hintText: _aiProcessing
                            ? 'AI 處理中...'
                            : (_aiPermissionLevel == 'full'
                                ? '自動執行模式...'
                                : '請輸入指令...'),
                        hintStyle: TextStyle(
                          color: _aiProcessing
                              ? Colors.orange.shade400.withOpacity(0.7)
                              : (_aiPermissionLevel == 'full'
                                  ? Colors.green.shade400.withOpacity(0.7)
                                  : Colors.grey.shade600),
                          fontSize: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide(color: Colors.grey.shade700),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide(color: Colors.grey.shade700),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide(color: Colors.purple.shade400),
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        isDense: true,
                      ),
                      onSubmitted: _aiProcessing ? null : _sendAIMessage,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Send Button
                Container(
                  height: 36,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Colors.purple.shade400, Colors.blue.shade400],
                    ),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: IconButton(
                    icon: _aiProcessing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send, size: 16),
                    color: Colors.white,
                    onPressed: _aiProcessing ? null : () => _sendAIMessage(_aiInputController.text),
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAIMessage(AIMessage msg) {
    final isDangerous = msg.command != null && _isCommandDangerous(msg.command!);
    final canExecute = _aiPermissionLevel != 'readonly';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: msg.isUser ? Colors.blue.shade700 : Colors.purple.shade700,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Icon(
              msg.isUser ? Icons.person : Icons.auto_awesome,
              size: 14,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  msg.content,
                  style: TextStyle(color: Colors.white, fontSize: 14),
                ),
                if (msg.command != null) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(
                      color: isDangerous
                          ? Colors.red.shade900.withOpacity(0.3)
                          : Colors.blue.shade400.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: isDangerous ? Colors.red.shade700 : Colors.blue.shade700,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 指令顯示
                        Row(
                          children: [
                            Icon(
                              isDangerous ? Icons.warning : Icons.code,
                              size: 14,
                              color: isDangerous ? Colors.red.shade400 : Colors.blue.shade400,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: SelectableText(
                                msg.command!,
                                style: GoogleFonts.firaCode(
                                  color: Colors.white,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        // 操作按鈕
                        Row(
                          children: [
                            if (canExecute) ...[
                              InkWell(
                                onTap: () => _executeAICommand(msg.command!),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: isDangerous
                                        ? Colors.red.shade700
                                        : Colors.green.shade700,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.play_arrow, size: 12, color: Colors.white),
                                      const SizedBox(width: 4),
                                      Text(
                                        isDangerous ? '確認執行' : '執行',
                                        style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w500),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            // 複製按鈕
                            InkWell(
                              onTap: () {
                                Clipboard.setData(ClipboardData(text: msg.command!));
                                _showOverlayToast('指令已複製', Icons.check);
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade700,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.copy, size: 12, color: Colors.white),
                                    const SizedBox(width: 4),
                                    Text(
                                      '複製',
                                      style: TextStyle(color: Colors.white, fontSize: 10),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (!canExecute) ...[
                              const SizedBox(width: 8),
                              Text(
                                '(只讀模式)',
                                style: TextStyle(color: Colors.grey.shade500, fontSize: 10),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 危險指令列表 (永遠需要確認)
  static const _dangerousCommands = [
    'rm -rf', 'rm -r', 'rmdir', 'mkfs', 'dd if=',
    'shutdown', 'reboot', 'halt', 'poweroff',
    'chmod 777', 'chmod -R', 'chown -R',
    'kill -9', 'killall', 'pkill',
    '> /dev/', 'mv /', 'cp /', 'sudo rm',
    'DROP ', 'DELETE FROM', 'TRUNCATE',
    'format', 'fdisk', 'parted',
  ];

  bool _isCommandDangerous(String command) {
    final lowerCommand = command.toLowerCase();
    return _dangerousCommands.any((d) => lowerCommand.contains(d.toLowerCase()));
  }

  Future<void> _sendAIMessage(String text) async {
    if (text.trim().isEmpty) return;

    // 記錄用戶輸入
    await _saveAILog(type: 'request', content: text);

    setState(() {
      _aiMessages.add(AIMessage(isUser: true, content: text));
      _aiProcessing = true;
    });
    _aiInputController.clear();

    // Get terminal content for context (last 3000 characters for better code viewing)
    final terminalContent = _terminal.buffer.getText();
    final contextLength = 3000;
    final context = terminalContent.length > contextLength
        ? terminalContent.substring(terminalContent.length - contextLength)
        : terminalContent;

    // Send to AI
    final result = await _aiService.parseCommand(
      text,
      context: context,
    );

    // 先記錄 AI 回應 (在 setState 外面)
    String? logCommand;
    String logContent = '';
    String logType = 'response';

    if (result.success) {
      if (result.command != null) {
        logCommand = result.command;
        logContent = result.message ?? 'AI 建議指令: ${result.command}';
      } else if (result.message != null) {
        logContent = result.message!;
      }
    } else {
      logType = 'error';
      logContent = result.message ?? 'Unknown error';
    }

    if (logContent.isNotEmpty) {
      await _saveAILog(type: logType, content: logContent, command: logCommand);
    }

    setState(() {
      _aiProcessing = false;
      if (result.success) {
        if (result.needsInput) {
          _aiMessages.add(AIMessage(
            isUser: false,
            content: result.message ?? 'I need more information.',
          ));
        } else if (result.isWarning) {
          _aiMessages.add(AIMessage(
            isUser: false,
            content: '⚠️ Warning: ${result.message}',
          ));
        } else if (result.command != null) {
          // 根據權限等級決定是否自動執行
          final command = result.command!;
          final isDangerous = _isCommandDangerous(command);

          if (_aiPermissionLevel == 'readonly') {
            // 只讀模式：只顯示指令，不能執行
            _aiMessages.add(AIMessage(
              isUser: false,
              content: '建議的指令 (只讀模式):',
              command: command,
            ));
          } else if (_aiPermissionLevel == 'full' && !isDangerous) {
            // 完全代理模式：自動執行非危險指令
            _aiMessages.add(AIMessage(
              isUser: false,
              content: '🤖 [Agent] 正在執行指令...',
            ));
            _executeAICommand(command);
          } else if (isDangerous) {
            // 危險指令：永遠需要確認
            _aiMessages.add(AIMessage(
              isUser: false,
              content: '⚠️ 危險指令，請確認後執行:',
              command: command,
            ));
            // 不再寫入終端，只在 AI 面板顯示（避免與 SSH 輸出混在一起）
          } else if (_aiPermissionLevel == 'approval') {
            // 批准模式：在終端顯示預覽並在 AI 面板等待確認
            _aiMessages.add(AIMessage(
              isUser: false,
              content: '指令預覽 (點擊執行或複製):',
              command: command,
            ));
            // 不再寫入終端，只在 AI 面板顯示（避免與 SSH 輸出混在一起）
          } else {
            // 完全模式但危險指令
            _aiMessages.add(AIMessage(
              isUser: false,
              content: '我可以幫你執行這個指令:',
              command: command,
            ));
          }
        } else if (result.message != null) {
          // 純解釋性回應（非指令）
          _aiMessages.add(AIMessage(
            isUser: false,
            content: result.message!,
          ));
        }
      } else {
        _aiMessages.add(AIMessage(
          isUser: false,
          content: result.message ?? 'Sorry, I encountered an error.',
        ));
      }
    });
  }

  Future<void> _executeAICommand(String command) async {
    // 記錄執行的指令
    await _saveAILog(type: 'execute', content: '正在執行指令', command: command);

    print('[AICmd] Executing command: $command');
    print('[AICmd] SSH: ${_sshSession != null}, PTY: ${_pty != null}, Shell: ${_shellProcess != null}');

    // 直接發送指令到終端 (Windows PTY 需要 \r)
    final lineEnding = Platform.isWindows ? '\r' : '\n';
    final bytes = const Utf8Encoder().convert('$command$lineEnding');
    bool sent = false;

    if (_sshSession != null) {
      // SSH 連線
      print('[AICmd] Sending to SSH session');
      _sshSession!.write(bytes);
      sent = true;
    } else if (_pty != null) {
      // PTY 本地終端
      print('[AICmd] Sending to PTY');
      _pty!.write(bytes);
      sent = true;
    } else if (_shellProcess != null) {
      // Shell Process
      print('[AICmd] Sending to Shell Process');
      _shellProcess!.stdin.add(bytes);
      sent = true;
    } else {
      print('[AICmd] ERROR: No terminal session available!');
    }

    // 只在 AI 面板顯示執行狀態
    setState(() {
      _aiMessages.add(AIMessage(
        isUser: false,
        content: sent ? '\$ $command ✓' : '⚠️ 無法執行：沒有活動的終端連線',
      ));
    });

    if (sent) {
      // 等待一下讓指令執行，然後記錄結果
      await Future.delayed(const Duration(milliseconds: 500));
      final terminalOutput = _terminal.buffer.getText();
      final lastLines = terminalOutput.split('\n').reversed.take(10).toList().reversed.join('\n');
      await _saveAILog(type: 'result', content: '指令執行完成', command: command, result: lastLines);
    }
  }

  // 預覽模式：設置待確認指令，不再寫入終端（避免與 SSH 輸出混在一起）
  void _previewAICommand(String command) {
    // 設置等待確認狀態，只在 AI 面板顯示
    setState(() {
      _pendingAICommand = command;
    });
  }

  void _showAISettings() async {
    String selectedModel = _aiService.modelName;

    // 優先從伺服器載入 Prompt，如果失敗則使用本地
    String savedPrompt = '';
    final token = await _authService.getToken();
    if (token != null) {
      final syncService = SyncService();
      syncService.setAuthToken(token);
      final serverSettings = await syncService.getAISettings();
      if (serverSettings != null && serverSettings['system_prompt'] != null) {
        savedPrompt = serverSettings['system_prompt'] ?? '';
        print('[AI Settings] Loaded prompt from server: ${savedPrompt.length} chars');
      }
    }

    // 如果伺服器沒有 prompt，則從本地載入
    if (savedPrompt.isEmpty) {
      final prefs = await SharedPreferences.getInstance();
      savedPrompt = prefs.getString('ai_custom_prompt') ?? '';
    }
    final promptController = TextEditingController(text: savedPrompt);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.auto_awesome, color: Colors.white),
            const SizedBox(width: 12),
            Text('AI 設定', style: GoogleFonts.notoSansTc(color: Colors.white)),
          ],
        ),
        content: StatefulBuilder(
          builder: (context, setDialogState) => SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Status
                  Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: _aiService.isAvailable ? Colors.green : Colors.red,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _aiService.isAvailable ? 'AI 服務可用' : 'AI 服務不可用',
                              style: TextStyle(
                                color: _aiService.isAvailable ? Colors.green.shade300 : Colors.red.shade300,
                                fontSize: 13,
                              ),
                            ),
                            if (!_aiService.isAvailable)
                              Text(
                                '授權: ${_aiService.licenseType}, tier: ${_aiService.tier}',
                                style: TextStyle(color: Colors.grey.shade500, fontSize: 10),
                              ),
                          ],
                        ),
                      ),
                      // 刷新按鈕
                      StatefulBuilder(
                        builder: (context, setRefreshState) {
                          bool isRefreshing = false;
                          return IconButton(
                            icon: isRefreshing
                                ? SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54),
                                  )
                                : Icon(Icons.refresh, size: 18, color: Colors.white54),
                            tooltip: '重新連線',
                            padding: EdgeInsets.zero,
                            constraints: BoxConstraints(minWidth: 32, minHeight: 32),
                            onPressed: () async {
                              setRefreshState(() => isRefreshing = true);
                              await _aiService.checkAvailability();
                              setRefreshState(() => isRefreshing = false);
                              setDialogState(() {});  // 刷新整個對話框
                            },
                          );
                        },
                      ),
                      if (_aiService.isAdmin)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.amber.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'ADMIN',
                            style: TextStyle(color: Colors.amber.shade400, fontSize: 10, fontWeight: FontWeight.bold),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // Model Selection
                  Text('AI 模型', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  FutureBuilder<List<String>>(
                    future: _aiService.getAvailableModels(),
                    builder: (context, snapshot) {
                      final models = snapshot.data ?? [_aiService.modelName];
                      return Container(
                        width: double.infinity,
                        child: DropdownButtonFormField<String>(
                          value: models.contains(selectedModel) ? selectedModel : (models.isNotEmpty ? models.first : 'llama3.2'),
                          dropdownColor: const Color(0xFF3A3A4E),
                          isExpanded: true,
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: const Color(0xFF1E1E2E),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: Colors.grey.shade700),
                            ),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                          items: models.map((m) => DropdownMenuItem(
                            value: m,
                            child: Text(m, overflow: TextOverflow.ellipsis),
                          )).toList(),
                          onChanged: (value) {
                            if (value != null) {
                              selectedModel = value;
                              setDialogState(() {});
                            }
                          },
                        ),
                      );
                    },
                  ),

                  const SizedBox(height: 20),

                  // Token 用量顯示（從後台同步）
                  Text('今日 Token 用量', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Builder(
                    builder: (context) {
                      final usedPercent = _aiService.usedPercentage;
                      final isNearLimit = _aiService.isNearLimit;
                      final isOverLimit = _aiService.isOverLimit;

                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1E2E),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isOverLimit
                                ? Colors.red.shade700
                                : isNearLimit
                                    ? Colors.orange.shade700
                                    : Colors.grey.shade700,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 進度條
                            Row(
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: usedPercent / 100,
                                      backgroundColor: Colors.grey.shade800,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        isOverLimit
                                            ? Colors.red.shade400
                                            : isNearLimit
                                                ? Colors.orange.shade400
                                                : Colors.green.shade400,
                                      ),
                                      minHeight: 8,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  '${usedPercent.toStringAsFixed(1)}%',
                                  style: TextStyle(
                                    color: isOverLimit
                                        ? Colors.red.shade400
                                        : isNearLimit
                                            ? Colors.orange.shade400
                                            : Colors.green.shade400,
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            // 詳細數字
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '已使用: ${TokenLimits.formatNumber(_aiService.totalUsed)}',
                                  style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
                                ),
                                Text(
                                  '每日限額: ${TokenLimits.formatNumber(_aiService.totalLimit)}',
                                  style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            // Input/Output 分開顯示
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '輸入: ${TokenLimits.formatNumber(_aiService.inputUsed)} / ${TokenLimits.formatNumber(_aiService.inputLimit)}',
                                  style: TextStyle(color: Colors.cyan.shade400, fontSize: 10),
                                ),
                                Text(
                                  '輸出: ${TokenLimits.formatNumber(_aiService.outputUsed)} / ${TokenLimits.formatNumber(_aiService.outputLimit)}',
                                  style: TextStyle(color: Colors.purple.shade400, fontSize: 10),
                                ),
                              ],
                            ),
                            if (isOverLimit) ...[
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Icon(Icons.warning_amber, size: 14, color: Colors.red.shade400),
                                  const SizedBox(width: 4),
                                  Text(
                                    '已達到今日用量限制',
                                    style: TextStyle(color: Colors.red.shade400, fontSize: 11),
                                  ),
                                ],
                              ),
                            ] else if (isNearLimit) ...[
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Icon(Icons.info_outline, size: 14, color: Colors.orange.shade400),
                                  const SizedBox(width: 4),
                                  Text(
                                    '接近今日用量限制 (80%)',
                                    style: TextStyle(color: Colors.orange.shade400, fontSize: 11),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),

                  const SizedBox(height: 20),

                  // AI Permission Level
                  Text('AI Agent 權限', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E2E),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey.shade700),
                    ),
                    child: Column(
                      children: [
                        // No Permission
                        RadioListTile<String>(
                          value: 'none',
                          groupValue: _aiPermissionLevel,
                          onChanged: (value) async {
                            setDialogState(() => _aiPermissionLevel = value!);
                            setState(() {});
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setString('ai_permission_level', value!);
                          },
                          title: Row(
                            children: [
                              Icon(Icons.block, size: 16, color: Colors.red.shade400),
                              const SizedBox(width: 8),
                              Text('無任何權限', style: TextStyle(color: Colors.white, fontSize: 13)),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(left: 24),
                            child: Text('禁止 AI 讀取終端內容，完全關閉 AI 功能', style: TextStyle(color: Colors.grey.shade500, fontSize: 11)),
                          ),
                          activeColor: Colors.purple.shade400,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          dense: true,
                        ),
                        Divider(height: 1, color: Colors.grey.shade800),
                        // Read Only
                        RadioListTile<String>(
                          value: 'readonly',
                          groupValue: _aiPermissionLevel,
                          onChanged: (value) async {
                            setDialogState(() => _aiPermissionLevel = value!);
                            setState(() {});
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setString('ai_permission_level', value!);
                          },
                          title: Row(
                            children: [
                              Icon(Icons.visibility, size: 16, color: Colors.white),
                              const SizedBox(width: 8),
                              Text('只能讀取', style: TextStyle(color: Colors.white, fontSize: 13)),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(left: 24),
                            child: Text('AI 只能查看終端內容並提供建議，無法執行任何指令', style: TextStyle(color: Colors.grey.shade500, fontSize: 11)),
                          ),
                          activeColor: Colors.purple.shade400,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          dense: true,
                        ),
                        Divider(height: 1, color: Colors.grey.shade800),
                        // Approval Required
                        RadioListTile<String>(
                          value: 'approval',
                          groupValue: _aiPermissionLevel,
                          onChanged: (value) async {
                            setDialogState(() => _aiPermissionLevel = value!);
                            setState(() {});
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setString('ai_permission_level', value!);
                          },
                          title: Row(
                            children: [
                              Icon(Icons.check_circle_outline, size: 16, color: Colors.orange.shade400),
                              const SizedBox(width: 8),
                              Text('需要確認', style: TextStyle(color: Colors.white, fontSize: 13)),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(left: 24),
                            child: Text('AI 可以執行指令，但每次都需要您的確認 (正式環境建議)', style: TextStyle(color: Colors.grey.shade500, fontSize: 11)),
                          ),
                          activeColor: Colors.purple.shade400,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          dense: true,
                        ),
                        Divider(height: 1, color: Colors.grey.shade800),
                        // Full Permission
                        RadioListTile<String>(
                          value: 'full',
                          groupValue: _aiPermissionLevel,
                          onChanged: (value) async {
                            // 顯示免責聲明對話框
                            final agreed = await _showFullPermissionDisclaimer();
                            if (agreed) {
                              setDialogState(() => _aiPermissionLevel = value!);
                              setState(() {});
                              final prefs = await SharedPreferences.getInstance();
                              await prefs.setString('ai_permission_level', value!);
                            }
                          },
                          title: Row(
                            children: [
                              Icon(Icons.flash_on, size: 16, color: Colors.green.shade400),
                              const SizedBox(width: 8),
                              Text('完整權限 (Agent)', style: TextStyle(color: Colors.white, fontSize: 13)),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(left: 24),
                            child: Text('AI 可以直接執行非危險指令，危險指令仍需確認', style: TextStyle(color: Colors.grey.shade500, fontSize: 11)),
                          ),
                          activeColor: Colors.purple.shade400,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          dense: true,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Custom Prompt
                  Text('自訂系統提示詞', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E2E),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey.shade700),
                    ),
                    child: TextField(
                      controller: promptController,
                      maxLines: 4,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: InputDecoration(
                        hintText: '輸入自訂的系統提示詞，AI 將會參考此內容進行回覆...\n\n例如：你是一位專業的 Linux 系統管理員，請使用繁體中文回答問題。',
                        hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                        contentPadding: const EdgeInsets.all(12),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '提示詞會在每次 AI 對話時自動添加，可用於設定 AI 的角色、語言風格等。',
                    style: TextStyle(color: Colors.grey.shade500, fontSize: 10),
                  ),

                  if (!_aiService.hasPermission) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.shade900.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.lock, size: 16, color: Colors.red.shade400),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '升級到進階版以解鎖 AI 功能',
                              style: TextStyle(color: Colors.red.shade300, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('取消', style: TextStyle(color: Colors.grey.shade400)),
          ),
          ElevatedButton(
            onPressed: () async {
              // 保存設定
              await _aiService.setModel(selectedModel);
              // 保存自訂 Prompt 到本地
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('ai_custom_prompt', promptController.text);
              // 同步到 AI 服務
              _aiService.setCustomPrompt(promptController.text);

              // 同步 AI 設定到伺服器
              final token = await _authService.getToken();
              if (token != null) {
                final syncService = SyncService();
                syncService.setAuthToken(token);
                await syncService.saveAISettings(
                  defaultModel: selectedModel,
                  systemPrompt: promptController.text,
                );
                print('[AI Settings] Synced to server: model=$selectedModel, prompt length=${promptController.text.length}');
              }

              // 重新載入設定確保同步
              await _aiService.loadSettingsFromBackend();
              if (mounted) {
                Navigator.pop(context);
                setState(() {}); // 在關閉對話框後更新 UI
                _showOverlayToast('AI 設定已儲存', Icons.check_circle);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.purple.shade600,
            ),
            child: Text('儲存', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  /// 顯示完整權限免責聲明對話框
  Future<bool> _showFullPermissionDisclaimer() async {
    // 先檢查是否已經簽署過免責聲明
    try {
      final token = await _authService.getToken();
      if (token != null) {
        final response = await http.get(
          Uri.parse('${ApiConfig.baseUrl}/user/ai-permission'),
          headers: ApiConfig.authHeaders(token),
        ).timeout(const Duration(seconds: 10));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          if (data['success'] == true && data['permission'] != null) {
            final hasAgreed = data['permission']['hasAgreedDisclaimer'] == true;
            if (hasAgreed) {
              // 已經簽署過，直接同意
              print('[Disclaimer] User has already agreed to disclaimer');
              return true;
            }
          }
        }
      }
    } catch (e) {
      print('[Disclaimer] Error checking agreement status: $e');
    }

    // 尚未簽署，顯示免責聲明對話框
    bool hasReadDisclaimer = false;

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.orange.shade400, size: 28),
              const SizedBox(width: 12),
              Text('Tiprow AI Agent 完整權限免責聲明', style: GoogleFonts.notoSansTc(color: Colors.white, fontSize: 18)),
            ],
          ),
          content: SizedBox(
            width: 550,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 警告標題
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.shade900.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.red.shade700),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.dangerous, color: Colors.red.shade400, size: 24),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '強烈不建議在正式生產環境中使用此功能',
                            style: TextStyle(color: Colors.red.shade300, fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // 免責聲明內容
                  Text('AI Agent 完整權限使用條款暨免責聲明書', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 8),
                  Text('請於啟用前詳細閱讀以下條款', style: TextStyle(color: Colors.grey.shade400, fontSize: 11)),
                  const SizedBox(height: 12),

                  _buildDisclaimerItem(
                    '第一條　功能說明與風險告知',
                    '一、本功能（以下稱「AI Agent 完整權限」）啟用後，人工智慧代理程式將獲得於使用者終端機環境中自動執行系統命令之權限，包括但不限於：檔案讀寫、刪除及修改操作、系統設定變更、軟體套件之安裝與移除、系統服務之啟動與停止、網路連線設定變更等。\n\n二、使用者應充分認知，AI 模型之運算結果具有不可完全預測性，其產生之命令序列可能與使用者預期有所差異，尤其在複雜系統環境或非預期情境下，可能產生難以預估之後果。',
                  ),

                  _buildDisclaimerItem(
                    '第二條　潛在損害風險',
                    '使用者明確瞭解並同意，使用本功能可能導致以下損害風險：\n\n（一）程式碼或資料之錯誤修改、覆寫或永久性刪除\n（二）系統設定檔損毀導致系統無法正常運作\n（三）重要資料或營業秘密之意外洩露\n（四）服務中斷造成之營業損失\n（五）因安全漏洞產生之資安風險\n（六）其他因 AI 自主執行所衍生之直接或間接損害',
                  ),

                  _buildDisclaimerItem(
                    '第三條　免責條款',
                    '一、對於因使用本功能所生之任何直接損害、間接損害、附帶損害、特別損害、懲罰性損害或衍生性損害，包括但不限於利潤損失、商譽損失、資料遺失、業務中斷或其他無形損失，本軟體開發商、其關係企業、董事、職員、代理人及授權人，均不負任何賠償責任，無論該等損害是否可得預見，亦無論係基於契約、侵權行為或其他法律理論。\n\n二、使用者同意自行承擔使用本功能之全部風險，並放棄對本軟體開發商及相關人員提出任何形式之損害賠償請求權。',
                  ),

                  _buildDisclaimerItem(
                    '第四條　使用限制與建議',
                    '一、本公司強烈建議使用者不得於正式生產環境中啟用本功能。\n\n二、使用者應於啟用前確保：\n　　• 已建立完整且可復原之系統備份\n　　• 已於隔離之測試環境中充分驗證\n　　• 已建立適當之監控與稽核機制\n　　• 已制定緊急應變與復原計畫\n\n三、對於重要系統操作，本公司建議使用「需要確認」模式，以降低意外風險。',
                  ),

                  _buildDisclaimerItem(
                    '第五條　準據法與管轄權',
                    '本條款之解釋與適用，以及因本條款所生之爭議，均應依中華民國法律處理，並以臺灣臺北地方法院為第一審管轄法院。',
                  ),

                  const SizedBox(height: 20),

                  // 勾選框
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E2E),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey.shade700),
                    ),
                    child: Row(
                      children: [
                        Checkbox(
                          value: hasReadDisclaimer,
                          onChanged: (value) {
                            setDialogState(() => hasReadDisclaimer = value ?? false);
                          },
                          activeColor: Colors.purple.shade400,
                          checkColor: Colors.white,
                        ),
                        Expanded(
                          child: GestureDetector(
                            onTap: () {
                              setDialogState(() => hasReadDisclaimer = !hasReadDisclaimer);
                            },
                            child: Text(
                              '我已詳細閱讀並理解上述所有風險與免責條款',
                              style: TextStyle(color: Colors.white, fontSize: 13),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('取消', style: TextStyle(color: Colors.grey.shade400)),
            ),
            ElevatedButton(
              onPressed: hasReadDisclaimer
                  ? () async {
                      // 發送同意記錄到伺服器
                      await _sendDisclaimerAgreement();
                      Navigator.pop(context, true);
                    }
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: hasReadDisclaimer ? Colors.orange.shade700 : Colors.grey.shade700,
                disabledBackgroundColor: Colors.grey.shade800,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check, size: 18, color: hasReadDisclaimer ? Colors.white : Colors.grey.shade500),
                  const SizedBox(width: 8),
                  Text(
                    '我同意並承擔風險',
                    style: TextStyle(color: hasReadDisclaimer ? Colors.white : Colors.grey.shade500),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return result ?? false;
  }

  /// AI 權限等級標籤 Widget
  Widget _buildAIPermissionBadge() {
    String label;
    IconData icon;
    Color color;
    Color bgColor;

    switch (_aiPermissionLevel) {
      case 'none':
        label = '已禁用';
        icon = Icons.block;
        color = Colors.red.shade400;
        bgColor = Colors.red.shade900.withOpacity(0.3);
        break;
      case 'readonly':
        label = '唯讀';
        icon = Icons.visibility;
        color = Colors.grey.shade400;
        bgColor = Colors.grey.shade800.withOpacity(0.5);
        break;
      case 'approval':
        label = '需確認';
        icon = Icons.check_circle_outline;
        color = Colors.orange.shade400;
        bgColor = Colors.orange.shade900.withOpacity(0.3);
        break;
      case 'full':
        label = 'Agent 模式';
        icon = Icons.flash_on;
        color = Colors.green.shade400;
        bgColor = Colors.green.shade900.withOpacity(0.3);
        break;
      default:
        label = '未知';
        icon = Icons.help_outline;
        color = Colors.grey.shade400;
        bgColor = Colors.grey.shade800.withOpacity(0.5);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.5), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  /// 免責聲明項目 Widget
  Widget _buildDisclaimerItem(String title, String content) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(color: Colors.orange.shade300, fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 4),
          Text(content, style: TextStyle(color: Colors.grey.shade300, fontSize: 12, height: 1.5)),
        ],
      ),
    );
  }

  /// 發送免責聲明同意記錄到伺服器
  Future<void> _sendDisclaimerAgreement() async {
    try {
      final token = await _authService.getToken();
      print('[Disclaimer] Token: ${token != null ? "SET" : "NULL"}');
      if (token == null) {
        print('[Disclaimer] No token, cannot send agreement');
        return;
      }

      final url = '${ApiConfig.baseUrl}/user/ai-disclaimer-agreement';
      final body = jsonEncode({
        'agreed_at': DateTime.now().toUtc().toIso8601String(),
        'permission_level': 'full',
        'client_version': _currentVersion,
      });

      print('[Disclaimer] Sending to: $url');
      print('[Disclaimer] Body: $body');

      final response = await http.post(
        Uri.parse(url),
        headers: ApiConfig.authHeaders(token),
        body: body,
      ).timeout(const Duration(seconds: 10));

      print('[Disclaimer] Response status: ${response.statusCode}');
      print('[Disclaimer] Response body: ${response.body}');

      if (response.statusCode == 200) {
        print('[Disclaimer] Agreement sent to server successfully');
        _showOverlayToast('免責聲明已記錄', Icons.check_circle);
      } else {
        print('[Disclaimer] Failed to send agreement: ${response.statusCode}');
        _showOverlayToast('免責聲明記錄失敗', Icons.error);
      }
    } catch (e) {
      print('[Disclaimer] Error sending agreement: $e');
      _showOverlayToast('免責聲明記錄錯誤: $e', Icons.error);
    }
  }

  void _showAbout() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.terminal, color: Colors.white),
            const SizedBox(width: 12),
            Text('Tiprow', style: GoogleFonts.firaCode(color: Colors.white)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Version $_currentVersion', style: GoogleFonts.notoSansTc(color: Colors.grey.shade400)),
            const SizedBox(height: 8),
            Text('Modern Terminal Application', style: GoogleFonts.notoSansTc(color: Colors.grey.shade400)),
            const SizedBox(height: 16),
            Text('© 2024 TechGenius Labs', style: GoogleFonts.notoSansTc(color: Colors.grey.shade500, fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('close'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _addConnection() async {
    final nameController = TextEditingController();
    final hostController = TextEditingController();
    final portController = TextEditingController(text: '22');
    final usernameController = TextEditingController();
    final passwordController = TextEditingController();
    String selectedGroup = _connectionGroups.isNotEmpty ? _connectionGroups.first.name : '';
    String authMethod = 'password';
    String? selectedKeyPath;

    // 連線類型
    String connectionType = 'SSH';
    final connectionTypes = ['SSH', 'Serial', 'Telnet', 'MySQL', 'PostgreSQL', 'MongoDB', 'Redis'];

    // Serial port 設定
    String selectedComPort = 'COM1';
    int selectedBaudRate = 9600;
    int selectedDataBits = 8;
    int selectedStopBits = 1;
    String selectedParity = 'None';
    String selectedFlowControl = 'None';

    final comPorts = ['COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9', 'COM10'];
    final baudRates = [300, 1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200, 230400, 460800, 921600];
    final dataBitsList = [5, 6, 7, 8];
    final stopBitsList = [1, 2];
    final parityList = ['None', 'Odd', 'Even', 'Mark', 'Space'];
    final flowControlList = ['None', 'Hardware (RTS/CTS)', 'Software (XON/XOFF)'];

    // 載入 SSH 金鑰列表
    final sshKeys = await _loadSSHKeysList();

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.add_circle, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('add_connection'), style: GoogleFonts.notoSansTc(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 450,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Connection Type
                  Text('連線類型', style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade600),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: connectionType,
                        isExpanded: true,
                        dropdownColor: const Color(0xFF3A3A4E),
                        style: const TextStyle(color: Colors.white),
                        items: connectionTypes.map((type) => DropdownMenuItem(
                          value: type,
                          child: Row(
                            children: [
                              Icon(
                                type == 'SSH' ? Icons.terminal :
                                type == 'Serial' ? Icons.usb :
                                type == 'Telnet' ? Icons.computer :
                                type == 'MySQL' || type == 'PostgreSQL' ? Icons.storage :
                                type == 'MongoDB' ? Icons.cloud :
                                type == 'Redis' ? Icons.memory : Icons.link,
                                size: 18, color: Colors.blue.shade400,
                              ),
                              const SizedBox(width: 8),
                              Text(type),
                            ],
                          ),
                        )).toList(),
                        onChanged: (v) {
                          setDialogState(() {
                            connectionType = v!;
                            // 自動設定預設 port
                            if (v == 'SSH') portController.text = '22';
                            else if (v == 'Telnet') portController.text = '23';
                            else if (v == 'MySQL') portController.text = '3306';
                            else if (v == 'PostgreSQL') portController.text = '5432';
                            else if (v == 'MongoDB') portController.text = '27017';
                            else if (v == 'Redis') portController.text = '6379';
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Name
                  Text(t('name'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 4),
                  TextField(
                    controller: nameController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: connectionType == 'Serial' ? 'My Serial Device' : 'My Server',
                      hintStyle: TextStyle(color: Colors.grey.shade600),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Serial Port 設定
                  if (connectionType == 'Serial') ...[
                    // COM Port & Baud Rate
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('COM 埠', style: TextStyle(color: Colors.white, fontSize: 12)),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  border: Border.all(color: Colors.grey.shade600),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value: selectedComPort,
                                    isExpanded: true,
                                    dropdownColor: const Color(0xFF3A3A4E),
                                    style: const TextStyle(color: Colors.white),
                                    items: comPorts.map((port) => DropdownMenuItem(
                                      value: port,
                                      child: Text(port),
                                    )).toList(),
                                    onChanged: (v) => setDialogState(() => selectedComPort = v!),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('波特率 (Baud Rate)', style: TextStyle(color: Colors.white, fontSize: 12)),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  border: Border.all(color: Colors.grey.shade600),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<int>(
                                    value: selectedBaudRate,
                                    isExpanded: true,
                                    dropdownColor: const Color(0xFF3A3A4E),
                                    style: const TextStyle(color: Colors.white),
                                    items: baudRates.map((rate) => DropdownMenuItem(
                                      value: rate,
                                      child: Text('$rate'),
                                    )).toList(),
                                    onChanged: (v) => setDialogState(() => selectedBaudRate = v!),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Data Bits & Stop Bits
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('資料位元 (Data Bits)', style: TextStyle(color: Colors.white, fontSize: 12)),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  border: Border.all(color: Colors.grey.shade600),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<int>(
                                    value: selectedDataBits,
                                    isExpanded: true,
                                    dropdownColor: const Color(0xFF3A3A4E),
                                    style: const TextStyle(color: Colors.white),
                                    items: dataBitsList.map((bits) => DropdownMenuItem(
                                      value: bits,
                                      child: Text('$bits'),
                                    )).toList(),
                                    onChanged: (v) => setDialogState(() => selectedDataBits = v!),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('停止位元 (Stop Bits)', style: TextStyle(color: Colors.white, fontSize: 12)),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  border: Border.all(color: Colors.grey.shade600),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<int>(
                                    value: selectedStopBits,
                                    isExpanded: true,
                                    dropdownColor: const Color(0xFF3A3A4E),
                                    style: const TextStyle(color: Colors.white),
                                    items: stopBitsList.map((bits) => DropdownMenuItem(
                                      value: bits,
                                      child: Text('$bits'),
                                    )).toList(),
                                    onChanged: (v) => setDialogState(() => selectedStopBits = v!),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Parity & Flow Control
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('同位檢查 (Parity)', style: TextStyle(color: Colors.white, fontSize: 12)),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  border: Border.all(color: Colors.grey.shade600),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value: selectedParity,
                                    isExpanded: true,
                                    dropdownColor: const Color(0xFF3A3A4E),
                                    style: const TextStyle(color: Colors.white),
                                    items: parityList.map((p) => DropdownMenuItem(
                                      value: p,
                                      child: Text(p),
                                    )).toList(),
                                    onChanged: (v) => setDialogState(() => selectedParity = v!),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('流量控制 (Flow Control)', style: TextStyle(color: Colors.white, fontSize: 12)),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  border: Border.all(color: Colors.grey.shade600),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value: selectedFlowControl,
                                    isExpanded: true,
                                    dropdownColor: const Color(0xFF3A3A4E),
                                    style: const TextStyle(color: Colors.white),
                                    items: flowControlList.map((fc) => DropdownMenuItem(
                                      value: fc,
                                      child: Text(fc, style: TextStyle(fontSize: 12)),
                                    )).toList(),
                                    onChanged: (v) => setDialogState(() => selectedFlowControl = v!),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    // Host & Port (for non-Serial connections)
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(t('host'), style: TextStyle(color: Colors.white, fontSize: 12)),
                              const SizedBox(height: 4),
                              TextField(
                                controller: hostController,
                                style: const TextStyle(color: Colors.white),
                                decoration: InputDecoration(
                                  hintText: '192.168.1.1',
                                  hintStyle: TextStyle(color: Colors.grey.shade600),
                                  enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                                  focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 1,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(t('port'), style: TextStyle(color: Colors.white, fontSize: 12)),
                              const SizedBox(height: 4),
                              TextField(
                                controller: portController,
                                style: const TextStyle(color: Colors.white),
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                                  focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Username
                    Text(t('username'), style: TextStyle(color: Colors.white, fontSize: 12)),
                    const SizedBox(height: 4),
                    TextField(
                      controller: usernameController,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'root',
                        hintStyle: TextStyle(color: Colors.grey.shade600),
                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                        focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Auth Method (only for SSH)
                    if (connectionType == 'SSH') ...[
                      Text('驗證方式', style: TextStyle(color: Colors.white, fontSize: 12)),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: RadioListTile<String>(
                              title: Text(t('password'), style: const TextStyle(color: Colors.white, fontSize: 13)),
                              value: 'password',
                              groupValue: authMethod,
                              activeColor: Colors.blue.shade400,
                              contentPadding: EdgeInsets.zero,
                              onChanged: (v) => setDialogState(() => authMethod = v!),
                            ),
                          ),
                          Expanded(
                            child: RadioListTile<String>(
                              title: const Text('SSH 金鑰', style: TextStyle(color: Colors.white, fontSize: 13)),
                              value: 'key',
                              groupValue: authMethod,
                              activeColor: Colors.blue.shade400,
                              contentPadding: EdgeInsets.zero,
                              onChanged: (v) => setDialogState(() => authMethod = v!),
                            ),
                          ),
                        ],
                      ),
                    ],

                    // Password or Key selection
                    if (authMethod == 'password' || connectionType != 'SSH') ...[
                      Text(t('password'), style: TextStyle(color: Colors.white, fontSize: 12)),
                      const SizedBox(height: 4),
                      TextField(
                        controller: passwordController,
                        obscureText: true,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                          focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                      ),
                    ] else if (connectionType == 'SSH') ...[
                      Text('選擇 SSH 金鑰', style: TextStyle(color: Colors.white, fontSize: 12)),
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade600),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: selectedKeyPath,
                            hint: Text(sshKeys.isEmpty ? '沒有可用的 SSH 金鑰' : '選擇金鑰...', style: TextStyle(color: Colors.grey.shade600)),
                            isExpanded: true,
                            dropdownColor: const Color(0xFF3A3A4E),
                            style: const TextStyle(color: Colors.white),
                            items: sshKeys.map((key) => DropdownMenuItem<String>(
                              value: key['id']?.toString() ?? key['name'] as String? ?? '',
                              child: Row(
                                children: [
                                  Icon(Icons.vpn_key, size: 16, color: Colors.white),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      key['name'] as String? ?? '未命名金鑰',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            )).toList(),
                            onChanged: sshKeys.isEmpty ? null : (v) => setDialogState(() => selectedKeyPath = v),
                          ),
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 16),

                  // Group selection
                  if (_connectionGroups.isNotEmpty) ...[
                    Text('群組', style: TextStyle(color: Colors.white, fontSize: 12)),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey.shade600),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedGroup,
                          isExpanded: true,
                          dropdownColor: const Color(0xFF3A3A4E),
                          style: const TextStyle(color: Colors.white),
                          items: _connectionGroups.map((g) => DropdownMenuItem(
                            value: g.name,
                            child: Text(g.name),
                          )).toList(),
                          onChanged: (v) => setDialogState(() => selectedGroup = v!),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: () {
                // 驗證必填欄位
                if (nameController.text.isEmpty) return;
                if (connectionType != 'Serial' && hostController.text.isEmpty) return;

                // 建立連線
                final conn = Connection(
                  name: nameController.text,
                  type: connectionType,
                  host: connectionType == 'Serial' ? '' : hostController.text,
                  port: connectionType == 'Serial' ? 0 : (int.tryParse(portController.text) ?? 22),
                  username: usernameController.text,
                  password: authMethod == 'password' ? passwordController.text : null,
                  sshKeyId: authMethod == 'key' ? selectedKeyPath : null,
                  // Serial 設定
                  serialPort: connectionType == 'Serial' ? selectedComPort : null,
                  baudRate: connectionType == 'Serial' ? selectedBaudRate : null,
                  dataBits: connectionType == 'Serial' ? selectedDataBits : null,
                  stopBits: connectionType == 'Serial' ? selectedStopBits : null,
                  parity: connectionType == 'Serial' ? selectedParity : null,
                  flowControl: connectionType == 'Serial' ? selectedFlowControl : null,
                );
                setState(() {
                  if (_connectionGroups.isNotEmpty) {
                    final groupIndex = _connectionGroups.indexWhere((g) => g.name == selectedGroup);
                    if (groupIndex != -1) {
                      _connectionGroups[groupIndex].connections.add(conn);
                    }
                  }
                });
                _saveConnections();
                Navigator.pop(context);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
              ),
              child: Text(t('save'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _addGroup() {
    final nameController = TextEditingController();
    IconData selectedIcon = Icons.folder;
    final availableIcons = [
      Icons.folder,
      Icons.cloud,
      Icons.computer,
      Icons.storage,
      Icons.dns,
      Icons.developer_board,
      Icons.security,
      Icons.work,
      Icons.home,
      Icons.business,
    ];

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.create_new_folder, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('add_group'), style: GoogleFonts.notoSansTc(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 350,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t('name'), style: TextStyle(color: Colors.white, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: nameController,
                  autofocus: true,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: '我的伺服器',
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                ),
                const SizedBox(height: 16),
                Text('圖示', style: TextStyle(color: Colors.white, fontSize: 12)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: availableIcons.map((icon) => InkWell(
                    onTap: () => setDialogState(() => selectedIcon = icon),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: selectedIcon == icon ? Colors.blue.withOpacity(0.2) : Colors.transparent,
                        border: Border.all(
                          color: selectedIcon == icon ? Colors.blue.shade400 : Colors.grey.shade700,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(icon, color: selectedIcon == icon ? Colors.blue.shade400 : Colors.grey.shade400, size: 20),
                    ),
                  )).toList(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: () async {
                if (nameController.text.trim().isEmpty) return;
                setState(() {
                  _connectionGroups.add(ConnectionGroup(
                    name: nameController.text.trim(),
                    icon: selectedIcon,
                    connections: [],
                  ));
                });
                Navigator.pop(context);
                // 先關閉對話框，再同步到伺服器
                await _saveConnections();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
              ),
              child: Text(t('add'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _connectTo(Connection conn) async {
    // 取得當前 Tab
    if (_terminalTabs.isEmpty) return;
    final currentTab = _terminalTabs[_activeTerminalTabIndex];

    currentTab.terminal.write('\r\n${t('connecting_to')} ${conn.name} (${conn.host}:${conn.port})...\r\n');
    currentTab.terminal.write('[DEBUG] 類型: "${conn.type}", 用戶: ${conn.username}, 密碼: ${conn.password != null ? "有" : "無"}, SSH Key: ${conn.sshKeyId ?? "無"}\r\n');

    // 儲存連線資訊到當前 Tab
    setState(() {
      currentTab.connectedHost = conn.name;
      _lastConnectedConnection = conn;
    });

    // 只關閉當前 Tab 的 SSH 連線
    await _disconnectCurrentTabSSH();
    await _dbService.disconnect();

    // 根據連線類型處理
    if (conn.type == 'SSH' || conn.type == 'SFTP') {
      await _connectSSHSession(conn);
    } else if (conn.type == 'MySQL' || conn.type == 'MariaDB') {
      await _connectMySQL(conn);
    } else if (conn.type == 'PostgreSQL') {
      await _connectPostgreSQL(conn);
    } else if (conn.type == 'VNC') {
      _connectVNC(conn);
    } else if (conn.type == 'RDP') {
      _connectRDP(conn);
    } else {
      _terminal.write('${t('connection_type')} ${conn.type} ${t('not_supported_yet')}\r\n');
    }
  }

  Future<void> _connectMySQL(Connection conn) async {
    _isConnecting = true;
    _connectionCancelled = false;
    try {
      _showOverlayToast('正在連接 MySQL...', Icons.sync);
      _terminal.write('[MySQL] 連接 ${conn.host}:${conn.port} 用戶: ${conn.username}\r\n');
      await _dbService.connectMySQL(
        host: conn.host,
        port: conn.port,
        username: conn.username,
        password: conn.password ?? '',
      );

      if (_connectionCancelled) {
        await _dbService.disconnect();
        return;
      }

      _showOverlayToast('MySQL 連線成功！', Icons.check_circle);

      // 載入資料庫列表
      _databases = await _dbService.getDatabases();

      // 顯示資料庫面板並切換到資料庫標籤
      // 同時隱藏主側邊欄避免兩個側邊欄
      setState(() {
        _showDatabasePanel = true;
        _currentTabIndex = 1;
        _sidebarExpanded = false;
      });
    } catch (e, stackTrace) {
      if (!_connectionCancelled) {
        final errorStr = e.toString();
        _terminal.write('\x1B[31m[MySQL 錯誤] $errorStr\x1B[0m\r\n');
        _terminal.write('\x1B[90m[Debug] ${e.runtimeType}\x1B[0m\r\n');

        // 提供更詳細的錯誤診斷
        if (errorStr.contains('caching_sha2_password') || errorStr.contains('authentication') || errorStr.contains('AUTH')) {
          _terminal.write('\x1B[33m[提示] MySQL 8+ 使用新的認證方式，請嘗試:\x1B[0m\r\n');
          _terminal.write('\x1B[33m  ALTER USER \'用戶\'@\'%\' IDENTIFIED WITH mysql_native_password BY \'密碼\';\x1B[0m\r\n');
        } else if (errorStr.contains('Connection refused')) {
          _terminal.write('\x1B[33m[提示] 請確認 MySQL 服務正在執行，且允許遠端連線\x1B[0m\r\n');
        } else if (errorStr.contains('timeout') || errorStr.contains('逾時')) {
          _terminal.write('\x1B[33m[提示] 請確認防火牆是否開放 3306 port\x1B[0m\r\n');
        } else if (errorStr.contains('SocketException') || errorStr.contains('OS Error')) {
          _terminal.write('\x1B[33m[提示] 網路連線問題，請確認主機和 port 是否正確\x1B[0m\r\n');
        }

        // 顯示堆疊前三行幫助診斷
        final stackLines = stackTrace.toString().split('\n').take(3).join('\r\n');
        _terminal.write('\x1B[90m$stackLines\x1B[0m\r\n');

        _showOverlayToast('MySQL 連線失敗: ${_formatConnectionError(e)}', Icons.error, isSuccess: false);
      }
    } finally {
      _isConnecting = false;
    }
  }

  String _formatConnectionError(dynamic error) {
    final errorStr = error.toString();
    // 只取錯誤類型和主要訊息，去掉冗長的技術細節
    if (errorStr.contains('SocketException')) {
      if (errorStr.contains('逾時') || errorStr.contains('timeout')) {
        return '連線逾時';
      }
      return '無法連線到伺服器';
    }
    if (errorStr.contains('Connection refused')) {
      return '連線被拒絕';
    }
    if (errorStr.contains('Authentication')) {
      return '認證失敗';
    }
    // 限制錯誤訊息長度
    return errorStr.length > 50 ? '${errorStr.substring(0, 50)}...' : errorStr;
  }

  Future<void> _connectPostgreSQL(Connection conn) async {
    _isConnecting = true;
    _connectionCancelled = false;
    try {
      _showOverlayToast('正在連接 PostgreSQL...', Icons.sync);
      await _dbService.connectPostgreSQL(
        host: conn.host,
        port: conn.port,
        username: conn.username,
        password: conn.password ?? '',
      );

      if (_connectionCancelled) {
        await _dbService.disconnect();
        return;
      }

      _showOverlayToast('PostgreSQL 連線成功！', Icons.check_circle);

      // 載入資料庫列表
      _databases = await _dbService.getDatabases();

      // 顯示資料庫面板並切換到資料庫標籤
      // 同時隱藏主側邊欄避免兩個側邊欄
      setState(() {
        _showDatabasePanel = true;
        _currentTabIndex = 1;
        _sidebarExpanded = false;
      });
    } catch (e) {
      if (!_connectionCancelled) {
        _showOverlayToast('PostgreSQL 連線失敗: ${_formatConnectionError(e)}', Icons.error, isSuccess: false);
      }
    } finally {
      _isConnecting = false;
    }
  }

  void _connectVNC(Connection conn) {
    // 使用外部 VNC 客戶端或顯示 VNC 連線對話框
    _showVNCConnectionDialog(conn);
  }

  void _connectRDP(Connection conn) {
    // 使用外部 RDP 客戶端或顯示 RDP 連線對話框
    _showRDPConnectionDialog(conn);
  }

  void _showVNCConnectionDialog(Connection conn) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.desktop_windows, color: Colors.white),
            const SizedBox(width: 12),
            Text('VNC 連線', style: GoogleFonts.notoSansTc(color: Colors.white)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('連線至: ${conn.host}:${conn.port}', style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 16),
            const Text(
              'VNC 需要使用外部客戶端。\n\n建議使用：\n• TightVNC Viewer\n• RealVNC Viewer\n• TigerVNC',
              style: TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: () async {
                Navigator.pop(context);
                await _launchVNCConnection(conn);
              },
              icon: const Icon(Icons.launch, color: Colors.white),
              label: const Text('開啟 VNC 客戶端', style: TextStyle(color: Colors.white)),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.blue.shade400),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('close'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  /// 啟動 VNC 連線 - 使用內建 VNC 檢視器
  Future<void> _launchVNCConnection(Connection conn) async {
    try {
      _showOverlayToast('正在啟動 VNC...', Icons.screen_share);
      debugPrint('[VNC] Starting VNC connection to ${conn.host}:${conn.port}');

      // 使用內建 VNC 檢視器
      if (mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) => VNCViewerScreen(
              host: conn.host,
              port: conn.port,
              password: conn.password,
              connectionName: conn.name,
            ),
          ),
        );
        _showOverlayToast('VNC 連線已開啟', Icons.check);
      }
    } catch (e, stack) {
      debugPrint('[VNC] Error launching VNC: $e');
      debugPrint('[VNC] Stack trace: $stack');
      _terminal.write('\x1B[31m[VNC 錯誤] $e\x1B[0m\r\n');
      _showOverlayToast('VNC 啟動失敗: $e', Icons.error);
    }
  }

  void _showRDPConnectionDialog(Connection conn) {
    // 使用新的 RDP 連線畫面
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => RDPConnectionScreen(
          host: conn.host,
          port: conn.port,
          username: conn.username,
          password: conn.password,
          connectionName: conn.name,
        ),
      ),
    );
  }

  /// 啟動 RDP 連線（支援密碼認證）
  Future<void> _launchRDPConnection(Connection conn) async {
    if (!Platform.isWindows) {
      _terminal.write('RDP 僅支援 Windows 系統\r\n');
      _showOverlayToast('RDP 僅支援 Windows 系統', Icons.error);
      return;
    }

    try {
      _showOverlayToast('正在啟動 RDP...', Icons.desktop_windows);
      debugPrint('[RDP] Starting RDP connection to ${conn.host}:${conn.port}');

      // 建立 .rdp 檔案在使用者 temp 目錄
      final tempDir = Directory.systemTemp;
      final rdpFilePath = '${tempDir.path}${Platform.pathSeparator}tiprow_rdp_${conn.name.hashCode}.rdp';
      final rdpFile = File(rdpFilePath);

      debugPrint('[RDP] Creating RDP file: $rdpFilePath');
      debugPrint('[RDP] Username: ${conn.username}');
      debugPrint('[RDP] Has password: ${conn.password != null && conn.password!.isNotEmpty}');

      // RDP 內容
      final rdpContent = '''full address:s:${conn.host}:${conn.port}
username:s:${conn.username}
screen mode id:i:1
desktopwidth:i:1920
desktopheight:i:1080
session bpp:i:32
prompt for credentials:i:${conn.password != null && conn.password!.isNotEmpty ? 0 : 1}
authentication level:i:2
negotiate security layer:i:1
''';

      await rdpFile.writeAsString(rdpContent);
      debugPrint('[RDP] RDP file created successfully');

      // 使用 cmdkey 儲存認證 (如果有密碼)
      if (conn.password != null && conn.password!.isNotEmpty) {
        final target = 'TERMSRV/${conn.host}';
        debugPrint('[RDP] Storing credentials for: $target');

        final cmdkeyResult = await Process.run('cmdkey', [
          '/generic:$target',
          '/user:${conn.username}',
          '/pass:${conn.password!}',
        ]);

        debugPrint('[RDP] cmdkey exit code: ${cmdkeyResult.exitCode}');
        if (cmdkeyResult.exitCode != 0) {
          debugPrint('[RDP] cmdkey stderr: ${cmdkeyResult.stderr}');
        }
      }

      // 啟動 mstsc
      debugPrint('[RDP] Starting mstsc with file: $rdpFilePath');
      await Process.start('mstsc', [rdpFilePath], runInShell: true);
      _showOverlayToast('RDP 已啟動，正在連線到 ${conn.host}', Icons.check);

      // 等待一下讓 mstsc 讀取檔案
      await Future.delayed(const Duration(seconds: 3));

      // 刪除臨時 .rdp 檔案
      try {
        if (await rdpFile.exists()) {
          await rdpFile.delete();
          debugPrint('[RDP] RDP file deleted');
        }
      } catch (e) {
        debugPrint('[RDP] Could not delete RDP file: $e');
      }
    } catch (e, stack) {
      debugPrint('[RDP] Error launching RDP: $e');
      debugPrint('[RDP] Stack trace: $stack');
      _terminal.write('\x1B[31m[RDP 錯誤] $e\x1B[0m\r\n');
      _showOverlayToast('RDP 啟動失敗: $e', Icons.error);
    }
  }

  void _showDatabaseQueryUI() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.storage, color: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '資料庫查詢 - ${_dbService.currentDatabase ?? "未選擇"}',
                  style: GoogleFonts.notoSansTc(color: Colors.white, fontSize: 16),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, color: Colors.grey),
                onPressed: () {
                  Navigator.pop(context);
                  _dbService.disconnect();
                  setState(() => _showDatabasePanel = false);
                },
              ),
            ],
          ),
          content: SizedBox(
            width: 900,
            height: 600,
            child: Row(
              children: [
                // 左側：資料庫和資料表列表
                Container(
                  width: 200,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1E2E),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text('資料庫', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                      Expanded(
                        child: ListView.builder(
                          itemCount: _databases.length,
                          itemBuilder: (context, index) {
                            final db = _databases[index];
                            final isSelected = db == _dbService.currentDatabase;
                            return ListTile(
                              dense: true,
                              leading: Icon(Icons.folder, size: 16, color: isSelected ? Colors.cyan.shade400 : Colors.grey),
                              title: Text(db, style: TextStyle(color: isSelected ? Colors.white : Colors.grey.shade400, fontSize: 12)),
                              selected: isSelected,
                              onTap: () async {
                                try {
                                  await _dbService.useDatabase(db);
                                  _tables = await _dbService.getTables();
                                  setDialogState(() {});
                                } catch (e) {
                                  _showOverlayToast('錯誤: $e', Icons.error);
                                }
                              },
                            );
                          },
                        ),
                      ),
                      const Divider(color: Colors.grey),
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text('資料表', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                      Expanded(
                        child: ListView.builder(
                          itemCount: _tables.length,
                          itemBuilder: (context, index) {
                            final table = _tables[index];
                            return ListTile(
                              dense: true,
                              leading: Icon(Icons.table_chart, size: 16, color: Colors.grey.shade400),
                              title: Text(table, style: TextStyle(color: Colors.white, fontSize: 12)),
                              onTap: () {
                                _sqlController.text = 'SELECT * FROM `$table` LIMIT 100';
                                setDialogState(() {});
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                // 右側：SQL 編輯器和結果
                Expanded(
                  child: Column(
                    children: [
                      // SQL 輸入區
                      Container(
                        height: 150,
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1E2E),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: TextField(
                          controller: _sqlController,
                          maxLines: null,
                          expands: true,
                          style: GoogleFonts.firaCode(color: Colors.white, fontSize: 13),
                          decoration: InputDecoration(
                            hintText: 'SELECT * FROM table_name...',
                            hintStyle: TextStyle(color: Colors.grey.shade600),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.all(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      // 執行按鈕
                      Row(
                        children: [
                          ElevatedButton.icon(
                            onPressed: () async {
                              if (_sqlController.text.isEmpty) return;
                              final result = await _dbService.executeQuery(_sqlController.text);
                              setDialogState(() {
                                _lastQueryResult = result;
                              });
                            },
                            icon: const Icon(Icons.play_arrow, size: 18),
                            label: const Text('執行 (F5)'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.blue.shade600,
                              foregroundColor: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton.icon(
                            onPressed: () {
                              _sqlController.clear();
                              setDialogState(() {
                                _lastQueryResult = null;
                              });
                            },
                            icon: const Icon(Icons.clear, size: 18),
                            label: const Text('清除'),
                          ),
                          const Spacer(),
                          if (_lastQueryResult != null)
                            Text(
                              _lastQueryResult!.message,
                              style: TextStyle(
                                color: _lastQueryResult!.success ? Colors.blue.shade400 : Colors.red.shade400,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // 結果區
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E1E2E),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: _lastQueryResult == null
                              ? Center(
                                  child: Text('執行查詢以查看結果', style: TextStyle(color: Colors.white)),
                                )
                              : _lastQueryResult!.rows.isEmpty
                                  ? Center(
                                      child: Text(
                                        _lastQueryResult!.success ? '查詢成功，無結果' : _lastQueryResult!.message,
                                        style: TextStyle(color: _lastQueryResult!.success ? Colors.grey.shade500 : Colors.red.shade400),
                                      ),
                                    )
                                  : SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: SingleChildScrollView(
                                        child: DataTable(
                                          headingRowColor: WidgetStateProperty.all(const Color(0xFF3A3A4E)),
                                          dataRowColor: WidgetStateProperty.all(Colors.transparent),
                                          columns: _lastQueryResult!.columns.map((col) {
                                            return DataColumn(
                                              label: Text(col, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                            );
                                          }).toList(),
                                          rows: _lastQueryResult!.rows.map((row) {
                                            return DataRow(
                                              cells: row.map((cell) {
                                                return DataCell(
                                                  Text(cell, style: TextStyle(color: Colors.white, fontSize: 12)),
                                                );
                                              }).toList(),
                                            );
                                          }).toList(),
                                        ),
                                      ),
                                    ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _connectSSHSession(Connection conn) async {
    _isConnecting = true;
    _connectionCancelled = false;
    try {
      // 先停止本地 shell/PTY（避免輸出混在一起）
      _stopLocalShell(intentional: true);

      // 建立 SSH 連線
      _terminal.write('(Ctrl+C 取消)\r\n');

      SSHSocket socket;
      try {
        socket = await SSHSocket.connect(conn.host, conn.port).timeout(
          const Duration(seconds: 15),
          onTimeout: () {
            throw TimeoutException('連線逾時 (15秒)');
          },
        );
        _terminal.write('[Socket 連線成功]\r\n');
      } catch (e) {
        _terminal.write('\r\n[連線失敗: $e]\r\n');
        _isConnecting = false;
        return;
      }

      if (_connectionCancelled) {
        socket.close();
        return;
      }

      // 準備 SSH 金鑰認證 (如果有設定)
      List<SSHKeyPair> identities = [];
      if (conn.sshKeyId != null && conn.sshKeyId!.isNotEmpty) {
        try {
          final keyData = await _loadSSHKeyById(conn.sshKeyId!);
          if (keyData != null) {
            final privateKeyPath = keyData['privateKeyPath'] as String?;
            final privateKeyContent = keyData['privateKey'] as String?;
            final hasPassphrase = keyData['hasPassphrase'] as bool? ?? false;

            String? pemContent;

            // 1. 優先使用本地檔案路徑
            if (privateKeyPath != null) {
              final keyFile = File(privateKeyPath);
              if (await keyFile.exists()) {
                pemContent = await keyFile.readAsString();
              } else {
                _terminal.write('[找不到本地金鑰檔案: $privateKeyPath]\r\n');
              }
            }

            // 2. 如果沒有本地檔案，使用伺服器金鑰內容
            if (pemContent == null && privateKeyContent != null && privateKeyContent.isNotEmpty) {
              pemContent = privateKeyContent;
              _terminal.write('[使用雲端同步金鑰]\r\n');
            }

            if (pemContent != null) {
                // 先嘗試使用已儲存的 passphrase
                String? storedPassphrase = keyData['passphrase'] as String?;
                String? passphrase = storedPassphrase;

                _terminal.write('[金鑰: ${keyData['name']}, hasPassphrase: $hasPassphrase, storedPassphrase: ${storedPassphrase != null ? "有" : "無"}]\r\n');

                // 如果沒有儲存的 passphrase 但金鑰需要密碼，才詢問用戶
                if (hasPassphrase && storedPassphrase == null) {
                  _terminal.write('[需要輸入密碼...]\r\n');
                  passphrase = await _showPassphraseDialog(keyData['name'] as String? ?? 'SSH Key');
                  if (passphrase == null) {
                    socket.close();
                    _terminal.write('\r\n[已取消]\r\n');
                    return;
                  }
                } else if (storedPassphrase != null) {
                  _terminal.write('[使用已儲存的密碼]\r\n');
                }

                // 嘗試載入金鑰
                bool keyLoaded = false;
                bool needToSavePassphrase = false;
                try {
                  final keyPairs = SSHKeyPair.fromPem(pemContent, passphrase);
                  identities.addAll(keyPairs);
                  _terminal.write('[使用金鑰: ${keyData['name']}]\r\n');
                  keyLoaded = true;
                  // 如果成功且是新輸入的 passphrase，標記需要儲存
                  if (passphrase != null && storedPassphrase == null) {
                    needToSavePassphrase = true;
                  }
                } catch (e) {
                  // 如果金鑰需要 passphrase，彈出對話框
                  if (e.toString().contains('passphrase') || e.toString().contains('encrypted')) {
                    _terminal.write('[金鑰需要密碼...]\r\n');
                    passphrase = await _showPassphraseDialog(keyData['name'] as String? ?? 'SSH Key');
                    if (passphrase == null) {
                      socket.close();
                      _terminal.write('[已取消]\r\n');
                      _isConnecting = false;
                      return;
                    }
                    try {
                      final keyPairs = SSHKeyPair.fromPem(pemContent, passphrase);
                      identities.addAll(keyPairs);
                      _terminal.write('[使用金鑰: ${keyData['name']}]\r\n');
                      keyLoaded = true;
                      needToSavePassphrase = true;  // 標記需要儲存
                    } catch (e2) {
                      _terminal.write('[密碼錯誤或金鑰無效: $e2]\r\n');
                      socket.close();
                      _isConnecting = false;
                      return;
                    }
                  } else {
                    _terminal.write('[金鑰載入失敗: $e]\r\n');
                    if (e.toString().contains('Unsupported cipher')) {
                      _terminal.write('[請使用 ssh-keygen -p -o -f <金鑰路徑> 轉換金鑰格式]\r\n');
                    }
                    socket.close();
                    _isConnecting = false;
                    return;
                  }
                }

                // 儲存 passphrase 以便下次使用
                if (needToSavePassphrase && passphrase != null) {
                  _terminal.write('[正在儲存密碼...]\r\n');
                  await _savePassphraseToKey(keyData['name'] as String, passphrase);
                  _terminal.write('[已記住金鑰密碼]\r\n');
                } else {
                  _terminal.write('[不需儲存密碼: needToSave=$needToSavePassphrase, passphrase=${passphrase != null ? "有" : "無"}]\r\n');
                }

                if (!keyLoaded) {
                  _terminal.write('[無法載入金鑰，連線已取消]\r\n');
                  socket.close();
                  _isConnecting = false;
                  return;
                }
            } else {
              _terminal.write('[金鑰資料不完整，無本地檔案或雲端內容]\r\n');
              socket.close();
              _isConnecting = false;
              return;
            }
          } else {
            _terminal.write('[找不到金鑰: ${conn.sshKeyId}]\r\n');
            socket.close();
            _isConnecting = false;
            return;
          }
        } catch (e) {
          _terminal.write('[金鑰處理錯誤: $e]\r\n');
          socket.close();
          _isConnecting = false;
          return;
        }
      }

      if (conn.sshKeyId != null && conn.sshKeyId!.isNotEmpty && identities.isEmpty) {
        _terminal.write('[金鑰載入失敗，無法連線]\r\n');
        socket.close();
        _isConnecting = false;
        return;
      }

      _sshClient = SSHClient(
        socket,
        username: conn.username,
        onPasswordRequest: () => conn.password ?? '',
        identities: identities.isNotEmpty ? identities : null,
      );

      if (_connectionCancelled) {
        _sshClient?.close();
        _sshClient = null;
        return;
      }

      _terminal.write('${t('ssh_connected')}\r\n');

      // 設定當前 tab 的 sshClient（每個 tab 獨立連線）
      final currentTab = _terminalTabs.isNotEmpty ? _terminalTabs[_activeTerminalTabIndex] : null;
      if (currentTab != null) {
        currentTab.sshClient = _sshClient;
        currentTab.isConnected = true;
        currentTab.connectedHost = conn.name;
      }

      // 開啟 Shell Session (設定 xterm-256color 終端類型)
      _sshSession = await _sshClient!.shell(
        pty: SSHPtyConfig(
          type: 'xterm-256color',
          width: _terminal.viewWidth,
          height: _terminal.viewHeight,
        ),
      );

      // 儲存當前 tab 的 sshSession（在設置 handler 之前）
      if (currentTab != null) {
        currentTab.sshSession = _sshSession;
      }

      // 捕獲 tab 引用用於 stdout/stderr（避免切換 tab 後寫入錯誤的終端）
      final tabForOutput = currentTab;

      // 讀取 SSH 輸出 (使用 UTF-8 解碼以正確顯示 Unicode 字元)
      _sshSession!.stdout.listen((data) {
        if (tabForOutput != null) {
          tabForOutput.terminal.write(utf8.decode(data, allowMalformed: true));
        } else {
          _terminal.write(utf8.decode(data, allowMalformed: true));
        }
      });

      _sshSession!.stderr.listen((data) {
        if (tabForOutput != null) {
          tabForOutput.terminal.write(utf8.decode(data, allowMalformed: true));
        } else {
          _terminal.write(utf8.decode(data, allowMalformed: true));
        }
      });

      // 捕獲 currentTab 引用，避免切換 tab 後使用錯誤的連線
      final capturedTabForIO = currentTab;

      // 連接終端輸入到 SSH（使用捕獲的引用）
      if (capturedTabForIO != null) {
        capturedTabForIO.terminal.onOutput = (data) {
          // 檢測 Ctrl+C (ASCII 3)
          if (data == '\x03') {
            final now = DateTime.now();
            if (_lastCtrlC != null &&
                now.difference(_lastCtrlC!).inMilliseconds < 500) {
              // 雙擊 Ctrl+C，斷開該 tab 的連線
              capturedTabForIO.terminal.write('\r\n[${t('disconnecting')}...]\r\n');
              _disconnectTabSSH(capturedTabForIO);
              _startShellForTab(capturedTabForIO);
              return;
            }
            _lastCtrlC = now;
          }
          // 使用該 tab 的 sshSession
          capturedTabForIO.sshSession?.write(utf8.encode(data));
        };

        // 處理終端大小變更（使用捕獲的引用）
        capturedTabForIO.terminal.onResize = (width, height, pixelWidth, pixelHeight) {
          capturedTabForIO.sshSession?.resizeTerminal(width, height);
        };
      }

      // 監聯連線關閉（使用 captured currentTab 避免切換 tab 後更新錯誤的 tab）
      final capturedTab = currentTab;
      _sshSession!.done.then((_) {
        if (capturedTab != null) {
          capturedTab.terminal.write('\r\n[${t('ssh_disconnected')}]\r\n');
          capturedTab.sshClient?.close();
          capturedTab.sshClient = null;
          capturedTab.sshSession = null;
          capturedTab.isConnected = false;
          capturedTab.connectedHost = null;
          // 為這個 tab 重新啟動本地 shell
          _startShellForTab(capturedTab);
        }
        _sshClient = null;
        _sshSession = null;
        setState(() {});
      });

    } catch (e) {
      if (!_connectionCancelled) {
        _terminal.write('\r\n${t('ssh_error')}: $e\r\n');
      }
      _sshClient?.close();
      _sshClient = null;
      _sshSession = null;
      // 清除 tab 的連線狀態
      if (_terminalTabs.isNotEmpty) {
        final errorTab = _terminalTabs[_activeTerminalTabIndex];
        errorTab.sshClient = null;
        errorTab.sshSession = null;
        errorTab.isConnected = false;
        errorTab.connectedHost = null;
      }
      setState(() {});
      // 連線失敗，重新啟動本地 shell
      _startShell();
    } finally {
      _isConnecting = false;
    }
  }

  /// 停止本地 shell/PTY（在連接 SSH 前調用）
  void _stopLocalShell({bool intentional = false}) {
    // 設定標記，讓 exit handler 知道這是故意停止的
    if (intentional) {
      _intentionalShellStop = true;
    }
    // 停止當前 tab 的本地 shell
    if (_terminalTabs.isNotEmpty) {
      final tab = _terminalTabs[_activeTerminalTabIndex];
      tab.pty?.kill();
      tab.pty = null;
      tab.shellProcess?.kill();
      tab.shellProcess = null;
    }
    // 停止全局的本地 shell
    _pty?.kill();
    _pty = null;
    _shellProcess?.kill();
    _shellProcess = null;
  }

  Future<void> _disconnectSSH() async {
    if (_sshSession != null) {
      _sshSession!.close();
      _sshSession = null;
    }
    if (_sshClient != null) {
      _sshClient!.close();
      _sshClient = null;
    }
    setState(() {
      _currentConnection = null;
    });
    _terminal.write('\r\n[${t('ssh_disconnected')}]\r\n');
    // 重新啟動本地 shell
    _startShell();
  }

  /// 只斷開當前 Tab 的 SSH 連線（不影響其他 Tab）
  Future<void> _disconnectCurrentTabSSH() async {
    if (_terminalTabs.isEmpty) return;
    final currentTab = _terminalTabs[_activeTerminalTabIndex];

    // 關閉當前 Tab 的 SSH Session
    if (currentTab.sshSession != null) {
      currentTab.sshSession!.close();
      currentTab.sshSession = null;
    }
    // 關閉當前 Tab 的 SSH Client
    if (currentTab.sshClient != null) {
      currentTab.sshClient!.close();
      currentTab.sshClient = null;
    }
    // 停止當前 Tab 的本地 shell
    if (currentTab.pty != null) {
      currentTab.pty!.kill();
      currentTab.pty = null;
    }
    if (currentTab.shellProcess != null) {
      currentTab.shellProcess!.kill();
      currentTab.shellProcess = null;
    }

    setState(() {
      currentTab.isConnected = false;
      currentTab.connectedHost = null;
    });
  }

  /// 斷開指定 Tab 的 SSH 連線（用於 captured tab reference）
  void _disconnectTabSSH(TerminalTab tab) {
    // 關閉該 Tab 的 SSH Session
    if (tab.sshSession != null) {
      tab.sshSession!.close();
      tab.sshSession = null;
    }
    // 關閉該 Tab 的 SSH Client
    if (tab.sshClient != null) {
      tab.sshClient!.close();
      tab.sshClient = null;
    }
    // 停止該 Tab 的本地 shell（如果有的話）
    if (tab.pty != null) {
      tab.pty!.kill();
      tab.pty = null;
    }
    if (tab.shellProcess != null) {
      tab.shellProcess!.kill();
      tab.shellProcess = null;
    }

    tab.isConnected = false;
    tab.connectedHost = null;
    setState(() {});
  }

  // Toolbar Actions
  void _showFindDialog() {
    final searchController = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.search, color: Colors.white),
            const SizedBox(width: 12),
            Text('Find', style: GoogleFonts.notoSansTc(color: Colors.white)),
          ],
        ),
        content: TextField(
          controller: searchController,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Search text...',
            hintStyle: TextStyle(color: Colors.grey.shade600),
            enabledBorder: OutlineInputBorder(
              borderSide: BorderSide(color: Colors.grey.shade600),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: Colors.blue.shade400),
            ),
          ),
          onSubmitted: (value) {
            Navigator.pop(context);
            // TODO: Implement search in terminal buffer
            _terminal.write('\r\n[Search: $value]\r\n');
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel', style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _terminal.write('\r\n[Search: ${searchController.text}]\r\n');
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue.shade600,
              foregroundColor: Colors.white,
            ),
            child: const Text('Find'),
          ),
        ],
      ),
    );
  }

  void _insertCommand(String command) {
    // 發送指令到終端
    if (_pty != null) {
      _pty!.write(const Utf8Encoder().convert(command));
    } else if (_shellProcess != null) {
      _shellProcess!.stdin.add(const Utf8Encoder().convert(command));
      _terminal.write(command);
    }
    _terminalFocusNode.requestFocus();
  }

  void _showAIModelSettings() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: const Color(0xFF2A2A3E),
            title: Row(
              children: [
                Icon(Icons.smart_toy, color: Colors.white),
                const SizedBox(width: 12),
                Text('AI 模型設定', style: GoogleFonts.notoSansTc(color: Colors.white)),
              ],
            ),
            content: SizedBox(
              width: 450,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // AI 狀態
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _aiService.isAvailable
                        ? Colors.green.withOpacity(0.1)
                        : Colors.red.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _aiService.isAvailable ? Colors.green : Colors.red,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _aiService.isAvailable ? Icons.check_circle : Icons.error,
                          color: _aiService.isAvailable ? Colors.green : Colors.red,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _aiService.isAvailable ? 'AI 服務可用' : 'AI 服務不可用',
                                style: TextStyle(
                                  color: _aiService.isAvailable ? Colors.green : Colors.red,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                '目前模型: ${_aiService.modelName}',
                                style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.refresh, color: Colors.white),
                          onPressed: () async {
                            await _aiService.checkAvailability();
                            setDialogState(() {});
                            setState(() {});
                          },
                          tooltip: '重新檢查連線',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // 選擇模型
                  Text('選擇 AI 模型', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  FutureBuilder<List<String>>(
                    future: _aiService.getAvailableModels(),
                    builder: (context, snapshot) {
                      final models = snapshot.data ?? [_aiService.modelName];
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1E2E),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: models.contains(_aiService.modelName)
                              ? _aiService.modelName
                              : (models.isNotEmpty ? models.first : null),
                            isExpanded: true,
                            dropdownColor: const Color(0xFF2A2A3E),
                            style: const TextStyle(color: Colors.white),
                            items: models.map((m) => DropdownMenuItem(
                              value: m,
                              child: Text(m),
                            )).toList(),
                            onChanged: (value) {
                              if (value != null) {
                                _aiService.setModel(value);
                                setDialogState(() {});
                                setState(() {});
                              }
                            },
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 20),

                  // 說明
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.blue.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.info_outline, color: Colors.white, size: 16),
                            const SizedBox(width: 8),
                            Text('如何使用 AI', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '1. 開啟右側 AI 面板 (Ctrl+Shift+A)\n'
                          '2. 輸入你想做的事情\n'
                          '3. AI 會建議指令，點擊執行\n\n'
                          '或使用工具列的「指令搜尋」快速找指令',
                          style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('關閉', style: TextStyle(color: Colors.white)),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showThemeSettings() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.palette, color: Colors.white),
              const SizedBox(width: 12),
              Text('主題配色', style: GoogleFonts.notoSansTc(color: Colors.white)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: _themes.keys.map((themeName) {
              final isSelected = _currentTheme == themeName;
              return ListTile(
                leading: Icon(
                  isSelected ? Icons.check_circle : Icons.circle_outlined,
                  color: isSelected ? Colors.blue.shade400 : Colors.grey.shade600,
                  size: 20,
                ),
                title: Text(themeName, style: TextStyle(color: Colors.white)),
                trailing: Container(
                  width: 60,
                  height: 20,
                  decoration: BoxDecoration(
                    color: _themes[themeName]?.background,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: Colors.grey.shade600),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      Container(width: 8, height: 8, color: _themes[themeName]?.red),
                      Container(width: 8, height: 8, color: _themes[themeName]?.green),
                      Container(width: 8, height: 8, color: _themes[themeName]?.blue),
                      Container(width: 8, height: 8, color: _themes[themeName]?.yellow),
                    ],
                  ),
                ),
                dense: true,
                onTap: () {
                  setState(() {
                    _currentTheme = themeName;
                  });
                  setDialogState(() {});
                  _saveSettings();
                },
              );
            }).toList(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('關閉', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _showFontSettings() {
    final availableFonts = _getAvailableFonts();
    double tempFontSize = _fontSize;
    String tempFont = _currentFont;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.font_download, color: Colors.white),
              const SizedBox(width: 12),
              Text('字型設定', style: GoogleFonts.notoSansTc(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('字型', style: TextStyle(color: Colors.white, fontSize: 12)),
              const SizedBox(height: 8),
              // 字型選擇器 - 每個選項用自己的字體顯示
              Container(
                constraints: const BoxConstraints(maxHeight: 200),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1E2E),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade700),
                ),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: availableFonts.length,
                  itemBuilder: (context, index) {
                    final font = availableFonts[index];
                    final isSelected = font == tempFont;
                    return InkWell(
                      onTap: () {
                        tempFont = font;
                        setDialogState(() {});
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: isSelected ? Colors.blue.shade700.withOpacity(0.3) : Colors.transparent,
                          border: Border(
                            bottom: BorderSide(color: Colors.grey.shade800, width: 0.5),
                          ),
                        ),
                        child: Row(
                          children: [
                            if (isSelected)
                              Icon(Icons.check, color: Colors.blue.shade400, size: 16),
                            if (isSelected)
                              const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '$font - AaBbCc 123',
                                style: TextStyle(
                                  fontFamily: font,
                                  fontSize: 14,
                                  color: isSelected ? Colors.blue.shade300 : Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              Text('字型大小', style: TextStyle(color: Colors.white, fontSize: 12)),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    icon: const Icon(Icons.remove_circle_outline),
                    color: Colors.grey.shade400,
                    onPressed: () {
                      if (tempFontSize > 8) {
                        tempFontSize--;
                        setDialogState(() {});
                      }
                    },
                  ),
                  Container(
                    width: 60,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E2E),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      '${tempFontSize.toInt()}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline),
                    color: Colors.grey.shade400,
                    onPressed: () {
                      if (tempFontSize < 32) {
                        tempFontSize++;
                        setDialogState(() {});
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // 預覽
              Text('預覽', style: TextStyle(color: Colors.white, fontSize: 12)),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1E2E),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade700),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'PS C:\\Users> ls -la',
                      style: TextStyle(
                        fontFamily: tempFont,
                        fontSize: tempFontSize,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'ABCDEFGHIJKLMNOPQRSTUVWXYZ',
                      style: TextStyle(
                        fontFamily: tempFont,
                        fontSize: tempFontSize,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      'abcdefghijklmnopqrstuvwxyz',
                      style: TextStyle(
                        fontFamily: tempFont,
                        fontSize: tempFontSize,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      '0123456789 !@#\$%^&*()_+-=',
                      style: TextStyle(
                        fontFamily: tempFont,
                        fontSize: tempFontSize,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      '你好世界 こんにちは 한국어',
                      style: TextStyle(
                        fontFamily: tempFont,
                        fontSize: tempFontSize,
                        color: Colors.yellow.shade300,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          ),  // SingleChildScrollView
          ),  // SizedBox
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('取消', style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: () {
                setState(() {
                  _currentFont = tempFont;
                  _fontSize = tempFontSize;
                });
                _saveSettings(); // 儲存到本地和雲端
                Navigator.pop(context);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
              ),
              child: const Text('套用'),
            ),
          ],
        ),
      ),
    );
  }

  void _showSidebarGroups() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.folder, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('sidebar_groups'), style: GoogleFonts.notoSansTc(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 350,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ..._connectionGroups.asMap().entries.map((entry) {
                  final index = entry.key;
                  final group = entry.value;
                  return ListTile(
                    leading: Icon(group.icon, color: group.color, size: 20),
                    title: Text(group.name, style: const TextStyle(color: Colors.white)),
                    subtitle: Text('${group.connections.length} ${t('connections')}',
                      style: TextStyle(color: Colors.white, fontSize: 11)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit, size: 18),
                          color: Colors.grey.shade500,
                          tooltip: t('edit'),
                          onPressed: () => _editGroup(index, setDialogState),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete, size: 18),
                          color: Colors.red.shade400,
                          tooltip: t('delete'),
                          onPressed: () => _deleteGroup(index, setDialogState),
                        ),
                      ],
                    ),
                  );
                }),
                const Divider(color: Colors.grey),
                ListTile(
                  leading: Icon(Icons.add, color: Colors.white),
                  title: Text(t('add_group'), style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(context);
                    _addGroup();
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('close'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _editGroup(int index, StateSetter setDialogState) {
    final group = _connectionGroups[index];
    final nameController = TextEditingController(text: group.name);
    IconData selectedIcon = group.icon;
    Color selectedColor = group.color;

    // Extended icon list
    final availableIcons = [
      // Folders & Files
      Icons.folder, Icons.folder_open, Icons.folder_special, Icons.folder_shared,
      // Computing
      Icons.computer, Icons.laptop, Icons.desktop_windows, Icons.desktop_mac,
      Icons.memory, Icons.developer_board, Icons.storage, Icons.dns,
      // Cloud
      Icons.cloud, Icons.cloud_queue, Icons.cloud_done, Icons.cloud_upload,
      // Network
      Icons.router, Icons.wifi, Icons.lan, Icons.hub,
      // Security
      Icons.security, Icons.vpn_key, Icons.lock, Icons.shield,
      // Database
      Icons.storage, Icons.table_chart, Icons.dataset, Icons.view_list,
      // Development
      Icons.code, Icons.terminal, Icons.bug_report, Icons.integration_instructions,
      // Other
      Icons.work, Icons.home, Icons.business, Icons.apartment,
      Icons.public, Icons.language, Icons.star, Icons.favorite,
      Icons.settings, Icons.build, Icons.speed, Icons.analytics,
    ];

    // Available colors
    final availableColors = [
      const Color(0xFF4CAF50), // Green
      const Color(0xFF2196F3), // Blue
      const Color(0xFF9C27B0), // Purple
      const Color(0xFFFF5722), // Deep Orange
      const Color(0xFFE91E63), // Pink
      const Color(0xFF00BCD4), // Cyan
      const Color(0xFFFFEB3B), // Yellow
      const Color(0xFFFF9800), // Orange
      const Color(0xFFF44336), // Red
      const Color(0xFF607D8B), // Blue Grey
      const Color(0xFF795548), // Brown
      const Color(0xFF9E9E9E), // Grey
    ];

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setEditState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.edit, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('edit_group'), style: GoogleFonts.notoSansTc(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 350,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Name Field
                  Text(t('name'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 4),
                  TextField(
                    controller: nameController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade600)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blue.shade400)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Color Selection
                  Text('顏色', style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: availableColors.map((color) => InkWell(
                      onTap: () => setEditState(() => selectedColor = color),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selectedColor == color ? Colors.white : Colors.transparent,
                            width: 2,
                          ),
                          boxShadow: selectedColor == color ? [
                            BoxShadow(
                              color: color.withOpacity(0.5),
                              blurRadius: 8,
                              spreadRadius: 1,
                            ),
                          ] : null,
                        ),
                        child: selectedColor == color
                            ? const Icon(Icons.check, color: Colors.white, size: 16)
                            : null,
                      ),
                    )).toList(),
                  ),
                  const SizedBox(height: 16),

                  // Icon Selection
                  Text(t('icon'), style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  Container(
                    height: 180,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E2E),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey.shade700),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(8),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: availableIcons.map((icon) => InkWell(
                          onTap: () => setEditState(() => selectedIcon = icon),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: selectedIcon == icon ? selectedColor.withOpacity(0.2) : Colors.transparent,
                              border: Border.all(color: selectedIcon == icon ? selectedColor : Colors.grey.shade700),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(icon, color: selectedIcon == icon ? selectedColor : Colors.grey.shade400, size: 18),
                          ),
                        )).toList(),
                      ),
                    ),
                  ),

                  // Preview
                  const SizedBox(height: 16),
                  Text('預覽', style: TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E2E),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Icon(selectedIcon, color: selectedColor, size: 24),
                        const SizedBox(width: 12),
                        Text(
                          nameController.text.isEmpty ? 'Group Name' : nameController.text,
                          style: TextStyle(color: Colors.white, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: () {
                if (nameController.text.trim().isEmpty) return;
                setState(() {
                  _connectionGroups[index] = ConnectionGroup(
                    name: nameController.text.trim(),
                    icon: selectedIcon,
                    color: selectedColor,
                    connections: group.connections,
                  );
                });
                _saveConnections();
                Navigator.pop(ctx);
                setDialogState(() {});
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: selectedColor,
                foregroundColor: Colors.white,
              ),
              child: Text(t('save'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _deleteGroup(int index, StateSetter setDialogState) {
    final group = _connectionGroups[index];
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.warning, color: Colors.white),
            const SizedBox(width: 12),
            Text(t('confirm_delete'), style: GoogleFonts.notoSansTc(color: Colors.white)),
          ],
        ),
        content: Text(
          '${t('confirm_delete_group').replaceAll('%s', group.name)}\n${group.connections.isNotEmpty ? '此群組包含 ${group.connections.length} 個連線。' : ''}',
          style: TextStyle(color: Colors.white),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton(
            onPressed: () async {
              print('[DeleteGroup] 刪除群組: ${group.name}');
              print('[DeleteGroup] 刪除前群組數: ${_connectionGroups.length}');
              setState(() {
                _connectionGroups.removeAt(index);
              });
              print('[DeleteGroup] 刪除後群組數: ${_connectionGroups.length}');
              print('[DeleteGroup] 剩餘群組: ${_connectionGroups.map((g) => g.name).toList()}');
              Navigator.pop(ctx);
              setDialogState(() {});
              // 先關閉對話框，再同步到伺服器
              await _saveConnections();
              print('[DeleteGroup] 同步完成');
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: Text(t('delete'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _takeScreenshot() async {
    try {
      // Find the RenderRepaintBoundary
      final RenderRepaintBoundary? boundary =
          _screenshotKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;

      if (boundary == null) {
        _showOverlayToast('Screenshot failed: Could not find render boundary', Icons.error, isSuccess: false);
        return;
      }

      // Capture the image
      final ui.Image image = await boundary.toImage(pixelRatio: 2.0);
      final ByteData? byteData = await image.toByteData(format: ui.ImageByteFormat.png);

      if (byteData == null) {
        _showOverlayToast('Screenshot failed: Could not convert to image', Icons.error, isSuccess: false);
        return;
      }

      final Uint8List pngBytes = byteData.buffer.asUint8List();

      // Determine save path
      String savePath;
      if (_screenshotSavePath.isNotEmpty) {
        savePath = _screenshotSavePath;
      } else {
        final dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
        savePath = dir.path;
      }

      // Create filename with timestamp
      final timestamp = DateTime.now().toIso8601String().replaceAll(':', '-').replaceAll('.', '-');
      final filename = 'tiprow_screenshot_$timestamp.png';
      final filePath = '$savePath/$filename';

      // Save the file
      final file = File(filePath);
      await file.writeAsBytes(pngBytes);

      _showOverlayToast('${t('screenshot_saved')}: $filename', Icons.camera_alt);
    } catch (e) {
      _showOverlayToast('Screenshot error: $e', Icons.error, isSuccess: false);
    }
  }

  void _toggleFullscreen() {
    setState(() {
      _isFullscreen = !_isFullscreen;
    });
  }

  /// 顯示資料遷移對話框
  void _showMigrationDialog(int sourceUserId, String sourceEmail, int connectionCount) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.sync_problem, color: Colors.orange.shade400),
            const SizedBox(width: 12),
            Text('發現其他帳戶資料', style: GoogleFonts.notoSansTc(color: Colors.white)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '您目前登入的帳戶沒有連線資料，但系統發現以下帳戶有 $connectionCount 個連線：',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black26,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(Icons.person, color: Colors.blue.shade400),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('User ID: $sourceUserId', style: TextStyle(color: Colors.white, fontFamily: 'monospace')),
                      Text(sourceEmail, style: TextStyle(color: Colors.grey.shade400, fontSize: 12)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '是否要將這些資料遷移到您目前的帳戶？',
              style: TextStyle(color: Colors.white),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('稍後再說', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              // 執行遷移
              final syncService = SyncService();
              final token = await _authService.getToken();
              if (token != null) {
                syncService.setAuthToken(token);
              }
              final result = await syncService.migrateConnections(sourceUserId);
              if (result != null && result['success'] == true) {
                _showOverlayToast('遷移成功: ${result['message']}', Icons.check_circle);
                // 重新載入連線
                await _loadConnections();
              } else {
                _showOverlayToast('遷移失敗', Icons.error, isSuccess: false);
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.blue.shade600),
            child: Text('遷移資料', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _showOverlayToast(String message, IconData icon, {bool isSuccess = true}) {
    final overlay = Overlay.of(context);
    late OverlayEntry entry;

    // 深色背景 + 白色字體
    const bgColor = Color(0xFF2D2D2D);

    entry = OverlayEntry(
      builder: (context) => Positioned(
        top: 50,
        right: 20,
        child: Material(
          color: Colors.transparent,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 150),
            builder: (context, value, child) => Opacity(
              opacity: value,
              child: Transform.translate(
                offset: Offset(20 * (1 - value), 0),
                child: child,
              ),
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(6),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: Colors.white, size: 14),
                  const SizedBox(width: 6),
                  Text(
                    message,
                    style: GoogleFonts.notoSansTc(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    overlay.insert(entry);

    Future.delayed(const Duration(milliseconds: 1200), () {
      entry.remove();
    });
  }

  // 標籤管理
  void _addTab() {
    final tab = _createNewTerminalTab();
    _startShellForTab(tab);
    _showOverlayToast(t('new_tab'), Icons.add_circle);
  }

  void _closeTerminalTab(int index) {
    if (_terminalTabs.length <= 1) {
      // 不能關閉最後一個分頁
      return;
    }

    setState(() {
      final tab = _terminalTabs[index];
      tab.dispose();
      _terminalTabs.removeAt(index);

      // 調整當前分頁索引
      if (_activeTerminalTabIndex >= _terminalTabs.length) {
        _activeTerminalTabIndex = _terminalTabs.length - 1;
      } else if (_activeTerminalTabIndex > index) {
        _activeTerminalTabIndex--;
      }
    });
  }

  void _closeCurrentTab() {
    _closeTerminalTab(_activeTerminalTabIndex);
  }

  void _switchToTerminalTab(int index) {
    if (index >= 0 && index < _terminalTabs.length) {
      setState(() {
        _activeTerminalTabIndex = index;
      });
      _terminalFocusNode.requestFocus();
    }
  }

  void _nextTab() {
    if (_terminalTabs.length > 1) {
      final nextIndex = (_activeTerminalTabIndex + 1) % _terminalTabs.length;
      _switchToTerminalTab(nextIndex);
    }
  }

  void _previousTab() {
    if (_terminalTabs.length > 1) {
      final prevIndex = (_activeTerminalTabIndex - 1 + _terminalTabs.length) % _terminalTabs.length;
      _switchToTerminalTab(prevIndex);
    }
  }

  // 視窗管理
  void _openNewWindow() {
    // 開啟新的應用程式實例
    if (Platform.isWindows) {
      Process.start(Platform.resolvedExecutable, [], mode: ProcessStartMode.detached);
    }
  }

  // 快速連線對話框
  void _showQuickConnect() {
    final hostController = TextEditingController();
    final portController = TextEditingController(text: '22');
    final userController = TextEditingController();
    final passController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.flash_on, color: Colors.white),
            const SizedBox(width: 12),
            Text(t('quick_connect'), style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: hostController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: t('host'),
                  hintText: 'user@hostname 或 hostname',
                  hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                  labelStyle: TextStyle(color: Colors.white),
                  prefixIcon: Icon(Icons.computer, color: Colors.grey.shade500),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.grey.shade700),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.blue.shade400),
                  ),
                ),
                onChanged: (value) {
                  // 自動解析 user@host 格式
                  if (value.contains('@')) {
                    final parts = value.split('@');
                    if (parts.length == 2 && parts[0].isNotEmpty) {
                      userController.text = parts[0];
                      // 不自動更新 host，讓用戶繼續輸入
                    }
                  }
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: portController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: t('port'),
                  labelStyle: TextStyle(color: Colors.white),
                  prefixIcon: Icon(Icons.numbers, color: Colors.grey.shade500),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.grey.shade700),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.blue.shade400),
                  ),
                ),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: userController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: t('username'),
                  labelStyle: TextStyle(color: Colors.white),
                  prefixIcon: Icon(Icons.person, color: Colors.grey.shade500),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.grey.shade700),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.blue.shade400),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passController,
                style: const TextStyle(color: Colors.white),
                obscureText: true,
                decoration: InputDecoration(
                  labelText: '${t('password')} (可選)',
                  hintText: '優先使用已存金鑰',
                  hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                  labelStyle: TextStyle(color: Colors.white),
                  prefixIcon: Icon(Icons.lock, color: Colors.grey.shade500),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.grey.shade700),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.blue.shade400),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '💡 將自動嘗試所有已存 SSH 金鑰進行配對',
                style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(context);

              // 解析 user@host 格式
              String host = hostController.text.trim();
              String username = userController.text.trim();

              if (host.contains('@')) {
                final parts = host.split('@');
                if (parts.length == 2) {
                  username = parts[0];
                  host = parts[1];
                }
              }

              // 解析 host:port 格式
              int port = int.tryParse(portController.text) ?? 22;
              if (host.contains(':')) {
                final parts = host.split(':');
                host = parts[0];
                port = int.tryParse(parts[1]) ?? 22;
              }

              _connectSSH(host, port, username, passController.text);
            },
            icon: const Icon(Icons.login),
            label: Text(t('connect')),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue.shade600,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  // 確認離開
  void _confirmExit() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.exit_to_app, color: Colors.white),
            const SizedBox(width: 12),
            Text(t('exit'), style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: Text(
          t('confirm_exit'),
          style: TextStyle(color: Colors.white),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              exit(0);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade400,
            ),
            child: Text(t('exit'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // 複製終端機內容
  void _copyFromTerminal() async {
    final selection = _terminalController.selection;
    if (selection != null) {
      final text = _terminal.buffer.getText(selection);
      await Clipboard.setData(ClipboardData(text: text));
      _showToast(t('copied'));
    }
  }

  // 搜尋對話框
  void _showScreenshotSettings() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.screenshot, color: Colors.white),
              const SizedBox(width: 12),
              Text(t('screenshot_settings'), style: const TextStyle(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t('save_location'),
                  style: TextStyle(color: Colors.white, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1E2E),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.shade700),
                        ),
                        child: Text(
                          _screenshotSavePath.isEmpty ? t('default_downloads') : _screenshotSavePath,
                          style: TextStyle(
                            color: _screenshotSavePath.isEmpty ? Colors.grey.shade500 : Colors.white,
                            fontSize: 13,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () async {
                        final result = await FilePicker.platform.getDirectoryPath(
                          dialogTitle: t('select_folder'),
                        );
                        if (result != null) {
                          setDialogState(() {
                            _screenshotSavePath = result;
                          });
                          setState(() {
                            _screenshotSavePath = result;
                          });
                          _saveSettings();
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue.shade600,
                        foregroundColor: Colors.white,
                      ),
                      child: Text(t('browse')),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    _takeScreenshot();
                  },
                  icon: const Icon(Icons.camera_alt),
                  label: Text(t('take_screenshot')),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue.shade600,
                    foregroundColor: Colors.white,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('close'), style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _showSearch() {
    final searchController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.search, color: Colors.white),
            const SizedBox(width: 12),
            Text(t('search'), style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: TextField(
          controller: searchController,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: t('search_hint'),
            hintStyle: TextStyle(color: Colors.grey.shade600),
            enabledBorder: OutlineInputBorder(
              borderSide: BorderSide(color: Colors.grey.shade700),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: Colors.blue.shade400),
            ),
          ),
          onSubmitted: (text) {
            if (text.isNotEmpty) {
              // TODO: 實作終端機搜尋功能
              Navigator.pop(context);
              _showOverlayToast('${t('search')}: $text', Icons.search);
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('cancel'), style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton.icon(
            onPressed: () {
              if (searchController.text.isNotEmpty) {
                // TODO: 實作終端機搜尋功能
                Navigator.pop(context);
                _showOverlayToast('${t('search')}: ${searchController.text}', Icons.search);
              }
            },
            icon: const Icon(Icons.search, color: Colors.white),
            label: Text(t('search'), style: TextStyle(color: Colors.white)),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue.shade600,
            ),
          ),
        ],
      ),
    );
  }

  // Toast 提示
  void _showToast(String message) {
    _showOverlayToast(message, Icons.info);
  }

  // 說明對話框
  void _showHelp() {
    final redeemKeyController = TextEditingController();
    bool isRedeeming = false;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.help_outline, color: Colors.white),
              const SizedBox(width: 12),
              const Text('Tiprow', style: TextStyle(color: Colors.white, fontSize: 24)),
            ],
          ),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tiprow Terminal v$_currentVersion',
                  style: const TextStyle(color: Colors.white, fontSize: 18),
                ),
                const SizedBox(height: 16),
                Text(
                  t('help_description'),
                  style: TextStyle(color: Colors.white),
                ),
                const SizedBox(height: 24),
                // 兌換金鑰區塊
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1E2E),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blue.shade700),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.vpn_key, color: Colors.amber, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            t('redeem_license_key'),
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: redeemKeyController,
                        style: const TextStyle(color: Colors.white, fontFamily: 'monospace'),
                        decoration: InputDecoration(
                          hintText: 'TIPR-XXXXXX-XXXXXX-XXXXXX-XXXXXX-XXXXXX-XXXXXX',
                          hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                          filled: true,
                          fillColor: const Color(0xFF2A2A3E),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: Colors.grey.shade700),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: Colors.grey.shade700),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: Colors.blue.shade600),
                          ),
                        ),
                        textCapitalization: TextCapitalization.characters,
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: isRedeeming ? null : () async {
                            final key = redeemKeyController.text.trim();
                            if (key.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(t('please_enter_key'))),
                              );
                              return;
                            }
                            setDialogState(() => isRedeeming = true);
                            try {
                              final result = await _redeemLicenseKey(key);
                              if (result['success'] == true) {
                                Navigator.pop(context);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(result['message'] ?? t('redeem_success')),
                                    backgroundColor: Colors.green,
                                  ),
                                );
                                // 重新驗證 session 以更新授權狀態
                                await _refreshUserSession();
                              } else {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(result['message'] ?? t('redeem_failed')),
                                    backgroundColor: Colors.red,
                                  ),
                                );
                              }
                            } catch (e) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(t('network_error')), backgroundColor: Colors.red),
                              );
                            }
                            setDialogState(() => isRedeeming = false);
                          },
                          icon: isRedeeming
                            ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : Icon(Icons.redeem),
                          label: Text(isRedeeming ? t('redeeming') : t('redeem')),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.amber.shade700,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => launchUrl(Uri.parse('https://techgenius.tiprow.ngrok.app/docs')),
              child: Text(t('documentation'), style: TextStyle(color: Colors.white)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
              ),
              child: Text(t('ok')),
            ),
          ],
        ),
      ),
    );
  }

  // 兌換授權金鑰
  Future<Map<String, dynamic>> _redeemLicenseKey(String key) async {
    final authService = AuthService();
    final token = await authService.getToken();
    if (token == null) {
      return {'success': false, 'message': t('not_logged_in')};
    }

    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/license/redeem'),
        headers: ApiConfig.authHeaders(token),
        body: jsonEncode({'key': key}),
      ).timeout(const Duration(seconds: 10));

      return jsonDecode(response.body);
    } catch (e) {
      return {'success': false, 'message': t('network_error')};
    }
  }

  // 重新驗證 session
  Future<void> _refreshUserSession() async {
    final authService = AuthService();
    final result = await authService.verifySession();
    if (result.success && result.user != null) {
      setState(() {
        // 更新用戶狀態（如果需要）
      });
    }
  }

  Widget _buildShortcutHelp(String shortcut, String description) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFF3A3A4E),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              shortcut,
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'monospace',
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              description,
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  // SSH 快速連線 - 自動嘗試所有金鑰
  Future<void> _connectSSH(String host, int port, String username, String password) async {
    final tab = _terminalTabs[_currentTabIndex];
    tab.terminal.write('\r\n連線中 $username@$host:$port...\r\n');
    tab.terminal.write('(Ctrl+C 取消)\r\n');

    _isConnecting = true;
    _connectionCancelled = false;

    try {
      // 先停止本地 shell
      _stopLocalShell(intentional: true);

      // 建立 SSH socket
      SSHSocket socket;
      try {
        socket = await SSHSocket.connect(host, port);
      } catch (e) {
        tab.terminal.write('[連線失敗: $e]\r\n');
        _isConnecting = false;
        _startShellForTab(tab);
        return;
      }

      if (_connectionCancelled) {
        socket.close();
        _isConnecting = false;
        return;
      }

      // 載入所有 SSH 金鑰
      final allKeys = await _loadAllSSHKeys();
      tab.terminal.write('[找到 ${allKeys.length} 組金鑰，嘗試自動配對...]\r\n');

      // 準備所有金鑰的 identities
      List<SSHKeyPair> identities = [];
      List<String> loadedKeyNames = [];

      for (final keyData in allKeys) {
        try {
          final keyName = keyData['name'] as String? ?? 'Unknown';
          final privateKeyPath = keyData['privateKeyPath'] as String?;
          final privateKeyContent = keyData['privateKey'] as String?;
          final hasPassphrase = keyData['hasPassphrase'] as bool? ?? false;
          final storedPassphrase = keyData['passphrase'] as String?;  // 取得儲存的 passphrase

          String? pemContent;

          // 優先使用本地檔案
          if (privateKeyPath != null) {
            final keyFile = File(privateKeyPath);
            if (await keyFile.exists()) {
              pemContent = await keyFile.readAsString();
            }
          }

          // 備用：使用伺服器同步的金鑰
          if (pemContent == null && privateKeyContent != null && privateKeyContent.isNotEmpty) {
            pemContent = privateKeyContent;
          }

          if (pemContent != null) {
            try {
              // 使用儲存的 passphrase 載入金鑰
              final keyPairs = SSHKeyPair.fromPem(pemContent, storedPassphrase);
              identities.addAll(keyPairs);
              loadedKeyNames.add(keyName);
            } catch (e) {
              // 金鑰可能需要 passphrase 但沒有儲存，或格式不支援
              if (e.toString().contains('passphrase') || e.toString().contains('encrypted')) {
                if (hasPassphrase && storedPassphrase == null) {
                  tab.terminal.write('[跳過 $keyName: 需重新輸入密碼]\r\n');
                } else {
                  tab.terminal.write('[跳過 $keyName: 密碼錯誤或金鑰損壞]\r\n');
                }
              }
              // 其他錯誤靜默跳過
            }
          }
        } catch (e) {
          // 跳過載入失敗的金鑰
        }
      }

      if (loadedKeyNames.isNotEmpty) {
        tab.terminal.write('[載入金鑰: ${loadedKeyNames.join(", ")}]\r\n');
      }

      // 建立 SSH client，嘗試金鑰認證
      SSHClient client;
      try {
        client = SSHClient(
          socket,
          username: username,
          identities: identities,
          onPasswordRequest: () {
            // 如果金鑰全部失敗，嘗試密碼認證
            if (password.isNotEmpty) {
              tab.terminal.write('[嘗試密碼認證...]\r\n');
              return password;
            }
            return null;
          },
        );

        await client.authenticated;
        tab.terminal.write('[認證成功!]\r\n');
      } catch (e) {
        tab.terminal.write('[認證失敗: $e]\r\n');
        socket.close();
        _isConnecting = false;
        _startShellForTab(tab);
        return;
      }

      if (_connectionCancelled) {
        client.close();
        _isConnecting = false;
        return;
      }

      // 建立 SSH session
      final session = await client.shell(
        pty: SSHPtyConfig(
          width: tab.terminal.viewWidth,
          height: tab.terminal.viewHeight,
        ),
      );

      // 綁定 session
      tab.sshClient = client;
      tab.sshSession = session;
      tab.isConnected = true;
      tab.connectedHost = '$username@$host';
      tab.name = '$username@${host.split('.').first}';

      // 監聽輸出
      session.stdout.listen((data) {
        tab.terminal.write(String.fromCharCodes(data));
      });

      session.stderr.listen((data) {
        tab.terminal.write(String.fromCharCodes(data));
      });

      session.done.then((_) {
        tab.terminal.write('\r\n[連線已關閉]\r\n');
        tab.isConnected = false;
        tab.connectedHost = null;
        tab.sshClient = null;
        tab.sshSession = null;
        _startShellForTab(tab);
        if (mounted) setState(() {});
      });

      _isConnecting = false;
      if (mounted) setState(() {});

    } catch (e) {
      tab.terminal.write('[錯誤: $e]\r\n');
      _isConnecting = false;
      _startShellForTab(tab);
    }
  }

  // 載入所有 SSH 金鑰
  Future<List<Map<String, dynamic>>> _loadAllSSHKeys() async {
    List<Map<String, dynamic>> allKeys = [];

    try {
      // 從本地載入
      final prefs = await SharedPreferences.getInstance();
      final keysJson = prefs.getString('ssh_keys');
      if (keysJson != null) {
        final keysList = jsonDecode(keysJson) as List;
        for (final key in keysList) {
          if (key is Map<String, dynamic>) {
            allKeys.add(key);
          }
        }
      }

      // 從伺服器載入 (如果有登入)
      final serverKeys = await SyncService().getSSHKeys();
      if (serverKeys.isNotEmpty) {
        for (final serverKey in serverKeys) {
          // 檢查是否已存在（by name）
          final exists = allKeys.any((k) => k['name'] == serverKey['name']);
          if (!exists) {
            allKeys.add(serverKey);
          }
        }
      }
    } catch (e) {
      print('[SSH Keys] Error loading all keys: $e');
    }

    return allKeys;
  }

  // 儲存 passphrase 到金鑰（本地 + 伺服器）
  Future<void> _savePassphraseToKey(String keyName, String passphrase) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keysJson = prefs.getString('ssh_keys');
      List<dynamic> keys = [];

      if (keysJson != null) {
        keys = jsonDecode(keysJson);
      }

      // 尋找本地是否有這個金鑰
      bool found = false;
      for (int i = 0; i < keys.length; i++) {
        if (keys[i]['name'] == keyName) {
          keys[i]['passphrase'] = passphrase;
          keys[i]['hasPassphrase'] = true;
          found = true;
          print('[SSH] Updated local passphrase for: $keyName');
          break;
        }
      }

      // 如果本地沒有，從伺服器取得金鑰資料並加入本地
      if (!found) {
        try {
          final syncService = SyncService();
          final serverKeys = await syncService.getSSHKeys();
          for (final serverKey in serverKeys) {
            if (serverKey['name'] == keyName) {
              // 建立本地記錄
              final localKey = Map<String, dynamic>.from(serverKey);
              localKey['passphrase'] = passphrase;
              localKey['hasPassphrase'] = true;
              keys.add(localKey);
              found = true;
              print('[SSH] Created local key with passphrase for: $keyName');
              break;
            }
          }
        } catch (e) {
          print('[SSH] Error getting server key: $e');
        }
      }

      if (found) {
        // 儲存到本地
        await prefs.setString('ssh_keys', jsonEncode(keys));
        print('[SSH] Saved to local storage');

        // 同步 passphrase 到伺服器
        final syncService = SyncService();
        for (final key in keys) {
          if (key['name'] == keyName) {
            String privateKeyContent = key['privateKey'] ?? '';
            if (privateKeyContent.isEmpty && key['privateKeyPath'] != null) {
              try {
                final keyFile = File(key['privateKeyPath']);
                if (await keyFile.exists()) {
                  privateKeyContent = await keyFile.readAsString();
                }
              } catch (e) {
                print('[SSH] Error reading private key: $e');
              }
            }

            if (privateKeyContent.isNotEmpty) {
              await syncService.saveSSHKey(
                name: key['name'] ?? '',
                keyType: key['type'] ?? 'ed25519',
                publicKey: key['publicKey'] ?? '',
                privateKey: privateKeyContent,
                hasPassphrase: true,
                passphrase: passphrase,
              );
              print('[SSH] Synced passphrase to server');
            }
            break;
          }
        }
      }
    } catch (e) {
      print('[SSH] Error saving passphrase: $e');
    }
  }
}

// Menu Item Classes
class _MenuItem {
  final String title;
  final IconData icon;
  final VoidCallback onTap;
  final String? shortcut;

  _MenuItem(this.title, this.icon, this.onTap, {this.shortcut});
}

class _MenuDivider {}

// Connection Models
class ConnectionGroup {
  final String name;
  final IconData icon;
  final Color color;
  final List<Connection> connections;

  ConnectionGroup({
    required this.name,
    required this.icon,
    this.color = const Color(0xFF4CAF50), // Default green
    required this.connections,
  });
}

class Connection {
  final String name;
  final String host;
  final int port;
  final String username;
  final String? password;
  final String? sshKeyId;
  final String type;  // SSH, Telnet, Rlogin, SFTP, Serial, FTP, MySQL, VNC, RDP
  final int? serverId;  // Server-side ID for sync

  // Serial port settings (串口設定)
  final String? serialPort;      // COM1, COM2, COM3, etc.
  final int? baudRate;           // 9600, 19200, 38400, 57600, 115200, etc.
  final int? dataBits;           // 5, 6, 7, 8
  final int? stopBits;           // 1, 2
  final String? parity;          // None, Odd, Even, Mark, Space
  final String? flowControl;     // None, Hardware (RTS/CTS), Software (XON/XOFF)

  Connection({
    required this.name,
    required this.host,
    required this.port,
    required this.username,
    this.password,
    this.sshKeyId,
    this.type = 'SSH',
    this.serverId,
    // Serial settings
    this.serialPort,
    this.baudRate,
    this.dataBits,
    this.stopBits,
    this.parity,
    this.flowControl,
  });
}

// Terminal Tab for multi-terminal support
class TerminalTab {
  final String id;
  String name;
  final Terminal terminal;
  final TerminalController controller;
  final FocusNode focusNode;
  Pty? pty;
  Process? shellProcess;  // Windows fallback when PTY is unavailable
  SSHClient? sshClient;
  SSHSession? sshSession;
  bool isConnected;
  String? connectedHost;

  // Tab customization
  Color tabColor;

  // AI Mode
  bool showAIMode;
  List<AIMessage> aiMessages;
  final TextEditingController aiInputController;
  final FocusNode aiInputFocusNode;
  final ScrollController aiScrollController;  // 對話區域捲動控制
  String? pendingCommand;  // 待確認執行的指令

  // AI 狀態 (每個分頁獨立)
  bool aiProcessing = false;
  String currentAgentStep = '';
  String? currentAgentTask;
  List<Map<String, dynamic>> agentHistory = [];

  // Available tab colors
  static const List<Color> availableColors = [
    Color(0xFF64B5F6), // Blue
    Color(0xFF81C784), // Green
    Color(0xFFFFB74D), // Orange
    Color(0xFFE57373), // Red
    Color(0xFFBA68C8), // Purple
    Color(0xFF4DD0E1), // Cyan
    Color(0xFFFFF176), // Yellow
    Color(0xFFA1887F), // Brown
    Color(0xFF90A4AE), // Grey
    Color(0xFFFF8A65), // Deep Orange
  ];

  TerminalTab({
    required this.id,
    required this.name,
    required this.terminal,
    required this.controller,
    required this.focusNode,
    this.pty,
    this.sshClient,
    this.sshSession,
    this.isConnected = false,
    this.connectedHost,
    this.showAIMode = false,
    Color? tabColor,
  }) : tabColor = tabColor ?? const Color(0xFF64B5F6),
       aiMessages = [],
       aiInputController = TextEditingController(),
       aiInputFocusNode = FocusNode(),
       aiScrollController = ScrollController();

  void dispose() {
    pty?.kill();
    shellProcess?.kill();
    sshSession?.close();
    sshClient?.close();
    focusNode.dispose();
    aiInputController.dispose();
    aiInputFocusNode.dispose();
    aiScrollController.dispose();
  }
}

// AI Message
class AIMessage {
  final bool isUser;
  final String content;
  final String? command;
  final DateTime timestamp;
  final String? agentTool;  // 'execute', 'think', 'done'
  final String? agentStep;  // Step description
  final String? commandOutput;  // Output from executed command
  final bool isExecuting;  // Currently executing

  AIMessage({
    required this.isUser,
    required this.content,
    this.command,
    DateTime? timestamp,
    this.agentTool,
    this.agentStep,
    this.commandOutput,
    this.isExecuting = false,
  }) : timestamp = timestamp ?? DateTime.now();

  AIMessage copyWith({
    bool? isUser,
    String? content,
    String? command,
    DateTime? timestamp,
    String? agentTool,
    String? agentStep,
    String? commandOutput,
    bool? isExecuting,
  }) {
    return AIMessage(
      isUser: isUser ?? this.isUser,
      content: content ?? this.content,
      command: command ?? this.command,
      timestamp: timestamp ?? this.timestamp,
      agentTool: agentTool ?? this.agentTool,
      agentStep: agentStep ?? this.agentStep,
      commandOutput: commandOutput ?? this.commandOutput,
      isExecuting: isExecuting ?? this.isExecuting,
    );
  }
}

// Keyboard Shortcut Config
class ShortcutConfig {
  final bool ctrl;
  final bool shift;
  final bool alt;
  final LogicalKeyboardKey key;
  final String label;

  ShortcutConfig({
    this.ctrl = false,
    this.shift = false,
    this.alt = false,
    required this.key,
    required this.label,
  });

  bool matches(LogicalKeyboardKey pressedKey, {bool ctrl = false, bool shift = false, bool alt = false}) {
    return this.ctrl == ctrl && this.shift == shift && this.alt == alt && key == pressedKey;
  }

  factory ShortcutConfig.fromJson(Map<String, dynamic> json) {
    return ShortcutConfig(
      ctrl: json['ctrl'] ?? false,
      shift: json['shift'] ?? false,
      alt: json['alt'] ?? false,
      key: LogicalKeyboardKey(json['keyId'] as int),
      label: json['label'] ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'ctrl': ctrl,
      'shift': shift,
      'alt': alt,
      'keyId': key.keyId,
      'label': label,
    };
  }

  ShortcutConfig copyWith({
    bool? ctrl,
    bool? shift,
    bool? alt,
    LogicalKeyboardKey? key,
    String? label,
  }) {
    return ShortcutConfig(
      ctrl: ctrl ?? this.ctrl,
      shift: shift ?? this.shift,
      alt: alt ?? this.alt,
      key: key ?? this.key,
      label: label ?? this.label,
    );
  }
}

// Intent classes for keyboard shortcuts
class _ExitFullscreenIntent extends Intent {
  const _ExitFullscreenIntent();
}

class _ToggleFullscreenIntent extends Intent {
  const _ToggleFullscreenIntent();
}

class _NewTabIntent extends Intent {
  const _NewTabIntent();
}

class _CloseTabIntent extends Intent {
  const _CloseTabIntent();
}

class _NewConnectionIntent extends Intent {
  const _NewConnectionIntent();
}

class _QuickConnectIntent extends Intent {
  const _QuickConnectIntent();
}

class _SaveSettingsIntent extends Intent {
  const _SaveSettingsIntent();
}

class _ExitIntent extends Intent {
  const _ExitIntent();
}

class _SearchIntent extends Intent {
  const _SearchIntent();
}

class _ToggleAIIntent extends Intent {
  const _ToggleAIIntent();
}

class _SettingsIntent extends Intent {
  const _SettingsIntent();
}

class _HelpIntent extends Intent {
  const _HelpIntent();
}

class _ZoomInIntent extends Intent {
  const _ZoomInIntent();
}

class _ZoomOutIntent extends Intent {
  const _ZoomOutIntent();
}

class _ZoomResetIntent extends Intent {
  const _ZoomResetIntent();
}

// 魔術方塊旋轉動畫 Widget
class CubeLoadingAnimation extends StatefulWidget {
  final double size;
  final Color color;

  const CubeLoadingAnimation({
    super.key,
    this.size = 20,
    this.color = Colors.blue,
  });

  @override
  State<CubeLoadingAnimation> createState() => _CubeLoadingAnimationState();
}

class _CubeLoadingAnimationState extends State<CubeLoadingAnimation>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1200),
      vsync: this,
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            children: [
              // 4 個小方塊組成的魔術方塊效果
              for (int i = 0; i < 4; i++)
                Positioned(
                  left: (i % 2) * (widget.size / 2),
                  top: (i ~/ 2) * (widget.size / 2),
                  child: Transform.scale(
                    scale: _getScale(i),
                    child: Container(
                      width: widget.size / 2 - 1,
                      height: widget.size / 2 - 1,
                      decoration: BoxDecoration(
                        color: _getColor(i),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  double _getScale(int index) {
    final progress = _controller.value;
    final offset = index * 0.25;
    final adjustedProgress = (progress + offset) % 1.0;

    if (adjustedProgress < 0.5) {
      return 0.7 + (0.3 * (adjustedProgress * 2));
    } else {
      return 1.0 - (0.3 * ((adjustedProgress - 0.5) * 2));
    }
  }

  Color _getColor(int index) {
    final progress = _controller.value;
    final offset = index * 0.25;
    final adjustedProgress = (progress + offset) % 1.0;

    final colors = [
      widget.color,
      widget.color.withOpacity(0.7),
      widget.color.withOpacity(0.5),
      widget.color.withOpacity(0.3),
    ];

    final colorIndex = ((adjustedProgress * 4).floor()) % 4;
    return colors[colorIndex];
  }
}

// Port Forward class for SSH tunneling
class _PortForward {
  final String id;
  final String type; // 'local' or 'remote'
  final int localPort;
  final String remoteHost;
  final int remotePort;
  final SSHRemoteForward? remoteForward;
  final ServerSocket? serverSocket;
  bool isActive;

  _PortForward({
    required this.id,
    required this.type,
    required this.localPort,
    required this.remoteHost,
    required this.remotePort,
    this.remoteForward,
    this.serverSocket,
    this.isActive = true,
  });

  void close() {
    isActive = false;
    serverSocket?.close();
    remoteForward?.close();
  }
}
