import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../widgets/ui/app_ui.dart';

class RDPConnectionScreen extends StatefulWidget {
  final String? host;
  final int? port;
  final String? username;
  final String? password;
  final String? domain;
  final String? connectionName;
  final bool fullscreen;
  final int screenWidth;
  final int screenHeight;
  final int colorDepth;
  final bool useWebAccount;

  const RDPConnectionScreen({
    super.key,
    this.host,
    this.port,
    this.username,
    this.password,
    this.domain,
    this.connectionName,
    this.fullscreen = false,
    this.screenWidth = 1920,
    this.screenHeight = 1080,
    this.colorDepth = 32,
    this.useWebAccount = false,
  });

  @override
  State<RDPConnectionScreen> createState() => _RDPConnectionScreenState();
}

class _RDPConnectionScreenState extends State<RDPConnectionScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _host = TextEditingController(text: widget.host);
  late final _port =
      TextEditingController(text: (widget.port ?? 3389).toString());
  late final _user = TextEditingController(text: widget.username);
  late final _pass = TextEditingController(text: widget.password);
  late final _domain = TextEditingController(text: widget.domain);

  bool _connecting = false;
  String? _error;
  late bool _fullscreen = widget.fullscreen;
  late bool _useWebAccount = widget.useWebAccount;
  late int _w = widget.screenWidth;
  late int _h = widget.screenHeight;
  late int _depth = widget.colorDepth;
  bool _saveCreds = true;
  bool _advanced = false;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _user.dispose();
    _pass.dispose();
    _domain.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      final host = _host.text.trim();
      final port = int.tryParse(_port.text) ?? 3389;
      final user = _user.text.trim();
      final pass = _pass.text;
      final domain = _domain.text.trim();

      if (Platform.isWindows) {
        await _winLaunch(host, port, user, pass, domain);
      } else if (Platform.isMacOS) {
        await _macLaunch(host, port, user, pass, domain);
      } else if (Platform.isLinux) {
        await _linuxLaunch(host, port, user, pass, domain);
      } else {
        throw Exception('Unsupported platform');
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _connecting = false;
      });
    }
  }

  Future<void> _winLaunch(
      String host, int port, String user, String pass, String domain) async {
    final tempDir = await getTemporaryDirectory();
    final path = '${tempDir.path}\\tiprow_rdp_temp.rdp';
    final file = File(path);
    final web = _useWebAccount
        ? 'enablecredsspsupport:i:0\nenablerdsaadauth:i:1\n'
        : '';
    final content = '''full address:s:$host:$port
username:s:$user
screen mode id:i:${_fullscreen ? 2 : 1}
desktopwidth:i:$_w
desktopheight:i:$_h
session bpp:i:$_depth
domain:s:$domain
prompt for credentials:i:${pass.isNotEmpty && _saveCreds ? 0 : 1}
authentication level:i:2
negotiate security layer:i:1
$web''';
    await file.writeAsString(content);

    if (pass.isNotEmpty && _saveCreds) {
      final full = domain.isNotEmpty ? '$domain\\$user' : user;
      await Process.run('cmdkey', [
        '/generic:TERMSRV/$host',
        '/user:$full',
        '/pass:$pass',
      ]);
    }
    await Process.start('mstsc', [path], runInShell: true);
    await Future.delayed(const Duration(seconds: 3));
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> _macLaunch(
      String host, int port, String user, String pass, String domain) async {
    final full = domain.isNotEmpty ? '$domain\\$user' : user;
    try {
      final check = await Process.run('mdfind',
          ['kMDItemCFBundleIdentifier == "com.microsoft.rdc.macos"']);
      if (check.stdout.toString().trim().isNotEmpty) {
        final url =
            'rdp://full%20address=s:$host:$port&username=s:${Uri.encodeComponent(full)}';
        await Process.run('open', [url]);
        return;
      }
    } catch (_) {}
    try {
      final args = [
        '/v:$host:$port',
        if (user.isNotEmpty) '/u:$user',
        if (pass.isNotEmpty) '/p:$pass',
        if (domain.isNotEmpty) '/d:$domain',
        '/w:$_w',
        '/h:$_h',
        '/bpp:$_depth',
        if (_fullscreen) '/f',
      ];
      await Process.start('xfreerdp', args);
      return;
    } catch (_) {}
    throw Exception('Install Microsoft Remote Desktop or FreeRDP');
  }

  Future<void> _linuxLaunch(
      String host, int port, String user, String pass, String domain) async {
    final args = <String>[
      '/v:$host:$port',
      if (user.isNotEmpty) '/u:$user',
      if (pass.isNotEmpty) '/p:$pass',
      if (domain.isNotEmpty) '/d:$domain',
      '/w:$_w',
      '/h:$_h',
      '/bpp:$_depth',
      if (_fullscreen) '/f',
      '/cert:ignore',
    ];
    for (final cmd in const ['xfreerdp', 'xfreerdp3']) {
      try {
        await Process.start(cmd, args);
        return;
      } catch (_) {}
    }
    try {
      await Process.start('remmina',
          ['-c', 'rdp://${user.isNotEmpty ? '$user@' : ''}$host:$port']);
      return;
    } catch (_) {}
    throw Exception('Install xfreerdp or remmina');
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Scaffold(
      backgroundColor: t.background,
      body: SafeArea(
        child: Column(
          children: [
            _DialogHeader(
              title: widget.connectionName ?? 'RDP connection',
              eyebrow: 'REMOTE DESKTOP',
              subtitle:
                  'Launches your platform\'s native RDP client with a disposable config.',
              onClose: () => Navigator.of(context).maybePop(),
            ),
            const AppDivider(),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppTheme.space6),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(children: [
                            Expanded(
                              flex: 3,
                              child: AppTextField(
                                label: 'Host',
                                hint: 'server.example.com',
                                controller: _host,
                                mono: true,
                                prefixIcon: Icons.dns_outlined,
                                validator: (v) =>
                                    (v == null || v.trim().isEmpty)
                                        ? 'Host is required'
                                        : null,
                              ),
                            ),
                            const SizedBox(width: AppTheme.space3),
                            Expanded(
                              child: AppTextField(
                                label: 'Port',
                                controller: _port,
                                mono: true,
                                keyboardType: TextInputType.number,
                              ),
                            ),
                          ]),
                          const SizedBox(height: AppTheme.space3),
                          AppTextField(
                            label: 'Username',
                            hint: 'Administrator',
                            controller: _user,
                            mono: true,
                            prefixIcon: Icons.person_outline,
                          ),
                          const SizedBox(height: AppTheme.space3),
                          AppTextField(
                            label: 'Password',
                            controller: _pass,
                            mono: true,
                            obscure: true,
                            prefixIcon: Icons.lock_outline,
                          ),
                          const SizedBox(height: AppTheme.space3),
                          AppTextField(
                            label: 'Domain (optional)',
                            controller: _domain,
                            mono: true,
                            prefixIcon: Icons.domain_outlined,
                          ),

                          const SizedBox(height: AppTheme.space5),

                          // Toggles
                          _ToggleRow(
                            label: 'Fullscreen',
                            value: _fullscreen,
                            onChanged: (v) => setState(() => _fullscreen = v),
                          ),
                          _ToggleRow(
                            label: 'Save credentials',
                            description:
                                'Next connection will log in automatically.',
                            value: _saveCreds,
                            onChanged: (v) => setState(() => _saveCreds = v),
                          ),
                          if (Platform.isWindows)
                            _ToggleRow(
                              label: 'Use Web account (Azure AD)',
                              description:
                                  'For machines joined to Microsoft Entra ID.',
                              value: _useWebAccount,
                              onChanged: (v) =>
                                  setState(() => _useWebAccount = v),
                            ),

                          const SizedBox(height: AppTheme.space4),

                          // Advanced
                          GestureDetector(
                            onTap: () =>
                                setState(() => _advanced = !_advanced),
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    vertical: 8),
                                child: Row(children: [
                                  AnimatedRotation(
                                    turns: _advanced ? 0.25 : 0,
                                    duration: AppTheme.motionFast,
                                    child: Icon(Icons.chevron_right,
                                        size: 14, color: t.textSecondary),
                                  ),
                                  const SizedBox(width: 4),
                                  Text('Advanced',
                                      style: t.body(
                                          size: 12,
                                          color: t.textSecondary,
                                          weight: FontWeight.w500)),
                                ]),
                              ),
                            ),
                          ),
                          AnimatedCrossFade(
                            crossFadeState: _advanced
                                ? CrossFadeState.showFirst
                                : CrossFadeState.showSecond,
                            duration: AppTheme.motionBase,
                            firstChild: _advancedBlock(t),
                            secondChild: const SizedBox.shrink(),
                          ),

                          const SizedBox(height: AppTheme.space5),
                          if (_error != null) ...[
                            Container(
                              padding:
                                  const EdgeInsets.all(AppTheme.space3),
                              decoration: BoxDecoration(
                                color: t.danger.withOpacity(0.08),
                                border: Border.all(
                                    color: t.danger.withOpacity(0.3)),
                                borderRadius:
                                    BorderRadius.circular(AppTheme.radiusMd),
                              ),
                              child: Row(children: [
                                Icon(Icons.error_outline,
                                    size: 14, color: t.danger),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(_error!,
                                      style: t.body(
                                          size: 12, color: t.danger)),
                                ),
                              ]),
                            ),
                            const SizedBox(height: AppTheme.space4),
                          ],
                          AppButton.primary(
                            label: _connecting ? 'Connecting…' : 'Connect',
                            icon: Icons.desktop_windows_outlined,
                            size: AppButtonSize.lg,
                            expand: true,
                            loading: _connecting,
                            shortcut: '↵',
                            onPressed: _connecting ? null : _connect,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _advancedBlock(AppTheme t) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppTheme.space4, AppTheme.space2, 0, AppTheme.space3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Resolution', style: t.label()),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final res in const [
                (1024, 768),
                (1280, 720),
                (1366, 768),
                (1600, 900),
                (1920, 1080),
                (2560, 1440),
                (3840, 2160),
              ])
                _ChipToggle(
                  active: _w == res.$1 && _h == res.$2,
                  label: '${res.$1}×${res.$2}',
                  onTap: () => setState(() {
                    _w = res.$1;
                    _h = res.$2;
                  }),
                ),
            ],
          ),
          const SizedBox(height: AppTheme.space3),
          Text('Color depth', style: t.label()),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              for (final d in const [15, 16, 24, 32])
                _ChipToggle(
                  active: _depth == d,
                  label: '$d-bit',
                  onTap: () => setState(() => _depth = d),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DialogHeader extends StatelessWidget {
  final String title;
  final String? eyebrow;
  final String? subtitle;
  final VoidCallback onClose;
  const _DialogHeader({
    required this.title,
    this.eyebrow,
    this.subtitle,
    required this.onClose,
  });
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppTheme.space5, AppTheme.space4, AppTheme.space4, AppTheme.space4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (eyebrow != null)
                  Text(eyebrow!, style: t.eyebrow()),
                if (eyebrow != null) const SizedBox(height: 4),
                Text(title,
                    style: t.display(size: 20, weight: FontWeight.w600)),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: t.body(color: t.textSecondary)),
                ],
              ],
            ),
          ),
          AppButton.ghost(
              label: 'Close', icon: Icons.close, onPressed: onClose),
        ],
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  final String label;
  final String? description;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _ToggleRow({
    required this.label,
    this.description,
    required this.value,
    required this.onChanged,
  });
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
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
      ),
    );
  }
}

class _ChipToggle extends StatefulWidget {
  final bool active;
  final String label;
  final VoidCallback onTap;
  const _ChipToggle({
    required this.active,
    required this.label,
    required this.onTap,
  });
  @override
  State<_ChipToggle> createState() => _ChipToggleState();
}

class _ChipToggleState extends State<_ChipToggle> {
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
          padding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: widget.active
                ? t.accentSubtle
                : (_hover ? t.surfaceElevated : t.surface),
            borderRadius: BorderRadius.circular(AppTheme.radiusSm),
            border: Border.all(
              color: widget.active
                  ? t.accent.withOpacity(0.45)
                  : t.border,
            ),
          ),
          child: Text(
            widget.label,
            style: t.mono(
              size: 11,
              weight: FontWeight.w600,
              color: widget.active ? t.accent : t.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
