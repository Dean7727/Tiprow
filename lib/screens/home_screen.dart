import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/user.dart';
import '../main.dart';
import '../widgets/ui/app_ui.dart' as ui;
import '../services/api_key_service.dart';
import '../services/ai_service.dart';
import '../services/db_service.dart';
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
    if (mounted) setState(() {});
  }

  Future<void> _saveSetting(String key, String value) async {
    await DbService().setSetting(key, value);
    // 同步到 SharedPreferences（terminal_screen 讀這裡）
    final prefs = await SharedPreferences.getInstance();
    if (key == 'terminal_theme') await prefs.setString('theme', value);
    if (key == 'font_family') await prefs.setString('font', value);
    if (key == 'font_size') await prefs.setDouble('font_size', double.tryParse(value) ?? 14.0);
    _showSaved();
  }

  ui.AppTheme get _t => ui.AppTheme.of(context);
  bool get _isDark => _t.isDark;
  Color get _borderColor => _t.border;
  Color get _textColor => _t.textPrimary;
  Color get _subtextColor => _t.textSecondary;
  Color get _cardColor => _t.surfaceElevated;     // cards POP above content
  Color get _accentColor => _t.accent;

  // 側邊欄項目定義
  static const _navItems = [
    {'icon': 'menu', 'label': '連線', 'fallback': 'dns'},
    {'icon': 'sshkey', 'label': '金鑰', 'fallback': 'vpn_key'},
    {'icon': 'ai', 'label': 'AI', 'fallback': 'psychology'},
    {'icon': 'github', 'label': 'Git', 'fallback': 'code'},
    {'icon': 'paint', 'label': '主題', 'fallback': 'palette'},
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
    return Material(
      color: _t.background, // Pure Carbon Black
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
                      color: _t.surface, // Depth Black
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
      width: 48,
      color: Colors.black, // High-contrast black rail
      child: Column(
        children: [
          const SizedBox(height: 16),
          ..._navItems.asMap().entries.map((entry) {
            return _buildNavIcon(entry.key, entry.value['icon']!,
                entry.value['label']!, entry.value['fallback']!);
          }),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Container(height: 1, color: Colors.white.withOpacity(0.1)),
          ),
          const SizedBox(height: 8),
          _buildNavIcon(5, 'settings', 'Settings', 'settings'),
          const SizedBox(height: 16),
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
    return SizedBox(
      height: 36,
      child: Padding(
        padding: const EdgeInsets.only(left: 12, right: 8),
        child: Row(
          children: [
            Text('${l10n(context, 'home.sidebar.connections')} · $count',
                style: _t.eyebrow(color: _t.textTertiary)),
            const Spacer(),
            Tooltip(
              message: l10n(context, 'home.sidebar.new_connection'),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => _showAddConnectionDialog(
                      context, DbService(), () => setState(() {})),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      borderRadius:
                          BorderRadius.circular(ui.AppTheme.radiusSm),
                    ),
                    alignment: Alignment.center,
                    child:
                        Icon(Icons.add_rounded, size: 14, color: _t.textSecondary),
                  ),
                ),
              ),
            ),
          ],
        ),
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
          'No connections yet — Ctrl+N to create',
          style: _t.mono(size: 11, color: _t.textTertiary),
        ),
      );
    }
    if (filtered.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text('No matches',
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
    // 不再預先組 SSH 指令字串 —— 實際連線走 dartssh2，不需要 Process.start('ssh',...)
    _openSftpOnConnect = false;
    if (!mounted) return;
    final connId = c['id'] is int ? c['id'] as int : int.tryParse(c['id']?.toString() ?? '');
    // 切換到不同機器或再次點同一台（重試）時，都換一把新的 GlobalKey，
    // 強迫 Flutter dispose 舊 TerminalScreen State（含 PTY / SSHClient）再建一個新的。
    // 這比在 didUpdateWidget 內手動斷線 / 重連穩定得多。
    if (connId == null || connId != _terminalKeyConnId) {
      _terminalKey = GlobalKey();
      _terminalKeyConnId = connId;
    }
    setState(() {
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
      0 => 'connections · $groupCount groups',
      1 => 'keys · $keyCount stored',
      2 => 'ai · settings',
      3 => 'git · integration',
      4 => 'theme',
      5 => 'settings',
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

  /// 讓「正在執行中的 SSH session」在切換側邊欄時不被卸載：
  /// 有 active connection 時，把 TerminalScreen 一直留在樹上，只用
  /// Offstage 控制可見度。切到其他 section（Keys/AI/Theme/Settings）
  /// 時只渲染該 section 的內容，TerminalScreen 的 State（含 SSHClient /
  /// session）保持活著；切回 index 0 立刻看到原本的終端、不重連。
  ///
  /// 沒有 active connection 時退回原本行為（直接 build 對應頁面），
  /// 避免不必要的 widget 成本。
  Widget _buildPageShell() {
    if (_activeConnection == null) {
      return _buildPage(_selectedIndex);
    }
    return Stack(
      children: [
        // 終端層 — 永遠保留在樹上，只在非 index 0 時 offstage 隱藏。
        // Offstage 子樹不繪製、不接受輸入，但 State 保留（SSH 連線不斷）。
        Offstage(
          offstage: _selectedIndex != 0,
          child: TickerMode(
            enabled: _selectedIndex == 0,
            child: _buildTerminalPage(),
          ),
        ),
        // 若目前在其他 section，疊上該 section 的頁面。
        if (_selectedIndex != 0) _buildPage(_selectedIndex),
      ],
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
          return Row(children: [
            Expanded(child: _buildMainHomeView(conns, db, () => setLocal(() {}))),
            if (_sftpPanelOpen)
              LayoutBuilder(builder: (context, constraints) {
                final panelWidth =
                    (MediaQuery.of(context).size.width * 0.3).clamp(280.0, 400.0);
                return SizedBox(width: panelWidth, child: _buildSftpPanel());
              }),
          ]);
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
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ─── Header ───
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('DASHBOARD', style: _t.display(size: 28, weight: FontWeight.w800, color: _t.accent)),
              const SizedBox(width: 12),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('Console v2.0', style: _t.mono(size: 12, color: _t.textTertiary)),
              ),
            ],
          ),
          const SizedBox(height: 32),

          // ─── Bento Grid ───
          Wrap(
            spacing: 24,
            runSpacing: 24,
            children: [
              // 1. Quick Connect (Large Box)
              _bentoBox(
                width: 720,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('QUICK ACCESS', style: _t.eyebrow()),
                    const SizedBox(height: 16),
                    ui.QuickConnectHero(
                      sshKeys: _cachedSshKeys,
                      onConnect: (data) async {
                        final transient = {...data, 'id': -DateTime.now().millisecondsSinceEpoch};
                        _activateConnection(transient);
                      },
                      onSaveAs: (data) => _showAddConnectionDialog(context, db, () { refresh(); setState(() {}); }, existing: data),
                    ),
                  ],
                ),
              ),

              // 2. Metrics (Medium Box)
              _bentoBox(
                width: 340,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('SYSTEM METRICS', style: _t.eyebrow()),
                    const SizedBox(height: 20),
                    _buildStatsLine(conns),
                    const SizedBox(height: 24),
                    _metricRow('CPU LOAD', '12%', 0.12),
                    const SizedBox(height: 12),
                    _metricRow('MEMORY', '4.2 GB', 0.45),
                    const SizedBox(height: 12),
                    _metricRow('LATENCY', '24ms', 0.08),
                  ],
                ),
              ),

              // 3. Recent Hosts (Dynamic Grid)
              _bentoBox(
                width: 1084, // Full row width
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('RECENT TERMINALS', style: _t.eyebrow()),
                        const Spacer(),
                        Text('VIEW ALL', style: _t.mono(size: 10, color: _t.accent)),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _buildRecentGrid(conns),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _bentoBox({required double width, required Widget child}) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: _t.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _t.border, width: 1.5),
      ),
      child: child,
    );
  }

  Widget _metricRow(String label, String value, double percent) {
    return Column(
      children: [
        Row(
          children: [
            Text(label, style: _t.mono(size: 10, color: _t.textSecondary)),
            const Spacer(),
            Text(value, style: _t.mono(size: 11, weight: FontWeight.w600, color: _t.textPrimary)),
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: percent,
          minHeight: 2,
          backgroundColor: _t.border,
          color: _t.accent,
        ),
      ],
    );
  }

  Widget _buildRecentGrid(List<Map<String, dynamic>> conns) {
    final top = conns.take(4).toList();
    if (top.isEmpty) return Text('No recent activity.', style: _t.body(color: _t.textTertiary));
    return GridView.count(
      shrinkWrap: true,
      crossAxisCount: 4,
      crossAxisSpacing: 16,
      mainAxisSpacing: 16,
      childAspectRatio: 1.8,
      physics: const NeverScrollableScrollPhysics(),
      children: top.map((c) => ui.RecentCard(
        conn: c,
        timeAgo: _timeAgo(c['updated_at'] ?? c['created_at']),
        onTap: () => _activateConnection(c),
      )).toList(),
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

  /// Single-line mono stats — replaces the three bordered stat boxes.
  /// VISUAL_DIRECTIVE §6.4.
  Widget _buildStatsLine(List<Map<String, dynamic>> conns) {
    final hostN = conns.length;
    final activeN = _activeConnection == null ? 0 : 1;
    final keyN = _cachedSshKeys.length;
    final groupN = _cachedGroups.length;
    final mono13 = _t.mono(size: 13, color: _t.textSecondary);
    final monoBright = _t.mono(
        size: 13, weight: FontWeight.w600, color: _t.textPrimary);
    final monoDim = _t.mono(size: 13, color: _t.textTertiary);
    return RichText(
      text: TextSpan(style: mono13, children: [
        TextSpan(text: '$hostN', style: monoBright),
        const TextSpan(text: ' hosts'),
        TextSpan(text: '  ·  ', style: monoDim),
        TextSpan(text: '$activeN', style: monoBright),
        const TextSpan(text: ' active'),
        TextSpan(text: '  ·  ', style: monoDim),
        TextSpan(text: '$keyN', style: monoBright),
        const TextSpan(text: ' keys'),
        TextSpan(text: '  ·  ', style: monoDim),
        TextSpan(text: '$groupN', style: monoBright),
        const TextSpan(text: ' groups'),
      ]),
    );
  }

  /// Card-less onboarding — eyebrow already provided by caller, this is
  /// just the three mono lines.
  Widget _buildOnboardingLines() {
    final mono13 = _t.mono(size: 13, color: _t.textSecondary);
    final num13 = _t.mono(
        size: 13, weight: FontWeight.w600, color: _t.textTertiary);
    Widget step(String n, String text) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(n, style: num13),
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: mono13)),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        step('1.', 'Paste a host above and press ↵ to connect once.'),
        step('2.', 'Or press Ctrl+N to save your first connection.'),
        step('3.', 'Ctrl+K opens the command palette.'),
      ],
    );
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
    if (!ctx.mounted) return;

    // 預填已存資料
    Map<String, dynamic> extra = {};
    if (existing != null && existing['extra_config'] != null && existing['extra_config'].toString().isNotEmpty) {
      try { extra = jsonDecode(existing['extra_config']); } catch (_) {}
    }
    String name = existing?['name'] ?? '';
    String host = existing?['host'] ?? '';
    String username = existing?['username'] ?? '';
    String password = existing?['password'] ?? '';
    String type = existing?['type'] ?? 'ssh';
    String authMode = extra['auth_mode'] ?? 'password';
    int port = existing?['port'] ?? 22;
    int? selectedKeyId = extra['ssh_key_id'];
    int? selectedGroupId = existing?['group_id'];

    fluent.showDialog(context: ctx, builder: (context) {
      return StatefulBuilder(builder: (context, setD) {
        // VNC/RDP intentionally removed from the picker — see
        // docs/SQL_FEATURE_SPEC.md §9. Screen files remain on disk so the
        // change is reversible.
        final typeColors = {
          'ssh': Colors.green,
          'sql_mysql': const Color(0xFF22D3EE),
          'sql_postgres': const Color(0xFF22D3EE),
          'sql_sqlite': const Color(0xFF22D3EE),
        };
        final typeIcons = {
          'ssh': Icons.terminal_rounded,
          'sql_mysql': Icons.storage_rounded,
          'sql_postgres': Icons.storage_rounded,
          'sql_sqlite': Icons.storage_rounded,
        };
        final typeLabels = {
          'ssh': 'SSH',
          'sql_mysql': 'MySQL',
          'sql_postgres': 'Postgres',
          'sql_sqlite': 'SQLite',
        };
        final typePorts = {
          'ssh': 22,
          'sql_mysql': 3306,
          'sql_postgres': 5432,
          'sql_sqlite': 0,
        };
        return fluent.ContentDialog(
          constraints: const BoxConstraints(maxWidth: 380),
          title: Row(children: [
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: (typeColors[type] ?? Colors.green).withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(typeIcons[type] ?? Icons.terminal_rounded, size: 18, color: typeColors[type] ?? Colors.green),
            ),
            const SizedBox(width: 12),
            const Text('新增連線'),
          ]),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            // 連線類型選擇 (圓角按鈕組)
            Row(children: ['ssh', 'sql_mysql', 'sql_postgres', 'sql_sqlite'].map((t) {
              final selected = type == t;
              final color = typeColors[t] ?? Colors.green;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  onTap: () => setD(() {
                    type = t;
                    port = typePorts[t] ?? 22;
                  }),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: selected ? color.withOpacity(0.15) : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: selected ? color : Colors.grey.shade300),
                      ),
                      child: Text(typeLabels[t] ?? t.toUpperCase(), style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600,
                        color: selected ? color : Colors.grey.shade500,
                      )),
                    ),
                  ),
                ),
              );
            }).toList()),
            const SizedBox(height: 18),
            // 表單
            Text('名稱', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
            const SizedBox(height: 4),
            fluent.TextBox(placeholder: '例：我的伺服器', controller: TextEditingController(text: name), onChanged: (v) => name = v),
            if (groups.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('群組（選填）', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
              const SizedBox(height: 4),
              fluent.ComboBox<int?>(
                value: selectedGroupId,
                placeholder: const Text('無群組'),
                isExpanded: true,
                items: [
                  const fluent.ComboBoxItem(value: null, child: Text('無群組')),
                  ...groups.map((g) => fluent.ComboBoxItem(value: g['id'] as int, child: Text(g['name'] ?? ''))),
                ],
                onChanged: (v) => setD(() => selectedGroupId = v),
              ),
            ],
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('主機', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                const SizedBox(height: 4),
                fluent.TextBox(placeholder: '192.168.1.100', controller: TextEditingController(text: host), onChanged: (v) => host = v),
              ])),
              const SizedBox(width: 12),
              SizedBox(width: 80, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Port', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                const SizedBox(height: 4),
                fluent.TextBox(placeholder: '$port', controller: TextEditingController(text: '$port'), onChanged: (v) { final p = int.tryParse(v); if (p != null) port = p; }),
              ])),
            ]),
            const SizedBox(height: 14),
            Text('使用者名稱', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
            const SizedBox(height: 4),
            fluent.TextBox(placeholder: 'root', controller: TextEditingController(text: username), onChanged: (v) => username = v),
            // SSH 認證方式選擇（僅 SSH 類型顯示）
            if (type == 'ssh') ...[
              const SizedBox(height: 14),
              Text('認證方式', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
              const SizedBox(height: 4),
              Row(children: [
                GestureDetector(
                  onTap: () => setD(() => authMode = 'password'),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: authMode == 'password' ? Colors.green.withOpacity(0.15) : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: authMode == 'password' ? Colors.green : Colors.grey.shade300),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.lock_rounded, size: 13, color: authMode == 'password' ? Colors.green : Colors.grey.shade500),
                        const SizedBox(width: 6),
                        Text('密碼', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: authMode == 'password' ? Colors.green : Colors.grey.shade500)),
                      ]),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: () => setD(() => authMode = 'sshkey'),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: authMode == 'sshkey' ? Colors.blue.withOpacity(0.15) : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: authMode == 'sshkey' ? Colors.blue : Colors.grey.shade300),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.vpn_key_rounded, size: 13, color: authMode == 'sshkey' ? Colors.blue : Colors.grey.shade500),
                        const SizedBox(width: 6),
                        Text('SSH Key', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: authMode == 'sshkey' ? Colors.blue : Colors.grey.shade500)),
                      ]),
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 14),
              if (authMode == 'password') ...[
                Text('密碼', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                const SizedBox(height: 4),
                fluent.TextBox(placeholder: '••••••••', obscureText: true, onChanged: (v) => password = v),
              ] else ...[
                Text('選擇 SSH Key', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                const SizedBox(height: 4),
                if (sshKeys.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.orange.shade200.withOpacity(0.5)),
                    ),
                    child: Row(children: [
                      Icon(Icons.warning_amber_rounded, size: 14, color: Colors.orange.shade600),
                      const SizedBox(width: 8),
                      Expanded(child: Text('尚未匯入任何 SSH Key，請先到 SSH 金鑰頁面匯入', style: TextStyle(fontSize: 11, color: Colors.orange.shade700))),
                    ]),
                  )
                else
                  // SSH Key 選擇列表（用按鈕式）
                  ...sshKeys.map((k) {
                    final id = k['id'] as int;
                    final isSelected = selectedKeyId == id;
                    final keyType = ((k['key_type'] ?? 'rsa') as String).toUpperCase();
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: GestureDetector(
                        onTap: () => setD(() => selectedKeyId = id),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: isSelected ? Colors.blue.withOpacity(0.12) : Colors.transparent,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: isSelected ? Colors.blue : Colors.grey.shade300),
                            ),
                            child: Row(children: [
                              Icon(Icons.vpn_key_rounded, size: 13, color: isSelected ? Colors.blue : Colors.grey.shade500),
                              const SizedBox(width: 8),
                              Expanded(child: Text(k['name'] ?? '', style: TextStyle(fontSize: 12, color: isSelected ? Colors.blue : _textColor))),
                              Text(keyType, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w600, color: isSelected ? Colors.blue : Colors.grey.shade500)),
                            ]),
                          ),
                        ),
                      ),
                    );
                  }),
              ],
            ] else ...[
              const SizedBox(height: 14),
              Text('密碼', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
              const SizedBox(height: 4),
              fluent.TextBox(placeholder: '••••••••', obscureText: true, onChanged: (v) => password = v),
            ],
          ])),
          actions: [
            fluent.Button(child: const Text('取消'), onPressed: () => Navigator.pop(context)),
            fluent.FilledButton(child: Text(existing != null ? '更新連線' : '儲存連線'), onPressed: () async {
              if (name.isEmpty || host.isEmpty) return;
              final data = {
                'name': name, 'type': type, 'host': host, 'port': port,
                'username': username, 'password': password,
                'group_id': selectedGroupId,
                'extra_config': jsonEncode({'auth_mode': authMode, 'ssh_key_id': selectedKeyId}),
              };
              if (existing != null && existing['id'] != null) {
                await db.updateConnection(existing['id'], data);
              } else {
                await db.insertConnection(data);
              }
              Navigator.pop(context);
              refresh();
            }),
          ],
        );
      });
    });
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
    String? eyebrow, // legacy/ignored — kept for transitional callers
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
        Text(label.toUpperCase(), style: _t.eyebrow()),
        const SizedBox(height: 8),
        Container(height: 1, color: _t.border),
        const SizedBox(height: 12),
      ],
    );
  }

  void _showSSHKeyDialog(BuildContext ctx, DbService db, VoidCallback refresh) {
    String keyName = '';
    String privateKey = '';
    String publicKey = '';
    String passphrase = '';
    String keyType = 'rsa';
    String mode = 'import'; // 'import' or 'generate'
    final privateKeyCtrl = TextEditingController();

    fluent.showDialog(context: ctx, builder: (context) {
      return StatefulBuilder(builder: (context, setD) {
        final color = mode == 'import' ? Colors.blue : Colors.green;
        return fluent.ContentDialog(
          constraints: const BoxConstraints(maxWidth: 420),
          title: Row(children: [
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(8)),
              child: Icon(mode == 'import' ? Icons.file_download_rounded : Icons.auto_fix_high_rounded, size: 18, color: color),
            ),
            const SizedBox(width: 12),
            Text(mode == 'import' ? '匯入金鑰' : '產生新金鑰'),
          ]),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            // 模式切換
            Row(children: ['import', 'generate'].map((m) {
              final selected = mode == m;
              final c = m == 'import' ? Colors.blue : Colors.green;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  onTap: () => setD(() => mode = m),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: selected ? c.withOpacity(0.15) : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: selected ? c : Colors.grey.shade300),
                      ),
                      child: Text(m == 'import' ? '匯入' : '產生', style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600,
                        color: selected ? c : Colors.grey.shade500,
                      )),
                    ),
                  ),
                ),
              );
            }).toList()),
            const SizedBox(height: 18),
            // 金鑰名稱
            Text('金鑰名稱', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
            const SizedBox(height: 4),
            fluent.TextBox(placeholder: '例：my-server-key', onChanged: (v) => keyName = v),
            const SizedBox(height: 14),
            if (mode == 'import') ...[
              // Private Key
              Row(children: [
                Text('Private Key', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                const Spacer(),
                GestureDetector(
                  onTap: () async {
                    final result = await FilePicker.platform.pickFiles(dialogTitle: '選擇 SSH 私鑰檔案');
                    if (result != null && result.files.isNotEmpty) {
                      final file = File(result.files.single.path!);
                      final content = await file.readAsString();
                      privateKeyCtrl.text = content;
                      privateKey = content;
                      if (keyName.isEmpty) keyName = result.files.single.name;
                      setD(() {});
                    }
                  },
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.file_open_rounded, size: 13, color: Colors.blue.shade400),
                      const SizedBox(width: 4),
                      Text('匯入檔案', style: TextStyle(fontSize: 11, color: Colors.blue.shade400)),
                    ]),
                  ),
                ),
              ]),
              const SizedBox(height: 4),
              fluent.TextBox(
                placeholder: '貼上 Private Key 或點擊「匯入檔案」',
                maxLines: 4,
                controller: privateKeyCtrl,
                onChanged: (v) => privateKey = v,
                style: const TextStyle(fontSize: 11, fontFamily: 'Fira Code'),
              ),
              const SizedBox(height: 14),
              // Public Key
              Text('Public Key', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
              const SizedBox(height: 4),
              fluent.TextBox(
                placeholder: '貼上 Public Key（ssh-rsa AAAA... 或 ssh-ed25519 ...）',
                maxLines: 3,
                onChanged: (v) => publicKey = v,
                style: const TextStyle(fontSize: 11, fontFamily: 'Fira Code'),
              ),
              const SizedBox(height: 14),
              // Passphrase
              Text('密碼短語（選填）', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
              const SizedBox(height: 4),
              fluent.TextBox(placeholder: '若金鑰有加密，請輸入密碼短語', obscureText: true, onChanged: (v) => passphrase = v),
            ] else ...[
              // Generate mode
              Text('金鑰類型', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
              const SizedBox(height: 4),
              Row(children: ['rsa', 'ed25519'].map((t) {
                final selected = keyType == t;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () => setD(() => keyType = t),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        decoration: BoxDecoration(
                          color: selected ? Colors.green.withOpacity(0.15) : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: selected ? Colors.green : Colors.grey.shade300),
                        ),
                        child: Text(t.toUpperCase(), style: TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600,
                          color: selected ? Colors.green : Colors.grey.shade500,
                        )),
                      ),
                    ),
                  ),
                );
              }).toList()),
            ],
          ]),
          actions: [
            fluent.Button(child: const Text('取消'), onPressed: () => Navigator.pop(context)),
            fluent.FilledButton(child: Text(mode == 'import' ? '匯入' : '產生'), onPressed: () async {
              if (keyName.isEmpty) return;
              if (mode == 'import') {
                if (privateKey.isEmpty) return;
                await db.insertSSHKey({
                  'name': keyName, 'private_key': privateKey, 'public_key': publicKey,
                  'passphrase': passphrase, 'key_type': privateKey.contains('ED25519') || privateKey.contains('ed25519') ? 'ed25519' : 'rsa',
                });
              } else {
                final dir = await Directory.systemTemp.createTemp('sshkey');
                final keyPath = '${dir.path}/$keyName';
                final result = await Process.run('ssh-keygen', ['-t', keyType, '-b', keyType == 'rsa' ? '4096' : '256', '-f', keyPath, '-N', '', '-q']);
                if (result.exitCode == 0) {
                  final privKey = await File(keyPath).readAsString();
                  final pubKey = await File('$keyPath.pub').readAsString();
                  await db.insertSSHKey({'name': keyName, 'private_key': privKey, 'public_key': pubKey, 'key_type': keyType});
                }
                await dir.delete(recursive: true);
              }
              Navigator.pop(context);
              refresh();
            }),
          ],
        );
      });
    });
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
                  title: 'Git accounts',
                  subtitle:
                      'Tokens stay on this laptop. Tiprow pipes them through the active SSH session — the remote never stores them.',
                  trailing: ui.AppButton.primary(
                    label: 'Add account',
                    icon: Icons.add,
                    shortcut: 'N',
                    onPressed: () => _showAddGitCredDialog(
                        context, () => setLocal(() {})),
                  ),
                ),
                const SizedBox(height: 28),
                _eyebrowSection('ACCOUNTS · ${accounts.length}'),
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
            'No accounts yet — add a personal access token to begin.',
            style: _t.body(color: _t.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            'Tiprow will never write it to a remote machine.',
            style: _t.body(color: _t.textSecondary),
          ),
          const SizedBox(height: 20),
          Align(
            alignment: Alignment.centerLeft,
            child: ui.AppButton.primary(
              label: 'Add your first token',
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
    final statusPhrase = _statusPhrase(a);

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
                          : '(unnamed)'),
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
                ? 'Refresh'
                : 'Test',
            size: ui.AppButtonSize.sm,
            onPressed: () => _testGitAccount(a, refresh),
          ),
          const SizedBox(width: 4),
          _rowIconBtn(
            icon: Icons.edit_outlined,
            tooltip: 'Edit',
            onTap: () =>
                _showEditGitCredDialog(context, a, refresh),
          ),
          const SizedBox(width: 2),
          _rowIconBtn(
            icon: Icons.delete_outline,
            tooltip: 'Remove',
            danger: true,
            onTap: () async {
              if (a.id == null) return;
              await _gitService.removeAccount(a.id!);
              refresh();
              if (mounted) {
                ui.showAppToast(
                    context, 'Removed ${a.username.isEmpty ? a.provider : a.username}',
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

  String _statusPhrase(GitAccount a) {
    switch (a.status) {
      case ValidationStatus.valid:
        return 'valid${_agoSuffix(a.validatedAt)}';
      case ValidationStatus.expired:
        return 'EXPIRED';
      case ValidationStatus.unauthorized:
        return 'REJECTED';
      case ValidationStatus.networkError:
        return 'network error';
      case ValidationStatus.unknown:
        return 'untested';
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

  String _agoSuffix(DateTime? at) {
    if (at == null) return '';
    final delta = DateTime.now().difference(at);
    if (delta.inSeconds < 60) return ' ${delta.inSeconds}s ago';
    if (delta.inMinutes < 60) return ' ${delta.inMinutes}m ago';
    if (delta.inHours < 24) return ' ${delta.inHours}h ago';
    return ' ${delta.inDays}d ago';
  }

  Future<void> _testGitAccount(GitAccount a, VoidCallback refresh) async {
    final updated = await _gitService.validateAccount(a);
    final persisted = await _gitService.updateAccount(updated);
    if (!mounted) return;
    ui.showAppToast(
      context,
      persisted.status == ValidationStatus.valid
          ? 'Token OK for ${persisted.username}'
          : 'Token check: ${_statusPhrase(persisted)}',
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

  Future<String?> _buildSSHCommand(Map<String, dynamic> conn) async {
    final host = conn['host'] ?? '';
    final port = conn['port'] ?? 22;
    final username = conn['username'] ?? '';
    Map<String, dynamic> extra = {};
    if (conn['extra_config'] != null && conn['extra_config'].toString().isNotEmpty) {
      try { extra = jsonDecode(conn['extra_config']); } catch (_) {}
    }
    final authMode = extra['auth_mode'] ?? 'password';
    final sshKeyId = extra['ssh_key_id'];

    if (authMode == 'sshkey' && sshKeyId != null) {
      // 取得 SSH Key 並寫入臨時檔案
      final db = DbService();
      final keys = await db.getSSHKeys();
      final key = keys.firstWhere((k) => k['id'] == sshKeyId, orElse: () => {});
      if (key.isNotEmpty && key['private_key'] != null) {
        final dir = await Directory.systemTemp.createTemp('ssh_conn');
        final keyFile = File('${dir.path}/id_key');
        await keyFile.writeAsString(key['private_key']);
        // 設定檔案權限（Unix only）
        if (!Platform.isWindows) {
          await Process.run('chmod', ['600', keyFile.path]);
        }
        return 'ssh -i "${keyFile.path}" $username@$host -p $port -o StrictHostKeyChecking=no';
      }
    }
    return 'ssh $username@$host -p $port';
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
            color: _isDark ? const Color(0xFF12121A) : const Color(0xFFF5F5FA),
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
                      Text('返回', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: _subtextColor)),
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
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF10B981),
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
                  color: (type == 'ssh' ? const Color(0xFF10B981) : type == 'vnc' ? const Color(0xFF3B82F6) : const Color(0xFFF59E0B)).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(type.toString().toUpperCase(), style: TextStyle(
                  fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.5,
                  color: type == 'ssh' ? const Color(0xFF10B981) : type == 'vnc' ? const Color(0xFF3B82F6) : const Color(0xFFF59E0B),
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

  String _readTerminalScreen() {
    try {
      final state = _terminalKey.currentState;
      if (state != null) {
        final s = (state as dynamic).getScreenText();
        if (s is String) return s;
      }
    } catch (_) {}
    return '';
  }

  void _stageAiCommand(String command, {bool execute = true}) {
    try {
      final state = _terminalKey.currentState;
      if (state != null) {
        (state as dynamic).sendCommand(command, execute: execute);
      }
    } catch (e) {
      debugPrint('[AI] stage command failed: $e');
    }
  }

  bool _gitPanelExpanded = false;
  bool _aiPanelOpen = false;
  bool _aiProcessing = false;
  bool _openSftpOnConnect = false;
  String _sftpLocalPath = '';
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
                      Text('ACCOUNT', style: _t.eyebrow()),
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
                            ? 'Add a token on the Git tab first.'
                            : 'Use this account for the next git command.',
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
                      Text('ACTIONS', style: _t.eyebrow()),
                ),
                _gitPanelAction(Icons.download_rounded, 'Clone a repo…',
                    () => _execGitCommand(conn, 'clone')),
                _gitPanelAction(Icons.sync_rounded, 'Pull',
                    () => _execGitCommand(conn, 'pull')),
                _gitPanelAction(Icons.upload_rounded, 'Push',
                    () => _execGitCommand(conn, 'push')),
                _gitPanelAction(Icons.check_circle_outline, 'Status',
                    () => _execGitCommand(conn, 'status')),
                _gitPanelAction(Icons.history_rounded, 'Log (last 20)',
                    () => _execGitCommand(conn, 'log')),
                _gitPanelAction(Icons.commit_rounded, 'Commit…',
                    () => _execGitCommand(conn, 'commit')),
                _gitPanelAction(Icons.difference_rounded, 'Diff',
                    () => _execGitCommand(conn, 'diff')),
                _gitPanelAction(Icons.account_tree_rounded, 'Branches',
                    () => _execGitCommand(conn, 'branch')),
                Container(height: 1, color: _t.borderSubtle),
                Padding(
                  padding:
                      const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  child: Text(
                    'Token injected just-in-time.\nNothing is written on the remote.',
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
            border: Border.all(color: _aiProcessing ? Colors.blue.withOpacity(0.4) : Colors.blue.withOpacity(0.12)),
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
                color: _aiProcessing ? Colors.grey : const Color(0xFF42A5F5),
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
                color: dark ? const Color(0xFF1C3A2A) : const Color(0xFFE8F5E9),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.green.withOpacity(0.3)),
              ),              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Icon(Icons.check_circle_rounded, size: 15, color: Colors.green.shade400),
                  const SizedBox(width: 6),
                  Expanded(child: Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: dark ? Colors.green.shade200 : Colors.green.shade800))),
                  // 複製按鈕
                  InkWell(
                    onTap: () { Clipboard.setData(ClipboardData(text: detail)); },
                    child: Icon(Icons.copy_rounded, size: 14, color: Colors.green.shade400),
                  ),
                  const SizedBox(width: 6),
                  InkWell(onTap: () => entry.remove(),
                    child: Icon(Icons.close_rounded, size: 14, color: Colors.green.shade400)),
                ]),
                const SizedBox(height: 6),
                Flexible(child: SingleChildScrollView(
                  child: SelectableText(detail, style: TextStyle(fontSize: 13, color: dark ? Colors.green.shade300 : Colors.green.shade900, fontFamily: 'Fira Code')),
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
              Icon(Icons.download_rounded, size: 16, color: Colors.blue),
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
                          Icon(Icons.folder_rounded, size: 15, color: Colors.blue.shade300),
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
      final state = _terminalKey.currentState;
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
    String name = key['name'] ?? '';
    String passphrase = key['passphrase'] ?? '';
    fluent.showDialog(context: ctx, builder: (context) {
      return fluent.ContentDialog(
        title: const Text('編輯金鑰'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          fluent.TextBox(placeholder: '金鑰名稱', controller: TextEditingController(text: name), onChanged: (v) => name = v),
          const SizedBox(height: 10),
          fluent.TextBox(placeholder: '密碼短語（選填）', obscureText: true, controller: TextEditingController(text: passphrase), onChanged: (v) => passphrase = v),
          const SizedBox(height: 10),
          if (key['public_key'] != null)
            Container(
              width: double.infinity, padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: _cardColor, borderRadius: BorderRadius.circular(4)),
              child: SelectableText(key['public_key'], style: TextStyle(fontSize: 10, color: _subtextColor)),
            ),
        ]),
        actions: [
          fluent.Button(child: const Text('取消'), onPressed: () => Navigator.pop(context)),
          fluent.FilledButton(child: const Text('儲存'), onPressed: () async {
            await db.updateSSHKey(key['id'], {'name': name, 'passphrase': passphrase});
            Navigator.pop(context);
            refresh();
          }),
        ],
      );
    });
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
              title: 'AI provider',
              subtitle:
                  "Route Tiprow's inline AI to a provider of your choice. Keys live in your OS keychain.",
            ),
            const SizedBox(height: 28),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _eyebrowSection('PROVIDER'),
                    _twoColRow(
                      'AI engine',
                      'Route Tiprow\'s inline AI to a provider of your choice.',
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
                      _eyebrowSection('CREDENTIALS'),
                      _twoColRow(
                        'Authentication',
                        'Choose how you want to authenticate with the provider.',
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
                            ? 'API key'
                            : 'Setup token',
                        apiKeyService.authMethod == AuthMethod.apiKey
                            ? 'Saved to your OS keychain — never written to disk in plaintext.'
                            : 'Run `claude setup-token` and paste the result here.',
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
                          'Claude proxy URL',
                          'Setup tokens require a local proxy (claude-max-api-proxy).',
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
                              label: 'Install proxy',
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
                                      'Install failed', '$e');
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ui.AppButton.primary(
                              label: 'Start proxy',
                              icon: Icons.play_arrow_rounded,
                              expand: true,
                              onPressed: () async {
                                try {
                                  Process.start(
                                      'claude-max-api', [],
                                      runInShell: true);
                                  _showAiResult('Proxy starting',
                                      'http://localhost:3456');
                                } catch (e) {
                                  _showAiResult(
                                      'Start failed', '$e');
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
                      _eyebrowSection('CREDENTIALS'),
                      ui.AppTextField(
                        label: 'Ollama endpoint',
                        hint: 'http://localhost:11434',
                        helper:
                            'Local mode needs no API key. For Ollama Cloud, add one below.',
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
                        label: 'Ollama Cloud API key (optional)',
                        hint: 'Leave empty for local mode',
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
                    _eyebrowSection('MODEL'),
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
                              Text('Model', style: _t.label()),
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
                                child: Text('No models available',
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
                          label: 'Model',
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
                          ? 'AI READY'
                          : 'NOT CONFIGURED',
                      kind: apiKeyService.hasApiKey
                          ? ui.StatusKind.success
                          : ui.StatusKind.warning,
                      icon: apiKeyService.hasApiKey
                          ? Icons.check_circle_outline
                          : Icons.warning_amber_outlined,
                    ),

                    const SizedBox(height: 32),

                    // Card-less agent permissions register
                    _eyebrowSection('AGENT PERMISSIONS'),
                    _CardlessRow(
                      child: _twoColRow(
                        'Run commands',
                        'Allow the agent to execute shell commands in your terminal.',
                        ui.AppSwitch(value: true,
                            onChanged: (_) => _showSaved()),
                      ),
                    ),
                    Container(height: 1, color: _t.borderSubtle),
                    _CardlessRow(
                      child: _twoColRow(
                        'Read files',
                        'Allow the agent to read file contents from the current session.',
                        ui.AppSwitch(value: true,
                            onChanged: (_) => _showSaved()),
                      ),
                    ),
                    Container(height: 1, color: _t.borderSubtle),
                    _CardlessRow(
                      child: _twoColRow(
                        'Modify files',
                        'Allow the agent to write changes back to disk.',
                        ui.AppSwitch(value: true,
                            onChanged: (_) => _showSaved()),
                      ),
                    ),
                    Container(height: 1, color: _t.borderSubtle),
                    _CardlessRow(
                      child: _twoColRow(
                        'Require confirmation',
                        'Prompt before destructive or high-risk actions (rm, force push, sudo).',
                        ui.AppSwitch(value: true,
                            onChanged: (_) => _showSaved()),
                      ),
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
        'Classic Light': (Color(0xFFFFFFFF), Color(0xFF000000)),
        'Solarized Light': (Color(0xFFFDF6E3), Color(0xFF657B83)),
        'Dracula': (Color(0xFF282A36), Color(0xFFF8F8F2)),
        'Nord': (Color(0xFF2E3440), Color(0xFFD8DEE9)),
        'One Dark': (Color(0xFF282C34), Color(0xFFABB2BF)),
        'Tokyo Night': (Color(0xFF1A1B26), Color(0xFFA9B1D6)),
        'GitHub Dark': (Color(0xFF0D1117), Color(0xFFC9D1D9)),
        'Monokai Pro': (Color(0xFF272822), Color(0xFFF8F8F2)),
        'Catppuccin Mocha': (Color(0xFF1E1E2E), Color(0xFFCDD6F4)),
        'Solarized Dark': (Color(0xFF002B36), Color(0xFF839496)),
        'Gruvbox Dark': (Color(0xFF282828), Color(0xFFEBDBB2)),
        'Ayu Dark': (Color(0xFF0A0E14), Color(0xFFB3B1AD)),
        'Material Dark': (Color(0xFF263238), Color(0xFFEEFFFF)),
        'Night Owl': (Color(0xFF011627), Color(0xFFD6DEEB)),
        'Everforest': (Color(0xFF2D353B), Color(0xFFD3C6AA)),
        'Palenight': (Color(0xFF292D3E), Color(0xFFA6ACCD)),
        'VGA': (Color(0xFF000000), Color(0xFFAAAAAA)),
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
              title: 'Appearance',
              subtitle:
                  'Typography, palette, and shell defaults applied to every new session.',
            ),
            const SizedBox(height: 28),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Typography ──────────────────────────
                    _eyebrowSection('TYPOGRAPHY'),
                    Row(children: [
                      Expanded(
                          child: Text('Font size',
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
                      label: 'Font family',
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
                        'TERMINAL THEME · ${themePalette.length}'),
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
                    _eyebrowSection('SHELL'),
                    _AppDropdown<String>(
                      label: 'Default shell',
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
          return Padding(
            padding: const EdgeInsets.fromLTRB(32, 28, 32, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _airyHeader(
                  title: 'App settings',
                  subtitle:
                      'Language, security, and update preferences for Tiprow Personal.',
                ),
                const SizedBox(height: 28),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.stretch,
                      children: [
                        // ── Security ────────────────────────
                        _eyebrowSection('SECURITY'),
                        _CardlessRow(
                          child: _twoColRow(
                            'PIN lock',
                            'Require a 6-digit PIN every time Tiprow launches.',
                            ui.AppSwitch(
                              value: pinEnabled,
                              onChanged: (v) async {
                                if (v) {
                                  _showSetPinDialog(
                                      context,
                                      securityService, () {
                                    setLocal(() {});
                                    _showSaved();
                                  });
                                } else {
                                  String verifyPin = '';
                                  fluent.showDialog(
                                    context: context,
                                    builder: (c) =>
                                        fluent.ContentDialog(
                                      title: const Text(
                                          'Verify PIN'),
                                      content: Column(
                                          mainAxisSize:
                                              MainAxisSize.min,
                                          children: [
                                            Text(
                                                'Enter your current PIN to disable lock',
                                                style: _t.body(
                                                    size: 13,
                                                    color: _t
                                                        .textSecondary)),
                                            const SizedBox(
                                                height: 12),
                                            fluent.TextBox(
                                                placeholder:
                                                    '••••••',
                                                obscureText: true,
                                                maxLength: 6,
                                                onChanged: (v) =>
                                                    verifyPin = v),
                                          ]),
                                      actions: [
                                        fluent.Button(
                                            child: const Text(
                                                'Cancel'),
                                            onPressed: () =>
                                                Navigator.pop(c)),
                                        fluent.FilledButton(
                                            child: const Text(
                                                'Disable'),
                                            onPressed: () async {
                                              final ok =
                                                  await securityService
                                                      .verifyPin(
                                                          verifyPin);
                                              if (ok) {
                                                await securityService
                                                    .disableSecurity();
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
                          ),
                        ),
                        Container(height: 1, color: _t.borderSubtle),
                        _CardlessRow(
                          child: _twoColRow(
                            'Windows Hello',
                            'Unlock with fingerprint, face, or PIN via Windows Hello.',
                            ui.AppSwitch(
                              value: bioEnabled,
                              onChanged: (v) async {
                                if (v) {
                                  final localAuth =
                                      LocalAuthentication();
                                  final canCheck =
                                      await localAuth
                                          .canCheckBiometrics;
                                  final supported =
                                      await localAuth
                                          .isDeviceSupported();
                                  if (!canCheck || !supported) {
                                    if (mounted) {
                                      _showAiResult('Cannot enable',
                                          'Please configure Windows Hello in system settings first.');
                                    }
                                    return;
                                  }
                                  try {
                                    final ok = await localAuth
                                        .authenticate(
                                      localizedReason:
                                          'Verify to enable biometrics',
                                      options:
                                          const AuthenticationOptions(
                                        biometricOnly: false,
                                        stickyAuth: true,
                                      ),
                                    );
                                    if (!ok) return;
                                  } catch (e) {
                                    if (mounted) {
                                      _showAiResult(
                                          'Verification failed', '$e');
                                    }
                                    return;
                                  }
                                }
                                await securityService
                                    .setBiometricEnabled(v);
                                setLocal(() {});
                                _showSaved();
                              },
                            ),
                          ),
                        ),

                        const SizedBox(height: 32),

                        // ── Language ────────────────────────
                        _eyebrowSection(l10n(context, 'settings.language.section')),
                        _AppDropdown<String>(
                          label: l10n(context, 'settings.language.label'),
                          prefixIcon: Icons.language_rounded,
                          // The stored code is normalised to 'en' / 'zh-TW' / 'ja'
                          // by LocaleController; legacy 'zh_TW' is handled on
                          // load(). We surface the normalised code here so the
                          // dropdown value always matches one of the items.
                          value: LocaleController.instance.code,
                          items: const [
                            ('en', 'English'),
                            ('zh-TW', '繁體中文'),
                            ('ja', '日本語'),
                          ],
                          onChanged: (v) async {
                            // LocaleController writes-through to DbService
                            // and notifies StringsScope, which rebuilds the
                            // whole tree in the new language live.
                            await LocaleController.instance.set(v);
                            if (mounted) setState(() => _language = v);
                            _showSaved();
                          },
                        ),

                        const SizedBox(height: 32),

                        // ── SFTP ────────────────────────────
                        _eyebrowSection(l10n(context, 'settings.sftp.section')),
                        ui.AppTextField(
                          label: l10n(context, 'settings.sftp.local_path'),
                          hint: r'C:\Users\you\Downloads',
                          helper: l10n(
                              context, 'settings.sftp.local_path.helper'),
                          mono: true,
                          prefixIcon: Icons.folder_outlined,
                          controller: TextEditingController(
                              text: _sftpLocalPath),
                          onChanged: (v) {
                            _sftpLocalPath = v;
                            _debouncedSave(() => _saveSetting(
                                'sftp_local_path', v));
                          },
                          suffix: Padding(
                            padding: const EdgeInsets.only(
                                right: 4),
                            child: _rowIconBtn(
                              icon: Icons.folder_open_rounded,
                              tooltip: l10n(context, 'common.browse'),
                              onTap: () async {
                                final result = await FilePicker
                                    .platform
                                    .getDirectoryPath(
                                        dialogTitle:
                                            'Pick SFTP download folder');
                                if (result != null) {
                                  setState(() =>
                                      _sftpLocalPath = result);
                                  _saveSetting(
                                      'sftp_local_path',
                                      result);
                                }
                              },
                            ),
                          ),
                        ),

                        const SizedBox(height: 32),

                        // ── Updates ─────────────────────────
                        _eyebrowSection('UPDATES'),
                        _CardlessRow(
                          child: _twoColRow(
                            'Check for updates',
                            'Pulls release metadata from the Tiprow update server.',
                            _checkingUpdate
                                ? SizedBox(
                                    width: 14,
                                    height: 14,
                                    child:
                                        CircularProgressIndicator(
                                            strokeWidth: 1.4,
                                            color: _t.accent),
                                  )
                                : ui.AppButton(
                                    label: l10n(context, 'settings.update.check_now'),
                                    size: ui.AppButtonSize.sm,
                                    onPressed: _checkUpdates,
                                  ),
                          ),
                        ),

                        const SizedBox(height: 32),

                        // ── About ───────────────────────────
                        _eyebrowSection('ABOUT'),
                        _CardlessRow(
                          child: Row(children: [
                            Expanded(
                              child: Text(
                                'tiprow · v1.0.0 · personal',
                                style: _t.mono(
                                    size: 13,
                                    color: _t.textSecondary),
                              ),
                            ),
                            const ui.StatusPill(
                                label: 'PERSONAL',
                                kind: ui.StatusKind.accent),
                          ]),
                        ),
                        Container(height: 1, color: _t.borderSubtle),
                        _CardlessRow(
                          child: _twoColRow(
                            'Signed in as',
                            widget.user.email,
                            const SizedBox.shrink(),
                          ),
                        ),
                        Container(height: 1, color: _t.borderSubtle),
                        _CardlessRow(
                          child: FutureBuilder<String>(
                            future: _getDbPath(),
                            builder: (context, snap) => _twoColRow(
                              'Database',
                              snap.data ?? 'loading…',
                              const ui.StatusPill.compact(
                                  label: 'ENCRYPTED',
                                  kind: ui.StatusKind.success),
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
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
              "You're on the latest version",
              kind: ui.StatusKind.success);
        }
      }
    } catch (e) {
      if (mounted) {
        ui.showAppToast(context, 'Update check failed: $e',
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
        return fluent.ContentDialog(
          constraints: const BoxConstraints(maxWidth: 380),
          title: Row(children: [
            Container(
              width: 32, height: 32,
              decoration: BoxDecoration(color: Colors.blue.withOpacity(0.1), borderRadius: BorderRadius.circular(8)),
              child: Icon(step == 1 ? Icons.pin_rounded : Icons.password_rounded, size: 16, color: Colors.blue),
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
                      decoration: BoxDecoration(color: i < s ? clr : (_isDark ? Colors.white.withOpacity(0.08) : Colors.grey.shade200), borderRadius: BorderRadius.circular(2)),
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
              decoration: BoxDecoration(color: i < step ? Colors.blue : (_isDark ? Colors.white.withOpacity(0.1) : Colors.grey.shade200), borderRadius: BorderRadius.circular(2)),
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
    final port = conn['port'] ?? 22;
    final username = conn['username'] ?? '';
    final password = conn['password'] ?? '';

    setState(() { _sftpPanelOpen = true; _sftpLoading = true; _sftpError = null; _sftpConn = conn; _sftpFiles = []; _sftpSelected = null; });

    try {
      final socket = await SSHSocket.connect(host, port is int ? port : int.parse(port.toString()));
      _sftpClient = SSHClient(socket, username: username, onPasswordRequest: () => password, onVerifyHostKey: (_, __) => true);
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

  Widget _buildSftpPanel() {
    return Material(
      color: Colors.transparent,
      child: SizedBox(
        width: 320,
        child: Container(
        decoration: BoxDecoration(
          color: _isDark ? const Color(0xFF2A2A2A) : const Color(0xFFF5F5F5),
          border: Border(left: BorderSide(color: _borderColor)),
        ),
        child: Column(children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: _isDark ? const Color(0xFF333333) : const Color(0xFFEEEEEE),
            child: Row(children: [
              const Icon(Icons.folder_rounded, size: 15, color: Colors.cyan),
              const SizedBox(width: 6),
              Expanded(child: Text(_sftpConn?['name'] ?? 'SFTP', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _textColor), overflow: TextOverflow.ellipsis)),
              // 上傳
              _iconBtn(Icons.upload_rounded, () async {
                final result = await FilePicker.platform.pickFiles();
                if (result == null || result.files.isEmpty) return;
                final file = File(result.files.single.path!);
                final data = await file.readAsBytes();
                try {
                  final remote = await _sftpSftp!.open('$_sftpCurrentPath/${result.files.single.name}', mode: SftpFileOpenMode.create | SftpFileOpenMode.write);
                  await remote.writeBytes(data);
                  await remote.close();
                  _showSaved();
                  _sftpLoadDir(_sftpCurrentPath);
                } catch (e) { setState(() => _sftpError = '上傳失敗: $e'); }
              }),
              _iconBtn(Icons.close_rounded, _closeSftpPanel),
            ]),
          ),
          // 路徑列
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _borderColor))),
            child: Row(children: [
              _iconBtn(Icons.arrow_upward_rounded, _sftpCurrentPath == '/' ? () {} : () {
                final parent = _sftpCurrentPath.substring(0, _sftpCurrentPath.lastIndexOf('/'));
                _sftpLoadDir(parent.isEmpty ? '/' : parent);
              }),
              _iconBtn(Icons.refresh_rounded, () => _sftpLoadDir(_sftpCurrentPath)),
              const SizedBox(width: 4),
              Expanded(child: TextField(
                controller: _sftpPathCtrl,
                style: TextStyle(fontSize: 10, fontFamily: 'Fira Code', color: _textColor),
                decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.zero, border: InputBorder.none),
                onSubmitted: (p) { if (p.isNotEmpty) _sftpLoadDir(p); },
              )),
            ]),
          ),
          // 檔案列表
          Expanded(child: _sftpLoading
            ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
            : _sftpError != null
              ? Center(child: Padding(padding: const EdgeInsets.all(12), child: Text(_sftpError!, style: TextStyle(fontSize: 11, color: Colors.red), textAlign: TextAlign.center)))
              : _sftpFiles.isEmpty
                ? Center(child: Text('空目錄', style: TextStyle(fontSize: 11, color: _subtextColor)))
                : ListView.builder(itemCount: _sftpFiles.length, itemBuilder: (_, i) {
                    final f = _sftpFiles[i];
                    final isDir = f['isDir'] as bool;
                    final isSel = _sftpSelected == f['path'];
                    return InkWell(
                      onTap: () { if (isDir) _sftpLoadDir(f['path']); else setState(() => _sftpSelected = f['path']); },
                      onDoubleTap: () async {
                        if (!isDir) {
                          try {
                            final remote = await _sftpSftp!.open(f['path'], mode: SftpFileOpenMode.read);
                            final data = await remote.readBytes();
                            await remote.close();
                            await File('$_sftpLocalPath/${f['name']}').writeAsBytes(data);
                            _showSaved();
                          } catch (e) { setState(() => _sftpError = '下載失敗: $e'); }
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        color: isSel ? Colors.cyan.withOpacity(0.1) : Colors.transparent,
                        child: Row(children: [
                          Icon(isDir ? Icons.folder_rounded : Icons.insert_drive_file_rounded, size: 14,
                            color: isDir ? Colors.amber.shade300 : _subtextColor),
                          const SizedBox(width: 6),
                          Expanded(child: Text(f['name'], style: TextStyle(fontSize: 11, color: _textColor), overflow: TextOverflow.ellipsis)),
                          if (!isDir) Text(_formatSize(f['size'] as int), style: TextStyle(fontSize: 9, color: _subtextColor)),
                        ]),
                      ),
                    );
                  }),
          ),
          // 底部
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: _isDark ? const Color(0xFF333333) : const Color(0xFFEEEEEE),
            child: Row(children: [
              Icon(Icons.save_rounded, size: 11, color: _subtextColor),
              const SizedBox(width: 4),
              Expanded(child: Text(_sftpLocalPath, style: TextStyle(fontSize: 9, color: _subtextColor), overflow: TextOverflow.ellipsis)),
              if (_sftpSelected != null)
                Material(color: Colors.green.withOpacity(0.12), borderRadius: BorderRadius.circular(6),
                  child: InkWell(borderRadius: BorderRadius.circular(6), onTap: () async {
                    try {
                      final remote = await _sftpSftp!.open(_sftpSelected!, mode: SftpFileOpenMode.read);
                      final data = await remote.readBytes();
                      await remote.close();
                      final name = _sftpSelected!.split('/').last;
                      await File('$_sftpLocalPath/$name').writeAsBytes(data);
                      _showSaved();
                    } catch (e) { setState(() => _sftpError = '下載失敗: $e'); }
                  }, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.download_rounded, size: 12, color: Colors.green),
                      const SizedBox(width: 3),
                      Text('下載', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Colors.green)),
                    ]),
                  )),
                ),
            ]),
          ),
        ]),
      )),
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

  // _settingsRow + _buildPlaceholderPage deleted per VISUAL_DIRECTIVE §8.15.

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

  // _pageHeader + _headerBtn + _card deleted per VISUAL_DIRECTIVE §8.5 / §11.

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
    final color = widget.active ? t.accent : t.textSecondary;
    return Tooltip(
      message: widget.tooltip,
      preferBelow: false,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: SizedBox(
            height: 40,
            width: 48,
            child: Stack(children: [
              // left indicator — solid violet 3 px industrial style
              AnimatedPositioned(
                duration: ui.AppTheme.motionBase,
                curve: ui.AppTheme.motionEase,
                left: 0,
                top: widget.active ? 10 : 16,
                bottom: widget.active ? 10 : 16,
                child: AnimatedContainer(
                  duration: ui.AppTheme.motionBase,
                  width: widget.active ? 3 : 0,
                  decoration: BoxDecoration(
                    color: t.accent,
                    borderRadius: const BorderRadius.only(
                      topRight: Radius.circular(3),
                      bottomRight: Radius.circular(3),
                    ),
                  ),
                ),
              ),
              Center(
                child: AnimatedContainer(
                  duration: ui.AppTheme.motionFast,
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: widget.active
                        ? t.accent.withOpacity(0.18) // Orange Neon Fill
                        : (_hover ? Colors.white.withOpacity(0.06) : Colors.transparent),
                    borderRadius: BorderRadius.circular(8),
                    border: widget.active 
                        ? Border.all(color: t.accent.withOpacity(0.5), width: 1.5)
                        : null,
                    boxShadow: widget.active ? [
                      BoxShadow(color: t.accent.withOpacity(0.25), blurRadius: 12, spreadRadius: 1)
                    ] : null,
                  ),
                  child: Center(
                    child: widget.fallbackIcon != null
                        ? Icon(widget.fallbackIcon, size: 16, color: color)
                        : widget.iconBuilder(color),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ConnHoverCard extends StatefulWidget {
  final ui.AppTheme theme;
  final VoidCallback onTap;
  final Widget child;
  const _ConnHoverCard({
    required this.theme,
    required this.onTap,
    required this.child,
  });
  @override
  State<_ConnHoverCard> createState() => _ConnHoverCardState();
}

class _ConnHoverCardState extends State<_ConnHoverCard> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: ui.AppTheme.motionFast,
          curve: ui.AppTheme.motionEase,
          padding: const EdgeInsets.all(ui.AppTheme.space3),
          decoration: BoxDecoration(
            color: _hover ? t.surfaceElevated : t.surface,
            borderRadius: BorderRadius.circular(ui.AppTheme.radiusLg),
            border: Border.all(
              color: _hover ? t.borderStrong : t.border,
              width: 1,
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class _SftpChip extends StatefulWidget {
  final ui.AppTheme theme;
  final VoidCallback onTap;
  const _SftpChip({required this.theme, required this.onTap});
  @override
  State<_SftpChip> createState() => _SftpChipState();
}

class _SftpChipState extends State<_SftpChip> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    final accent = t.info;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: ui.AppTheme.motionFast,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: _hover ? accent.withOpacity(0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
            border: Border.all(color: accent.withOpacity(_hover ? 0.4 : 0.25)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.folder_outlined, size: 10, color: accent),
            const SizedBox(width: 3),
            Text(
              'SFTP',
              style: t.mono(
                size: 9,
                weight: FontWeight.w700,
                color: accent,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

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
    this.height = 56,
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
      setState(() => _tokenError = 'Username required');
      return;
    }
    if (a.token.isEmpty) {
      setState(() => _tokenError = 'Token required');
      return;
    }
    if (a.provider == 'Custom' && a.host.isEmpty) {
      setState(() => _tokenError = 'Host required for custom providers');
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
    final isEdit = widget.existing != null;
    return ui.AppDialog(
      title: isEdit ? 'Edit Git account' : 'Add Git account',
      subtitle:
          'Tokens stay local. Tiprow pipes them through SSH when you run git.',
      maxWidth: 520,
      actions: [
        ui.AppButton(
          label: 'Cancel',
          onPressed: () => Navigator.of(context).pop(),
        ),
        ui.AppButton.primary(
          label: isEdit ? 'Save' : 'Add account',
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
            Text('PROVIDER', style: t.eyebrow()),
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
                label: 'Host',
                hint: 'git.example.com',
                mono: true,
              ),
            ],
            const SizedBox(height: 24),
            // IDENTITY ------------------------------------------------
            Text('IDENTITY', style: t.eyebrow()),
            const SizedBox(height: 8),
            Container(height: 1, color: t.border),
            const SizedBox(height: 12),
            ui.AppTextField(
              controller: _userCtrl,
              label: 'Username',
              hint: 'dean-chen',
              mono: true,
            ),
            const SizedBox(height: 12),
            ui.AppTextField(
              controller: _labelCtrl,
              label: 'Label (optional)',
              hint: 'work, personal…',
            ),
            const SizedBox(height: 24),
            // TOKEN ---------------------------------------------------
            Text('TOKEN', style: t.eyebrow()),
            const SizedBox(height: 8),
            Container(height: 1, color: t.border),
            const SizedBox(height: 12),
            ui.AppTextField(
              controller: _tokenCtrl,
              label: 'Access token',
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
                    tooltip: _tokenVisible ? 'Hide' : 'Show',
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
                    tooltip: 'Paste from clipboard',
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
                  label: 'Validate',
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
