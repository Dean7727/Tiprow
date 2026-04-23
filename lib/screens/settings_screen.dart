import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user.dart';
import '../services/localization_service.dart';
import '../services/update_service.dart';
import '../services/api_key_service.dart';
import '../widgets/ui/app_ui.dart';

class SettingsScreen extends StatefulWidget {
  final User user;
  const SettingsScreen({super.key, required this.user});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

enum _Section { ai, terminal, shell, about }

class _SettingsScreenState extends State<SettingsScreen> {
  final _apiKeyService = ApiKeyService();
  final _updateService = UpdateService();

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
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _fontSize = prefs.getDouble('font_size') ?? 14.0;
      _fontFamily = prefs.getString('font_family') ?? 'Fira Code';
      _copyOnSelect = prefs.getBool('copy_on_select') ?? true;
      _shellPath = prefs.getString('shell_path') ?? 'powershell.exe';
    });
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('font_size', _fontSize);
    await prefs.setString('font_family', _fontFamily);
    await prefs.setBool('copy_on_select', _copyOnSelect);
    await prefs.setString('shell_path', _shellPath);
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
    setState(() => _checkingUpdate = true);
    try {
      final info = await _updateService.checkForUpdates();
      if (!mounted) return;
      if (info == null) {
        showAppToast(context, 'Could not check for updates',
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
              title: info.forceUpdate ? 'Update required' : 'Update available',
              subtitle: 'v${info.latestVersion} · ${info.fileSize} · ${info.releaseDate}',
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
              actions: [
                if (!info.forceUpdate)
                  AppButton.ghost(
                      label: 'Later',
                      onPressed: () => Navigator.pop(ctx, false)),
                AppButton.primary(
                    label: 'Install now',
                    onPressed: () => Navigator.pop(ctx, true)),
              ],
            );
          },
        );
        if (ok == true) {
          await _updateService.downloadAndInstall(info.downloadUrl);
        }
      } else {
        if (mounted) {
          showAppToast(context, 'You\'re on the latest version',
              kind: StatusKind.success);
        }
      }
    } catch (e) {
      if (mounted) {
        showAppToast(context, 'Update check failed: $e',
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          eyebrow: 'Integrations',
          title: 'AI provider',
          subtitle:
              'Choose where Tiprow\'s inline AI sends completion requests. Keys stay on this machine.',
        ),
        const SizedBox(height: AppTheme.space5),

        // Provider picker (segmented)
        Text('Provider', style: t.label()),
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
          Text('Authentication', style: t.label()),
          const SizedBox(height: 8),
          _Segmented<AuthMethod>(
            value: _apiKeyService.authMethod,
            options: const [
              (AuthMethod.apiKey, 'API key'),
              (AuthMethod.setupToken, 'Setup token'),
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
              label: 'API key',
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
                    showAppToast(context, 'API key saved',
                        kind: StatusKind.success);
                  },
                ),
                const SizedBox(width: 4),
              ]),
            )
          else
            AppTextField(
              label: 'Setup token',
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
                          showAppToast(
                              context, 'Fetched from Claude Code',
                              kind: StatusKind.success);
                        }
                      } else {
                        if (mounted) {
                          showAppToast(context,
                              'Could not fetch — is Claude Code installed?',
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
                    showAppToast(context, 'Setup token saved',
                        kind: StatusKind.success);
                  },
                ),
                const SizedBox(width: 4),
              ]),
            ),
        ],

        if (_apiKeyService.currentProvider == AIProvider.ollama) ...[
          AppTextField(
            label: 'Ollama endpoint',
            hint: 'http://localhost:11434',
            controller: _ollamaUrl,
            mono: true,
            prefixIcon: Icons.dns_outlined,
            suffix: _MiniIcon(
              icon: Icons.save_outlined,
              onTap: () async {
                await _apiKeyService.setOllamaUrl(_ollamaUrl.text.trim());
                showAppToast(context, 'Endpoint saved',
                    kind: StatusKind.success);
              },
            ),
          ),
        ],

        const SizedBox(height: AppTheme.space4),

        // Model selector
        Text('Model', style: t.label()),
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
          label: _apiKeyService.hasApiKey ? 'AI READY' : 'NOT CONFIGURED',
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          eyebrow: 'Appearance',
          title: 'Terminal',
          subtitle: 'Typography and interaction defaults applied to every session.',
        ),
        const SizedBox(height: AppTheme.space5),
        _SettingsCard(children: [
          _SliderRow(
            label: 'Font size',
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
            label: 'Font family',
            value: _fontFamily,
            items: const ['Fira Code', 'JetBrains Mono', 'Consolas', 'Courier New'],
            onChanged: (v) {
              setState(() => _fontFamily = v!);
              _save();
            },
          ),
          _RowDivider(),
          _SwitchRow(
            label: 'Copy on select',
            description: 'Automatically copy selected text to clipboard.',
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          eyebrow: 'Runtime',
          title: 'Shell',
          subtitle: 'Default executable launched for new local terminal tabs.',
        ),
        const SizedBox(height: AppTheme.space5),
        _SettingsCard(children: [
          _DropdownRow(
            label: 'Default shell',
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

  // ─── About ───────────────────────────────────────────────────────────
  Widget _aboutSection() {
    final t = AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          eyebrow: 'About',
          title: 'Tiprow Personal',
          subtitle: 'Developer terminal for humans.',
        ),
        const SizedBox(height: AppTheme.space5),
        _SettingsCard(children: [
          AppListRow(
            label: 'Edition',
            icon: Icons.stars_outlined,
            trailing: StatusPill(
                label: 'PERSONAL', kind: StatusKind.accent),
          ),
          _RowDivider(),
          AppListRow(
            label: 'Signed in as',
            icon: Icons.person_outline,
            trailing: Text(widget.user.email,
                style: t.mono(size: 11, color: t.textSecondary)),
          ),
          _RowDivider(),
          AppListRow(
            label: 'Check for updates',
            description: 'Pulls release metadata from the Tiprow update server.',
            icon: Icons.system_update_outlined,
            trailing: _checkingUpdate
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.4, color: t.accent),
                  )
                : AppButton(
                    label: 'Check now',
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
// Nav rail + primitives
// ═══════════════════════════════════════════════════════════════════════════

class _NavRail extends StatelessWidget {
  final _Section section;
  final ValueChanged<_Section> onSelect;
  const _NavRail({required this.section, required this.onSelect});

  static const _items = [
    (_Section.ai, Icons.auto_awesome_outlined, 'AI'),
    (_Section.terminal, Icons.terminal_outlined, 'Terminal'),
    (_Section.shell, Icons.code_outlined, 'Shell'),
    (_Section.about, Icons.info_outline, 'About'),
  ];

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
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
                Text('SETTINGS', style: t.eyebrow()),
                const SizedBox(height: 4),
                Text('Preferences',
                    style: t.display(size: 18, weight: FontWeight.w600)),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: AppTheme.space3),
              children: [
                for (final (s, icon, label) in _items)
                  _NavRailItem(
                    icon: icon,
                    label: label,
                    active: section == s,
                    onTap: () => onSelect(s),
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
