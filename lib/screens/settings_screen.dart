import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user.dart';
import '../services/localization_service.dart';
import '../services/update_service.dart';
import '../services/api_key_service.dart';
import '../services/security_service.dart';
import '../services/db_service.dart';
import '../widgets/ui/app_ui.dart';

class SettingsScreen extends StatefulWidget {
  final User user;
  const SettingsScreen({super.key, required this.user});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

enum _Section { ai, terminal, shell, security, about }

class _SettingsScreenState extends State<SettingsScreen> {
  final _apiKeyService = ApiKeyService();
  final _updateService = UpdateService();
  final _securityService = SecurityService();

  _Section _section = _Section.ai;

  double _fontSize = 14.0;
  String _fontFamily = 'Fira Code';
  bool _copyOnSelect = true;
  String _shellPath = 'powershell.exe';

  final _apiKey = TextEditingController();
  final _setupToken = TextEditingController();
  final _ollamaUrl = TextEditingController();
  bool _obscureApiKey = true;
  bool _obscureSetupToken = true;
  bool _checkingUpdate = false;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _loadApi();
  }

  @override
  void dispose() {
    _apiKey.dispose();
    _setupToken.dispose();
    _ollamaUrl.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final db = DbService();
    double? fs;
    String? ff, sp;
    bool? cos;
    // 優先從 DB 讀
    try {
      final v = await db.getSetting('font_size');
      if (v != null) fs = double.tryParse(v);
      ff = await db.getSetting('font_family');
      final c = await db.getSetting('copy_on_select');
      if (c != null) cos = c == 'true';
      sp = await db.getSetting('shell_path');
    } catch (_) {}
    // DB 沒有就從 SharedPreferences 讀（舊資料遷移）
    if (fs == null || ff == null || sp == null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        fs ??= prefs.getDouble('font_size');
        ff ??= prefs.getString('font_family');
        cos ??= prefs.getBool('copy_on_select');
        sp ??= prefs.getString('shell_path');
      } catch (_) {}
    }
    setState(() {
      _fontSize = fs ?? 14.0;
      _fontFamily = ff ?? 'Fira Code';
      _copyOnSelect = cos ?? true;
      _shellPath = sp ?? 'powershell.exe';
    });
  }

  Future<void> _save() async {
    final db = DbService();
    try {
      await db.setSetting('font_size', _fontSize.toString());
      await db.setSetting('font_family', _fontFamily);
      await db.setSetting('copy_on_select', _copyOnSelect.toString());
      await db.setSetting('shell_path', _shellPath);
    } catch (_) {}
    // 同步寫 SharedPreferences 讓其他地方即時讀到
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('font_size', _fontSize);
      await prefs.setString('font_family', _fontFamily);
      await prefs.setBool('copy_on_select', _copyOnSelect);
      await prefs.setString('shell_path', _shellPath);
    } catch (_) {}
  }

  Future<void> _loadApi() async {
    await _apiKeyService.initialize();
    _ollamaUrl.text = _apiKeyService.ollamaUrl;
    _updateKey();
    _updateToken();
    setState(() {});
  }

  void _updateKey() {
    _apiKey.text = switch (_apiKeyService.currentProvider) {
      AIProvider.anthropic => _apiKeyService.anthropicApiKey ?? '',
      AIProvider.openai => _apiKeyService.openaiApiKey ?? '',
      AIProvider.gemini => _apiKeyService.geminiApiKey ?? '',
      AIProvider.ollama => '',
    };
  }

  void _updateToken() {
    _setupToken.text = switch (_apiKeyService.currentProvider) {
      AIProvider.anthropic => _apiKeyService.anthropicSetupToken ?? '',
      AIProvider.openai => _apiKeyService.openaiSetupToken ?? '',
      AIProvider.gemini => _apiKeyService.geminiSetupToken ?? '',
      AIProvider.ollama => '',
    };
  }

  Future<void> _checkUpdates() async {
    final s = LocalizationService.get;
    setState(() => _checkingUpdate = true);
    try {
      final info = await _updateService.checkForUpdates();
      if (!mounted) return;
      if (info == null) {
        showAppToast(context, s('settings.update.check_error'),
            kind: StatusKind.warning);
        return;
      }
      if (info.hasUpdate) {
        final ok = await showDialog<bool>(
          context: context,
          barrierDismissible: !info.forceUpdate,
          builder: (ctx) {
            final t = AppTheme.of(ctx);
            return AppDialog(
              title: info.forceUpdate
                  ? s('settings.update.required')
                  : s('settings.update.available'),
              subtitle: 'v${info.latestVersion} · ${info.fileSize} · ${info.releaseDate}',
              actions: [
                if (!info.forceUpdate)
                  AppButton.ghost(
                      label: s('settings.update.later'),
                      onPressed: () => Navigator.pop(ctx, false)),
                AppButton.primary(
                    label: s('settings.update.install'),
                    onPressed: () => Navigator.pop(ctx, true)),
              ],
              child: Container(
                padding: const EdgeInsets.all(AppTheme.space3),
                decoration: BoxDecoration(
                  color: t.surfaceSunken,
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  border: Border.all(color: t.border),
                ),
                child: SelectableText(
                  info.releaseNotes,
                  style: t.mono(size: 11, color: t.textSecondary),
                ),
              ),
            );
          },
        );
        if (ok == true) {
          await _updateService.downloadAndInstall(info.downloadUrl);
        }
      } else {
        if (mounted) {
          showAppToast(context, s('settings.update.latest'),
              kind: StatusKind.success);
        }
      }
    } catch (e) {
      if (mounted) {
        showAppToast(context, '${s('settings.update.check_error')}: $e',
            kind: StatusKind.danger);
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Scaffold(
      backgroundColor: t.background,
      body: SafeArea(
        child: Row(
          children: [
            _NavRail(
              section: _section,
              onSelect: (s) => setState(() => _section = s),
            ),
            AppDivider(vertical: true),
            Expanded(child: _buildContent()),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppTheme.space6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            switch (_section) {
              _Section.ai => _aiSection(),
              _Section.terminal => _terminalSection(),
              _Section.shell => _shellSection(),
              _Section.security => _securitySection(),
              _Section.about => _aboutSection(),
            }
          ],
        ),
      ),
    );
  }

  // ─── AI ────────────────────────────────────────────────────────────
  Widget _aiSection() {
    final t = AppTheme.of(context);
    final s = LocalizationService.get;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          eyebrow: s('settings.ai.eyebrow'),
          title: s('settings.ai.title'),
          subtitle: s('settings.ai.subtitle'),
        ),
        const SizedBox(height: AppTheme.space5),

        // Provider picker (segmented)
        Text(s('settings.ai.provider'), style: t.label()),
        const SizedBox(height: 8),
        _Segmented<AIProvider>(
          value: _apiKeyService.currentProvider,
          options: AIProvider.values.map((p) {
            return (p, ApiKeyService.providerDisplayName(p));
          }).toList(),
          onChanged: (p) async {
            await _apiKeyService.setProvider(p);
            _updateKey();
            _updateToken();
            setState(() {});
          },
        ),

        const SizedBox(height: AppTheme.space5),

        if (_apiKeyService.currentProvider != AIProvider.ollama) ...[
          Text(s('settings.ai.auth'), style: t.label()),
          const SizedBox(height: 8),
          _Segmented<AuthMethod>(
            value: _apiKeyService.authMethod,
            options: [
              (AuthMethod.apiKey, s('settings.ai.auth_api_key')),
              (AuthMethod.setupToken, s('settings.ai.auth_setup_token')),
            ],
            onChanged: (m) async {
              await _apiKeyService.setAuthMethod(m);
              _updateKey();
              _updateToken();
              setState(() {});
            },
          ),
          const SizedBox(height: AppTheme.space4),
          if (_apiKeyService.authMethod == AuthMethod.apiKey)
            AppTextField(
              label: s('settings.ai.api_key'),
              hint: _apiKeyHint(),
              controller: _apiKey,
              obscure: _obscureApiKey,
              mono: true,
              prefixIcon: Icons.key_outlined,
              suffix: Row(mainAxisSize: MainAxisSize.min, children: [
                _MiniIcon(
                  icon: _obscureApiKey
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  onTap: () =>
                      setState(() => _obscureApiKey = !_obscureApiKey),
                ),
                _MiniIcon(
                  icon: Icons.save_outlined,
                  onTap: () async {
                    await _apiKeyService.setApiKey(
                      _apiKeyService.currentProvider,
                      _apiKey.text.trim(),
                    );
                    showAppToast(context, s('settings.saved.api_key'),
                        kind: StatusKind.success);
                  },
                ),
                const SizedBox(width: 4),
              ]),
            )
          else
            AppTextField(
              label: s('settings.ai.setup_token'),
              hint: 'sk-ant-oat-...',
              helper: 'Run `claude setup-token` to obtain this.',
              controller: _setupToken,
              obscure: _obscureSetupToken,
              mono: true,
              prefixIcon: Icons.vpn_lock_outlined,
              suffix: Row(mainAxisSize: MainAxisSize.min, children: [
                _MiniIcon(
                  icon: _obscureSetupToken
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  onTap: () => setState(
                      () => _obscureSetupToken = !_obscureSetupToken),
                ),
                if (_apiKeyService.currentProvider == AIProvider.anthropic)
                  _MiniIcon(
                    icon: Icons.auto_awesome,
                    tooltip: 'Fetch from Claude Code',
                    onTap: () async {
                      final token =
                          await ApiKeyService.getClaudeCodeSetupToken();
                      if (token != null) {
                        _setupToken.text = token;
                        await _apiKeyService.setSetupToken(
                            AIProvider.anthropic, token);
                        if (mounted) {
                          showAppToast(context, s('settings.fetched_claude'),
                              kind: StatusKind.success);
                        }
                      } else {
                        if (mounted) {
                          showAppToast(context, s('settings.claude_not_found'),
                              kind: StatusKind.warning);
                        }
                      }
                    },
                  ),
                _MiniIcon(
                  icon: Icons.save_outlined,
                  onTap: () async {
                    await _apiKeyService.setSetupToken(
                      _apiKeyService.currentProvider,
                      _setupToken.text.trim(),
                    );
                    showAppToast(context, s('settings.saved.token'),
                        kind: StatusKind.success);
                  },
                ),
                const SizedBox(width: 4),
              ]),
            ),
        ],

        if (_apiKeyService.currentProvider == AIProvider.ollama) ...[
          AppTextField(
            label: s('settings.ai.ollama_endpoint'),
            hint: 'http://localhost:11434',
            controller: _ollamaUrl,
            mono: true,
            prefixIcon: Icons.dns_outlined,
            suffix: _MiniIcon(
              icon: Icons.save_outlined,
              onTap: () async {
                await _apiKeyService.setOllamaUrl(_ollamaUrl.text.trim());
                showAppToast(context, s('settings.saved.endpoint'),
                    kind: StatusKind.success);
              },
            ),
          ),
        ],

        const SizedBox(height: AppTheme.space4),

        // Model selector
        Text(s('settings.ai.model'), style: t.label()),
        const SizedBox(height: 8),
        _Dropdown<String>(
          value: _apiKeyService.getAvailableModels().contains(_apiKeyService.modelName)
              ? _apiKeyService.modelName
              : _apiKeyService.getAvailableModels().first,
          items: _apiKeyService.getAvailableModels().map((m) {
            return (m, m);
          }).toList(),
          onChanged: (v) async {
            await _apiKeyService.setModelName(v);
            setState(() {});
          },
        ),

        const SizedBox(height: AppTheme.space4),
        StatusPill(
          label: _apiKeyService.hasApiKey ? s('settings.ai.ready') : s('settings.ai.not_configured'),
          kind: _apiKeyService.hasApiKey
              ? StatusKind.success
              : StatusKind.warning,
          icon: _apiKeyService.hasApiKey
              ? Icons.check_circle_outline
              : Icons.warning_amber_outlined,
        ),
      ],
    );
  }

  String _apiKeyHint() => switch (_apiKeyService.currentProvider) {
        AIProvider.anthropic => 'sk-ant-api03-...',
        AIProvider.openai => 'sk-...',
        AIProvider.gemini => 'AIza...',
        AIProvider.ollama => '',
      };

  // ─── Terminal ────────────────────────────────────────────────────────
  Widget _terminalSection() {
    final s = LocalizationService.get;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          eyebrow: s('settings.terminal.eyebrow'),
          title: s('settings.terminal.title'),
          subtitle: s('settings.terminal.subtitle'),
        ),
        const SizedBox(height: AppTheme.space5),
        _SettingsCard(children: [
          _SliderRow(
            label: s('settings.terminal.font_size'),
            value: _fontSize,
            min: 10,
            max: 24,
            suffix: '${_fontSize.toStringAsFixed(0)}px',
            onChanged: (v) {
              setState(() => _fontSize = v);
              _save();
            },
          ),
          _RowDivider(),
          _DropdownRow(
            label: s('settings.terminal.font_family'),
            value: _fontFamily,
            items: const ['Fira Code', 'JetBrains Mono', 'Consolas', 'Courier New'],
            onChanged: (v) {
              setState(() => _fontFamily = v!);
              _save();
            },
          ),
          _RowDivider(),
          _SwitchRow(
            label: s('settings.terminal.copy_on_select'),
            description: s('settings.terminal.copy_on_select_desc'),
            value: _copyOnSelect,
            onChanged: (v) {
              setState(() => _copyOnSelect = v);
              _save();
            },
          ),
        ]),
      ],
    );
  }

  // ─── Shell ───────────────────────────────────────────────────────────
  Widget _shellSection() {
    final s = LocalizationService.get;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          eyebrow: s('settings.shell.eyebrow'),
          title: s('settings.shell.title'),
          subtitle: s('settings.shell.subtitle'),
        ),
        const SizedBox(height: AppTheme.space5),
        _SettingsCard(children: [
          _DropdownRow(
            label: s('settings.shell.default'),
            value: _shellPath,
            items: const ['powershell.exe', 'cmd.exe', 'wsl.exe', 'bash.exe'],
            onChanged: (v) {
              setState(() => _shellPath = v!);
              _save();
            },
          ),
        ]),
      ],
    );
  }

  // ─── Security ────────────────────────────────────────────────────────
  Widget _securitySection() {
    return _SecuritySectionBody(securityService: _securityService);
  }

  // ─── About ───────────────────────────────────────────────────────────
  Widget _aboutSection() {
    final t = AppTheme.of(context);
    final s = LocalizationService.get;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          eyebrow: s('settings.about.eyebrow'),
          title: s('settings.about.title'),
          subtitle: s('settings.about.subtitle'),
        ),
        const SizedBox(height: AppTheme.space5),
        _SettingsCard(children: [
          AppListRow(
            label: s('settings.about.edition'),
            icon: Icons.stars_outlined,
            trailing: StatusPill(
                label: 'PERSONAL', kind: StatusKind.accent),
          ),
          _RowDivider(),
          AppListRow(
            label: s('settings.about.signed_in'),
            icon: Icons.person_outline,
            trailing: Text(widget.user.email,
                style: t.mono(size: 11, color: t.textSecondary)),
          ),
          _RowDivider(),
          AppListRow(
            label: s('settings.about.check_updates'),
            description: s('settings.about.check_updates_desc'),
            icon: Icons.system_update_outlined,
            trailing: _checkingUpdate
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.4, color: t.accent),
                  )
                : AppButton(
                    label: s('settings.about.check_now'),
                    size: AppButtonSize.sm,
                    onPressed: _checkUpdates,
                  ),
          ),
        ]),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Security section
// ═══════════════════════════════════════════════════════════════════════════

class _SecuritySectionBody extends StatefulWidget {
  final SecurityService securityService;
  const _SecuritySectionBody({required this.securityService});

  @override
  State<_SecuritySectionBody> createState() => _SecuritySectionBodyState();
}

class _SecuritySectionBodyState extends State<_SecuritySectionBody> {
  bool _hasCredentials = false;
  String? _currentUsername;
  bool _loading = true;
  bool _saving = false;

  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _obscurePassword = true;
  bool _obscureConfirm = true;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  @override
  void dispose() {
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadState() async {
    final has = await widget.securityService.hasAppCredentials();
    final username = await widget.securityService.getAppUsername();
    if (mounted) {
      setState(() {
        _hasCredentials = has;
        _currentUsername = username;
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    final s = LocalizationService.get;
    final username = _usernameCtrl.text.trim();
    final password = _passwordCtrl.text;
    final confirm = _confirmCtrl.text;

    if (username.isEmpty || password.isEmpty) {
      showAppToast(context, s('settings.security.fields_required'),
          kind: StatusKind.warning);
      return;
    }
    if (password != confirm) {
      showAppToast(context, s('settings.security.password_mismatch'),
          kind: StatusKind.warning);
      return;
    }
    if (password.length < 4) {
      showAppToast(context, s('settings.security.password_too_short'),
          kind: StatusKind.warning);
      return;
    }

    setState(() => _saving = true);
    try {
      await widget.securityService.setAppCredentials(username, password);
      _usernameCtrl.clear();
      _passwordCtrl.clear();
      _confirmCtrl.clear();
      await _loadState();
      if (mounted) {
        showAppToast(context, s('settings.security.credentials_saved'),
            kind: StatusKind.success);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clear() async {
    final s = LocalizationService.get;
    await widget.securityService.clearAppCredentials();
    await _loadState();
    if (mounted) {
      showAppToast(context, s('settings.security.credentials_cleared'),
          kind: StatusKind.success);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final s = LocalizationService.get;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(AppTheme.space6),
        child: Center(child: CircularProgressIndicator(strokeWidth: 1.5)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          eyebrow: s('settings.security.eyebrow'),
          title: s('settings.security.title'),
          subtitle: s('settings.security.subtitle'),
        ),
        const SizedBox(height: AppTheme.space5),

        // Status card
        _SettingsCard(children: [
          AppListRow(
            icon: Icons.lock_person_outlined,
            label: s('settings.security.status'),
            trailing: StatusPill(
              label: _hasCredentials
                  ? s('settings.security.enabled')
                  : s('settings.security.disabled'),
              kind: _hasCredentials ? StatusKind.success : StatusKind.warning,
            ),
          ),
          if (_hasCredentials) ...[
            _RowDivider(),
            AppListRow(
              icon: Icons.person_outline,
              label: s('settings.security.current_user'),
              trailing: Text(_currentUsername ?? '',
                  style: t.mono(size: 11, color: t.textSecondary)),
            ),
            _RowDivider(),
            AppListRow(
              icon: Icons.no_encryption_outlined,
              label: s('settings.security.clear'),
              description: s('settings.security.clear_desc'),
              trailing: AppButton.ghost(
                label: s('settings.security.clear'),
                size: AppButtonSize.sm,
                onPressed: _clear,
              ),
            ),
          ],
        ]),

        const SizedBox(height: AppTheme.space5),

        Text(
          _hasCredentials
              ? s('settings.security.change')
              : s('settings.security.set_title'),
          style: t.label(),
        ),
        const SizedBox(height: 8),

        _SettingsCard(children: [
          Padding(
            padding: const EdgeInsets.all(AppTheme.space4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppTextField(
                  controller: _usernameCtrl,
                  label: s('settings.security.username'),
                  hint: s('settings.security.username_hint'),
                  prefixIcon: Icons.person_outline,
                ),
                const SizedBox(height: AppTheme.space3),
                AppTextField(
                  controller: _passwordCtrl,
                  label: s('settings.security.password'),
                  hint: '••••••••',
                  obscure: _obscurePassword,
                  prefixIcon: Icons.lock_outline,
                  suffix: _ObscureToggle(
                    obscure: _obscurePassword,
                    onTap: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
                ),
                const SizedBox(height: AppTheme.space3),
                AppTextField(
                  controller: _confirmCtrl,
                  label: s('settings.security.confirm_password'),
                  hint: '••••••••',
                  obscure: _obscureConfirm,
                  prefixIcon: Icons.lock_outline,
                  suffix: _ObscureToggle(
                    obscure: _obscureConfirm,
                    onTap: () =>
                        setState(() => _obscureConfirm = !_obscureConfirm),
                  ),
                ),
                const SizedBox(height: AppTheme.space4),
                Align(
                  alignment: Alignment.centerRight,
                  child: AppButton.primary(
                    label: s('settings.security.save'),
                    loading: _saving,
                    onPressed: _save,
                  ),
                ),
              ],
            ),
          ),
        ]),
      ],
    );
  }
}

class _ObscureToggle extends StatelessWidget {
  final bool obscure;
  final VoidCallback onTap;
  const _ObscureToggle({required this.obscure, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Icon(
            obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
            size: 15,
            color: t.textTertiary,
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Nav rail + primitives
// ═══════════════════════════════════════════════════════════════════════════

class _NavRail extends StatelessWidget {
  final _Section section;
  final ValueChanged<_Section> onSelect;
  const _NavRail({required this.section, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final loc = LocalizationService.get;
    final items = [
      (_Section.ai, Icons.auto_awesome_outlined, loc('settings.nav.ai')),
      (_Section.terminal, Icons.terminal_outlined, loc('settings.nav.terminal')),
      (_Section.shell, Icons.code_outlined, loc('settings.nav.shell')),
      (_Section.security, Icons.shield_outlined, loc('settings.nav.security')),
      (_Section.about, Icons.info_outline, loc('settings.nav.about')),
    ];
    return SizedBox(
      width: 220,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppTheme.space5, AppTheme.space5, AppTheme.space5, AppTheme.space4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(loc('settings.title').toUpperCase(), style: t.eyebrow()),
                const SizedBox(height: 4),
                Text(loc('settings.preferences'),
                    style: t.display(size: 18, weight: FontWeight.w600)),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: AppTheme.space3),
              children: [
                for (final (sec, icon, label) in items)
                  _NavRailItem(
                    icon: icon,
                    label: label,
                    active: section == sec,
                    onTap: () => onSelect(sec),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NavRailItem extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _NavRailItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });
  @override
  State<_NavRailItem> createState() => _NavRailItemState();
}

class _NavRailItemState extends State<_NavRailItem> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppTheme.motionFast,
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.space3, vertical: 9),
          decoration: BoxDecoration(
            color: widget.active
                ? t.accentSubtle
                : (_hover ? t.surface : Colors.transparent),
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          ),
          child: Row(children: [
            Icon(widget.icon,
                size: 14,
                color: widget.active ? t.accent : t.textSecondary),
            const SizedBox(width: 10),
            Text(widget.label,
                style: t.body(
                  size: 12.5,
                  color: widget.active ? t.textPrimary : t.textSecondary,
                  weight: widget.active ? FontWeight.w600 : FontWeight.w500,
                )),
          ]),
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  final List<Widget> children;
  const _SettingsCard({required this.children});
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: t.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _RowDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Container(height: 1, color: t.borderSubtle);
  }
}

class _SliderRow extends StatelessWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final String suffix;
  final ValueChanged<double> onChanged;
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.suffix,
    required this.onChanged,
  });
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.space4, vertical: AppTheme.space3),
      child: Row(children: [
        Expanded(
          flex: 2,
          child: Text(label, style: t.body(size: 13)),
        ),
        Expanded(
          flex: 3,
          child: Row(
            children: [
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: t.accent,
                    inactiveTrackColor: t.border,
                    thumbColor: t.accent,
                    trackHeight: 2,
                    overlayShape: SliderComponentShape.noOverlay,
                    thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 7, elevation: 0),
                  ),
                  child: Slider(
                      value: value, min: min, max: max, onChanged: onChanged),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 38,
                child: Text(suffix,
                    style: t.mono(size: 11, color: t.textSecondary)),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

class _DropdownRow extends StatelessWidget {
  final String label;
  final String value;
  final List<String> items;
  final ValueChanged<String?> onChanged;
  const _DropdownRow({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.space4, vertical: AppTheme.space3),
      child: Row(children: [
        Expanded(child: Text(label, style: t.body(size: 13))),
        _Dropdown<String>(
          value: value,
          items: items.map((e) => (e, e)).toList(),
          onChanged: (v) => onChanged(v),
          compact: true,
        ),
      ]),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  final String label;
  final String? description;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _SwitchRow({
    required this.label,
    this.description,
    required this.value,
    required this.onChanged,
  });
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.space4, vertical: AppTheme.space3),
      child: Row(children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: t.body(size: 13)),
              if (description != null) ...[
                const SizedBox(height: 2),
                Text(description!, style: t.caption()),
              ],
            ],
          ),
        ),
        AppSwitch(value: value, onChanged: onChanged),
      ]),
    );
  }
}

class _Segmented<T> extends StatelessWidget {
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  const _Segmented({
    required this.value,
    required this.options,
    required this.onChanged,
  });
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Container(
      height: 34,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: t.surfaceSunken,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: t.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: options.map((o) {
          final active = o.$1 == value;
          return GestureDetector(
            onTap: () => onChanged(o.$1),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: AnimatedContainer(
                duration: AppTheme.motionFast,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: active ? t.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                  border: Border.all(
                    color: active ? t.border : Colors.transparent,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  o.$2,
                  style: t.body(
                    size: 12,
                    weight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active ? t.textPrimary : t.textSecondary,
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

class _Dropdown<T> extends StatelessWidget {
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T> onChanged;
  final bool compact;
  const _Dropdown({
    required this.value,
    required this.items,
    required this.onChanged,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Container(
      height: compact ? 30 : 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: t.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          icon: Icon(Icons.expand_more, size: 14, color: t.textSecondary),
          dropdownColor: t.surfaceElevated,
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          style: t.mono(size: 12, color: t.textPrimary),
          items: items.map((item) {
            return DropdownMenuItem<T>(
              value: item.$1,
              child: Text(item.$2,
                  style: t.mono(size: 12, color: t.textPrimary)),
            );
          }).toList(),
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }
}

class _MiniIcon extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  const _MiniIcon({required this.icon, required this.onTap, this.tooltip});
  @override
  State<_MiniIcon> createState() => _MiniIconState();
}

class _MiniIconState extends State<_MiniIcon> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final btn = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 24,
          height: 24,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: _hover ? t.surfaceElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(AppTheme.radiusSm),
          ),
          alignment: Alignment.center,
          child: Icon(widget.icon,
              size: 13, color: _hover ? t.textPrimary : t.textSecondary),
        ),
      ),
    );
    return widget.tooltip != null
        ? Tooltip(message: widget.tooltip!, child: btn)
        : btn;
  }
}
