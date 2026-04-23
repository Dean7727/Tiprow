import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/auth_service.dart';
import '../services/local_auth_server.dart';
import '../services/deep_link_service.dart';
import '../services/encryption_service.dart';
import '../services/sync_service.dart';
import '../services/ai_service.dart';
import '../config/api_config.dart';
import '../widgets/ui/app_ui.dart';
import '../l10n/strings.dart';
import 'terminal_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _authService = AuthService();
  final _deepLinkService = DeepLinkService();
  final _encryptionService = EncryptionService();
  final _syncService = SyncService();
  final _aiService = AIService();
  bool _isLoading = false;
  String? _error;
  String? _status;
  StreamSubscription<String>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = _deepLinkService.tokenStream.listen(_handleToken);
    final initial = _deepLinkService.initialUri;
    if (initial != null && initial.scheme == DeepLinkService.scheme) {
      final token = initial.queryParameters['token'];
      if (token != null && token.isNotEmpty) _handleToken(token);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _handleToken(String token) async {
    if (_isLoading) return;
    setState(() {
      _isLoading = true;
      _error = null;
      _status = 'verifying token';
    });

    try {
      final result = await _authService.verifyAndLogin(token);
      if (result.success && result.user != null) {
        _encryptionService.initialize(result.user!.email, result.user!.createdAt);
        _syncService.setAuthToken(token);
        _aiService.setAuthToken(token);
        if (!mounted) return;
        Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => TerminalScreen(user: result.user!),
        ));
      } else {
        setState(() {
          _isLoading = false;
          _error = result.message ?? 'login failed';
          _status = null;
        });
      }
    } catch (e) {
      setState(() {
        _isLoading = false;
        _error = 'login failed: $e';
        _status = null;
      });
    }
  }

  Future<void> _oauth(String provider) async {
    setState(() {
      _isLoading = true;
      _error = null;
      _status = 'opening $provider';
    });

    try {
      final poller = LocalAuthServer();
      setState(() => _status = 'awaiting browser auth');
      final url = Uri.parse(
        '${ApiConfig.baseUrl}/auth/$provider?session_id=${poller.sessionId}',
      );
      if (!await canLaunchUrl(url)) {
        throw Exception('cannot open browser');
      }
      await launchUrl(url, mode: LaunchMode.externalApplication);
      final token = await poller.startAndWaitForToken();

      if (token == null || token.isEmpty) {
        throw Exception('login timeout or cancelled');
      }

      setState(() => _status = 'verifying token');
      final result = await _authService.verifyAndLogin(token);
      if (!result.success || result.user == null) {
        throw Exception(result.message ?? 'login failed');
      }

      _encryptionService.initialize(result.user!.email, result.user!.createdAt);
      _syncService.setAuthToken(token);
      _aiService.setAuthToken(token);

      final session = await _syncService.registerSession();
      if (session != null && session['code'] == 'ANOTHER_DEVICE') {
        if (!mounted) return;
        final force = await _showOtherDeviceDialog(
          session['existing_device'] ?? 'Unknown Device',
        );
        if (force == true) {
          await _syncService.forceSession();
        } else {
          setState(() {
            _isLoading = false;
            _status = null;
          });
          return;
        }
      }

      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => TerminalScreen(user: result.user!),
      ));
    } catch (e) {
      setState(() {
        _isLoading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
        _status = null;
      });
    }
  }

  Future<bool?> _showOtherDeviceDialog(String device) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        final t = AppTheme.of(ctx);
        return AppDialog(
          title: l10n(ctx, 'login.other_device.title'),
          subtitle: l10n(ctx, 'login.other_device.subtitle'),
          child: Container(
            margin: const EdgeInsets.only(bottom: AppTheme.space4),
            padding: const EdgeInsets.all(AppTheme.space3),
            decoration: BoxDecoration(
              color: t.surface,
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              border: Border.all(color: t.border),
            ),
            child: Row(
              children: [
                Icon(Icons.desktop_windows_outlined,
                    size: 16, color: t.textSecondary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(device,
                      style: t.mono(size: 12, color: t.textPrimary)),
                ),
                StatusPill(label: 'ACTIVE', kind: StatusKind.warning),
              ],
            ),
          ),
          actions: [
            AppButton.ghost(
              label: l10n(ctx, 'common.cancel'),
              onPressed: () => Navigator.pop(ctx, false),
            ),
            AppButton.primary(
              label: l10n(ctx, 'login.other_device.continue'),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Scaffold(
      backgroundColor: t.background,
      body: Stack(
        children: [
          const _GridBackdrop(),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppTheme.space8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Container(
                  padding: const EdgeInsets.all(AppTheme.space6),
                  decoration: BoxDecoration(
                    color: t.surface.withOpacity(0.85),
                    borderRadius: BorderRadius.circular(AppTheme.radiusXl),
                    border: Border.all(color: t.border),
                    boxShadow: t.shadowMd,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // brand
                      Row(children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: t.surfaceElevated,
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusMd),
                            border: Border.all(color: t.border),
                          ),
                          alignment: Alignment.center,
                          child: Text('>_',
                              style: t.mono(
                                  size: 13,
                                  weight: FontWeight.w700,
                                  color: t.accent)),
                        ),
                        const SizedBox(width: 10),
                        Text('tiprow',
                            style: t.display(
                                size: 18, weight: FontWeight.w700)),
                        const SizedBox(width: 8),
                        StatusPill(
                            label: 'PERSONAL', kind: StatusKind.accent),
                      ]),
                      const SizedBox(height: AppTheme.space5),
                      Text(l10n(context, 'login.signin'),
                          style: t.display(
                              size: 22, weight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Text(
                        l10n(context, 'login.subtitle'),
                        style: t.body(color: t.textSecondary),
                      ),
                      const SizedBox(height: AppTheme.space5),

                      // error
                      if (_error != null) ...[
                        Container(
                          padding: const EdgeInsets.all(AppTheme.space3),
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
                                  style: t.body(size: 12, color: t.danger)),
                            ),
                          ]),
                        ),
                        const SizedBox(height: AppTheme.space4),
                      ],

                      // status
                      if (_isLoading) ...[
                        Container(
                          padding: const EdgeInsets.all(AppTheme.space3),
                          decoration: BoxDecoration(
                            color: t.surfaceElevated,
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusMd),
                            border: Border.all(color: t.border),
                          ),
                          child: Row(children: [
                            SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                  strokeWidth: 1.4, color: t.accent),
                            ),
                            const SizedBox(width: 10),
                            Text(_status ?? '',
                                style: t.mono(
                                    size: 11, color: t.textSecondary)),
                          ]),
                        ),
                        const SizedBox(height: AppTheme.space4),
                      ],

                      // buttons
                      AppButton(
                        label: l10n(context, 'login.google'),
                        leading: const _ProviderGlyph(provider: 'google'),
                        expand: true,
                        size: AppButtonSize.lg,
                        onPressed:
                            _isLoading ? null : () => _oauth('google'),
                      ),
                      const SizedBox(height: AppTheme.space2),
                      AppButton(
                        label: l10n(context, 'login.discord'),
                        leading: const _ProviderGlyph(provider: 'discord'),
                        expand: true,
                        size: AppButtonSize.lg,
                        onPressed:
                            _isLoading ? null : () => _oauth('discord'),
                      ),

                      const SizedBox(height: AppTheme.space5),

                      Row(children: [
                        Icon(Icons.shield_outlined,
                            size: 12, color: t.textTertiary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            l10n(context, 'login.security_note'),
                            style: t.caption(),
                          ),
                        ),
                      ]),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProviderGlyph extends StatelessWidget {
  final String provider;
  const _ProviderGlyph({required this.provider});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    // Vector-ish monogram rather than network asset
    final glyph = switch (provider) {
      'google' => 'G',
      'discord' => 'D',
      _ => '?',
    };
    final color = switch (provider) {
      'google' => const Color(0xFFE0734E),
      'discord' => const Color(0xFF5865F2),
      _ => t.accent,
    };
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      alignment: Alignment.center,
      child: Text(glyph,
          style: t.mono(size: 11, weight: FontWeight.w700, color: color)),
    );
  }
}

/// Subtle grid backdrop — fades toward edges. Gives the bg texture without noise.
class _GridBackdrop extends StatelessWidget {
  const _GridBackdrop();
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Positioned.fill(
      child: IgnorePointer(
        child: CustomPaint(
          painter: _GridPainter(color: t.border.withOpacity(0.5)),
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  final Color color;
  _GridPainter({required this.color});
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.5;
    const step = 28.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    // soft radial fade over the grid
    final rect = Offset.zero & size;
    final fade = Paint()
      ..shader = RadialGradient(
        colors: [Colors.transparent, const Color(0xFF0B0C0E)],
        stops: const [0.3, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, fade);
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) =>
      oldDelegate.color != color;
}
