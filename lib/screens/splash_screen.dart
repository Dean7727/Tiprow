import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/api_key_service.dart';
import '../services/encryption_service.dart';
import '../services/ai_service.dart';
import '../services/security_service.dart';
import '../models/user.dart';
import '../widgets/ui/app_ui.dart';
import '../l10n/strings.dart';
import 'pin_screen.dart';
import 'home_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  final _apiKeyService = ApiKeyService();
  final _encryptionService = EncryptionService();
  final _aiService = AIService();
  final _securityService = SecurityService();

  // `_status` holds a stable *key* (not a translated string) so the live
  // boot log below is translated at build time — rebuilding in whatever
  // language the user picked without re-running _run().
  String _status = 'splash.status.booting';
  final List<String> _log = [];

  late final AnimationController _fade;
  late final Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    )..forward();
    _fadeAnim = CurvedAnimation(parent: _fade, curve: Curves.easeOut);
    _run();
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  void _tick(String msg) {
    setState(() {
      _status = msg;
      _log.add(msg);
    });
  }

  Future<void> _run() async {
    await Future.delayed(const Duration(milliseconds: 260));

    _tick('splash.status.booting');
    await _clearLegacy();
    await _apiKeyService.initialize();

    _tick('splash.status.loading_identity');
    final user = User.localUser();
    _encryptionService.initialize(user.email, user.createdAt);
    await _aiService.initializeLocal();

    _tick('splash.status.ready');
    await Future.delayed(const Duration(milliseconds: 240));

    if (!mounted) return;
    final done = await _securityService.isSetupCompleted();
    final enabled = await _securityService.isSecurityEnabled();

    if (!done) {
      // First launch — skip PIN setup and go straight to home
      await _securityService.markSetupCompleted();
      _goto(HomeScreen(user: user));
      return;
    } else if (enabled) {
      _goto(PinScreen(
        mode: PinScreenMode.verify,
        nextScreen: HomeScreen(user: user),
        onSuccess: () {},
      ));
    } else {
      _goto(HomeScreen(user: user));
    }
  }

  Future<void> _clearLegacy() async {
    final prefs = await SharedPreferences.getInstance();
    final init = prefs.getBool('tiprow_personal_initialized') ?? false;
    if (!init) {
      await prefs.clear();
      await prefs.setBool('tiprow_personal_initialized', true);
    }
  }

  void _goto(Widget next) {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, __, ___) => next,
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
        transitionDuration: const Duration(milliseconds: 200),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Scaffold(
      backgroundColor: t.background,
      body: FadeTransition(
        opacity: _fadeAnim,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _BrandMark(size: 56),
              const SizedBox(height: AppTheme.space4),
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('tiprow',
                      style: t.display(size: 28, weight: FontWeight.w700)),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: StatusPill(
                      label: 'PERSONAL',
                      kind: StatusKind.accent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppTheme.space2),
              Text(
                l10n(context, 'splash.tagline'),
                style: t.body(size: 12, color: t.textTertiary),
              ),
              const SizedBox(height: AppTheme.space10),

              // live boot log — lines/current hold translation KEYS, not
              // already-translated strings, so swapping the UI language
              // mid-boot still renders the log correctly.
              SizedBox(
                width: 280,
                height: 88,
                child: _BootLog(lines: _log, current: _status),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  final double size;
  const _BrandMark({required this.size});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusXl),
        border: Border.all(color: t.border),
      ),
      alignment: Alignment.center,
      child: Text(
        '>_',
        style: t.mono(
          size: size * 0.42,
          weight: FontWeight.w700,
          color: t.accent,
        ),
      ),
    );
  }
}

class _BootLog extends StatelessWidget {
  final List<String> lines;
  final String current;
  const _BootLog({required this.lines, required this.current});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final visible = lines.length > 3 ? lines.sublist(lines.length - 3) : lines;
    return Column(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        for (int i = 0; i < visible.length; i++) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('›',
                  style: t.mono(
                    size: 11,
                    color: i == visible.length - 1
                        ? t.accent
                        : t.textTertiary,
                  )),
              const SizedBox(width: 8),
              Text(
                // `visible[i]` is a translation key (see _status above);
                // resolve at render time so locale swaps re-translate.
                l10n(context, visible[i]),
                style: t.mono(
                  size: 11,
                  color: i == visible.length - 1
                      ? t.textSecondary
                      : t.textTertiary,
                ),
              ),
              if (i == visible.length - 1 && current != 'splash.status.ready') ...[
                const SizedBox(width: 6),
                _Dots(color: t.accent),
              ],
            ],
          ),
          const SizedBox(height: 4),
        ],
      ],
    );
  }
}

class _Dots extends StatefulWidget {
  final Color color;
  const _Dots({required this.color});
  @override
  State<_Dots> createState() => _DotsState();
}

class _DotsState extends State<_Dots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        final n = (_c.value * 3).floor() + 1;
        return Text(
          '.' * n,
          style: TextStyle(
              color: widget.color, fontSize: 11, fontFamily: 'monospace'),
        );
      },
    );
  }
}
