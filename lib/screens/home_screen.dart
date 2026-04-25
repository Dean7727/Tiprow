import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/user.dart';
import '../main.dart';
import '../widgets/ui/app_ui.dart' as ui;
import '../services/api_key_service.dart';
import '../services/ai_service.dart';
import '../services/db_service.dart';
import '../services/app_settings.dart';
import '../services/git_account_service.dart';
import '../widgets/ai/ai_dialog.dart';
import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'dart:convert';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:local_auth/local_auth.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:http/http.dart' as http;
import 'terminal_screen.dart';
import 'sql_browser_screen.dart';
import '../services/security_service.dart';
import '../services/update_service.dart';
import '../l10n/strings.dart';

class HomeScreen extends StatefulWidget {
  final User user;
  const HomeScreen({super.key, required this.user});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedIndex = 0;
  Map<String, dynamic>? _activeConnection; // 目前連線的機器，null = 顯示列表
  // 用於發送指令到終端（AI/Git 工具）與強制重建 TerminalScreen。
  // 切換到不同主機時會重建此 key，讓 TerminalScreen 獲得全新 State，
  // 避免上一個 session 的 PTY / SSHClient / onOutput 綁定殘留。
  GlobalKey _terminalKey = GlobalKey();
  int? _terminalKeyConnId; // 目前 _terminalKey 對應的連線 id
  Timer? _saveDebounce;
  double _fontSize = 14.0;
  String _fontFamily = 'Fira Code';
  String _shellPath = 'powershell.exe';
  String _terminalTheme = 'Catppuccin';
  String _language = 'zh_TW';
  final _updateService = UpdateService();
  bool _checkingUpdate = false;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    // Eagerly warm the local caches (conns / ssh keys / groups) so that
    // widgets reading `_cachedSshKeys` (status bar, QuickConnectHero key
    // picker, _showAddConnectionDialog) have the correct count on first
    // render instead of the transient empty list that produced the
    // "found 0 SSH keys" bug.
    _loadConnectionsPageData(DbService()).then((_) {
      if (mounted) setState(() {});
    }).catchError((e) {
      debugPrint('[HomeScreen] preload connections/keys failed: $e');
    });
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    _shellFocus.dispose();
    _saveDebounce?.cancel();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final db = DbService();
    _fontSize = double.tryParse(await db.getSettingOr('font_size', '14')) ?? 14.0;
    _fontFamily = await db.getSettingOr('font_family', 'Fira Code');
    _shellPath = await db.getSettingOr('shell_path', 'powershell.exe');
    _terminalTheme = await db.getSettingOr('terminal_theme', 'Dracula');
    _language = await db.getSettingOr('language', 'zh_TW');
    _sftpLocalPath = await db.getSettingOr('sftp_local_path', '');
    if (_sftpLocalPath.isEmpty) {
      // 預設用 Downloads
      final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
      _sftpLocalPath = '$home/Downloads';
    }
    _sqlitePath = await db.getDbPath();
    if (mounted) setState(() {});
  }

  Future<void> _saveSetting(String key, String value) async {
    // 主題 / 字型 / shell / SFTP 路徑 → AppSettings (notifier 會通知 terminal
    // 等其他畫面);其餘走原本 DbService.setSetting。
    final s = AppSettings.instance;
    switch (key) {
      case 'terminal_theme':
        await s.setTerminalTheme(value);
      case 'font_family':
        await s.setFontFamily(value);
      case 'font_size':
        await s.setFontSize(double.tryParse(value) ?? 14.0);
      case 'shell_path':
        await s.setShellPath(value);
      case 'sftp_local_path':
        await s.setSftpLocalPath(value);
      default:
        await DbService().setSetting(key, value);
    }
    _showSaved();
  }

  // ── AI Permission helpers (SQLite via DbService.settings) ──
  Future<Map<String, bool>> _loadAiPermissions() async {
    final db = DbService();
    final keys = ['run_commands', 'read_files', 'modify_files', 'require_confirm'];
    final result = <String, bool>{};
    for (final k in keys) {
      final val = await db.getSetting('ai_perm_$k');
      result[k] = val == null || val == 'true'; // default true
    }
    return result;
  }

  Future<void> _saveAiPermission(String key, bool value) async {
    await DbService().setSetting('ai_perm_$key', value.toString());
  }

  ui.AppTheme get _t => ui.AppTheme.of(context);
  bool get _isDark => _t.isDark;
  Color get _borderColor => _t.border;
  Color get _textColor => _t.textPrimary;
  Color get _subtextColor => _t.textSecondary;
  Color get _cardColor => _t.surfaceElevated;     // cards POP above content
  Color get _accentColor => _t.accent;

  // 側邊欄項目 — labels resolved at build time for l10n
  List<Map<String, String>> _navItems(BuildContext ctx) => [
    {'icon': 'menu', 'label': l10n(ctx, 'nav.connections'), 'fallback': 'dns'},
    {'icon': 'sshkey', 'label': l10n(ctx, 'nav.sshkeys'), 'fallback': 'vpn_key'},
    {'icon': 'ai', 'label': l10n(ctx, 'nav.ai'), 'fallback': 'psychology'},
    {'icon': 'github', 'label': l10n(ctx, 'nav.git'), 'fallback': 'code'},
    {'icon': 'paint', 'label': l10n(ctx, 'nav.theme'), 'fallback': 'palette'},
  ];

  // ─── Shell state (new layout) ──────────────────────────────────────
  Map<String, dynamic>? _selectedSidebarConn; // sidebar-selected (may differ from _activeConnection until tap)
  final TextEditingController _filterCtrl = TextEditingController();
  String _filterText = '';
  final Map<String, bool> _groupExpanded = {}; // key -> expanded
  List<Map<String, dynamic>> _cachedConns = [];
  List<Map<String, dynamic>> _cachedSshKeys = [];
  List<Map<String, dynamic>> _cachedGroups = [];
  final FocusNode _shellFocus = FocusNode();

  @override
  Widget build(BuildContext context) {
    // Wallpaper gradient — matches JSX --wallpaper variable.
    // Dark: warm brown / cool blue / purple over charcoal base.
    // Light: peachy / sky-blue / lavender over warm white base.
    final wallpaper = _isDark
        ? const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF1F1A1E), // warm brown tint top-left
              Color(0xFF1E1E22), // base charcoal
              Color(0xFF191D26), // cool blue tint bottom-right
            ],
            stops: [0.0, 0.5, 1.0],
          )
        : const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFFFFF2E8), // peach top-left (#ffe5d2)
              Color(0xFFF5F0EB), // warm cream middle
              Color(0xFFECF2FC), // sky blue (#d8e4f6)
              Color(0xFFEFEBF7), // soft lavender (#e6d8f0)
            ],
            stops: [0.0, 0.3, 0.65, 1.0],
          );

    return DecoratedBox(
      decoration: BoxDecoration(gradient: wallpaper),
      child: Material(
      color: Colors.transparent,
      child: Focus(
        focusNode: _shellFocus,
        autofocus: true,
        onKeyEvent: _onShellKey,
        child: Column(
          children: [
            _buildTitleBar(),
            Expanded(
              child: Row(
                children: [
                  _buildSidebar(), // Professional 48 px Black Rail
                  Expanded(
                    child: Container(
                      color: Colors.transparent,
                      child: _buildPageShell(),
                    ),
                  ),
                ],
              ),
            ),
            _buildStatusBar(),
          ],
        ),
      ),
      ),
    );
  }

  KeyEventResult _onShellKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final isCmd = HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed;
    if (isCmd && event.logicalKey == LogicalKeyboardKey.keyK) {
      _openCommandPalette();
      return KeyEventResult.handled;
    }
    if (isCmd && event.logicalKey == LogicalKeyboardKey.keyN) {
      _showAddConnectionDialog(context, DbService(), () => setState(() {}));
      return KeyEventResult.handled;
    }
    if (isCmd && event.logicalKey == LogicalKeyboardKey.comma) {
      setState(() => _selectedIndex = 5);
      return KeyEventResult.handled;
    }
    // Ctrl/Cmd + 1..5
    if (isCmd) {
      int? target;
      if (event.logicalKey == LogicalKeyboardKey.digit1) target = 0;
      if (event.logicalKey == LogicalKeyboardKey.digit2) target = 1;
      if (event.logicalKey == LogicalKeyboardKey.digit3) target = 2;
      if (event.logicalKey == LogicalKeyboardKey.digit4) target = 3;
      if (event.logicalKey == LogicalKeyboardKey.digit5) target = 4;
      if (target != null) {
        setState(() => _selectedIndex = target!);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Widget _buildTitleBar() {
    return ui.CommandBar(
      isDark: _isDark,
      onThemeToggle: () =>
          context.findAncestorStateOfType<TiprowAppState>()?.toggleTheme(),
      onSearchOpen: _openCommandPalette,
    );
  }

  void _openCommandPalette() async {
    final db = DbService();
    final conns = await db.getConnections();
    if (!mounted) return;
    showDialog(
      context: context,
      barrierColor: _t.overlay,
      builder: (_) => ui.CommandPaletteDialog(
        connections: conns,
        onPickConnection: (c) => _activateConnection(c),
      ),
    );
  }

  Widget _buildSidebar() {
    return Container(
      width: 200,
      decoration: BoxDecoration(
        color: _t.sidebarBackground,
        border: Border(right: BorderSide(color: _t.sidebarBorderRight)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Extra top padding on macOS to avoid overlapping with traffic lights
          SizedBox(height: Platform.isMacOS ? 48 : 20),
          ..._navItems(context).asMap().entries.map((entry) {
            return _buildNavIcon(entry.key, entry.value['icon']!,
                entry.value['label']!, entry.value['fallback']!);
          }),
          const Spacer(),
          Container(height: 1, color: _t.borderSubtle),
          _buildNavIcon(5, 'settings', l10n(context, 'home.settings'), 'settings'),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  // ─── ListSidebar (280 px) ──────────────────────────────────────────
  Widget _buildListSidebar() {
    // Sub-pages can opt out of the list sidebar; for v1 we always show the
    // connection list regardless of section (spec §4 notes other sections
    // will get their own lists later).
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: DbService().getConnections(),
      builder: (context, snap) {
        final conns = snap.data ?? _cachedConns;
        if (snap.hasData) _cachedConns = conns;
        return Container(
          width: 280,
          color: _t.sidebarBackground,
          child: Column(
            children: [
              _buildSidebarHeader(conns.length),
              _buildFilterInput(),
              Expanded(child: _buildConnTree(conns)),
              _buildUserChip(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSidebarHeader(int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 14, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l10n(context, 'sidebar.servers'),
              style: _t.label(size: 11, color: _t.textTertiary,
                  weight: FontWeight.w600),
            ),
          ),
          Tooltip(
            message: l10n(context, 'home.sidebar.new_connection'),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => _showAddConnectionDialog(
                    context, DbService(), () => setState(() {})),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.add_rounded, size: 13,
                      color: _t.textTertiary),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterInput() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: SizedBox(
        height: 30,
        child: TextField(
          controller: _filterCtrl,
          cursorColor: _t.accent,
          cursorWidth: 1.4,
          style: _t.body(size: 12, color: _t.textPrimary),
          onChanged: (v) => setState(() => _filterText = v),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: _t.surface,
            hintText: l10n(context, 'home.filter.hint'),
            hintStyle: _t.body(size: 12, color: _t.textTertiary),
            prefixIcon: Icon(Icons.search_rounded,
                size: 13, color: _t.textTertiary),
            prefixIconConstraints:
                const BoxConstraints(minWidth: 30, minHeight: 28),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 0, vertical: 6),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
              borderSide: BorderSide(color: _t.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
              borderSide: BorderSide(color: _t.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
              borderSide: BorderSide(color: _t.accent, width: 1.4),
            ),
          ),
        ),
      ),
    );
  }

  List<Map<String, dynamic>> _filterConns(List<Map<String, dynamic>> list) {
    if (_filterText.trim().isEmpty) return list;
    final q = _filterText.toLowerCase();
    return list.where((c) {
      final n = (c['name'] ?? '').toString().toLowerCase();
      final h = (c['host'] ?? '').toString().toLowerCase();
      return n.contains(q) || h.contains(q);
    }).toList();
  }

  Widget _buildConnTree(List<Map<String, dynamic>> all) {
    final filtered = _filterConns(all);
    if (all.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          l10n(context, 'sidebar.no_connections'),
          style: _t.mono(size: 11, color: _t.textTertiary),
        ),
      );
    }
    if (filtered.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(l10n(context, 'sidebar.no_matches'),
            style: _t.mono(size: 11, color: _t.textTertiary)),
      );
    }

    // "Recent" section intentionally lives on the Dashboard main pane, not
    // in the sidebar — the sidebar stays focused on saved inventory.
    final groupIds = filtered
        .map((c) => c['group_id'])
        .where((g) => g != null)
        .toSet();

    final sections = <Widget>[];

    if (groupIds.isEmpty) {
      sections.add(_treeSection('All', filtered));
    } else {
      final unassigned =
          filtered.where((c) => c['group_id'] == null).toList();
      if (unassigned.isNotEmpty) {
        sections.add(_treeSection('All', unassigned));
      }
      // Lookup group names via cached groups
      for (final gid in groupIds) {
        final list = filtered.where((c) => c['group_id'] == gid).toList();
        final groupName = _cachedGroups.firstWhere(
              (g) => g['id'] == gid,
              orElse: () => {'name': 'Group $gid'},
            )['name'] ??
            'Group $gid';
        sections.add(_treeSection(groupName.toString(), list));
      }
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 8),
      children: sections,
    );
  }

  Widget _treeSection(String name, List<Map<String, dynamic>> items) {
    final key = 'sec_$name';
    final expanded = _groupExpanded[key] ?? true;
    return ui.TreeSection(
      title: name,
      count: items.length,
      expanded: expanded,
      onToggle: (v) => setState(() => _groupExpanded[key] = v),
      children: [
        for (final c in items) _buildConnRow(c),
      ],
    );
  }

  Widget _buildConnRow(Map<String, dynamic> c) {
    final selected = _selectedSidebarConn != null &&
        _selectedSidebarConn!['id'] == c['id'];
    return ui.ConnListRow(
      conn: c,
      selected: selected,
      onTap: () => _activateConnection(c),
      onContextAction: (action) => _handleConnContextAction(action, c),
    );
  }

  Future<void> _activateConnection(Map<String, dynamic> c) async {
    _openSftpOnConnect = false;
    if (!mounted) return;

    final type = (c['type'] ?? 'ssh').toString();

    // Reuse existing tab if same connection id
    final connIdStr = c['id']?.toString() ?? '';
    if (connIdStr.isNotEmpty) {
      final existingIdx = _sessions.indexWhere((s) => s.conn['id']?.toString() == connIdStr);
      if (existingIdx >= 0) {
        setState(() {
          _activeSessionId = _sessions[existingIdx].id;
          _selectedSidebarConn = c;
          _selectedIndex = 0;
        });
        return;
      }
    }

    final name = (c['name']?.toString().isNotEmpty == true
        ? c['name']
        : c['host'] ?? 'session') as String;
    final tab = _SessionTab(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: name,
      type: type,
      conn: c,
    );
    setState(() {
      _sessions.add(tab);
      _activeSessionId = tab.id;
      _activeConnection = c;
      _selectedSidebarConn = c;
      _selectedIndex = 0;
    });
  }

  void _handleConnContextAction(String action, Map<String, dynamic> c) async {
    final db = DbService();
    switch (action) {
      case 'connect':
        _activateConnection(c);
        break;
      case 'edit':
        _showAddConnectionDialog(
            context, db, () => setState(() {}), existing: c);
        break;
      case 'duplicate':
        final dup = Map<String, dynamic>.from(c)..remove('id');
        dup['name'] = '${c['name']} (copy)';
        await db.insertConnection(dup);
        if (mounted) setState(() {});
        break;
      case 'copy':
        final user = (c['username'] ?? '').toString();
        final host = (c['host'] ?? '').toString();
        final port = c['port']?.toString() ?? '22';
        final str =
            user.isNotEmpty ? '$user@$host:$port' : '$host:$port';
        await Clipboard.setData(ClipboardData(text: str));
        if (mounted) ui.showAppToast(context, 'Copied $str');
        break;
      case 'delete':
        await db.deleteConnection(c['id']);
        if (_selectedSidebarConn?['id'] == c['id']) {
          _selectedSidebarConn = null;
        }
        if (_activeConnection?['id'] == c['id']) {
          _activeConnection = null;
        }
        if (mounted) setState(() {});
        break;
    }
  }

  Widget _buildUserChip() {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: _t.borderSubtle)),
      ),
      child: Row(
        children: [
          ui.AvatarChip(email: widget.user.email),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.user.email,
              overflow: TextOverflow.ellipsis,
              style: _t.body(size: 11.5, color: _t.textSecondary),
            ),
          ),
          const SizedBox(width: 6),
          const ui.StatusPill.compact(
            label: 'SYNC',
            kind: ui.StatusKind.success,
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBar() {
    final hostCount = _cachedConns.length;
    final activeCount = _activeConnection == null ? 0 : 1;
    final keyCount = _cachedSshKeys.length;
    final groupCount = _cachedGroups.length;
    final navLabel = switch (_selectedIndex) {
      0 => l10n(context, 'statusbar.connections').replaceAll('{n}', '$groupCount'),
      1 => l10n(context, 'statusbar.keys').replaceAll('{n}', '$keyCount'),
      2 => l10n(context, 'statusbar.ai'),
      3 => l10n(context, 'statusbar.git'),
      4 => l10n(context, 'statusbar.theme'),
      5 => l10n(context, 'statusbar.settings'),
      _ => '',
    };
    return ui.StatusBar(
      hostCount: hostCount,
      activeCount: activeCount,
      keyCount: keyCount,
      groupCount: groupCount,
      navContextLabel: navLabel,
      version: '1.0.0',
      isDark: _isDark,
      onThemeToggle: () =>
          context.findAncestorStateOfType<TiprowAppState>()?.toggleTheme(),
    );
  }

  Widget _buildNavIcon(int index, String iconName, String label, String fallbackIcon) {
    final isSelected = _selectedIndex == index;

    final iconMap = <String, IconData>{
      'dns': Icons.dns_outlined,
      'vpn_key': Icons.vpn_key_outlined,
      'psychology': Icons.auto_awesome_outlined,
      'code': Icons.code,
      'palette': Icons.palette_outlined,
      'settings': Icons.settings_outlined,
    };

    return _SideNavItem(
      tooltip: label,
      active: isSelected,
      onTap: () => setState(() => _selectedIndex = index),
      iconBuilder: (color) => _iconImage(iconName,
          size: 16, fallbackIcon: iconMap[fallbackIcon], isSelected: isSelected),
      fallbackIcon: iconMap[fallbackIcon],
    );
  }

  Widget _iconImage(String name, {double size = 18, IconData? fallbackIcon, bool isSelected = false}) {
    final folder = _isDark ? 'Black' : 'White';
    return Image.asset(
      'assets/icons/$folder/$name.png',
      width: size,
      height: size,
      errorBuilder: (_, __, ___) {
        if (fallbackIcon != null) {
          return Icon(fallbackIcon, size: size, color: isSelected ? _accentColor : _subtextColor);
        }
        return Image.asset(
          'assets/icons/White/$name.png',
          width: size, height: size,
          color: _isDark ? Colors.white : null,
        );
      },
    );
  }

  Widget _buildPage(int index) {
    Widget page;
    switch (index) {
      case 0:
        if (_activeConnection != null) {
          final type = _activeConnection!['type']?.toString() ?? 'ssh';
          if (type.startsWith('sql_')) return _buildSqlBrowserPage();
          return _buildTerminalPage();
        }
        page = _buildConnectionsPage();
        break;
      case 1: page = _buildSSHKeyPage(); break;
      case 2: page = _buildAISettingsPage(); break;
      case 3: page = _buildGitHubPage(); break;
      case 4: page = _buildThemeSettingsPage(); break;
      case 5: page = _buildAppSettingsPage(); break;
      default: return const SizedBox();
    }
    return page;
  }

  Widget _buildPageShell() {
    // 切頁不重連的關鍵:讓 TerminalScreen 的父層 Element 路徑在所有
    // _selectedIndex 切換之間保持「位置完全相同」。原本的雙分支寫法
    // (Column[tab,Expanded[Stack]] vs Stack[sessions,page]) 會讓
    // Element tree 在 reparent 時 unmount 一次,導致 GlobalKey 還
    // 在但 State.initState 重跑 → SSH 重連。
    //
    // 新結構固定為:
    //   Column
    //     ├ Visibility(visible: isOnConnections, child: tabBar)
    //     └ Expanded
    //         └ Stack
    //             ├ for s in _sessions: Offstage(...sessionWidget)
    //             └ Offstage(...當前頁)
    //
    // Visibility 走 maintainSize:false 但保留 widget 位置,Column
    // 的 child 索引不變;Stack 內 session 的位置也不變 → State 完全
    // 保留,不會 dispose。
    final isOnConnections = _selectedIndex == 0;
    final hasActiveSession =
        _activeSessionId != null && _sessions.isNotEmpty;

    return Column(children: [
      Visibility(
        visible: isOnConnections,
        maintainState: true,
        child: _buildSessionTabBar(),
      ),
      Expanded(
        child: Stack(children: [
          // Session 容器 — 永遠在 tree 裡 (穩定父層,GlobalKey 不重建)
          for (final s in _sessions)
            Offstage(
              offstage: !(isOnConnections && s.id == _activeSessionId),
              child: TickerMode(
                enabled: isOnConnections && s.id == _activeSessionId,
                child: _buildSessionWidget(s),
              ),
            ),
          // 頁面層 — 在 connections 頁有 active session 時隱藏
          Offstage(
            offstage: isOnConnections && hasActiveSession,
            child: TickerMode(
              enabled: !(isOnConnections && hasActiveSession),
              child: isOnConnections
                  ? _buildConnectionsPage()
                  : _buildPage(_selectedIndex),
            ),
          ),
        ]),
      ),
    ]);
  }

  Widget _buildConnectionsOrSessions() {
    // 保留以兼容舊呼叫者;新版 _buildPageShell 已經自己處理 session 顯示
    if (_activeSessionId == null || _sessions.isEmpty) {
      return _buildConnectionsPage();
    }
    return Stack(
      children: _sessions.map((s) {
        final isActive = s.id == _activeSessionId;
        return Offstage(
          offstage: !isActive,
          child: TickerMode(
            enabled: isActive,
            child: _buildSessionWidget(s),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildSessionWidget(_SessionTab s) {
    if (s.type.startsWith('sql_')) {
      return SqlBrowserScreen(
        key: s.terminalKey,
        conn: s.conn,
        onBack: () => _closeSessionTab(s.id),
      );
    }
    return _buildSessionTerminalWidget(s);
  }

  Widget _buildSessionTerminalWidget(_SessionTab s) {
    return Stack(children: [
      TerminalScreen(
        key: s.terminalKey,
        user: widget.user,
        embeddedMode: true,
        autoConnect: {
          'host': s.conn['host'] ?? '',
          'port': s.conn['port'] ?? 22,
          'username': s.conn['username'] ?? '',
          'password': s.conn['password'] ?? '',
          'extra_config': s.conn['extra_config'] ?? '',
          'open_sftp': false,
        },
      ),
      // Floating panels only for the active session
      if (_activeSessionId == s.id) ...[
        if (_gitPanelExpanded) ...[
          Positioned.fill(
            child: ModalBarrier(
              dismissible: true,
              color: Colors.transparent,
              onDismiss: () => setState(() => _gitPanelExpanded = false),
            ),
          ),
          Positioned(
            right: 16,
            top: 0,
            bottom: 0,
            child: Center(child: _buildGitPanel(s.conn)),
          ),
        ],
        if (!_gitPanelExpanded)
          Positioned(
            right: 16,
            top: 0,
            bottom: 0,
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _floatingFab(
                  Icons.code_rounded,
                  'Git 工具',
                  const Color(0xFF9C27B0),
                  () => setState(() => _gitPanelExpanded = true),
                ),
                if (!_aiPanelOpen) ...[
                  const SizedBox(height: 10),
                  _floatingFab(
                    Icons.psychology_rounded,
                    'AI 助手',
                    const Color(0xFF42A5F5),
                    () => setState(() => _aiPanelOpen = true),
                  ),
                ],
              ]),
            ),
          ),
        if (_aiPanelOpen)
          Positioned.fill(
            child: AiDialog(
              onDismiss: () => setState(() => _aiPanelOpen = false),
              onStageCommand: _stageAiCommand,
              readTerminal: _readTerminalScreen,
              onOpenSettings: () => setState(() {
                _aiPanelOpen = false;
                _selectedIndex = 2;
              }),
              activeHost:
                  (s.conn['host'] ?? s.conn['name'] ?? '').toString(),
              shellKind: 'bash',
              useEnglish: _language != 'zh_TW',
            ),
          ),
      ],
    ]);
  }

  Widget _buildSessionTabBar() {
    final t = _t;
    return Container(
      height: 40,
      color: t.titleBarBackground,
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Row(
                children: [
                  // Home tab
                  _SessionTabItem(
                    label: l10n(context, 'home.tab'),
                    isActive: _activeSessionId == null,
                    isHome: true,
                    onSelect: () => setState(() => _activeSessionId = null),
                    onClose: _sessions.isNotEmpty
                        ? () => setState(() => _activeSessionId = null)
                        : null,
                  ),
                  // Session tabs
                  for (final s in _sessions) ...[
                    const SizedBox(width: 3),
                    _SessionTabItem(
                      label: s.name,
                      isActive: _activeSessionId == s.id,
                      isLive: s.isLive,
                      onSelect: () => setState(() {
                        _activeSessionId = s.id;
                        _activeConnection = s.conn;
                      }),
                      onClose: () => _closeSessionTab(s.id),
                    ),
                  ],
                  // + new tab button
                  const SizedBox(width: 6),
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => _showAddConnectionDialog(
                          context, DbService(), () => setState(() {})),
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        alignment: Alignment.center,
                        child: Icon(Icons.add_rounded, size: 14, color: t.textTertiary),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ========== 頁面 ==========

  // ===== 連線管理 =====
  // true 代表 _loadConnectionsPageData 已經跑完至少一次。
  // 未跑完前畫面顯示 spinner，避免 QuickConnectHero 渲染出「0 keys」的誤導訊息。
  bool _connectionsDataReady = false;

  Widget _buildConnectionsPage() {
    final db = DbService();
    return StatefulBuilder(builder: (context, setLocal) {
      return FutureBuilder<List<Map<String, dynamic>>>(
        future: _loadConnectionsPageData(db),
        builder: (context, snapshot) {
          // 首次載入尚未完成時 ＝ 顯示 loading，避免金鑰清單在解析前被當成 0 個
          if (!_connectionsDataReady && snapshot.connectionState != ConnectionState.done) {
            return Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 1.6, color: _accentColor),
              ),
            );
          }
          final conns = snapshot.data ?? _cachedConns;
          return LayoutBuilder(builder: (context, constraints) {
            const panelWidth = 380.0;
            return ClipRect(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _buildMainHomeView(conns, db, () => setLocal(() {})),
                  ),
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeInOut,
                    top: 0,
                    bottom: 0,
                    right: _sftpPanelOpen ? 0 : -panelWidth,
                    width: panelWidth,
                    child: _buildSftpPanel(),
                  ),
                ],
              ),
            );
          });
        },
      );
    });
  }

  Future<List<Map<String, dynamic>>> _loadConnectionsPageData(DbService db) async {
    final conns = await db.getConnections();
    final keys = await db.getSSHKeys();
    final groups = await db.getGroups();
    _cachedConns = conns;
    _cachedSshKeys = keys;
    _cachedGroups = groups;
    _connectionsDataReady = true;
    return conns;
  }

  Widget _buildMainHomeView(
      List<Map<String, dynamic>> conns, DbService db, VoidCallback refresh) {
    return ui.ConnectionListPage(
      connections: conns,
      keyCount: _cachedSshKeys.length,
      timeAgo: _timeAgo,
      onConnect: _activateConnection,
      onEdit: (c) => _showAddConnectionDialog(
          context, db, () { refresh(); setState(() {}); }, existing: c),
      onSftp: (c) => _openSftpPanel(c),
      onAddConnection: () =>
          _showAddConnectionDialog(context, db, () { refresh(); setState(() {}); }),
      quickConnectBody: ui.QuickConnectHero(
        sshKeys: _cachedSshKeys,
        onConnect: (data) async {
          final transient = {...data, 'id': -DateTime.now().millisecondsSinceEpoch};
          _activateConnection(transient);
        },
        onSaveAs: (data) => _showAddConnectionDialog(
            context, db, () { refresh(); setState(() {}); }, existing: data),
      ),
    );
  }


  Widget _buildConnCard(Map<String, dynamic> c, DbService db, VoidCallback refresh) {
    final type = (c['type'] ?? 'ssh').toString();
    final isSsh = type == 'ssh';
    return ui.ConnectionCard(
      conn: c,
      timeAgo: _timeAgo(c['updated_at'] ?? c['created_at']),
      onConnect: () => _activateConnection(c),
      onEdit: () => _showAddConnectionDialog(
          context, db, () { refresh(); setState(() {}); }, existing: c),
      onSftp: isSsh ? () => _openSftpPanel(c) : null,
    );
  }

  Widget _buildRecentStrip(List<Map<String, dynamic>> conns) {
    final recent = [...conns]
      ..sort((a, b) {
        final au = (a['updated_at'] ?? a['created_at'] ?? '').toString();
        final bu = (b['updated_at'] ?? b['created_at'] ?? '').toString();
        return bu.compareTo(au);
      });
    final top = recent.take(5).toList();
    if (top.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < top.length; i++) ...[
          if (i > 0) Container(height: 1, color: _t.borderSubtle),
          ui.RecentCard(
            conn: top[i],
            timeAgo: _timeAgo(top[i]['updated_at'] ?? top[i]['created_at']),
            onTap: () => _activateConnection(top[i]),
          ),
        ],
      ],
    );
  }

  String _timeAgo(dynamic ts) {
    if (ts == null) return '—';
    final str = ts.toString();
    final parsed = DateTime.tryParse(str);
    if (parsed == null) return '—';
    final diff = DateTime.now().difference(parsed);
    if (diff.inSeconds < 60) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} m';
    if (diff.inHours < 24) return '${diff.inHours} h';
    if (diff.inDays < 7) return '${diff.inDays} d';
    return '${(diff.inDays / 7).floor()} w';
  }

  // Legacy icon button retained for SSH-key card and other builders that
  // still reference it.
  Widget _iconBtn(IconData icon, VoidCallback onTap) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
      child: InkWell(
        borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
        onTap: onTap,
        hoverColor: _t.surfaceElevated,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(icon, size: 12, color: _t.textTertiary),
        ),
      ),
    );
  }

  void _showAddConnectionDialog(BuildContext ctx, DbService db, VoidCallback refresh, {Map<String, dynamic>? existing}) async {
    final sshKeys = await db.getSSHKeys();
    final groups = await db.getGroups();
    final sshConns = (await db.getConnections()).where((c) => c['type'] == 'ssh').toList();
    if (!ctx.mounted) return;
    showDialog(
      context: ctx,
      builder: (_) => _AddConnectionDialog(
        db: db,
        existing: existing,
        sshKeys: sshKeys,
        groups: groups,
        sshConns: sshConns,
        onSaved: () { refresh(); setState(() {}); },
      ),
    );
  }

  // ===== SSH 金鑰 =====
  Widget _buildSSHKeyPage() {
    final db = DbService();
    return StatefulBuilder(builder: (context, setLocal) {
      return FutureBuilder<List<Map<String, dynamic>>>(
        future: db.getSSHKeys(),
        builder: (context, snapshot) {
          final keys = snapshot.data ?? [];
          return Padding(
            padding: const EdgeInsets.fromLTRB(32, 28, 32, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _airyHeader(
                  title: l10n(context, 'sshkeys.title'),
                  subtitle: l10n(context, 'sshkeys.subtitle'),
                  trailing: ui.AppButton.primary(
                    label: l10n(context, 'sshkeys.generate'),
                    icon: Icons.add,
                    shortcut: 'N',
                    onPressed: () => _showSSHKeyDialog(
                        context, db, () => setLocal(() {})),
                  ),
                ),
                const SizedBox(height: 28),
                _eyebrowSection('${l10n(context, 'sshkeys.count')} · ${keys.length}'),
                Expanded(
                  child: keys.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            l10n(context, 'sshkeys.empty'),
                            style: _t.body(color: _t.textSecondary),
                          ),
                        )
                      : SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (int i = 0; i < keys.length; i++) ...[
                                if (i > 0)
                                  Container(height: 1, color: _t.borderSubtle),
                                _sshKeyRow(
                                    keys[i], db, () => setLocal(() {})),
                              ],
                            ],
                          ),
                        ),
                ),
              ],
            ),
          );
        },
      );
    });
  }

  /// Card-less SSH key row. 52 px tall, no left tile, hairline-separated
  /// from neighbours. Per VISUAL_DIRECTIVE §5 row spec.
  Widget _sshKeyRow(
      Map<String, dynamic> k, DbService db, VoidCallback refresh) {
    final keyTypeRaw = (k['key_type'] ?? 'rsa').toString();
    final keyType = keyTypeRaw.toUpperCase();
    final pill = keyType.contains('ED25519')
        ? 'ED25519'
        : keyType.contains('ECDSA')
            ? 'ECDSA'
            : 'RSA';
    final pillKind = pill == 'ED25519'
        ? ui.StatusKind.accent
        : pill == 'ECDSA'
            ? ui.StatusKind.info
            : ui.StatusKind.success;
    final hasPassphrase =
        (k['passphrase'] ?? '').toString().isNotEmpty;
    final publicKey = (k['public_key'] ?? '').toString();
    final fingerprint = publicKey.isEmpty
        ? '—'
        : _shortPublicKey(publicKey);

    return _CardlessRow(
      onTap: () => _editSSHKey(context, db, k, refresh),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  k['name']?.toString().isNotEmpty == true
                      ? k['name']
                      : l10n(context, 'sshkeys.untitled'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _t.label(
                      size: 13, weight: FontWeight.w500),
                ),
                const SizedBox(height: 4),
                Text(
                  fingerprint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _t.mono(
                      size: 11, color: _t.textTertiary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ui.StatusPill.compact(label: pill, kind: pillKind),
          if (hasPassphrase) ...[
            const SizedBox(width: 8),
            ui.StatusPill.compact(
                label: l10n(context, 'sshkeys.pill.protected'),
                kind: ui.StatusKind.warning),
          ],
          const SizedBox(width: 12),
          _rowIconBtn(
            icon: Icons.copy_rounded,
            tooltip: l10n(context, 'sshkeys.copy_public'),
            onTap: () async {
              if (publicKey.isNotEmpty) {
                await Clipboard.setData(
                    ClipboardData(text: publicKey));
                if (mounted) {
                  ui.showAppToast(context, l10n(context, 'sshkeys.public_copied'),
                      kind: ui.StatusKind.success);
                }
              }
            },
          ),
          const SizedBox(width: 4),
          _rowIconBtn(
            icon: Icons.download_rounded,
            tooltip: l10n(context, 'sshkeys.export'),
            onTap: () => _exportSSHKey(context, k),
          ),
          const SizedBox(width: 4),
          _rowIconBtn(
            icon: Icons.delete_outline_rounded,
            tooltip: l10n(context, 'common.delete'),
            danger: true,
            onTap: () async {
              await db.deleteSSHKey(k['id']);
              refresh();
            },
          ),
        ],
      ),
    );
  }

  String _shortPublicKey(String pub) {
    final trimmed = pub.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (trimmed.length <= 60) return trimmed;
    // ssh-ed25519 AAAAC3Nz...XyZ user@host
    final parts = trimmed.split(' ');
    if (parts.length >= 2) {
      final algo = parts[0];
      final body = parts[1];
      final tail = body.length > 12
          ? '${body.substring(0, 8)}…${body.substring(body.length - 6)}'
          : body;
      return '$algo $tail';
    }
    return '${trimmed.substring(0, 40)}…';
  }

  Future<void> _exportSSHKey(BuildContext ctx, Map<String, dynamic> k) async {
    final privateKey = (k['private_key'] ?? '').toString().trim();
    final publicKey = (k['public_key'] ?? '').toString().trim();
    final name = (k['name'] ?? '').toString().trim();
    final keyType = (k['key_type'] ?? 'rsa').toString().toLowerCase();

    if (privateKey.isEmpty) {
      if (mounted) {
        ui.showAppToast(ctx, l10n(ctx, 'sshkeys.export_no_private'),
            kind: ui.StatusKind.warning);
      }
      return;
    }

    // Safe filename: replace spaces/special chars
    final safeName = name.isEmpty
        ? 'id_$keyType'
        : name.replaceAll(RegExp(r'[^\w\-]'), '_');

    // Ask user to pick a save directory
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: l10n(ctx, 'sshkeys.export_dialog_title'),
    );
    if (dir == null) return; // user cancelled

    try {
      // Write private key (no extension, Unix convention)
      final privFile = File('$dir/$safeName');
      await privFile.writeAsString(
        privateKey.endsWith('\n') ? privateKey : '$privateKey\n',
      );

      // Write public key (.pub)
      if (publicKey.isNotEmpty) {
        final pubFile = File('$dir/$safeName.pub');
        await pubFile.writeAsString(
          publicKey.endsWith('\n') ? publicKey : '$publicKey\n',
        );
      }

      if (mounted) {
        ui.showAppToast(
          ctx,
          '${l10n(ctx, 'sshkeys.export_ok')} → $dir',
          kind: ui.StatusKind.success,
        );
      }
    } catch (e) {
      if (mounted) {
        ui.showAppToast(ctx, '${l10n(ctx, 'sshkeys.export_error')}: $e',
            kind: ui.StatusKind.danger);
      }
    }
  }

  /// Hover-revealed icon button for use inside rows/cards.
  Widget _rowIconBtn({
    required IconData icon,
    required VoidCallback onTap,
    String? tooltip,
    bool danger = false,
  }) {
    final btn = _HoverIconButton(
      icon: icon,
      onTap: onTap,
      danger: danger,
    );
    return tooltip != null
        ? Tooltip(message: tooltip, child: btn)
        : btn;
  }

  /// Card-less page header: heading 18 title + body subtitle + optional
  /// trailing CTA. The eyebrow no longer lives here — eyebrows belong to
  /// individual sections via `_eyebrowSection()`.
  Widget _airyHeader({
    required String title,
    String? subtitle,
    Widget? trailing,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title,
                  style:
                      _t.heading(size: 18, weight: FontWeight.w600)),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(subtitle,
                    style: _t.body(color: _t.textSecondary)),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: ui.AppTheme.space4),
          trailing,
        ],
      ],
    );
  }

  /// Eyebrow + 1px hairline, the only allowed section delimiter on
  /// card-less sub-pages. Per VISUAL_DIRECTIVE §5.1.
  Widget _eyebrowSection(String label) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: _t.label(size: 11, weight: FontWeight.w600, color: _t.textTertiary)),
        const SizedBox(height: 8),
        Container(height: 1, color: _t.border),
        const SizedBox(height: 12),
      ],
    );
  }

  void _showSSHKeyDialog(BuildContext ctx, DbService db, VoidCallback refresh) {
    showDialog(
      context: ctx,
      builder: (_) => _SSHKeyDialog(db: db, existing: null, onSaved: refresh),
    );
  }

  // ===== Git Helper =====
  // See docs/GIT_HELPER_SPEC.md for the design rationale and the
  // token-injection threat model. Tokens stay on THIS laptop; the
  // remote SSH box never sees them persisted.

  final GitAccountService _gitService = GitAccountService();

  Widget _buildGitHubPage() {
    return StatefulBuilder(builder: (context, setLocal) {
      return FutureBuilder<List<GitAccount>>(
        future: _gitService.listAccounts(),
        builder: (context, snapshot) {
          final accounts = snapshot.data ?? const <GitAccount>[];
          return Padding(
            padding: const EdgeInsets.fromLTRB(32, 28, 32, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _airyHeader(
                  title: l10n(context, 'git.title'),
                  subtitle: l10n(context, 'git.page.subtitle'),
                  trailing: ui.AppButton.primary(
                    label: l10n(context, 'git.add_account'),
                    icon: Icons.add,
                    shortcut: 'N',
                    onPressed: () => _showAddGitCredDialog(
                        context, () => setLocal(() {})),
                  ),
                ),
                const SizedBox(height: 28),
                _eyebrowSection('${l10n(context, 'git.section.accounts')} · ${accounts.length}'),
                Expanded(
                  child: accounts.isEmpty
                      ? _buildGitEmptyState(() => setLocal(() {}))
                      : SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.stretch,
                            children: [
                              for (int i = 0; i < accounts.length; i++) ...[
                                if (i > 0)
                                  Container(
                                      height: 1,
                                      color: _t.borderSubtle),
                                _gitAccountRow(accounts[i],
                                    () => setLocal(() {})),
                              ],
                            ],
                          ),
                        ),
                ),
              ],
            ),
          );
        },
      );
    });
  }

  Widget _buildGitEmptyState(VoidCallback refresh) {
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n(context, 'git.empty.line1'),
            style: _t.body(color: _t.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            l10n(context, 'git.empty.line2'),
            style: _t.body(color: _t.textSecondary),
          ),
          const SizedBox(height: 20),
          Align(
            alignment: Alignment.centerLeft,
            child: ui.AppButton.primary(
              label: l10n(context, 'git.add_first'),
              icon: Icons.add_rounded,
              size: ui.AppButtonSize.lg,
              onPressed: () => _showAddGitCredDialog(context, refresh),
            ),
          ),
        ],
      ),
    );
  }

  /// Card-less Git account row — no left tile, hairline separator.
  /// Spec: `docs/GIT_HELPER_SPEC.md` §3.2.
  Widget _gitAccountRow(GitAccount a, VoidCallback refresh) {
    final pillKind = _providerPillKind(a.provider);
    final statusPhrase = _statusPhrase(a, context);

    return _CardlessRow(
      onTap: () => _showEditGitCredDialog(context, a, refresh),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (a.label != null && a.label!.isNotEmpty)
                      ? a.label!
                      : (a.username.isNotEmpty
                          ? a.username
                          : l10n(context, 'git.account.unnamed')),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _t.label(size: 13, weight: FontWeight.w500),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Text(
                      a.host.isNotEmpty
                          ? a.host
                          : GitAccount.hostForProvider(a.provider),
                      style: _t.mono(size: 11, color: _t.textSecondary),
                    ),
                    Text(' · ',
                        style:
                            _t.mono(size: 11, color: _t.textTertiary)),
                    Text('token',
                        style:
                            _t.mono(size: 11, color: _t.textTertiary)),
                    const SizedBox(width: 6),
                    Text(
                      GitAccountService.maskedToken(a.token),
                      style: _t.mono(
                          size: 11,
                          weight: FontWeight.w600,
                          color: _t.textSecondary),
                    ),
                    Text(' · ',
                        style:
                            _t.mono(size: 11, color: _t.textTertiary)),
                    Text(
                      statusPhrase,
                      style: _t.mono(
                          size: 11,
                          weight: FontWeight.w600,
                          color: _statusPhraseColor(a)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          ui.StatusPill.compact(
              label: a.provider.toUpperCase(), kind: pillKind),
          const SizedBox(width: 8),
          ui.AppButton.ghost(
            label: a.status == ValidationStatus.expired ||
                    a.status == ValidationStatus.unauthorized
                ? l10n(context, 'git.action.refresh')
                : l10n(context, 'git.action.test'),
            size: ui.AppButtonSize.sm,
            onPressed: () => _testGitAccount(a, refresh),
          ),
          const SizedBox(width: 4),
          _rowIconBtn(
            icon: Icons.folder_open_rounded,
            tooltip: 'Repo 管理',
            onTap: () => _showGitRepoDialog(context, a),
          ),
          const SizedBox(width: 2),
          _rowIconBtn(
            icon: Icons.edit_outlined,
            tooltip: l10n(context, 'git.action.edit'),
            onTap: () =>
                _showEditGitCredDialog(context, a, refresh),
          ),
          const SizedBox(width: 2),
          _rowIconBtn(
            icon: Icons.delete_outline,
            tooltip: l10n(context, 'git.action.remove'),
            danger: true,
            onTap: () async {
              if (a.id == null) return;
              await _gitService.removeAccount(a.id!);
              refresh();
              if (mounted) {
                ui.showAppToast(
                    context, '${l10n(context, 'git.toast.removed')} ${a.username.isEmpty ? a.provider : a.username}',
                    kind: ui.StatusKind.neutral);
              }
            },
          ),
        ],
      ),
    );
  }

  ui.StatusKind _providerPillKind(String provider) {
    switch (provider) {
      case 'GitLab':
        return ui.StatusKind.warning;
      case 'Bitbucket':
        return ui.StatusKind.info;
      case 'Gitea':
        return ui.StatusKind.success;
      case 'Custom':
        return ui.StatusKind.neutral;
      case 'GitHub':
      default:
        return ui.StatusKind.accent;
    }
  }

  String _statusPhrase(GitAccount a, BuildContext ctx) {
    switch (a.status) {
      case ValidationStatus.valid:
        return '${l10n(ctx, 'git.status.valid')}${_agoSuffix(a.validatedAt, ctx)}';
      case ValidationStatus.expired:
        return l10n(ctx, 'git.status.expired');
      case ValidationStatus.unauthorized:
        return l10n(ctx, 'git.status.rejected');
      case ValidationStatus.networkError:
        return l10n(ctx, 'git.status.network_error');
      case ValidationStatus.unknown:
        return l10n(ctx, 'git.status.untested');
    }
  }

  Color _statusPhraseColor(GitAccount a) {
    switch (a.status) {
      case ValidationStatus.valid:
        return _t.success;
      case ValidationStatus.expired:
      case ValidationStatus.unauthorized:
        return _t.danger;
      case ValidationStatus.networkError:
        return _t.warning;
      case ValidationStatus.unknown:
        return _t.textTertiary;
    }
  }

  String _agoSuffix(DateTime? at, BuildContext ctx) {
    if (at == null) return '';
    final delta = DateTime.now().difference(at);
    String tpl;
    int n;
    if (delta.inSeconds < 60) { tpl = l10n(ctx, 'git.time.seconds'); n = delta.inSeconds; }
    else if (delta.inMinutes < 60) { tpl = l10n(ctx, 'git.time.minutes'); n = delta.inMinutes; }
    else if (delta.inHours < 24) { tpl = l10n(ctx, 'git.time.hours'); n = delta.inHours; }
    else { tpl = l10n(ctx, 'git.time.days'); n = delta.inDays; }
    return '（${tpl.replaceAll('{n}', '$n')}）';
  }

  Future<void> _testGitAccount(GitAccount a, VoidCallback refresh) async {
    final updated = await _gitService.validateAccount(a);
    final persisted = await _gitService.updateAccount(updated);
    if (!mounted) return;
    ui.showAppToast(
      context,
      persisted.status == ValidationStatus.valid
          ? '${l10n(context, 'git.toast.token_ok')}（${persisted.username}）'
          : '${l10n(context, 'git.toast.token_status')}：${_statusPhrase(persisted, context)}',
      kind: persisted.status == ValidationStatus.valid
          ? ui.StatusKind.success
          : ui.StatusKind.warning,
    );
    refresh();
  }

  void _showAddGitCredDialog(BuildContext ctx, VoidCallback refresh) {
    showDialog(
      context: ctx,
      builder: (_) => _GitAccountDialog(
        service: _gitService,
        existing: null,
        onSaved: refresh,
      ),
    );
  }

  void _showEditGitCredDialog(
      BuildContext ctx, GitAccount existing, VoidCallback refresh) {
    showDialog(
      context: ctx,
      builder: (_) => _GitAccountDialog(
        service: _gitService,
        existing: existing,
        onSaved: refresh,
      ),
    );
  }

  void _showGitRepoDialog(BuildContext ctx, GitAccount account) {
    showDialog(
      context: ctx,
      builder: (_) => _GitRepoDialog(account: account, db: DbService()),
    );
  }

  /// SQL connection types (`sql_mysql`, `sql_postgres`, `sql_sqlite`) route
  /// to [SqlBrowserScreen] instead of the terminal. The `_terminalKey` is
  /// reused so switching between two SQL hosts forces a clean unmount
  /// (same pattern terminal sessions already rely on).
  Widget _buildSqlBrowserPage() {
    return SqlBrowserScreen(
      key: _terminalKey,
      conn: _activeConnection!,
      onBack: () => setState(() {
        _activeConnection = null;
        _terminalKeyConnId = null;
      }),
    );
  }

  Widget _buildTerminalPage() {
    final conn = _activeConnection!;
    final host = conn['host'] ?? '';
    final port = conn['port'] ?? 22;
    final username = conn['username'] ?? '';
    final type = conn['type'] ?? 'ssh';

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyJ, control: true): () {
          setState(() => _aiPanelOpen = !_aiPanelOpen);
        },
      },
      child: Focus(
        autofocus: false,
        child: _buildTerminalPageBody(conn, host, port, username, type),
      ),
    );
  }

  Widget _buildTerminalPageBody(
    Map<String, dynamic> conn,
    String host,
    dynamic port,
    String username,
    String type,
  ) {
    return Column(
      children: [
        // 頂部工具列
        Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: _t.titleBarBackground,
            border: Border(bottom: BorderSide(color: _borderColor.withOpacity(0.4))),
          ),
          child: Row(
            children: [
              Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() {
                    _activeConnection = null;
                    _terminalKeyConnId = null;
                  }),
                  hoverColor: _isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.04),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _borderColor.withOpacity(0.4)),
                    ),
                    child: Row(children: [
                      Icon(Icons.arrow_back_rounded, size: 14, color: _subtextColor),
                      const SizedBox(width: 5),
                      Text(l10n(context, 'terminal.back'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: _subtextColor)),
                    ]),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Container(width: 1, height: 20, color: _borderColor.withOpacity(0.4)),
              const SizedBox(width: 14),
              // 連線狀態燈
              Container(
                width: 8, height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _t.success,
                ),
              ),              const SizedBox(width: 10),
              Text(
                conn['name'] ?? '',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _textColor, letterSpacing: -0.2),
              ),
              const SizedBox(width: 10),
              Text(
                '$username@$host:$port',
                style: TextStyle(fontSize: 11, color: _subtextColor, fontFamily: 'JetBrains Mono'),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: (type == 'ssh' ? _t.success : _t.warning).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(type.toString().toUpperCase(), style: TextStyle(
                  fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.5,
                  color: type == 'ssh' ? _t.success : _t.warning,
                )),
              ),
            ],
          ),
        ),
        // 終端機 + 浮動工具按鈕
        Expanded(
          child: Stack(children: [
            // 終端機（全螢幕）
            TerminalScreen(
              key: _terminalKey,
              user: widget.user,
              embeddedMode: true,
              autoConnect: type == 'ssh' ? {
                'host': host, 'port': port, 'username': username,
                'password': conn['password'] ?? '',
                'extra_config': conn['extra_config'] ?? '',
                'open_sftp': _openSftpOnConnect,
              } : null,
            ),
            if (type == 'ssh') ...[
              // Git 展開面板（右側中間） + 點外面關閉
              if (_gitPanelExpanded) ...[
                Positioned.fill(
                  child: ModalBarrier(
                    dismissible: true,
                    color: Colors.transparent,
                    onDismiss: () => setState(() => _gitPanelExpanded = false),
                  ),
                ),
                Positioned(
                  right: 16, top: 0, bottom: 0,
                  child: Center(child: _buildGitPanel(conn)),
                ),
              ],
              // 浮動按鈕（右側中間）— Git 面板打開時隱藏，AI input 打開時只隱藏 AI 按鈕
              if (!_gitPanelExpanded)
                Positioned(
                  right: 16, top: 0, bottom: 0,
                  child: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      _floatingFab(Icons.folder_open_outlined, 'SFTP', const Color(0xFF26A69A), () => _openSftpPanel(conn)),
                      const SizedBox(height: 10),
                      _floatingFab(Icons.code_rounded, 'Git 工具', const Color(0xFF9C27B0), () => setState(() => _gitPanelExpanded = true)),
                      if (!_aiPanelOpen) ...[
                        const SizedBox(height: 10),
                        _floatingFab(Icons.psychology_rounded, 'AI 助手', const Color(0xFF42A5F5), () => setState(() => _aiPanelOpen = true)),
                      ],
                    ]),
                  ),
                ),
              // AI dialog — full overlay covering terminal pane (with scrim).
              // See docs/AI_DIALOG_SPEC_V2.md for behaviour (focus trap,
              // answer-first layout, ↑/↓ history, Explain-this-command).
              if (_aiPanelOpen)
                Positioned.fill(
                  child: AiDialog(
                    onDismiss: () => setState(() => _aiPanelOpen = false),
                    onStageCommand: _stageAiCommand,
                    readTerminal: _readTerminalScreen,
                    onOpenSettings: () => setState(() {
                      _aiPanelOpen = false;
                      _selectedIndex = 2;
                      _activeConnection = null;
                    }),
                    activeHost: (conn['host'] ?? conn['name'] ?? '').toString(),
                    shellKind: type == 'ssh' ? 'bash' : null,
                    useEnglish: _language != 'zh_TW',
                  ),
                ),
            ],
          ]),
        ),
      ],
    );
  }

  GlobalKey? get _activeTerminalKey {
    if (_activeSessionId != null) {
      try {
        return _sessions.firstWhere((s) => s.id == _activeSessionId).terminalKey;
      } catch (_) {}
    }
    return _terminalKey; // fallback for SQL/legacy
  }

  String _readTerminalScreen() {
    try {
      final state = _activeTerminalKey?.currentState;
      if (state != null) {
        final s = (state as dynamic).getScreenText();
        if (s is String) return s;
      }
    } catch (_) {}
    return '';
  }

  void _stageAiCommand(String command, {bool execute = true}) {
    try {
      final state = _activeTerminalKey?.currentState;
      if (state != null) {
        (state as dynamic).sendCommand(command, execute: execute);
      }
    } catch (e) {
      debugPrint('[AI] stage command failed: $e');
    }
  }

  // ── Session tab state ─────────────────────────────────────────────
  final List<_SessionTab> _sessions = [];
  String? _activeSessionId; // null = home tab

  void _closeSessionTab(String tabId) {
    setState(() {
      _sessions.removeWhere((s) => s.id == tabId);
      if (_activeSessionId == tabId) {
        _activeSessionId = _sessions.isNotEmpty ? _sessions.last.id : null;
      }
    });
  }

  bool _gitPanelExpanded = false;
  bool _aiPanelOpen = false;
  bool _aiProcessing = false;
  bool _openSftpOnConnect = false;
  String _sftpLocalPath = '';
  String _sqlitePath = '';
  final _aiInputController = TextEditingController();

  // SFTP 面板狀態
  bool _sftpPanelOpen = false;
  Map<String, dynamic>? _sftpConn;
  SSHClient? _sftpClient;
  SftpClient? _sftpSftp;
  String _sftpCurrentPath = '/';
  List<Map<String, dynamic>> _sftpFiles = [];
  bool _sftpLoading = false;
  String? _sftpError;
  String? _sftpSelected;
  final _sftpPathCtrl = TextEditingController();

  Widget _floatingFab(IconData icon, String tooltip, Color color, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      preferBelow: false,
      child: _FlatFab(icon: icon, onTap: onTap),
    );
  }

  /// Floating in-terminal Git panel. Redesigned per
  /// `docs/GIT_HELPER_SPEC.md` §5.1: card-less register, no colored
  /// icons, shows the selected account and a card-less action list.
  /// Token is piped through SSH just-in-time by the existing
  /// `_execGitCommand` path below; this panel is the selector UI.
  Widget _buildGitPanel(Map<String, dynamic> conn) {
    return Material(
      color: Colors.transparent,
      child: Container(
        width: 240,
        decoration: BoxDecoration(
          color: _t.surfaceElevated,
          borderRadius: BorderRadius.circular(ui.AppTheme.radiusLg),
          border: Border.all(color: _t.border),
        ),
        child: FutureBuilder<List<GitAccount>>(
          future: _gitService.listAccounts(),
          builder: (context, snapshot) {
            final accounts = snapshot.data ?? const <GitAccount>[];
            final selected = _selectedGitAccountFor(accounts);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Account selector header
                Padding(
                  padding:
                      const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n(context, 'git.account'), style: _t.eyebrow()),
                      const SizedBox(height: 8),
                      _GitAccountSelector(
                        accounts: accounts,
                        selected: selected,
                        onChange: (a) =>
                            setState(() => _activeGitAccountId = a?.id),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        selected == null
                            ? l10n(context, 'git.no_token_hint')
                            : l10n(context, 'git.account_hint'),
                        style: _t.caption(color: _t.textSecondary),
                      ),
                    ],
                  ),
                ),
                Container(height: 1, color: _t.borderSubtle),
                // Actions
                Padding(
                  padding:
                      const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child:
                      Text(l10n(context, 'git.actions'), style: _t.eyebrow()),
                ),
                _gitPanelAction(Icons.download_rounded, l10n(context, 'git.action.clone'),
                    () => _execGitCommand(conn, 'clone')),
                _gitPanelAction(Icons.sync_rounded, l10n(context, 'git.action.pull'),
                    () => _execGitCommand(conn, 'pull')),
                _gitPanelAction(Icons.upload_rounded, l10n(context, 'git.action.push'),
                    () => _execGitCommand(conn, 'push')),
                _gitPanelAction(Icons.check_circle_outline, l10n(context, 'git.action.status'),
                    () => _execGitCommand(conn, 'status')),
                _gitPanelAction(Icons.history_rounded, l10n(context, 'git.action.log'),
                    () => _execGitCommand(conn, 'log')),
                _gitPanelAction(Icons.commit_rounded, l10n(context, 'git.action.commit'),
                    () => _execGitCommand(conn, 'commit')),
                _gitPanelAction(Icons.difference_rounded, l10n(context, 'git.action.diff'),
                    () => _execGitCommand(conn, 'diff')),
                _gitPanelAction(Icons.account_tree_rounded, l10n(context, 'git.action.branches'),
                    () => _execGitCommand(conn, 'branch')),
                Container(height: 1, color: _t.borderSubtle),
                Padding(
                  padding:
                      const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  child: Text(
                    l10n(context, 'git.token_note'),
                    style:
                        _t.caption(color: _t.textTertiary),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Pick the account that best matches the current SSH conn. Falls
  /// back to explicit `_activeGitAccountId` selection, then first
  /// account, then null.
  GitAccount? _selectedGitAccountFor(List<GitAccount> accounts) {
    if (accounts.isEmpty) return null;
    final overrideId = _activeGitAccountId;
    if (overrideId != null) {
      for (final a in accounts) {
        if (a.id == overrideId) return a;
      }
    }
    return accounts.first;
  }

  /// id of the account the user explicitly picked in the floating Git
  /// panel; null means "auto-pick the first one". Cleared when the
  /// session ends.
  int? _activeGitAccountId;

  String _aiSelectedModel = '';

  void _showAiApprovalDialog(String command, String reasoning, VoidCallback onApproved) {
    showDialog(
      context: context,
      builder: (ctx) {
        final t = ui.AppTheme.of(ctx);
        return ui.AppDialog(
          title: 'AI 安全性審核',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('AI 偵測到終端機錯誤，並建議執行以下操作以修復問題：', style: t.body()),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: t.surfaceSunken,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: t.accent.withOpacity(0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('建議執行命令：', style: t.mono(size: 10, color: t.accent)),
                    const SizedBox(height: 4),
                    Text(command, style: t.mono(size: 13, weight: FontWeight.w700)),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text('原因：$reasoning', style: t.caption()),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ui.AppButton(
                    label: '拒絕執行',
                    onPressed: () => Navigator.pop(ctx),
                  ),
                  const SizedBox(width: 12),
                  ui.AppButton.primary(
                    label: '核准並執行',
                    icon: Icons.gavel_rounded,
                    onPressed: () {
                      Navigator.pop(ctx);
                      onApproved();
                      _showAiResult('指令執行中', '已將命令傳送至終端機：$command');
                    },
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAiInput() {
    final apiKeyService = ApiKeyService();
    if (_aiSelectedModel.isEmpty) _aiSelectedModel = apiKeyService.modelName;
    return Material(
      color: Colors.transparent,
      child: Container(
          width: 500,
          height: 54,
          decoration: BoxDecoration(
            color: (_isDark ? const Color(0xFF1E1E1E) : Colors.white).withOpacity(0.97),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: _aiProcessing ? _t.info.withOpacity(0.4) : _t.info.withOpacity(0.12)),
          ),
          child: Row(children: [
            // Loading / icon
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: _aiProcessing
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF42A5F5)))
                : const Icon(Icons.auto_fix_high_rounded, size: 18, color: Color(0xFF42A5F5)),
            ),
            // Input
            Expanded(child: TextField(
              controller: _aiInputController,
              enabled: !_aiProcessing,
              style: TextStyle(fontSize: 14, color: _textColor),
              decoration: InputDecoration(
                hintText: _aiProcessing ? 'AI 處理中...' : '輸入指令讓 AI 幫你操作...',
                hintStyle: TextStyle(fontSize: 13, color: _subtextColor),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onSubmitted: (_) => _submitAi(),
            )),
            // 關閉
            if (!_aiProcessing)
              IconButton(icon: Icon(Icons.close_rounded, size: 15, color: _subtextColor),
                onPressed: () => setState(() => _aiPanelOpen = false), splashRadius: 14),
            // 送出
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Material(
                color: _aiProcessing ? _t.textTertiary : _t.info,
                borderRadius: BorderRadius.circular(18),
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: _aiProcessing ? null : _submitAi,
                  child: Padding(padding: const EdgeInsets.all(7),
                    child: Icon(_aiProcessing ? Icons.hourglass_top_rounded : Icons.arrow_upward_rounded, size: 16, color: Colors.white)),
                ),
              ),
            ),
          ]),
        ),
    );
  }

  void _submitAi() async {
    final prompt = _aiInputController.text.trim();
    if (prompt.isEmpty) return;
    _aiInputController.clear();
    setState(() => _aiProcessing = true);
    await _aiFixTerminal(prompt);
    if (mounted) setState(() => _aiProcessing = false);
  }

  /// Flat action row for the in-terminal Git panel — no colored icon,
  /// no rounded pill, matches the card-less register aesthetic.
  Widget _gitPanelAction(IconData icon, String label, VoidCallback onTap) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          onTap();
          setState(() => _gitPanelExpanded = false);
        },
        hoverColor: _t.rowHover,
        child: Padding(
          padding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            Icon(icon, size: 14, color: _t.textTertiary),
            const SizedBox(width: 12),
            Text(
              label,
              style: _t.body(size: 13, weight: FontWeight.w500),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _aiFixTerminal(String userPrompt) async {
    try {
      // 讀取終端畫面文字給 AI 分析
      String screenText = '';
      try {
        final state = _terminalKey.currentState;
        if (state != null) {
          screenText = (state as dynamic).getScreenText() ?? '';
        }
      } catch (_) {}

      final lines = screenText.split('\n');
      final recentLines = lines.length > 50 ? lines.sublist(lines.length - 50).join('\n') : screenText;

      final aiService = AIService();
      final prompt = '你是一個 Linux 終端機助手。使用者的需求：「$userPrompt」\n\n'
          '終端機畫面最近的輸出：\n```\n$recentLines\n```\n\n'
          '請直接回覆可以執行的 shell 指令。規則：\n'
          '1. 只回傳指令本身，不要解釋\n'
          '2. 多個指令用 && 串接\n'
          '3. 不要用 ``` 包裝\n'
          '4. 如果是查詢類的需求也回傳對應指令';
      final result = await aiService.parseCommand(prompt);

      // 嘗試從 command 或 message 取得可執行指令
      String cmd = result.command ?? '';
      if (cmd.isEmpty && result.message != null) {
        // 嘗試從 message 提取指令（去掉解釋文字）
        cmd = result.message!.trim();
        // 移除 markdown code block
        final m = RegExp(r'```(?:bash|sh|shell)?\n?(.*?)\n?```', dotAll: true).firstMatch(cmd);
        if (m != null) cmd = m.group(1)?.trim() ?? '';
      }
      cmd = cmd.replaceAll('```', '').replaceAll('bash\n', '').trim();
      // 多行轉 &&
      if (cmd.contains('\n')) cmd = cmd.split('\n').where((l) => l.trim().isNotEmpty && !l.startsWith('#')).join(' && ');

      if (cmd.isNotEmpty) {
        _sendCommandToTerminal(cmd);

        // 等 2 秒讀取執行結果
        await Future.delayed(const Duration(seconds: 2));
        String afterText = '';
        try {
          final state = _terminalKey.currentState;
          if (state != null) afterText = (state as dynamic).getScreenText() ?? '';
        } catch (_) {}

        // 取最後 10 行判斷有沒有錯誤
        final afterLines = afterText.split('\n');
        final lastLines = afterLines.length > 10 ? afterLines.sublist(afterLines.length - 10).join('\n') : afterText;
        final hasError = RegExp(r'error|Error|ERROR|No such file|not found|Permission denied|command not found|failed|FAILED|fatal', caseSensitive: false).hasMatch(lastLines);

        if (hasError) {
          // 失敗 — 自動 back off，讓 AI 分析錯誤並重試
          _showAiResult('指令失敗，AI 正在修正...', cmd);
          final fixPrompt = '剛才執行的指令失敗了。\n\n'
              '執行的指令：$cmd\n\n'
              '終端輸出（最後 10 行）：\n```\n$lastLines\n```\n\n'
              '請分析錯誤原因，給出修正後的指令。只回傳指令，不要解釋。';
          final fixResult = await aiService.parseCommand(fixPrompt);
          String fixCmd = fixResult.command ?? fixResult.message ?? '';
          fixCmd = fixCmd.replaceAll('```', '').replaceAll('bash\n', '').trim();
          if (fixCmd.contains('\n')) fixCmd = fixCmd.split('\n').where((l) => l.trim().isNotEmpty && !l.startsWith('#')).join(' && ');
          if (fixCmd.isNotEmpty) {
            _sendCommandToTerminal(fixCmd);
            _showAiResult('AI 已修正並重試', fixCmd);
          } else {
            _showAiResult('AI 無法修正', lastLines);
          }
        } else {
          _showAiResult('執行成功', cmd);
        }
      } else {
        _showAiResult('AI 回覆', result.message ?? '無回應');
      }
    } catch (e) {
      _showAiResult('AI 錯誤', e.toString());
    }
  }

  void _showAiResult(String title, String detail) {
    final overlay = Overlay.of(context);
    final dark = _isDark;
    late OverlayEntry entry;
    entry = OverlayEntry(builder: (_) {
      return Positioned(
        top: 16, right: 16,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: const Duration(milliseconds: 250),
          builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(20 * (1 - v), 0), child: child)),
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: 300,
              constraints: const BoxConstraints(maxHeight: 160),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _t.accentSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _t.success.withOpacity(0.3)),
              ),              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Icon(Icons.check_circle_rounded, size: 15, color: _t.success),
                  const SizedBox(width: 6),
                  Expanded(child: Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: _t.textPrimary))),
                  // 複製按鈕
                  InkWell(
                    onTap: () { Clipboard.setData(ClipboardData(text: detail)); },
                    child: Icon(Icons.copy_rounded, size: 14, color: _t.success),
                  ),
                  const SizedBox(width: 6),
                  InkWell(onTap: () => entry.remove(),
                    child: Icon(Icons.close_rounded, size: 14, color: _t.success)),
                ]),
                const SizedBox(height: 6),
                Flexible(child: SingleChildScrollView(
                  child: SelectableText(detail, style: TextStyle(fontSize: 13, color: _t.textSecondary, fontFamily: 'Fira Code')),
                )),
              ]),
            ),
          ),
        ),
      );
    });
    overlay.insert(entry);
    Future.delayed(const Duration(seconds: 10), () { try { entry.remove(); } catch (_) {} });
  }

  Future<void> _execGitCommand(Map<String, dynamic> conn, String action) async {
    // TODO(git-helper): replace raw DB read with
    //   `GitAccountService.resolveTokenForHost(host)` once we know the
    //   target remote URL. See docs/GIT_HELPER_SPEC.md §5.2.
    // TODO(git-helper): redact the token substring from the terminal
    //   scroll-back after the remote echoes the command back (§5.4).
    // TODO(git-helper): render the "TOKEN INJECTED → host" pill in the
    //   terminal header (§5.5) for 3 s around the injected command.
    final db = DbService();
    final creds = await db.getGitCredentials();
    String token = '';
    String gitUsername = '';
    if (creds.isNotEmpty) {
      // Prefer the account the user picked in the floating panel.
      Map<String, dynamic>? picked;
      if (_activeGitAccountId != null) {
        for (final c in creds) {
          if (c['id'] == _activeGitAccountId) {
            picked = c;
            break;
          }
        }
      }
      picked ??= creds.first;
      token = picked['token'] ?? '';
      gitUsername = picked['username'] ?? '';
    }

    String command;
    switch (action) {
      case 'clone':
        if (!mounted) return;
        // 從 DB 讀取所有已儲存的 repo
        final allRepos = await db.getGitRepos();
        if (!mounted) return;
        if (allRepos.isEmpty) {
          _showAiResult('沒有 Repo', '請先到 GitHub 頁面新增帳號並載入 Repo 列表');
          return;
        }
        fluent.showDialog(context: context, builder: (c) {
          return fluent.ContentDialog(
            constraints: const BoxConstraints(maxWidth: 380),
            title: Row(children: [
              Icon(Icons.download_rounded, size: 16, color: _t.info),
              const SizedBox(width: 8),
              const Text('Git Clone', style: TextStyle(fontSize: 14)),
            ]),
            content: SizedBox(
              height: 300,
              child: ListView.builder(
                itemCount: allRepos.length,
                itemBuilder: (_, i) {
                  final repo = allRepos[i];
                  return Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        Navigator.pop(c);
                        String cloneUrl = repo['url'] ?? '';
                        if (token.isNotEmpty && cloneUrl.startsWith('https://')) {
                          final uri = Uri.parse(cloneUrl);
                          cloneUrl = 'https://$gitUsername:$token@${uri.host}${uri.path}';
                        }
                        _sendCommandToTerminal('git clone $cloneUrl');
                        setState(() => _gitPanelExpanded = false);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        child: Row(children: [
                          Icon(Icons.folder_rounded, size: 15, color: _t.info),
                          const SizedBox(width: 10),
                          Expanded(child: Text(repo['name'] ?? '', style: TextStyle(fontSize: 12, color: _textColor), overflow: TextOverflow.ellipsis)),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
            actions: [
              fluent.Button(child: const Text('取消'), onPressed: () => Navigator.pop(c)),
            ],
          );
        });
        return;
      case 'pull':
        command = 'git pull';
        break;
      case 'push':
        command = 'git push';
        break;
      case 'status':
        command = 'git status';
        break;
      case 'log':
        command = 'git log --oneline -20';
        break;
      case 'commit':
        if (!mounted) return;
        String msg = '';
        fluent.showDialog(context: context, builder: (c) {
          return fluent.ContentDialog(
            title: const Text('Git Commit'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Commit Message', style: TextStyle(fontSize: 12, color: _subtextColor)),
              const SizedBox(height: 8),
              fluent.TextBox(placeholder: 'feat: ...', onChanged: (v) => msg = v),
            ]),
            actions: [
              fluent.Button(child: const Text('取消'), onPressed: () => Navigator.pop(c)),
              fluent.FilledButton(child: const Text('Commit'), onPressed: () {
                Navigator.pop(c);
                if (msg.isNotEmpty) _sendCommandToTerminal('git add -A && git commit -m "$msg"');
              }),
            ],
          );
        });
        return;
      case 'diff':
        command = 'git diff';
        break;
      case 'branch':
        command = 'git branch -a';
        break;
      default:
        return;
    }
    _sendCommandToTerminal(command);
  }

  void _sendCommandToTerminal(String command) {
    try {
      final state = _activeTerminalKey?.currentState;
      if (state != null) {
        (state as dynamic).sendCommand(command);
      }
    } catch (e) {
      debugPrint('[Git Tool] Failed to send command: $e');
    }
  }

  // NOTE: `_showEditGitCredDialog` now lives above (next to the add
  // dialog) and is implemented by `_GitAccountDialog`.

  void _editSSHKey(BuildContext ctx, DbService db, Map<String, dynamic> key, VoidCallback refresh) {
    showDialog(
      context: ctx,
      builder: (_) => _SSHKeyDialog(db: db, existing: key, onSaved: refresh),
    );
  }

  Future<void> _ensureDefaultConnection(DbService db) async {
    final conns = await db.getConnections();
    if (conns.isEmpty) {
      await db.insertConnection({
        'name': 'Localhost',
        'type': 'ssh',
        'host': '127.0.0.1',
        'port': 22,
        'username': Platform.environment['USERNAME'] ?? Platform.environment['USER'] ?? 'user',
        'password': '',
      });
    }
  }

  Widget _buildAISettingsPage() {
    final apiKeyService = ApiKeyService();
    return StatefulBuilder(builder: (context, setLocalState) {
      final isOllama =
          apiKeyService.currentProvider == AIProvider.ollama;
      final providerOptions = AIProvider.values
          .map((p) => (p, ApiKeyService.providerDisplayName(p)))
          .toList();

      return Padding(
        padding: const EdgeInsets.fromLTRB(32, 28, 32, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _airyHeader(
              title: l10n(context, 'ai.settings.title'),
              subtitle: l10n(context, 'ai.settings.subtitle'),
            ),
            const SizedBox(height: 28),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _eyebrowSection(l10n(context, 'ai.section.provider')),
                    _twoColRow(
                      l10n(context, 'ai.engine.label'),
                      l10n(context, 'ai.engine.description'),
                      ui.Segmented<AIProvider>(
                        options: providerOptions
                            .map((o) => o.$1)
                            .toList(),
                        labels: providerOptions
                            .map((o) => o.$2)
                            .toList(),
                        value: apiKeyService.currentProvider,
                        onChange: (v) async {
                          await apiKeyService.setProvider(v);
                          setLocalState(() {});
                          _showSaved();
                        },
                      ),
                    ),
                    const SizedBox(height: 32),

                    // Auth method + key (non-Ollama)
                    if (!isOllama) ...[
                      _eyebrowSection(l10n(context, 'ai.section.credentials')),
                      _twoColRow(
                        l10n(context, 'ai.auth.label'),
                        l10n(context, 'ai.auth.description'),
                        ui.Segmented<AuthMethod>(
                          options: AuthMethod.values,
                          labels: AuthMethod.values
                              .map((m) => ApiKeyService
                                  .authMethodDisplayName(m))
                              .toList(),
                          value: apiKeyService.authMethod,
                          onChange: (m) async {
                            await apiKeyService.setAuthMethod(m);
                            setLocalState(() {});
                            _showSaved();
                          },
                        ),
                      ),
                      const SizedBox(height: 16),
                      _twoColRow(
                        apiKeyService.authMethod == AuthMethod.apiKey
                            ? l10n(context, 'ai.api_key.label')
                            : l10n(context, 'ai.setup_token.label'),
                        apiKeyService.authMethod == AuthMethod.apiKey
                            ? l10n(context, 'ai.api_key.description')
                            : l10n(context, 'ai.setup_token.description'),
                        fluent.TextBox(
                          placeholder: apiKeyService.authMethod == AuthMethod.apiKey
                              ? _getApiKeyHint(apiKeyService.currentProvider)
                              : 'sk-ant-oat-...',
                          obscureText: true,
                          controller: TextEditingController(text: apiKeyService.activeApiKey ?? ''),
                          onChanged: (v) {
                            _debouncedSave(() async {
                              if (apiKeyService.authMethod == AuthMethod.apiKey) {
                                await apiKeyService.setApiKey(apiKeyService.currentProvider, v);
                              } else {
                                await apiKeyService.setSetupToken(apiKeyService.currentProvider, v);
                              }
                              setLocalState(() {});
                            });
                          },
                        ),
                      ),
                      if (apiKeyService.authMethod == AuthMethod.setupToken) ...[
                        const SizedBox(height: 16),
                        _twoColRow(
                          l10n(context, 'ai.proxy_url.label'),
                          l10n(context, 'ai.proxy_url.description'),
                          fluent.TextBox(
                            placeholder: 'http://localhost:3456',
                            controller: TextEditingController(
                                text: apiKeyService.anthropicBaseUrl.isEmpty
                                    ? 'http://localhost:3456'
                                    : apiKeyService.anthropicBaseUrl),
                            onChanged: (v) {
                              _debouncedSave(() => apiKeyService.setAnthropicBaseUrl(v));
                            },
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(children: [
                          Expanded(
                            child: ui.AppButton(
                              label: l10n(context, 'ai.install_proxy.button'),
                              icon: Icons.download_rounded,
                              expand: true,
                              onPressed: () async {
                                try {
                                  await Process.run(
                                      'npm',
                                      [
                                        'install',
                                        '-g',
                                        'claude-max-api-proxy'
                                      ],
                                      runInShell: true);
                                  _showSaved();
                                } catch (e) {
                                  _showAiResult(
                                      l10n(context, 'ai.install_proxy.error'), '$e');
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ui.AppButton.primary(
                              label: l10n(context, 'ai.start_proxy.button'),
                              icon: Icons.play_arrow_rounded,
                              expand: true,
                              onPressed: () async {
                                try {
                                  Process.start(
                                      'claude-max-api', [],
                                      runInShell: true);
                                  _showAiResult(l10n(context, 'ai.start_proxy.toast'),
                                      'http://localhost:3456');
                                } catch (e) {
                                  _showAiResult(
                                      l10n(context, 'ai.start_proxy.error'), '$e');
                                }
                              },
                            ),
                          ),
                        ]),
                      ],
                      const SizedBox(height: 32),
                    ],

                    // Ollama config
                    if (isOllama) ...[
                      _eyebrowSection(l10n(context, 'ai.section.credentials')),
                      ui.AppTextField(
                        label: l10n(context, 'ai.ollama.endpoint'),
                        hint: 'http://localhost:11434',
                        helper: l10n(context, 'ai.ollama.endpoint.helper'),
                        mono: true,
                        prefixIcon: Icons.dns_outlined,
                        controller: TextEditingController(
                            text: apiKeyService.ollamaUrl),
                        onChanged: (v) {
                          _debouncedSave(() =>
                              apiKeyService.setOllamaUrl(v));
                        },
                      ),
                      const SizedBox(height: 16),
                      ui.AppTextField(
                        label: l10n(context, 'ai.ollama.cloud_key'),
                        hint: l10n(context, 'ai.ollama.cloud_key.hint'),
                        mono: true,
                        obscure: true,
                        prefixIcon: Icons.key_outlined,
                        controller: TextEditingController(
                            text: apiKeyService.ollamaApiKey ??
                                ''),
                        onChanged: (v) {
                          _debouncedSave(() =>
                              apiKeyService.setOllamaApiKey(v));
                        },
                      ),
                      const SizedBox(height: 32),
                    ],

                    // Model section
                    _eyebrowSection(l10n(context, 'ai.section.model')),
                    FutureBuilder<List<String>>(
                      future: isOllama
                          ? apiKeyService.getOllamaModels()
                          : Future.value(apiKeyService
                              .getAvailableModels()),
                      builder: (context, snap) {
                        final models = snap.data ??
                            apiKeyService.getAvailableModels();
                        if (models.isEmpty) {
                          return Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Text(l10n(context, 'ai.model.label'), style: _t.label()),
                              const SizedBox(height: 8),
                              Container(
                                height: 34,
                                padding: const EdgeInsets
                                    .symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  color: _t.surface,
                                  borderRadius:
                                      BorderRadius.circular(
                                          ui.AppTheme.radiusMd),
                                  border: Border.all(
                                      color: _t.border),
                                ),
                                alignment:
                                    Alignment.centerLeft,
                                child: Text(l10n(context, 'ai.model.none'),
                                    style: _t.body(
                                        size: 13,
                                        color: _t.textTertiary)),
                              ),
                            ],
                          );
                        }
                        final current =
                            models.contains(apiKeyService.modelName)
                                ? apiKeyService.modelName
                                : models.first;
                        return _AppDropdown<String>(
                          label: l10n(context, 'ai.model.label'),
                          prefixIcon: Icons.auto_awesome_outlined,
                          mono: true,
                          value: current,
                          items:
                              models.map((m) => (m, m)).toList(),
                          onChanged: (v) async {
                            await apiKeyService.setModelName(v);
                            setLocalState(() {});
                            _showSaved();
                          },
                        );
                      },
                    ),

                    const SizedBox(height: 16),
                    ui.StatusPill(
                      label: apiKeyService.hasApiKey
                          ? l10n(context, 'ai.status.ready')
                          : l10n(context, 'ai.status.not_configured'),
                      kind: apiKeyService.hasApiKey
                          ? ui.StatusKind.success
                          : ui.StatusKind.warning,
                      icon: apiKeyService.hasApiKey
                          ? Icons.check_circle_outline
                          : Icons.warning_amber_outlined,
                    ),

                    const SizedBox(height: 32),

                    // Card-less agent permissions register
                    _eyebrowSection(l10n(context, 'ai.section.permissions')),
                    FutureBuilder<Map<String, bool>>(
                      future: _loadAiPermissions(),
                      builder: (context, snap) {
                        final perms = snap.data ?? {
                          'run_commands': true,
                          'read_files': true,
                          'modify_files': true,
                          'require_confirm': true,
                        };
                        return Column(children: [
                          _CardlessRow(
                            child: _twoColRow(
                              l10n(context, 'ai.perm.run_commands'),
                              l10n(context, 'ai.perm.run_commands.desc'),
                              ui.AppSwitch(
                                value: perms['run_commands'] ?? true,
                                onChanged: (v) async {
                                  await _saveAiPermission('run_commands', v);
                                  setLocalState(() {});
                                  _showSaved();
                                },
                              ),
                            ),
                          ),
                          Container(height: 1, color: _t.borderSubtle),
                          _CardlessRow(
                            child: _twoColRow(
                              l10n(context, 'ai.perm.read_files'),
                              l10n(context, 'ai.perm.read_files.desc'),
                              ui.AppSwitch(
                                value: perms['read_files'] ?? true,
                                onChanged: (v) async {
                                  await _saveAiPermission('read_files', v);
                                  setLocalState(() {});
                                  _showSaved();
                                },
                              ),
                            ),
                          ),
                          Container(height: 1, color: _t.borderSubtle),
                          _CardlessRow(
                            child: _twoColRow(
                              l10n(context, 'ai.perm.modify_files'),
                              l10n(context, 'ai.perm.modify_files.desc'),
                              ui.AppSwitch(
                                value: perms['modify_files'] ?? true,
                                onChanged: (v) async {
                                  await _saveAiPermission('modify_files', v);
                                  setLocalState(() {});
                                  _showSaved();
                                },
                              ),
                            ),
                          ),
                          Container(height: 1, color: _t.borderSubtle),
                          _CardlessRow(
                            child: _twoColRow(
                              l10n(context, 'ai.perm.require_confirm'),
                              l10n(context, 'ai.perm.require_confirm.desc'),
                              ui.AppSwitch(
                                value: perms['require_confirm'] ?? true,
                                onChanged: (v) async {
                                  await _saveAiPermission('require_confirm', v);
                                  setLocalState(() {});
                                  _showSaved();
                                },
                              ),
                            ),
                          ),
                        ]);
                      },
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  /// Two-column card-less row body: label + caption on left, control on
  /// right at fixed 320 px max width. Per VISUAL_DIRECTIVE §5 AI page rule.
  Widget _twoColRow(String label, String description, Widget control) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: _t.label(size: 13, weight: FontWeight.w500)),
              const SizedBox(height: 4),
              Text(description, style: _t.caption()),
            ],
          ),
        ),
        const SizedBox(width: 16),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: control,
        ),
      ],
    );
  }

  Widget _buildThemeSettingsPage() {
    return StatefulBuilder(builder: (context, setLocalState) {
      const themePalette = <String, (Color, Color)>{
        // ── Light ──
        'Classic Light':    (Color(0xFFF6F1E3), Color(0xFF2A2A2A)),
        'Solarized Light':  (Color(0xFFFDF6E3), Color(0xFF657B83)),
        'Gruvbox Light':    (Color(0xFFFBF1C7), Color(0xFF3C3836)),
        'Catppuccin Latte': (Color(0xFFEFF1F5), Color(0xFF4C4F69)),
        // ── Dark ──
        'Dracula':          (Color(0xFF282A36), Color(0xFFF8F8F2)),
        'Nord':             (Color(0xFF2E3440), Color(0xFFD8DEE9)),
        'One Dark':         (Color(0xFF282C34), Color(0xFFABB2BF)),
        'Tokyo Night':      (Color(0xFF1A1B26), Color(0xFFA9B1D6)),
        'GitHub Dark':      (Color(0xFF0D1117), Color(0xFFC9D1D9)),
        'Monokai Pro':      (Color(0xFF272822), Color(0xFFF8F8F2)),
        'Catppuccin Mocha': (Color(0xFF1E1E2E), Color(0xFFCDD6F4)),
        'Solarized Dark':   (Color(0xFF002B36), Color(0xFF839496)),
        'Gruvbox Dark':     (Color(0xFF282828), Color(0xFFEBDBB2)),
        'Ayu Dark':         (Color(0xFF0A0E14), Color(0xFFB3B1AD)),
        'Material Dark':    (Color(0xFF263238), Color(0xFFEEFFFF)),
        'Night Owl':        (Color(0xFF011627), Color(0xFFD6DEEB)),
        'Everforest':       (Color(0xFF2D353B), Color(0xFFD3C6AA)),
        'Palenight':        (Color(0xFF292D3E), Color(0xFFA6ACCD)),
        'Rosé Pine':        (Color(0xFF191724), Color(0xFFE0DEF4)),
        'Kanagawa':         (Color(0xFF1F1F28), Color(0xFFDCD7BA)),
        'Iceberg':          (Color(0xFF161821), Color(0xFFD2D4DE)),
        'Poimandres':       (Color(0xFF1B1E28), Color(0xFFA6ACCD)),
        'Horizon':          (Color(0xFF1C1E26), Color(0xFFE9E9F4)),
        'Cyberpunk':        (Color(0xFF0A0A0A), Color(0xFF00FF9F)),
        'VGA':              (Color(0xFF000000), Color(0xFFAAAAAA)),
      };
      const fontFamilies = [
        'Fira Code', 'JetBrains Mono', 'Consolas', 'Courier New',
        'Cascadia Code', 'Source Code Pro', 'Ubuntu Mono',
        'Inconsolata', 'Hack', 'IBM Plex Mono', 'Roboto Mono',
        'Space Mono', 'Anonymous Pro', 'Droid Sans Mono', 'Menlo',
        'Monaco', 'Lucida Console', 'DejaVu Sans Mono',
      ];
      const shellOptions = [
        'powershell.exe', 'cmd.exe', 'wsl.exe',
        'bash.exe', 'sh.exe', 'zsh.exe',
      ];

      return Padding(
        padding: const EdgeInsets.fromLTRB(32, 28, 32, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _airyHeader(
              title: l10n(context, 'settings.theme.title'),
              subtitle: l10n(context, 'settings.theme.subtitle'),
            ),
            const SizedBox(height: 28),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Typography ──────────────────────────
                    _eyebrowSection(l10n(context, 'settings.section.typography')),
                    Row(children: [
                      Expanded(
                          child: Text(l10n(context, 'settings.font_size'),
                              style: _t.label(size: 13))),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: _t.surfaceSunken,
                          borderRadius:
                              BorderRadius.circular(
                                  ui.AppTheme.radiusSm),
                          border:
                              Border.all(color: _t.border),
                        ),
                        child: Text(
                          '${_fontSize.toInt()} px',
                          style: _t.mono(
                              size: 11,
                              weight: FontWeight.w600,
                              color: _t.textSecondary),
                        ),
                      ),
                    ]),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: _t.accent,
                        inactiveTrackColor: _t.border,
                        thumbColor: _t.accent,
                        trackHeight: 2,
                        overlayShape:
                            SliderComponentShape.noOverlay,
                        thumbShape:
                            const RoundSliderThumbShape(
                                enabledThumbRadius: 7,
                                elevation: 0),
                      ),
                      child: Slider(
                        value: _fontSize,
                        min: 10,
                        max: 24,
                        onChanged: (v) {
                          setLocalState(() => _fontSize = v);
                          _debouncedSave(() => _saveSetting(
                              'font_size',
                              v.toStringAsFixed(0)));
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    _AppDropdown<String>(
                      label: l10n(context, 'settings.font_family'),
                      prefixIcon: Icons.text_fields_rounded,
                      value: fontFamilies
                              .contains(_fontFamily)
                          ? _fontFamily
                          : fontFamilies.first,
                      items: fontFamilies
                          .map((f) => (f, f))
                          .toList(),
                      onChanged: (v) {
                        setLocalState(() => _fontFamily = v);
                        _saveSetting('font_family', v);
                      },
                    ),
                    const SizedBox(height: 32),

                    // ── Terminal theme ──────────────────────
                    _eyebrowSection(
                        '${l10n(context, 'settings.section.terminal_theme')} · ${themePalette.length}'),
                    LayoutBuilder(builder: (context, c) {
                      const minCardW = 150.0;
                      const spacing = 12.0;
                      final cols = ((c.maxWidth + spacing) /
                              (minCardW + spacing))
                          .floor()
                          .clamp(2, 6);
                      final cardW = (c.maxWidth -
                              spacing * (cols - 1)) /
                          cols;
                      return Wrap(
                        spacing: spacing,
                        runSpacing: spacing,
                        children: themePalette.entries
                            .map((e) => _themePreview(
                                  e.key,
                                  e.value.$1,
                                  e.value.$2,
                                  width: cardW,
                                ))
                            .toList(),
                      );
                    }),

                    const SizedBox(height: 32),

                    // ── Shell ───────────────────────────────
                    _eyebrowSection(l10n(context, 'settings.section.shell')),
                    _AppDropdown<String>(
                      label: l10n(context, 'settings.default_shell'),
                      prefixIcon: Icons.terminal_rounded,
                      mono: true,
                      value: shellOptions.contains(_shellPath)
                          ? _shellPath
                          : shellOptions.first,
                      items: shellOptions
                          .map((s) => (s, s))
                          .toList(),
                      onChanged: (v) {
                        setState(() => _shellPath = v);
                        _saveSetting('shell_path', v);
                      },
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildAppSettingsPage() {
    final securityService = SecurityService();
    return StatefulBuilder(builder: (context, setLocal) {
      return FutureBuilder<List<bool>>(
        future: Future.wait([
          securityService.isSecurityEnabled(),
          securityService.isBiometricEnabled(),
        ]),
        builder: (context, snap) {
          final pinEnabled = snap.data?[0] ?? false;
          final bioEnabled = snap.data?[1] ?? false;
          final isDark = _isDark;
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n(context, 'app.settings.title'),
                    style: _t.heading(size: 22, weight: FontWeight.w700)
                        .copyWith(letterSpacing: -0.02 * 22)),
                const SizedBox(height: 2),
                Text(
                  l10n(context, 'app.settings.subtitle'),
                  style: _t.body(size: 13, color: _t.textSecondary),
                ),

                // ── Appearance ────────────────────────────────
                _settingsGroupLabel('Appearance'),
                _settingsGroup([
                  _settingsRowTile(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF8a8f99), Color(0xFF5c6270)],
                    ),
                    icon: Icons.palette_outlined,
                    title: l10n(context, 'settings.theme.label'),
                    description: l10n(context, 'settings.theme.description'),
                    control: _SettingsSeg(
                      labels: const ['Light', 'Dark'],
                      selected: isDark ? 1 : 0,
                      onSelect: (_) => context
                          .findAncestorStateOfType<TiprowAppState>()
                          ?.toggleTheme(),
                    ),
                  ),
                ]),

                // ── Security ──────────────────────────────────
                _settingsGroupLabel(l10n(context, 'settings.section.security')),
                _settingsGroup([
                  _settingsRowTile(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF5e8dff), Color(0xFF3766d6)],
                    ),
                    icon: Icons.lock_outline_rounded,
                    title: l10n(context, 'settings.pin.label'),
                    description: l10n(context, 'settings.pin.description'),
                    control: ui.AppSwitch(
                      value: pinEnabled,
                      onChanged: (v) async {
                        if (v) {
                          _showSetPinDialog(context, securityService, () {
                            setLocal(() {});
                            _showSaved();
                          });
                        } else {
                          String verifyPin = '';
                          fluent.showDialog(
                            context: context,
                            builder: (c) => fluent.ContentDialog(
                              title: const Text('Verify PIN'),
                              content: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('Enter your current PIN to disable lock',
                                      style: _t.body(size: 13, color: _t.textSecondary)),
                                  const SizedBox(height: 12),
                                  fluent.TextBox(
                                      placeholder: '••••••',
                                      obscureText: true,
                                      maxLength: 6,
                                      onChanged: (v) => verifyPin = v),
                                ],
                              ),
                              actions: [
                                fluent.Button(
                                    child: const Text('Cancel'),
                                    onPressed: () => Navigator.pop(c)),
                                fluent.FilledButton(
                                    child: const Text('Disable'),
                                    onPressed: () async {
                                      final ok = await securityService.verifyPin(verifyPin);
                                      if (ok) {
                                        await securityService.disableSecurity();
                                        Navigator.pop(c);
                                        setLocal(() {});
                                        _showSaved();
                                      }
                                    }),
                              ],
                            ),
                          );
                        }
                      },
                    ),
                    isLast: false,
                  ),
                  _settingsRowTile(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFFffb140), Color(0xFFf97316)],
                    ),
                    icon: Icons.fingerprint_rounded,
                    title: l10n(context, Platform.isMacOS ? 'settings.winhello.label.mac' : 'settings.winhello.label'),
                    description: l10n(context, Platform.isMacOS ? 'settings.winhello.description.mac' : 'settings.winhello.description'),
                    control: ui.AppSwitch(
                      value: bioEnabled,
                      onChanged: (v) async {
                        final localAuth = LocalAuthentication();
                        final supported = await localAuth.isDeviceSupported();
                        if (!supported) {
                          if (mounted) {
                            final bioName = Platform.isMacOS ? 'Touch ID' : 'Windows Hello';
                            _showAiResult('Cannot use $bioName',
                                l10n(context, Platform.isMacOS ? 'settings.winhello.not_configured.mac' : 'settings.winhello.not_configured'));
                          }
                          return;
                        }
                        try {
                          final bioName = Platform.isMacOS ? 'Touch ID' : 'Windows Hello';
                          final reason = v
                              ? 'Verify to enable $bioName'
                              : 'Verify to disable $bioName';
                          final ok = await localAuth.authenticate(
                            localizedReason: reason,
                            options: const AuthenticationOptions(
                                biometricOnly: false, stickyAuth: true),
                          );
                          if (!ok) return;
                        } catch (e) {
                          if (mounted) _showAiResult('Verification failed', '$e');
                          return;
                        }
                        await securityService.setBiometricEnabled(v);
                        setLocal(() {});
                        _showSaved();
                      },
                    ),
                    isLast: true,
                  ),
                ]),

                // ── Language ──────────────────────────────────
                _settingsGroupLabel(l10n(context, 'settings.language.label')),
                _settingsGroup([
                  _settingsRowTile(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF5ac8fa), Color(0xFF0a84ff)],
                    ),
                    icon: Icons.language_rounded,
                    title: l10n(context, 'settings.language.label'),
                    description: l10n(context, 'settings.language.description'),
                    control: SizedBox(
                      width: 160,
                      child: _AppDropdown<String>(
                        value: LocaleController.instance.code,
                        items: const [
                          ('zh-TW', '繁體中文'),
                          ('en', 'English'),
                          ('ja', '日本語'),
                        ],
                        onChanged: (v) async {
                          await LocaleController.instance.set(v);
                          if (mounted) setState(() => _language = v);
                          _showSaved();
                        },
                      ),
                    ),
                    isLast: true,
                  ),
                ]),

                // ── SFTP ──────────────────────────────────────
                _settingsGroupLabel('SFTP'),
                _settingsGroup([
                  _settingsRowTile(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFFa084e8), Color(0xFF7a5cf0)],
                    ),
                    icon: Icons.folder_outlined,
                    title: l10n(context, 'settings.sftp.path.label'),
                    description: l10n(context, 'settings.sftp.path.description'),
                    control: SizedBox(
                      width: 280,
                      child: Row(children: [
                        Expanded(
                          child: Container(
                            height: 32,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: BoxDecoration(
                              color: _t.surfaceSunken,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: _t.border),
                            ),
                            child: TextField(
                              controller: TextEditingController(text: _sftpLocalPath),
                              style: _t.mono(size: 11, color: _t.textPrimary),
                              cursorColor: _t.accent,
                              decoration: const InputDecoration(
                                isDense: true,
                                border: InputBorder.none,
                                contentPadding: EdgeInsets.symmetric(vertical: 8),
                              ),
                              onChanged: (v) {
                                _sftpLocalPath = v;
                                _debouncedSave(() => _saveSetting('sftp_local_path', v));
                              },
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _rowIconBtn(
                          icon: Icons.folder_open_rounded,
                          tooltip: l10n(context, 'settings.sftp.browse'),
                          onTap: () async {
                            final result = await FilePicker.platform
                                .getDirectoryPath(dialogTitle: l10n(context, 'settings.sftp.pick_folder'));
                            if (result != null) {
                              setState(() => _sftpLocalPath = result);
                              _saveSetting('sftp_local_path', result);
                            }
                          },
                        ),
                      ]),
                    ),
                    isLast: true,
                  ),
                ]),

                // ── Database ──────────────────────────────────
                _settingsGroupLabel('Database'),
                _settingsGroup([
                  _settingsRowTile(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF30b0c7), Color(0xFF1a7fa8)],
                    ),
                    icon: Icons.storage_rounded,
                    title: l10n(context, 'settings.db.label'),
                    description: l10n(context, 'settings.db.description'),
                    control: SizedBox(
                      width: 280,
                      child: Row(children: [
                        Expanded(
                          child: Text(
                            _sqlitePath.isEmpty ? l10n(context, 'settings.db.loading') : _sqlitePath,
                            style: _t.mono(size: 10, color: _t.textSecondary),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        _rowIconBtn(
                          icon: Icons.copy_rounded,
                          tooltip: l10n(context, 'settings.db.copy_path'),
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: _sqlitePath));
                            _showSaved();
                          },
                        ),
                        _rowIconBtn(
                          icon: Icons.folder_open_rounded,
                          tooltip: l10n(context, 'settings.db.open_folder'),
                          onTap: () {
                            Process.run('explorer', [
                              '/select,',
                              _sqlitePath.replaceAll('/', '\\'),
                            ]);
                          },
                        ),
                      ]),
                    ),
                    isLast: true,
                  ),
                ]),

                // ── Updates ───────────────────────────────────
                _settingsGroupLabel(l10n(context, 'settings.section.updates')),
                _settingsGroup([
                  _settingsRowTile(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF30d158), Color(0xFF0a9a3b)],
                    ),
                    icon: Icons.download_rounded,
                    title: l10n(context, 'settings.updates.label'),
                    description: l10n(context, 'settings.updates.description'),
                    control: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text('v1.0.0 — up to date',
                          style: _t.body(size: 11, color: _t.textTertiary)),
                      const SizedBox(width: 10),
                      if (_checkingUpdate)
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 1.4, color: _t.accent),
                        )
                      else
                        ui.AppButton(
                          label: l10n(context, 'settings.updates.check_now'),
                          size: ui.AppButtonSize.sm,
                          onPressed: _checkUpdates,
                        ),
                    ]),
                    isLast: true,
                  ),
                ]),

                const SizedBox(height: 8),
              ],
            ),
          );
        },
      );
    });
  }

  // ─── Settings page helper widgets ───────────────────────────────────────

  Widget _settingsGroupLabel(String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 22, 0, 8),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.05 * 10.5,
          color: _t.textTertiary,
        ),
      ),
    );
  }

  Widget _settingsGroup(List<Widget> rows) {
    return Container(
      decoration: BoxDecoration(
        color: _t.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _t.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: rows,
      ),
    );
  }

  Widget _settingsRowTile({
    required Gradient gradient,
    required IconData icon,
    required String title,
    required String description,
    required Widget control,
    bool isLast = true,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              // Icon tile
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  gradient: gradient,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Icon(icon, size: 15, color: Colors.white),
              ),
              const SizedBox(width: 14),
              // Text
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title,
                        style: _t.body(size: 13, weight: FontWeight.w500)),
                    const SizedBox(height: 1),
                    Text(description,
                        style: _t.body(size: 12, color: _t.textSecondary)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // Control
              control,
            ],
          ),
        ),
        if (!isLast) Container(height: 1, color: _t.borderSubtle),
      ],
    );
  }

  Future<void> _checkUpdates() async {
    setState(() => _checkingUpdate = true);
    try {
      final info = await _updateService.checkForUpdates();
      if (!mounted) return;
      if (info == null) {
        ui.showAppToast(context, l10n(context, 'settings.update.failed'),
            kind: ui.StatusKind.warning);
        return;
      }
      if (info.hasUpdate) {
        final ok = await showDialog<bool>(
          context: context,
          barrierDismissible: !info.forceUpdate,
          builder: (ctx) {
            final t = ui.AppTheme.of(ctx);
            return ui.AppDialog(
              title: info.forceUpdate
                  ? 'Update required'
                  : 'Update available',
              subtitle:
                  'v${info.latestVersion} · ${info.fileSize} · ${info.releaseDate}',
              actions: [
                if (!info.forceUpdate)
                  ui.AppButton.ghost(
                      label: l10n(context, 'settings.update.later'),
                      onPressed: () =>
                          Navigator.pop(ctx, false)),
                ui.AppButton.primary(
                    label: l10n(context, 'settings.update.install_now'),
                    onPressed: () => Navigator.pop(ctx, true)),
              ],
              child: Container(
                padding:
                    const EdgeInsets.all(ui.AppTheme.space3),
                decoration: BoxDecoration(
                  color: t.surfaceSunken,
                  borderRadius: BorderRadius.circular(
                      ui.AppTheme.radiusMd),
                  border: Border.all(color: t.border),
                ),
                child: SelectableText(
                  info.releaseNotes,
                  style:
                      t.mono(size: 11, color: t.textSecondary),
                ),
              ),
            );
          },
        );
        if (ok == true) {
          await _updateService
              .downloadAndInstall(info.downloadUrl);
        }
      } else {
        if (mounted) {
          ui.showAppToast(context,
              l10n(context, 'settings.updates.latest'),
              kind: ui.StatusKind.success);
        }
      }
    } catch (e) {
      if (mounted) {
        ui.showAppToast(context, '${l10n(context, 'settings.updates.check_failed')}: $e',
            kind: ui.StatusKind.danger);
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  void _showSetPinDialog(BuildContext ctx, SecurityService securityService, VoidCallback onDone) {
    String pin = '';
    String backupPassword = '';
    String confirmBackup = '';
    int step = 1; // 1=輸入PIN, 2=輸入備用密碼(上下兩欄+強弱)
    String error = '';

    fluent.showDialog(context: ctx, builder: (context) {
      return StatefulBuilder(builder: (context, setD) {
        final th = ui.AppTheme.of(context);
        return fluent.ContentDialog(
          constraints: const BoxConstraints(maxWidth: 380),
          title: Row(children: [
            Container(
              width: 32, height: 32,
              decoration: BoxDecoration(color: th.info.withOpacity(0.1), borderRadius: BorderRadius.circular(8)),
              child: Icon(step == 1 ? Icons.pin_rounded : Icons.password_rounded, size: 16, color: th.info),
            ),
            const SizedBox(width: 10),
            Text(step == 1 ? '步驟 1/2：設定 PIN 碼' : '步驟 2/2：設定備用密碼', style: const TextStyle(fontSize: 14)),
          ]),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (step == 1) ...[
              Text('PIN 碼', style: TextStyle(fontSize: 12, color: _subtextColor)),
              const SizedBox(height: 4),
              fluent.TextBox(placeholder: '輸入 6 位數 PIN 碼', obscureText: true, maxLength: 6, onChanged: (v) => pin = v),
            ] else ...[
              // 備用密碼 — 上下兩欄
              Text('備用密碼', style: TextStyle(fontSize: 12, color: _subtextColor)),
              const SizedBox(height: 4),
              fluent.TextBox(placeholder: '輸入備用密碼', obscureText: true, onChanged: (v) { backupPassword = v; setD(() {}); }),
              // 密碼強弱
              if (backupPassword.isNotEmpty) ...[
                const SizedBox(height: 8),
                Builder(builder: (_) {
                  int s = 0;
                  if (backupPassword.length >= 4) s++;
                  if (backupPassword.length >= 8) s++;
                  if (RegExp(r'[A-Z]').hasMatch(backupPassword)) s++;
                  if (RegExp(r'[0-9]').hasMatch(backupPassword)) s++;
                  if (RegExp(r'[!@#\$%^&*(),.?":{}|<>]').hasMatch(backupPassword)) s++;
                  final labels = ['', '很弱', '弱', '中等', '強', '很強'];
                  final clrs = [Colors.grey, Colors.red, Colors.orange, Colors.amber, Colors.lightGreen, Colors.green];
                  final label = labels[s.clamp(0, 5)];
                  final clr = clrs[s.clamp(0, 5)];
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: List.generate(5, (i) => Expanded(child: Container(
                      height: 4, margin: const EdgeInsets.symmetric(horizontal: 1),
                      decoration: BoxDecoration(color: i < s ? clr : th.borderSubtle, borderRadius: BorderRadius.circular(2)),
                    )))),
                    const SizedBox(height: 4),
                    Row(children: [
                      Icon(s >= 3 ? Icons.check_circle_rounded : Icons.info_outline_rounded, size: 11, color: clr),
                      const SizedBox(width: 4),
                      Text('$label (${backupPassword.length} 字元)', style: TextStyle(fontSize: 10, color: clr)),
                    ]),
                    if (s < 3)
                      Text('建議：大寫 + 數字 + 特殊符號，至少 8 字元', style: TextStyle(fontSize: 10, color: _subtextColor)),
                  ]);
                }),
              ],
              const SizedBox(height: 14),
              Text('確認備用密碼', style: TextStyle(fontSize: 12, color: _subtextColor)),
              const SizedBox(height: 4),
              fluent.TextBox(placeholder: '再次輸入備用密碼', obscureText: true, onChanged: (v) => confirmBackup = v),
            ],
            if (error.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(error, style: TextStyle(fontSize: 12, color: Colors.red.shade400)),
            ],
            const SizedBox(height: 10),
            // 進度
            Row(children: List.generate(2, (i) => Expanded(child: Container(
              height: 3, margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(color: i < step ? th.info : th.borderSubtle, borderRadius: BorderRadius.circular(2)),
            )))),
          ]),
          actions: [
            fluent.Button(child: const Text('取消'), onPressed: () => Navigator.pop(context)),
            fluent.FilledButton(child: Text(step == 1 ? '下一步' : '完成'), onPressed: () async {
              if (step == 1) {
                if (pin.length != 6) { setD(() => error = 'PIN 碼必須為 6 位數'); return; }
                setD(() { step = 2; error = ''; });
              } else {
                if (backupPassword.isEmpty || backupPassword.length < 4) { setD(() => error = '備用密碼至少 4 個字元'); return; }
                if (confirmBackup != backupPassword) { setD(() => error = '兩次輸入的備用密碼不一致'); return; }
                await securityService.setPin(pin);
                await securityService.setBackupPassword(backupPassword);
                Navigator.pop(context);
                onDone();
              }
            }),
          ],
        );
      });
    });
  }

  void _openSftpPanel(Map<String, dynamic> conn) async {
    final host = conn['host'] ?? '';
    final port = conn['port'] is int ? conn['port'] as int : int.tryParse(conn['port']?.toString() ?? '') ?? 22;
    final username = conn['username'] ?? '';
    final password = conn['password'] ?? '';

    Map<String, dynamic> extra = {};
    try { extra = jsonDecode(conn['extra_config'] ?? '{}'); } catch (_) {}
    final authMode = extra['auth_mode'] ?? 'password';
    // Normalise to int — JSON may decode as int or String
    final sshKeyId = extra['ssh_key_id'] is int
        ? extra['ssh_key_id'] as int
        : int.tryParse(extra['ssh_key_id']?.toString() ?? '');

    setState(() { _sftpPanelOpen = true; _sftpLoading = true; _sftpError = null; _sftpConn = conn; _sftpFiles = []; _sftpSelected = null; });

    try {
      // Mirror terminal _connectSSH: always try all available keys so servers
      // with PasswordAuthentication disabled can still authenticate via key.
      // When authMode==sshkey, prefer the pinned key; fall back to all keys.
      final allDbKeys = await DbService().getSSHKeys();
      final List<SSHKeyPair> identities = [];

      List<Map<String, dynamic>> keysToTry;
      if (authMode == 'sshkey' && sshKeyId != null) {
        final pinned = allDbKeys.where((k) => k['id'] == sshKeyId).toList();
        keysToTry = pinned.isNotEmpty ? pinned : allDbKeys;
      } else {
        keysToTry = allDbKeys;
      }

      for (final keyRow in keysToTry) {
        final pem = keyRow['private_key'] as String? ?? '';
        final pass = (keyRow['passphrase'] as String?)?.isNotEmpty == true
            ? keyRow['passphrase'] as String
            : null;
        if (pem.isNotEmpty) {
          try { identities.addAll(SSHKeyPair.fromPem(pem, pass)); } catch (_) {}
        }
      }

      final socket = await SSHSocket.connect(host, port, timeout: const Duration(seconds: 15));
      _sftpClient = SSHClient(
        socket,
        username: username,
        onPasswordRequest: () => password.isNotEmpty ? password : null,
        onVerifyHostKey: (_, _) => true,
        identities: identities.isNotEmpty ? identities : null,
      );
      await _sftpClient!.authenticated;
      _sftpSftp = await _sftpClient!.sftp();
      _sftpCurrentPath = '/home/$username';
      _sftpPathCtrl.text = _sftpCurrentPath;
      await _sftpLoadDir(_sftpCurrentPath);
    } catch (e) {
      if (mounted) setState(() { _sftpError = '$e'; _sftpLoading = false; });
    }
  }

  void _closeSftpPanel() {
    _sftpSftp?.close();
    _sftpClient?.close();
    _sftpSftp = null;
    _sftpClient = null;
    setState(() => _sftpPanelOpen = false);
  }

  Future<void> _sftpLoadDir(String path) async {
    setState(() { _sftpLoading = true; _sftpError = null; _sftpSelected = null; });
    try {
      final items = await _sftpSftp!.listdir(path);
      final list = <Map<String, dynamic>>[];
      for (final item in items) {
        if (item.filename == '.' || item.filename == '..') continue;
        list.add({'name': item.filename, 'isDir': item.attr.isDirectory, 'size': item.attr.size ?? 0,
          'path': path == '/' ? '/${item.filename}' : '$path/${item.filename}'});
      }
      list.sort((a, b) { if (a['isDir'] && !b['isDir']) return -1; if (!a['isDir'] && b['isDir']) return 1; return (a['name'] as String).compareTo(b['name']); });
      if (mounted) setState(() { _sftpCurrentPath = path; _sftpPathCtrl.text = path; _sftpFiles = list; _sftpLoading = false; });
    } catch (e) {
      if (mounted) setState(() { _sftpError = '$e'; _sftpLoading = false; });
    }
  }

  Future<void> _sftpDownloadFile(String remotePath) async {
    if (_sftpSftp == null) return;
    try {
      final name = remotePath.split('/').last;
      final remote = await _sftpSftp!.open(remotePath, mode: SftpFileOpenMode.read);
      final data = await remote.readBytes();
      await remote.close();
      await File('$_sftpLocalPath/$name').writeAsBytes(data);
      if (mounted) _showSaved();
    } catch (e) {
      if (mounted) setState(() => _sftpError = '下載失敗: $e');
    }
  }

  Future<void> _sftpDownloadDir(String remotePath, String dirName) async {
    if (_sftpSftp == null) return;
    try {
      final localDir = Directory('$_sftpLocalPath/$dirName');
      await localDir.create(recursive: true);
      await _sftpDownloadDirRecursive(remotePath, localDir.path);
      if (mounted) _showSaved();
    } catch (e) {
      if (mounted) setState(() => _sftpError = '下載失敗: $e');
    }
  }

  Future<void> _sftpDownloadDirRecursive(String remotePath, String localPath) async {
    final items = await _sftpSftp!.listdir(remotePath);
    for (final item in items) {
      if (item.filename == '.' || item.filename == '..') continue;
      final childRemote = remotePath == '/' ? '/${item.filename}' : '$remotePath/${item.filename}';
      final childLocal = '$localPath/${item.filename}';
      if (item.attr.isDirectory == true) {
        await Directory(childLocal).create(recursive: true);
        await _sftpDownloadDirRecursive(childRemote, childLocal);
      } else {
        final remote = await _sftpSftp!.open(childRemote, mode: SftpFileOpenMode.read);
        final data = await remote.readBytes();
        await remote.close();
        await File(childLocal).writeAsBytes(data);
      }
    }
  }

  Widget _buildSftpPanel() {
    final host = _sftpConn?['host'] ?? '';
    final user = _sftpConn?['username'] ?? _sftpConn?['user'] ?? '';
    final hostInfo = (user.isNotEmpty || host.isNotEmpty)
        ? '${user.isNotEmpty ? '$user@' : ''}$host'
        : null;
    return ui.SftpPanel(
      connName: _sftpConn?['name'] ?? '',
      hostInfo: hostInfo,
      currentPath: _sftpCurrentPath,
      files: _sftpFiles,
      loading: _sftpLoading,
      error: _sftpError,
      selectedPath: _sftpSelected,
      localDownloadPath: _sftpLocalPath,
      pathController: _sftpPathCtrl,
      onClose: _closeSftpPanel,
      onUpload: () async {
        final result = await FilePicker.platform.pickFiles();
        if (result == null || result.files.isEmpty) return;
        final file = File(result.files.single.path!);
        final data = await file.readAsBytes();
        try {
          final remote = await _sftpSftp!.open(
            '$_sftpCurrentPath/${result.files.single.name}',
            mode: SftpFileOpenMode.create | SftpFileOpenMode.write,
          );
          await remote.writeBytes(data);
          await remote.close();
          _showSaved();
          _sftpLoadDir(_sftpCurrentPath);
        } catch (e) {
          setState(() => _sftpError = '上傳失敗: $e');
        }
      },
      onNavigate: _sftpLoadDir,
      onNavigateUp: () {
        final parent = _sftpCurrentPath.substring(
            0, _sftpCurrentPath.lastIndexOf('/'));
        _sftpLoadDir(parent.isEmpty ? '/' : parent);
      },
      onRefresh: () => _sftpLoadDir(_sftpCurrentPath),
      onPathSubmit: _sftpLoadDir,
      onFileTap: (f) {
        final isDir = f['isDir'] as bool;
        if (isDir) {
          _sftpLoadDir(f['path'] as String);
        } else {
          setState(() => _sftpSelected = f['path'] as String);
        }
      },
      onDownloadSelected: _sftpSelected == null
          ? null
          : () => _sftpDownloadFile(_sftpSelected!),
      onDownloadFile: (f) {
        final isDir = f['isDir'] as bool;
        if (isDir) {
          _sftpDownloadDir(f['path'] as String, f['name'] as String);
        } else {
          _sftpDownloadFile(f['path'] as String);
        }
      },
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  Future<String> _getDbPath() async {
    final appDir = await getApplicationSupportDirectory();
    return '${appDir.path}/tiprow_personal.db';
  }

  // ========== 儲存提示 ==========

  OverlayEntry? _savedOverlay;

  /// 延遲顯示「已儲存」，避免打字時一直跳
  void _debouncedSave(Future<void> Function() saveFn) {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 600), () async {
      await saveFn();
      _showSaved();
    });
  }

  void _showSaved() {
    _savedOverlay?.remove();
    final overlay = Overlay.of(context);
    _savedOverlay = OverlayEntry(builder: (_) {
      return Positioned(
        bottom: 20,
        right: 20,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: ui.AppTheme.motionBase,
          curve: ui.AppTheme.motionEase,
          builder: (_, value, child) => Opacity(
            opacity: value.clamp(0.0, 1.0),
            child: Transform.translate(offset: Offset(0, 8 * (1 - value)), child: child),
          ),
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _t.surfaceElevated,
                borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
                border: Border.all(color: _t.border),
                boxShadow: _t.shadowMd,
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 6, height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _t.success,
                  ),
                ),
                const SizedBox(width: 8),
                Text('Saved',
                    style: _t.mono(size: 11, weight: FontWeight.w600, color: _t.success)),
              ]),
            ),
          ),
        ),
      );
    });
    overlay.insert(_savedOverlay!);
    Future.delayed(const Duration(milliseconds: 1400), () {
      _savedOverlay?.remove();
      _savedOverlay = null;
    });
  }

  // ========== 共用元件 ==========

  Widget _themePreview(String name, Color bg, Color fg,
      {double? width}) {
    final isSelected = _terminalTheme == name;
    return GestureDetector(
      onTap: () {
        setState(() => _terminalTheme = name);
        _saveSetting('terminal_theme', name);
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: ui.AppTheme.motionFast,
          curve: ui.AppTheme.motionEase,
          width: width ?? 150,
          padding: const EdgeInsets.all(ui.AppTheme.space3),
          decoration: BoxDecoration(
            color: _t.surface,
            borderRadius:
                BorderRadius.circular(ui.AppTheme.radiusLg),
            border: Border.all(
              color: isSelected ? _t.accent : _t.border,
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Mini terminal preview window
              Container(
                height: 58,
                width: double.infinity,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius:
                      BorderRadius.circular(ui.AppTheme.radiusSm),
                  border: Border.all(
                      color: _t.borderSubtle, width: 1),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Container(
                          width: 5,
                          height: 5,
                          decoration: const BoxDecoration(
                              color: Color(0xFFFF5F56),
                              shape: BoxShape.circle)),
                      const SizedBox(width: 3),
                      Container(
                          width: 5,
                          height: 5,
                          decoration: const BoxDecoration(
                              color: Color(0xFFFFBD2E),
                              shape: BoxShape.circle)),
                      const SizedBox(width: 3),
                      Container(
                          width: 5,
                          height: 5,
                          decoration: const BoxDecoration(
                              color: Color(0xFF27C93F),
                              shape: BoxShape.circle)),
                    ]),
                    const SizedBox(height: 5),
                    Text(r'$ ls -la',
                        style: TextStyle(
                            fontSize: 8,
                            color: fg,
                            fontFamily: 'JetBrains Mono',
                            height: 1.3)),
                    Text('drwxr-xr-x',
                        style: TextStyle(
                            fontSize: 8,
                            color: fg.withOpacity(0.55),
                            fontFamily: 'JetBrains Mono',
                            height: 1.3)),
                  ],
                ),
              ),
              const SizedBox(height: ui.AppTheme.space2),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _t.body(
                        size: 12,
                        weight: FontWeight.w600,
                        color: isSelected
                            ? _t.textPrimary
                            : _t.textSecondary,
                      ),
                    ),
                  ),
                  if (isSelected)
                    Icon(Icons.check_circle_rounded,
                        size: 13, color: _t.accent),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _getApiKeyHint(AIProvider p) {
    switch (p) { case AIProvider.anthropic: return 'sk-ant-api03-...'; case AIProvider.openai: return 'sk-...'; case AIProvider.gemini: return 'AIza...'; case AIProvider.ollama: return ''; }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Local widgets for the redesigned shell.
// ═══════════════════════════════════════════════════════════════════════════

class _TitleChip extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _TitleChip({required this.icon, required this.label, required this.onTap});
  @override
  State<_TitleChip> createState() => _TitleChipState();
}

class _TitleChipState extends State<_TitleChip> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: ui.AppTheme.motionFast,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: _hover ? t.surfaceElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
            border: Border.all(color: _hover ? t.border : Colors.transparent),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(widget.icon, size: 12, color: t.textSecondary),
            const SizedBox(width: 6),
            Text(widget.label,
                style: t.body(size: 11, color: t.textSecondary, weight: FontWeight.w500)),
          ]),
        ),
      ),
    );
  }
}

class _WinBtn extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
  const _WinBtn({required this.icon, required this.onTap, this.danger = false});
  @override
  State<_WinBtn> createState() => _WinBtnState();
}

class _WinBtnState extends State<_WinBtn> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 44, height: 40,
          alignment: Alignment.center,
          color: _hover
              ? (widget.danger ? t.danger : t.surfaceElevated)
              : Colors.transparent,
          child: Icon(
            widget.icon,
            size: 13,
            color: _hover && widget.danger ? Colors.white : t.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _SideNavItem extends StatefulWidget {
  final String tooltip;
  final bool active;
  final VoidCallback onTap;
  final Widget Function(Color) iconBuilder;
  final IconData? fallbackIcon;
  const _SideNavItem({
    required this.tooltip,
    required this.active,
    required this.onTap,
    required this.iconBuilder,
    this.fallbackIcon,
  });
  @override
  State<_SideNavItem> createState() => _SideNavItemState();
}

class _SideNavItemState extends State<_SideNavItem> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final iconColor = widget.active ? t.accent : (_hover ? t.textPrimary : t.textSecondary);
    final labelColor = widget.active ? t.accent : (_hover ? t.textPrimary : t.textSecondary);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: ui.AppTheme.motionFast,
          height: 40,
          decoration: BoxDecoration(
            color: widget.active
                ? t.accentSubtle
                : (_hover ? t.rowHover : Colors.transparent),
          ),
          child: Row(children: [
            // left active indicator bar
            AnimatedContainer(
              duration: ui.AppTheme.motionBase,
              curve: ui.AppTheme.motionEase,
              width: 3,
              margin: EdgeInsets.symmetric(vertical: widget.active ? 10 : 16),
              decoration: BoxDecoration(
                color: widget.active ? t.accent : Colors.transparent,
                borderRadius: const BorderRadius.only(
                  topRight: Radius.circular(3),
                  bottomRight: Radius.circular(3),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 18,
              height: 18,
              child: Center(
                child: widget.fallbackIcon != null
                    ? Icon(widget.fallbackIcon, size: 16, color: iconColor)
                    : widget.iconBuilder(iconColor),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                widget.tooltip,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: labelColor,
                  letterSpacing: 0.1,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

// _ConnCardHover removed — replaced by ui.ConnectionCard (connection_card.dart)


/// Flat FAB — replacement for the deleted _GlowFab + _RingPainter (no
/// rotating gradient ring, no glow shadow, no inner gradient fill). Per
/// VISUAL_DIRECTIVE §8.3.
class _FlatFab extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _FlatFab({required this.icon, required this.onTap});
  @override
  State<_FlatFab> createState() => _FlatFabState();
}

class _FlatFabState extends State<_FlatFab> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: ui.AppTheme.motionFast,
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: _hover ? t.surfaceElevated : t.surface,
            shape: BoxShape.circle,
            border: Border.all(
              color: _hover ? t.borderStrong : t.border,
              width: 1,
            ),
          ),
          alignment: Alignment.center,
          child: Icon(
            widget.icon,
            size: 16,
            color: _hover ? t.textPrimary : t.textSecondary,
          ),
        ),
      ),
    );
  }
}

/// Card-less row primitive — 52 px tall, no border, ambient hover tint.
/// Used in SSH Keys, Git Accounts, AI permissions, App Settings rows.
/// VISUAL_DIRECTIVE §5 register pattern.
class _CardlessRow extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double height;
  const _CardlessRow({
    required this.child,
    this.onTap,
    this.height = 48,
  });
  @override
  State<_CardlessRow> createState() => _CardlessRowState();
}

class _CardlessRowState extends State<_CardlessRow> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return MouseRegion(
      cursor: widget.onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: ui.AppTheme.motionFast,
          curve: ui.AppTheme.motionEase,
          constraints: BoxConstraints(minHeight: widget.height),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: _hover ? t.rowHover : Colors.transparent,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Small hover-tinted icon button used inside rows and cards.
class _HoverIconButton extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
  const _HoverIconButton({
    required this.icon,
    required this.onTap,
    this.danger = false,
  });
  @override
  State<_HoverIconButton> createState() => _HoverIconButtonState();
}

class _HoverIconButtonState extends State<_HoverIconButton> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final base = widget.danger ? t.danger : t.textSecondary;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: ui.AppTheme.motionFast,
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover
                ? (widget.danger
                    ? t.danger.withOpacity(0.12)
                    : t.surface)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
            border: Border.all(
              color: _hover
                  ? (widget.danger
                      ? t.danger.withOpacity(0.35)
                      : t.border)
                  : Colors.transparent,
            ),
          ),
          child: Icon(
            widget.icon,
            size: 13,
            color: _hover ? base : t.textTertiary,
          ),
        ),
      ),
    );
  }
}

/// Styled dropdown matching AppTextField height. Used for model / shell / font pickers.
class _AppDropdown<T> extends StatelessWidget {
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T> onChanged;
  final String? label;
  final IconData? prefixIcon;
  final bool mono;
  const _AppDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.label,
    this.prefixIcon,
    this.mono = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final field = Container(
      height: 34,
      padding: EdgeInsets.only(
        left: prefixIcon != null ? 10 : 12,
        right: 10,
      ),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
        border: Border.all(color: t.border),
      ),
      child: Row(
        children: [
          if (prefixIcon != null) ...[
            Icon(prefixIcon, size: 14, color: t.textTertiary),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<T>(
                value: items.any((e) => e.$1 == value)
                    ? value
                    : items.first.$1,
                isDense: true,
                isExpanded: true,
                icon: Icon(Icons.expand_more_rounded,
                    size: 14, color: t.textSecondary),
                dropdownColor: t.surfaceElevated,
                borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
                style: mono
                    ? t.mono(size: 12, color: t.textPrimary)
                    : t.body(size: 13, color: t.textPrimary),
                items: items
                    .map((it) => DropdownMenuItem<T>(
                          value: it.$1,
                          child: Text(
                            it.$2,
                            overflow: TextOverflow.ellipsis,
                            style: mono
                                ? t.mono(
                                    size: 12, color: t.textPrimary)
                                : t.body(
                                    size: 13, color: t.textPrimary),
                          ),
                        ))
                    .toList(),
                onChanged: (v) {
                  if (v != null) onChanged(v);
                },
              ),
            ),
          ),
        ],
      ),
    );
    if (label == null) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label!, style: t.label()),
        const SizedBox(height: 6),
        field,
      ],
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// Git Helper widgets — see docs/GIT_HELPER_SPEC.md
// ═════════════════════════════════════════════════════════════════════════════

/// Add / Edit Git account dialog. Uses AppDialog, Segmented, AppTextField
/// only (no fluent.*). Spec §4.
class _GitAccountDialog extends StatefulWidget {
  final GitAccountService service;
  final GitAccount? existing;
  final VoidCallback onSaved;
  const _GitAccountDialog({
    required this.service,
    required this.existing,
    required this.onSaved,
  });
  @override
  State<_GitAccountDialog> createState() => _GitAccountDialogState();
}

class _GitAccountDialogState extends State<_GitAccountDialog> {
  static const _providers = <String>[
    'GitHub',
    'GitLab',
    'Bitbucket',
    'Gitea',
    'Custom',
  ];

  late String _provider;
  late TextEditingController _hostCtrl;
  late TextEditingController _userCtrl;
  late TextEditingController _labelCtrl;
  late TextEditingController _tokenCtrl;

  bool _tokenVisible = false;
  bool _validating = false;
  bool _saving = false;
  String? _tokenError;
  String? _validationResult;
  List<String> _scopes = const [];
  ValidationStatus _status = ValidationStatus.unknown;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _provider = e?.provider ?? 'GitHub';
    _hostCtrl = TextEditingController(
      text: _provider == 'Custom' ? (e?.host ?? '') : '',
    );
    _userCtrl = TextEditingController(text: e?.username ?? '');
    _labelCtrl = TextEditingController(text: e?.label ?? '');
    _tokenCtrl = TextEditingController(text: e?.token ?? '');
    _scopes = e?.scopes ?? const <String>[];
    _status = e?.status ?? ValidationStatus.unknown;
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _userCtrl.dispose();
    _labelCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  GitAccount _collect() {
    final host = _provider == 'Custom'
        ? _hostCtrl.text.trim()
        : GitAccount.hostForProvider(_provider);
    return GitAccount(
      id: widget.existing?.id,
      provider: _provider,
      host: host,
      username: _userCtrl.text.trim(),
      token: _tokenCtrl.text.trim(),
      label: _labelCtrl.text.trim().isEmpty ? null : _labelCtrl.text.trim(),
      scopes: _scopes,
      validatedAt: widget.existing?.validatedAt,
      status: _status,
    );
  }

  Future<void> _validate() async {
    final a = _collect();
    if (a.token.isEmpty) {
      setState(() => _tokenError = 'Token required');
      return;
    }
    setState(() {
      _validating = true;
      _tokenError = null;
      _validationResult = null;
    });
    final result = await widget.service.validateAccount(a);
    if (!mounted) return;
    setState(() {
      _validating = false;
      _scopes = result.scopes;
      _status = result.status;
      switch (result.status) {
        case ValidationStatus.valid:
          _validationResult = 'HTTP 200 — token is valid.';
          break;
        case ValidationStatus.unauthorized:
          _validationResult = null;
          _tokenError = 'Token rejected — check scopes or regenerate.';
          break;
        case ValidationStatus.expired:
          _validationResult = null;
          _tokenError = 'Token refused by the provider.';
          break;
        case ValidationStatus.networkError:
          _validationResult = 'Network error — retry?';
          break;
        case ValidationStatus.unknown:
          _validationResult = 'Could not probe this provider.';
          break;
      }
    });
  }

  Future<void> _pasteToken() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = (data?.text ?? '').trim();
    if (raw.isEmpty) return;
    final guessed = GitAccount.guessProviderFromToken(raw);
    setState(() {
      _tokenCtrl.text = raw;
      _tokenError = null;
      if (guessed != null) _provider = guessed;
    });
  }

  Future<void> _save() async {
    final a = _collect();
    if (a.username.isEmpty) {
      setState(() => _tokenError = l10n(context, 'git.error.username_required'));
      return;
    }
    if (a.token.isEmpty) {
      setState(() => _tokenError = 'Token required');
      return;
    }
    if (a.provider == 'Custom' && a.host.isEmpty) {
      setState(() => _tokenError = l10n(context, 'git.error.host_required'));
      return;
    }
    setState(() => _saving = true);
    if (widget.existing == null) {
      await widget.service.addAccount(a);
    } else {
      await widget.service.updateAccount(a);
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    String loc(String k) => l10n(context, k);
    final isEdit = widget.existing != null;
    return ui.AppDialog(
      title: isEdit ? loc('git.dialog.edit_title') : loc('git.dialog.add_title'),
      subtitle: loc('git.dialog.subtitle'),
      maxWidth: 520,
      actions: [
        ui.AppButton(
          label: l10n(context, 'common.cancel'),
          onPressed: () => Navigator.of(context).pop(),
        ),
        ui.AppButton.primary(
          label: isEdit ? l10n(context, 'common.save') : loc('git.dialog.add_account'),
          loading: _saving,
          onPressed: _save,
        ),
      ],
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // PROVIDER ------------------------------------------------
            Text(loc('git.dialog.provider'), style: t.eyebrow()),
            const SizedBox(height: 8),
            Container(height: 1, color: t.border),
            const SizedBox(height: 12),
            ui.Segmented<String>(
              options: _providers,
              labels: _providers,
              value: _provider,
              onChange: (v) => setState(() => _provider = v),
            ),
            if (_provider == 'Custom') ...[
              const SizedBox(height: 12),
              ui.AppTextField(
                controller: _hostCtrl,
                label: loc('git.dialog.host'),
                hint: 'git.example.com',
                mono: true,
              ),
            ],
            const SizedBox(height: 24),
            // IDENTITY ------------------------------------------------
            Text(loc('git.dialog.identity'), style: t.eyebrow()),
            const SizedBox(height: 8),
            Container(height: 1, color: t.border),
            const SizedBox(height: 12),
            ui.AppTextField(
              controller: _userCtrl,
              label: loc('git.dialog.username'),
              hint: 'dean-chen',
              mono: true,
            ),
            const SizedBox(height: 12),
            ui.AppTextField(
              controller: _labelCtrl,
              label: loc('git.dialog.label_optional'),
              hint: 'work, personal…',
            ),
            const SizedBox(height: 24),
            // TOKEN ---------------------------------------------------
            Text(loc('git.dialog.token'), style: t.eyebrow()),
            const SizedBox(height: 8),
            Container(height: 1, color: t.border),
            const SizedBox(height: 12),
            ui.AppTextField(
              controller: _tokenCtrl,
              label: loc('git.dialog.access_token'),
              hint: 'ghp_… / glpat-… / ATB…',
              mono: true,
              obscure: !_tokenVisible,
              error: _tokenError,
              onChanged: (_) {
                if (_tokenError != null) {
                  setState(() => _tokenError = null);
                }
              },
              suffix: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: _tokenVisible ? loc('git.dialog.hide') : loc('git.dialog.show'),
                    onPressed: () =>
                        setState(() => _tokenVisible = !_tokenVisible),
                    icon: Icon(
                      _tokenVisible
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 16,
                      color: t.textTertiary,
                    ),
                    splashRadius: 16,
                  ),
                  IconButton(
                    tooltip: loc('git.dialog.paste'),
                    onPressed: _pasteToken,
                    icon: Icon(Icons.content_paste_go_rounded,
                        size: 16, color: t.textTertiary),
                    splashRadius: 16,
                  ),
                ],
              ),
            ),
            if (_scopes.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('scopes',
                      style:
                          t.mono(size: 11, color: t.textTertiary)),
                  const SizedBox(width: 4),
                  for (final s in _scopes)
                    ui.StatusPill.compact(
                        label: s, kind: ui.StatusKind.neutral),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                ui.AppButton(
                  label: loc('git.dialog.validate'),
                  icon: Icons.check_circle_outline,
                  size: ui.AppButtonSize.sm,
                  loading: _validating,
                  onPressed: _validate,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _validationResult ?? '',
                    style: t.mono(
                        size: 11,
                        color: _status == ValidationStatus.valid
                            ? t.success
                            : t.textSecondary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// Dropdown selector used inside the floating Git panel.
class _GitAccountSelector extends StatelessWidget {
  final List<GitAccount> accounts;
  final GitAccount? selected;
  final ValueChanged<GitAccount?> onChange;
  const _GitAccountSelector({
    required this.accounts,
    required this.selected,
    required this.onChange,
  });

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final label = selected == null
        ? 'No accounts'
        : (selected!.label?.isNotEmpty == true
            ? '${selected!.label} · ${selected!.provider.toLowerCase()}'
            : '${selected!.username} · ${selected!.provider.toLowerCase()}');

    return PopupMenuButton<int>(
      enabled: accounts.isNotEmpty,
      initialValue: selected?.id,
      tooltip: 'Switch account',
      position: PopupMenuPosition.under,
      onSelected: (id) {
        final match = accounts.firstWhere(
          (a) => a.id == id,
          orElse: () => accounts.first,
        );
        onChange(match);
      },
      itemBuilder: (_) => [
        for (final a in accounts)
          PopupMenuItem<int>(
            value: a.id ?? -1,
            child: Text(
              a.label?.isNotEmpty == true
                  ? '${a.label} · ${a.username} · ${a.provider.toLowerCase()}'
                  : '${a.username} · ${a.provider.toLowerCase()}',
              style: t.mono(size: 12),
            ),
          ),
      ],
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: t.surface,
          borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
          border: Border.all(color: t.border),
        ),
        child: Row(children: [
          Expanded(
            child: Text(
              label,
              style: t.mono(
                  size: 12,
                  weight: FontWeight.w500,
                  color: t.textPrimary),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Icon(Icons.expand_more_rounded,
              size: 14, color: t.textTertiary),
        ]),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Git Repo management dialog
// ═══════════════════════════════════════════════════════════════════════════

class _GitRepoDialog extends StatefulWidget {
  final GitAccount account;
  final DbService db;
  const _GitRepoDialog({required this.account, required this.db});
  @override
  State<_GitRepoDialog> createState() => _GitRepoDialogState();
}

class _GitRepoDialogState extends State<_GitRepoDialog> {
  List<Map<String, dynamic>> _repos = [];
  bool _loading = true;
  bool _fetching = false;
  String? _fetchError;
  final TextEditingController _urlCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final repos = await widget.db.getGitRepos(credentialId: widget.account.id);
    if (mounted) setState(() { _repos = repos; _loading = false; });
  }

  Future<void> _addManual() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty) return;
    final name = _nameCtrl.text.trim().isNotEmpty
        ? _nameCtrl.text.trim()
        : url.split('/').last.replaceAll('.git', '');
    await widget.db.insertGitRepo({
      'credential_id': widget.account.id,
      'name': name,
      'url': url,
    });
    _urlCtrl.clear();
    _nameCtrl.clear();
    _load();
  }

  Future<void> _fetchFromProvider() async {
    setState(() { _fetching = true; _fetchError = null; });
    try {
      final host = widget.account.host.isNotEmpty
          ? widget.account.host
          : GitAccount.hostForProvider(widget.account.provider);
      final isGitHub = widget.account.provider == 'GitHub' || host.contains('github');
      final isGitLab = widget.account.provider == 'GitLab' || host.contains('gitlab');

      List<Map<String, String>> fetched = [];

      if (isGitHub) {
        final res = await http.get(
          Uri.parse('https://api.github.com/user/repos?per_page=100&type=all'),
          headers: {
            'Authorization': 'token ${widget.account.token}',
            'Accept': 'application/vnd.github.v3+json',
          },
        );
        if (res.statusCode == 200) {
          final list = jsonDecode(res.body) as List;
          fetched = list.map((r) => {
            'name': (r['name'] ?? '').toString(),
            'url': (r['clone_url'] ?? r['html_url'] ?? '').toString(),
          }).toList();
        } else {
          setState(() { _fetchError = 'GitHub API 錯誤 ${res.statusCode}'; _fetching = false; });
          return;
        }
      } else if (isGitLab) {
        final base = host.startsWith('http') ? host : 'https://$host';
        final res = await http.get(
          Uri.parse('$base/api/v4/projects?membership=true&per_page=100'),
          headers: {'PRIVATE-TOKEN': widget.account.token},
        );
        if (res.statusCode == 200) {
          final list = jsonDecode(res.body) as List;
          fetched = list.map((r) => {
            'name': (r['name'] ?? '').toString(),
            'url': (r['http_url_to_repo'] ?? '').toString(),
          }).toList();
        } else {
          setState(() { _fetchError = 'GitLab API 錯誤 ${res.statusCode}'; _fetching = false; });
          return;
        }
      } else {
        setState(() { _fetchError = '目前僅支援 GitHub / GitLab 自動載入'; _fetching = false; });
        return;
      }

      // Merge: skip repos whose URL already exists
      final existingUrls = _repos.map((r) => r['url'] as String).toSet();
      int added = 0;
      for (final r in fetched) {
        if (!existingUrls.contains(r['url'])) {
          await widget.db.insertGitRepo({
            'credential_id': widget.account.id,
            'name': r['name']!,
            'url': r['url']!,
          });
          added++;
        }
      }
      await _load();
      if (mounted) {
        setState(() { _fetching = false; });
        ui.showAppToast(context, '已載入 ${fetched.length} 個 Repo，新增 $added 個',
            kind: ui.StatusKind.success);
      }
    } catch (e) {
      if (mounted) setState(() { _fetchError = '載入失敗: $e'; _fetching = false; });
    }
  }

  Future<void> _delete(int id) async {
    await widget.db.deleteGitRepo(id);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final accountName = widget.account.label?.isNotEmpty == true
        ? widget.account.label!
        : widget.account.username.isNotEmpty
            ? widget.account.username
            : widget.account.provider;

    return ui.AppDialog(
      title: 'Repo 管理',
      subtitle: accountName,
      maxWidth: 520,
      actions: [
        ui.AppButton(
          label: '關閉',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Fetch from provider ──────────────────────────────────────
          Row(
            children: [
              Expanded(
                child: Text(
                  '已儲存 ${_repos.length} 個 Repo',
                  style: t.label(size: 12, color: t.textSecondary),
                ),
              ),
              if (_fetching)
                const SizedBox(
                  width: 14, height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                )
              else
                ui.AppButton.ghost(
                  label: '從 ${widget.account.provider} 載入',
                  icon: Icons.cloud_download_outlined,
                  size: ui.AppButtonSize.sm,
                  onPressed: _fetchFromProvider,
                ),
            ],
          ),
          if (_fetchError != null) ...[
            const SizedBox(height: 6),
            Text(_fetchError!, style: t.label(size: 11, color: t.danger)),
          ],
          const SizedBox(height: 12),
          Container(height: 1, color: t.border),
          const SizedBox(height: 8),

          // ── Repo list ───────────────────────────────────────────────
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator(strokeWidth: 1.6)),
            )
          else if (_repos.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text('尚無 Repo — 點擊上方按鈕從 ${widget.account.provider} 載入，或手動輸入 URL',
                  style: t.body(size: 12, color: t.textTertiary),
                  textAlign: TextAlign.center),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _repos.length,
                itemBuilder: (_, i) {
                  final r = _repos[i];
                  return Container(
                    height: 44,
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: t.borderSubtle)),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        Icon(Icons.source_rounded, size: 14, color: t.textTertiary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r['name'] ?? '', style: t.label(size: 12, weight: FontWeight.w500),
                                  overflow: TextOverflow.ellipsis),
                              Text(r['url'] ?? '', style: t.mono(size: 10, color: t.textTertiary),
                                  overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.delete_outline, size: 15, color: t.danger),
                          onPressed: () => _delete(r['id'] as int),
                          tooltip: '移除',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),

          const SizedBox(height: 12),
          Container(height: 1, color: t.border),
          const SizedBox(height: 12),

          // ── Manual add ──────────────────────────────────────────────
          Text('手動新增', style: t.label(size: 11, weight: FontWeight.w600, color: t.textTertiary)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              flex: 3,
              child: ui.AppTextField(
                controller: _urlCtrl,
                label: 'Clone URL',
                hint: 'https://github.com/user/repo.git',
                mono: true,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: ui.AppTextField(
                controller: _nameCtrl,
                label: '名稱（選填）',
                hint: 'my-repo',
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: ui.AppButton.primary(
                label: '新增',
                icon: Icons.add_rounded,
                size: ui.AppButtonSize.sm,
                onPressed: _addManual,
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Add / Edit Connection dialog
// ═══════════════════════════════════════════════════════════════════════════

class _AddConnectionDialog extends StatefulWidget {
  final DbService db;
  final Map<String, dynamic>? existing;
  final List<Map<String, dynamic>> sshKeys;
  final List<Map<String, dynamic>> groups;
  final List<Map<String, dynamic>> sshConns;
  final VoidCallback onSaved;
  const _AddConnectionDialog({
    required this.db,
    required this.existing,
    required this.sshKeys,
    required this.groups,
    required this.sshConns,
    required this.onSaved,
  });
  @override
  State<_AddConnectionDialog> createState() => _AddConnectionDialogState();
}

class _AddConnectionDialogState extends State<_AddConnectionDialog> {
  static const _typeValues = ['ssh', 'sql_mysql', 'sql_postgres', 'sql_sqlite', 'serial', 'proxy'];
  static const _typeLabels = ['SSH', 'MySQL', 'Postgres', 'SQLite', 'Serial', 'Proxy'];
  static const _typePorts = {'ssh': 22, 'sql_mysql': 3306, 'sql_postgres': 5432, 'sql_sqlite': 0, 'serial': 0, 'proxy': 1080};

  late final TextEditingController _nameCtrl;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _dbNameCtrl;

  late String _type;
  late String _authMode;
  int? _selectedKeyId;
  int? _selectedGroupId;
  bool _viaSsh = false;
  int? _sshConnId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    Map<String, dynamic> extra = {};
    if (e != null && e['extra_config'] != null && e['extra_config'].toString().isNotEmpty) {
      try { extra = jsonDecode(e['extra_config']); } catch (_) {}
    }
    _type = e?['type'] ?? 'ssh';
    _authMode = extra['auth_mode'] ?? 'password';
    _selectedKeyId = extra['ssh_key_id'];
    _selectedGroupId = e?['group_id'];
    _viaSsh = extra['via_ssh'] == true;
    _sshConnId = extra['ssh_conn_id'] is int
        ? extra['ssh_conn_id']
        : int.tryParse(extra['ssh_conn_id']?.toString() ?? '');
    _nameCtrl = TextEditingController(text: e?['name'] ?? '');
    _hostCtrl = TextEditingController(text: e?['host'] ?? '');
    _portCtrl = TextEditingController(text: (e?['port'] ?? _typePorts[_type] ?? 22).toString());
    _userCtrl = TextEditingController(text: e?['username'] ?? '');
    _passCtrl = TextEditingController(text: e?['password'] ?? '');
    _dbNameCtrl = TextEditingController(text: extra['database_name'] ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _dbNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty || _hostCtrl.text.trim().isEmpty) return;
    setState(() => _saving = true);
    final isSql = _type.startsWith('sql_');
    final isSerial = _type == 'serial';
    final isProxy = _type == 'proxy';
    final port = isSerial ? 0 : (int.tryParse(_portCtrl.text) ?? _typePorts[_type] ?? 22);
    final data = {
      'name': _nameCtrl.text.trim(),
      'type': _type,
      'host': _hostCtrl.text.trim(),
      'port': port,
      'username': isSerial ? '' : _userCtrl.text.trim(),
      'password': isSerial ? '' : _passCtrl.text,
      'group_id': _selectedGroupId,
      'extra_config': jsonEncode(isSql ? {
        'database_name': _dbNameCtrl.text.trim(),
        'via_ssh': _viaSsh,
        if (_viaSsh && _sshConnId != null) 'ssh_conn_id': _sshConnId,
      } : isSerial ? {} : isProxy ? {
        'auth_mode': 'password',
      } : {
        'auth_mode': _authMode,
        'ssh_key_id': _selectedKeyId,
        if (_selectedKeyId != null)
          'ssh_key_name': (widget.sshKeys.firstWhere((k) => k['id'] == _selectedKeyId, orElse: () => {})['name'] ?? '').toString(),
      }),
    };
    final existing = widget.existing;
    if (existing != null && existing['id'] != null) {
      await widget.db.updateConnection(existing['id'], data);
    } else {
      await widget.db.insertConnection(data);
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final isEdit = widget.existing != null;
    final isSql = _type.startsWith('sql_');
    final isSsh = _type == 'ssh';
    final isSerial = _type == 'serial';
    final isProxy = _type == 'proxy';
    return ui.AppDialog(
      title: isEdit ? l10n(context, 'conn.dialog.edit_title') : l10n(context, 'conn.dialog.add_title'),
      subtitle: l10n(context, 'conn.dialog.subtitle'),
      maxWidth: 480,
      actions: [
        ui.AppButton(label: l10n(context, 'common.cancel'), onPressed: () => Navigator.of(context).pop()),
        ui.AppButton.primary(
          label: isEdit ? l10n(context, 'common.save') : l10n(context, 'conn.dialog.add_title'),
          loading: _saving,
          onPressed: _save,
        ),
      ],
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n(context, 'conn.dialog.section.type').toUpperCase(), style: t.eyebrow()),
            const SizedBox(height: 8),
            Container(height: 1, color: t.border),
            const SizedBox(height: 12),
            // Wrap-based type picker supports 6 types without overflow
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (int i = 0; i < _typeValues.length; i++)
                  _TypeChip(
                    label: _typeLabels[i],
                    active: _type == _typeValues[i],
                    onTap: () => setState(() {
                      _type = _typeValues[i];
                      _portCtrl.text = (_typePorts[_typeValues[i]] ?? 22).toString();
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            Text(l10n(context, 'conn.dialog.section.connection').toUpperCase(), style: t.eyebrow()),
            const SizedBox(height: 8),
            Container(height: 1, color: t.border),
            const SizedBox(height: 12),
            ui.AppTextField(
              controller: _nameCtrl,
              label: l10n(context, 'conn.dialog.name.label'),
              hint: l10n(context, 'conn.dialog.name.hint'),
              autofocus: true,
            ),
            const SizedBox(height: 12),
            if (isSerial)
              ui.AppTextField(
                controller: _hostCtrl,
                label: '裝置路徑',
                hint: 'COM3  或  /dev/ttyUSB0',
                mono: true,
              )
            else
              Row(children: [
                Expanded(
                  child: ui.AppTextField(
                    controller: _hostCtrl,
                    label: l10n(context, 'form.host'),
                    hint: '192.168.1.100',
                    mono: true,
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 90,
                  child: ui.AppTextField(
                    controller: _portCtrl,
                    label: l10n(context, 'form.port'),
                    mono: true,
                    keyboardType: TextInputType.number,
                  ),
                ),
              ]),
            if (!isSerial) ...[
              const SizedBox(height: 12),
              ui.AppTextField(
                controller: _userCtrl,
                label: l10n(context, 'form.username'),
                hint: 'root',
                mono: true,
              ),
            ],
            if (widget.groups.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(l10n(context, 'conn.dialog.group.label'), style: t.label()),
              const SizedBox(height: 6),
              _ConnDropdown<int?>(
                value: _selectedGroupId,
                hint: l10n(context, 'conn.dialog.group.none'),
                items: [
                  DropdownMenuItem<int?>(value: null, child: Text(l10n(context, 'conn.dialog.group.none'))),
                  ...widget.groups.map((g) => DropdownMenuItem<int?>(
                    value: g['id'] as int,
                    child: Text(g['name'] ?? ''),
                  )),
                ],
                onChanged: (v) => setState(() => _selectedGroupId = v),
              ),
            ],
            const SizedBox(height: 24),
            if (isSsh || isProxy) ...[
              Text(l10n(context, 'conn.dialog.section.auth').toUpperCase(), style: t.eyebrow()),
              const SizedBox(height: 8),
              Container(height: 1, color: t.border),
              const SizedBox(height: 12),
              if (isSsh) ...[
                ui.Segmented<String>(
                  options: const ['password', 'sshkey'],
                  labels: [l10n(context, 'conn.dialog.auth.password'), l10n(context, 'conn.dialog.auth.ssh_key')],
                  value: _authMode,
                  onChange: (v) => setState(() => _authMode = v),
                ),
                const SizedBox(height: 12),
                if (_authMode == 'password')
                  ui.AppTextField(
                    controller: _passCtrl,
                    label: l10n(context, 'form.password'),
                    hint: '••••••••',
                    obscure: true,
                  )
                else if (widget.sshKeys.isEmpty)
                  _WarningBanner(message: l10n(context, 'conn.dialog.no_ssh_keys'))
                else
                  _KeyPickerList(
                    keys: widget.sshKeys,
                    selectedId: _selectedKeyId,
                    onChange: (id) => setState(() => _selectedKeyId = id),
                  ),
              ],
              if (isProxy)
                ui.AppTextField(
                  controller: _passCtrl,
                  label: l10n(context, 'form.password'),
                  hint: '••••••••',
                  obscure: true,
                ),
            ],
            if (isSql) ...[
              Text(l10n(context, 'conn.dialog.section.credentials').toUpperCase(), style: t.eyebrow()),
              const SizedBox(height: 8),
              Container(height: 1, color: t.border),
              const SizedBox(height: 12),
              ui.AppTextField(
                controller: _passCtrl,
                label: l10n(context, 'form.password'),
                hint: '••••••••',
                obscure: true,
              ),
              const SizedBox(height: 12),
              ui.AppTextField(
                controller: _dbNameCtrl,
                label: l10n(context, 'conn.dialog.database.label'),
                hint: 'mydb',
                mono: true,
              ),
              const SizedBox(height: 24),
              Text(l10n(context, 'conn.dialog.section.tunnel').toUpperCase(), style: t.eyebrow()),
              const SizedBox(height: 8),
              Container(height: 1, color: t.border),
              const SizedBox(height: 12),
              _SshTunnelToggleRow(
                enabled: _viaSsh,
                onToggle: () => setState(() => _viaSsh = !_viaSsh),
              ),
              if (_viaSsh) ...[
                const SizedBox(height: 12),
                if (widget.sshConns.isEmpty)
                  _WarningBanner(
                      message: l10n(context, 'conn.dialog.no_ssh_connections'))
                else ...[
                  Text(l10n(context, 'conn.dialog.ssh_connection'), style: t.label()),
                  const SizedBox(height: 6),
                  _ConnDropdown<int?>(
                    value: _sshConnId,
                    hint: l10n(context, 'conn.dialog.select_ssh'),
                    items: widget.sshConns.map((c) => DropdownMenuItem<int?>(
                      value: c['id'] as int,
                      child: Text(
                        '${c['name'] ?? ''} (${c['host'] ?? ''})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    )).toList(),
                    onChanged: (v) => setState(() => _sshConnId = v),
                    mono: true,
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Add / Import / Generate / Edit SSH Key dialog
// ═══════════════════════════════════════════════════════════════════════════

class _SSHKeyDialog extends StatefulWidget {
  final DbService db;
  final Map<String, dynamic>? existing;
  final VoidCallback onSaved;
  const _SSHKeyDialog({
    required this.db,
    required this.existing,
    required this.onSaved,
  });
  @override
  State<_SSHKeyDialog> createState() => _SSHKeyDialogState();
}

class _SSHKeyDialogState extends State<_SSHKeyDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _passCtrl;
  final TextEditingController _privateKeyCtrl = TextEditingController();
  final TextEditingController _publicKeyCtrl = TextEditingController();

  String _mode = 'import';
  String _keyType = 'ed25519';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?['name'] ?? '');
    _passCtrl = TextEditingController(text: widget.existing?['passphrase'] ?? '');
    _publicKeyCtrl.text = widget.existing?['public_key'] ?? '';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _passCtrl.dispose();
    _privateKeyCtrl.dispose();
    _publicKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty) return;
    setState(() => _saving = true);
    final existing = widget.existing;
    if (existing != null) {
      await widget.db.updateSSHKey(existing['id'], {
        'name': _nameCtrl.text.trim(),
        'passphrase': _passCtrl.text,
      });
    } else if (_mode == 'import') {
      final pk = _privateKeyCtrl.text.trim();
      if (pk.isEmpty) { setState(() => _saving = false); return; }
      final ktype = (pk.contains('ED25519') || pk.contains('ed25519')) ? 'ed25519' : 'rsa';
      await widget.db.insertSSHKey({
        'name': _nameCtrl.text.trim(),
        'private_key': pk,
        'public_key': _publicKeyCtrl.text.trim(),
        'passphrase': _passCtrl.text,
        'key_type': ktype,
      });
    } else {
      final dir = await Directory.systemTemp.createTemp('sshkey');
      final keyPath = '${dir.path}/${_nameCtrl.text.trim()}';
      final result = await Process.run('ssh-keygen', [
        '-t', _keyType, '-b', _keyType == 'rsa' ? '4096' : '256',
        '-f', keyPath, '-N', '', '-q',
      ]);
      if (result.exitCode == 0) {
        final privKey = await File(keyPath).readAsString();
        final pubKey = await File('$keyPath.pub').readAsString();
        await widget.db.insertSSHKey({
          'name': _nameCtrl.text.trim(),
          'private_key': privKey,
          'public_key': pubKey,
          'key_type': _keyType,
        });
      }
      await dir.delete(recursive: true);
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final isEdit = widget.existing != null;
    final String title;
    final String subtitle;
    if (isEdit) {
      title = l10n(context, 'sshkey.dialog.edit_title');
      subtitle = l10n(context, 'sshkey.dialog.edit_subtitle');
    } else if (_mode == 'import') {
      title = l10n(context, 'sshkey.dialog.import_title');
      subtitle = l10n(context, 'sshkey.dialog.import_subtitle');
    } else {
      title = l10n(context, 'sshkey.dialog.gen_title');
      subtitle = l10n(context, 'sshkey.dialog.gen_subtitle');
    }
    return ui.AppDialog(
      title: title,
      subtitle: subtitle,
      maxWidth: 480,
      actions: [
        ui.AppButton(label: l10n(context, 'common.cancel'), onPressed: () => Navigator.of(context).pop()),
        ui.AppButton.primary(
          label: isEdit ? l10n(context, 'common.save') : (_mode == 'import' ? l10n(context, 'sshkey.dialog.import_button') : l10n(context, 'sshkey.dialog.generate_button')),
          loading: _saving,
          onPressed: _save,
        ),
      ],
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isEdit) ...[
              Text(l10n(context, 'sshkey.dialog.section.mode').toUpperCase(), style: t.eyebrow()),
              const SizedBox(height: 8),
              Container(height: 1, color: t.border),
              const SizedBox(height: 12),
              ui.Segmented<String>(
                options: const ['import', 'generate'],
                labels: const ['Import key', 'Generate new'],
                value: _mode,
                onChange: (v) => setState(() => _mode = v),
              ),
              const SizedBox(height: 24),
            ],
            Text(l10n(context, 'sshkey.dialog.section.identity').toUpperCase(), style: t.eyebrow()),
            const SizedBox(height: 8),
            Container(height: 1, color: t.border),
            const SizedBox(height: 12),
            ui.AppTextField(
              controller: _nameCtrl,
              label: l10n(context, 'sshkey.dialog.key_name'),
              hint: 'my-server-key',
              autofocus: true,
            ),
            if (isEdit) ...[
              const SizedBox(height: 12),
              ui.AppTextField(
                controller: _passCtrl,
                label: 'Passphrase (optional)',
                hint: '••••••••',
                obscure: true,
              ),
              if (_publicKeyCtrl.text.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text(l10n(context, 'sshkey.dialog.section.public_key').toUpperCase(), style: t.eyebrow()),
                const SizedBox(height: 8),
                Container(height: 1, color: t.border),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: t.surfaceSunken,
                    borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
                    border: Border.all(color: t.border),
                  ),
                  child: SelectableText(
                    _publicKeyCtrl.text,
                    style: t.mono(size: 10, color: t.textSecondary),
                  ),
                ),
              ],
            ] else if (_mode == 'import') ...[
              const SizedBox(height: 24),
              Text(l10n(context, 'sshkey.dialog.section.key_material').toUpperCase(), style: t.eyebrow()),
              const SizedBox(height: 8),
              Container(height: 1, color: t.border),
              const SizedBox(height: 12),
              _PrivateKeyImportField(
                controller: _privateKeyCtrl,
                onNameSuggested: (name) {
                  if (_nameCtrl.text.isEmpty) setState(() => _nameCtrl.text = name);
                },
              ),
              const SizedBox(height: 12),
              ui.AppTextField(
                controller: _publicKeyCtrl,
                label: 'Public key (optional)',
                hint: 'ssh-rsa AAAA… or ssh-ed25519 …',
                mono: true,
                maxLines: 3,
              ),
              const SizedBox(height: 12),
              ui.AppTextField(
                controller: _passCtrl,
                label: 'Passphrase (optional)',
                hint: '••••••••',
                obscure: true,
              ),
            ] else ...[
              const SizedBox(height: 24),
              Text(l10n(context, 'sshkey.dialog.section.algorithm').toUpperCase(), style: t.eyebrow()),
              const SizedBox(height: 8),
              Container(height: 1, color: t.border),
              const SizedBox(height: 12),
              ui.Segmented<String>(
                options: const ['ed25519', 'rsa'],
                labels: const ['Ed25519 (recommended)', 'RSA 4096'],
                value: _keyType,
                onChange: (v) => setState(() => _keyType = v),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Dialog helper widgets
// ═══════════════════════════════════════════════════════════════════════════

class _TypeChip extends StatefulWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _TypeChip({required this.label, required this.active, required this.onTap});
  @override
  State<_TypeChip> createState() => _TypeChipState();
}

class _TypeChipState extends State<_TypeChip> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: widget.active
                ? t.accent.withValues(alpha: 0.12)
                : (_hover ? t.surfaceElevated : t.surfaceSunken),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: widget.active ? t.accent.withValues(alpha: 0.5) : t.border,
            ),
          ),
          child: Text(
            widget.label,
            style: t.label(
              size: 12,
              weight: FontWeight.w600,
              color: widget.active ? t.accent : t.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _ConnDropdown<T> extends StatelessWidget {
  final T value;
  final String hint;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;
  final bool mono;
  const _ConnDropdown({
    required this.value,
    required this.hint,
    required this.items,
    required this.onChanged,
    this.mono = false,
  });
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
        border: Border.all(color: t.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          isExpanded: true,
          hint: Text(hint, style: t.body(size: 13, color: t.textTertiary)),
          icon: Icon(Icons.expand_more, size: 14, color: t.textSecondary),
          dropdownColor: t.surfaceElevated,
          borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
          style: mono ? t.mono(size: 12, color: t.textPrimary) : t.body(size: 13, color: t.textPrimary),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _KeyPickerList extends StatelessWidget {
  final List<Map<String, dynamic>> keys;
  final int? selectedId;
  final ValueChanged<int?> onChange;
  const _KeyPickerList({required this.keys, required this.selectedId, required this.onChange});
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return Column(
      children: keys.map((k) {
        final id = k['id'] as int;
        final isSelected = selectedId == id;
        final pill = ((k['key_type'] ?? 'rsa') as String).toUpperCase();
        return Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: GestureDetector(
            onTap: () => onChange(id),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: AnimatedContainer(
                duration: ui.AppTheme.motionFast,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: isSelected ? t.accentSubtle : t.surfaceSunken,
                  borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
                  border: Border.all(color: isSelected ? t.accent : t.border),
                ),
                child: Row(children: [
                  Icon(Icons.vpn_key_rounded, size: 13,
                      color: isSelected ? t.accent : t.textTertiary),
                  const SizedBox(width: 8),
                  Expanded(child: Text(k['name'] ?? '',
                      style: t.body(size: 12.5, color: isSelected ? t.textPrimary : t.textSecondary))),
                  Text(pill, style: t.mono(size: 9, color: isSelected ? t.accent : t.textTertiary)
                      .copyWith(fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _SshTunnelToggleRow extends StatelessWidget {
  final bool enabled;
  final VoidCallback onToggle;
  const _SshTunnelToggleRow({required this.enabled, required this.onToggle});
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return GestureDetector(
      onTap: onToggle,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: ui.AppTheme.motionFast,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: enabled ? t.accentSubtle : t.surfaceSunken,
            borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
            border: Border.all(color: enabled ? t.accent : t.border),
          ),
          child: Row(children: [
            Icon(Icons.vpn_lock_rounded, size: 14, color: enabled ? t.accent : t.textTertiary),
            const SizedBox(width: 10),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Connect via SSH tunnel',
                    style: t.body(size: 13, color: enabled ? t.textPrimary : t.textSecondary)),
                Text('Forward a local port through the SSH server.',
                    style: t.caption(color: t.textTertiary)),
              ],
            )),
            ui.AppSwitch(value: enabled, onChanged: (_) => onToggle()),
          ]),
        ),
      ),
    );
  }
}

class _WarningBanner extends StatelessWidget {
  final String message;
  const _WarningBanner({required this.message});
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: t.warning.withOpacity(0.08),
        borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
        border: Border.all(color: t.warning.withOpacity(0.3)),
      ),
      child: Row(children: [
        Icon(Icons.warning_amber_rounded, size: 14, color: t.warning),
        const SizedBox(width: 8),
        Expanded(child: Text(message, style: t.caption(color: t.warning))),
      ]),
    );
  }
}

class _PrivateKeyImportField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String>? onNameSuggested;
  const _PrivateKeyImportField({required this.controller, this.onNameSuggested});
  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Text('Private key', style: t.label()),
          const Spacer(),
          GestureDetector(
            onTap: () async {
              final result = await FilePicker.platform.pickFiles(
                  dialogTitle: 'Select SSH private key');
              if (result != null && result.files.isNotEmpty) {
                final file = File(result.files.single.path!);
                final content = await file.readAsString();
                controller.text = content;
                onNameSuggested?.call(result.files.single.name);
              }
            },
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.file_open_rounded, size: 13, color: t.accent),
                const SizedBox(width: 4),
                Text('Browse file', style: t.caption(color: t.accent)),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        TextFormField(
          controller: controller,
          maxLines: 5,
          style: t.mono(size: 11),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: t.surfaceSunken,
            hintText: '-----BEGIN OPENSSH PRIVATE KEY-----',
            hintStyle: t.mono(size: 11, color: t.textTertiary),
            contentPadding: const EdgeInsets.all(10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
              borderSide: BorderSide(color: t.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
              borderSide: BorderSide(color: t.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ui.AppTheme.radiusMd),
              borderSide: BorderSide(color: t.accent, width: 1.4),
            ),
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// _SessionTab — data class for an open SSH session tab
// ═══════════════════════════════════════════════════════════════════

// ═══════════════════════════════════════════════════════════════════
// _SettingsSeg — compact segmented control for settings rows
// ═══════════════════════════════════════════════════════════════════

class _SettingsSeg extends StatelessWidget {
  final List<String> labels;
  final int selected;
  final void Function(int) onSelect;

  const _SettingsSeg({
    required this.labels,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return Container(
      height: 28,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: labels.asMap().entries.map((e) {
          final i = e.key;
          final label = e.value;
          final isOn = i == selected;
          return MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => onSelect(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 110),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                height: 24,
                decoration: BoxDecoration(
                  color: isOn ? t.surfaceElevated : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                  boxShadow: isOn
                      ? [BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 2, offset: const Offset(0, 1))]
                      : [],
                ),
                alignment: Alignment.center,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isOn ? FontWeight.w600 : FontWeight.w500,
                    color: isOn ? t.textPrimary : t.textSecondary,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _SessionTab {
  final String id;
  final String name;
  final String type; // 'ssh' or 'sql_*'
  final Map<String, dynamic> conn;
  final GlobalKey terminalKey;
  bool isLive;

  _SessionTab({
    required this.id,
    required this.name,
    required this.type,
    required this.conn,
  })  : terminalKey = GlobalKey(),
        isLive = false;
}

// ═══════════════════════════════════════════════════════════════════
// _SessionTabItem — individual tab pill in the session tab bar
// ═══════════════════════════════════════════════════════════════════

class _SessionTabItem extends StatefulWidget {
  final String label;
  final bool isActive;
  final bool isLive;
  final bool isHome;
  final VoidCallback onSelect;
  final VoidCallback? onClose;

  const _SessionTabItem({
    required this.label,
    required this.isActive,
    this.isLive = false,
    this.isHome = false,
    required this.onSelect,
    this.onClose,
  });

  @override
  State<_SessionTabItem> createState() => _SessionTabItemState();
}

class _SessionTabItemState extends State<_SessionTabItem> {
  bool _hover = false;
  bool _closeHover = false;

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);

    // Active: surface fill. Hover: subtle elevated fill. Else: transparent.
    final bgColor = widget.isActive
        ? t.surfaceElevated
        : _hover
            ? t.surfaceElevated.withValues(alpha: 0.55)
            : Colors.transparent;

    final textColor = widget.isActive
        ? t.textPrimary
        : t.textSecondary;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _closeHover = false;
      }),
      child: GestureDetector(
        onTap: widget.onSelect,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          constraints: const BoxConstraints(minWidth: 72, maxWidth: 160),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Status dot (connection tabs only)
              if (!widget.isHome) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: widget.isLive
                        ? const Color(0xFF30D158)
                        : t.textTertiary.withValues(alpha: 0.45),
                    shape: BoxShape.circle,
                    boxShadow: widget.isLive
                        ? [BoxShadow(color: const Color(0xFF30D158).withValues(alpha: 0.45), blurRadius: 5)]
                        : null,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              // Label
              Flexible(
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: widget.isActive ? FontWeight.w500 : FontWeight.w400,
                    color: textColor,
                    height: 1.0,
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
              // Close × (always visible, home tab included)
              const SizedBox(width: 5),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => setState(() => _closeHover = true),
                onExit: (_) => setState(() => _closeHover = false),
                child: GestureDetector(
                  onTap: widget.onClose,
                  behavior: HitTestBehavior.opaque,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 80),
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: _closeHover
                          ? t.borderStrong.withValues(alpha: 0.5)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.close_rounded,
                      size: 10,
                      color: _closeHover
                          ? t.textPrimary
                          : t.textTertiary.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
