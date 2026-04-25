import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import '../services/security_service.dart';
import '../widgets/ui/app_ui.dart';
import '../l10n/strings.dart';

enum PinScreenMode { setup, verify }

class PinScreen extends StatefulWidget {
  final PinScreenMode mode;
  final VoidCallback onSuccess;
  final VoidCallback? onSkip;
  final Widget? nextScreen;

  const PinScreen({
    super.key,
    required this.mode,
    required this.onSuccess,
    this.onSkip,
    this.nextScreen,
  });

  @override
  State<PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<PinScreen>
    with SingleTickerProviderStateMixin {
  final _securityService = SecurityService();
  final _localAuth = LocalAuthentication();
  final _focusNode = FocusNode();
  final _backupController = TextEditingController();

  String _pin = '';
  String _confirmPin = '';
  bool _isConfirming = false;
  bool _showBackupInput = false;
  bool _enableBiometric = false;
  bool _biometricAvailable = false;
  String _error = '';
  String _backupPassword = '';
  bool _settingBackup = false;
  List<int> _numpadOrder = [1, 2, 3, 4, 5, 6, 7, 8, 9, 0];

  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );

  void _shuffleNumpad() {
    setState(() => _numpadOrder = List.from(_numpadOrder)..shuffle());
  }

  @override
  void initState() {
    super.initState();
    _shuffleNumpad();
    _initBiometric();
  }

  Future<void> _initBiometric() async {
    await _checkBiometric();
    if (widget.mode == PinScreenMode.verify) _tryBiometric();
  }

  @override
  void dispose() {
    _shake.dispose();
    _focusNode.dispose();
    _backupController.dispose();
    super.dispose();
  }

  Future<void> _checkBiometric() async {
    // `isDeviceSupported()` 回 true 不代表使用者有設定/註冊指紋或 Face ID。
    // macOS 上完全沒有註冊任何 biometric 時 isDeviceSupported 仍是 true,
    // 但 authenticate() 會直接彈一個密碼框 (而非 Touch ID 提示),體驗很糟。
    // 必須同時檢查 canCheckBiometrics + getAvailableBiometrics 是否非空。
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      final available = await _localAuth.getAvailableBiometrics();
      final hasReal = supported && canCheck && available.isNotEmpty;
      if (mounted) setState(() => _biometricAvailable = hasReal);
    } catch (_) {
      if (mounted) setState(() => _biometricAvailable = false);
    }
  }

  Future<void> _tryBiometric() async {
    final enabled = await _securityService.isBiometricEnabled();
    if (!enabled || !_biometricAvailable) return;
    try {
      final ok = await _localAuth.authenticate(
        // Flutter's localizedReason is shown by the OS dialog — resolve via
        // LocaleController directly since we're outside a build context.
        localizedReason: Strings.of(context).t('pin.biometric.reason'),
        options: const AuthenticationOptions(
            // biometricOnly: true 確保 macOS 一定彈 Touch ID 框;若改成
            // false 會在沒 enrollment 時降級成密碼框,使用者以為「Touch
            // ID 沒出現」其實是被密碼框取代。
            stickyAuth: true,
            biometricOnly: true),
      );
      if (ok) _succeed();
    } catch (_) {}
  }

  void _press(String key) {
    HapticFeedback.lightImpact();
    if (key != 'delete') _shuffleNumpad();

    if (key == 'delete') {
      if (_showBackupInput) {
        if (_backupPassword.isNotEmpty) {
          setState(() => _backupPassword =
              _backupPassword.substring(0, _backupPassword.length - 1));
        }
      } else {
        setState(() {
          if (_isConfirming) {
            if (_confirmPin.isNotEmpty) {
              _confirmPin = _confirmPin.substring(0, _confirmPin.length - 1);
            }
          } else {
            if (_pin.isNotEmpty) {
              _pin = _pin.substring(0, _pin.length - 1);
            }
          }
        });
      }
      return;
    }

    if (_showBackupInput) {
      setState(() => _backupPassword += key);
      return;
    }

    if (_isConfirming) {
      if (_confirmPin.length < 6) {
        setState(() {
          _confirmPin += key;
          _error = '';
        });
        if (_confirmPin.length == 6) _handleConfirm();
      }
    } else {
      if (_pin.length < 6) {
        setState(() {
          _pin += key;
          _error = '';
        });
        if (_pin.length == 6) {
          if (widget.mode == PinScreenMode.setup) {
            setState(() => _isConfirming = true);
          } else {
            _handleVerify();
          }
        }
      }
    }
  }

  Future<void> _handleConfirm() async {
    if (_pin == _confirmPin) {
      setState(() => _settingBackup = true);
    } else {
      _shake.forward(from: 0);
      setState(() {
        _error = Strings.of(context).t('pin.error.mismatch');
        _pin = '';
        _confirmPin = '';
        _isConfirming = false;
      });
    }
  }

  Future<void> _handleVerify() async {
    final ok = await _securityService.verifyPin(_pin);
    if (ok) {
      _succeed();
    } else {
      _shake.forward(from: 0);
      setState(() {
        _error = Strings.of(context).t('pin.error.incorrect');
        _pin = '';
      });
    }
  }

  Future<void> _handleBackupVerify() async {
    final ok = await _securityService.verifyBackupPassword(_backupPassword);
    if (ok) {
      _succeed();
    } else {
      _shake.forward(from: 0);
      setState(() {
        _error = Strings.of(context).t('pin.error.incorrect_backup');
        _backupPassword = '';
        _backupController.clear();
      });
    }
  }

  Future<void> _finishSetup() async {
    await _securityService.setPin(_pin);
    if (_backupPassword.isNotEmpty) {
      await _securityService.setBackupPassword(_backupPassword);
    }
    if (_enableBiometric) {
      await _securityService.setBiometricEnabled(true);
    }
    await _securityService.markSetupCompleted();
    _succeed();
  }

  void _succeed() {
    if (!mounted) return;
    if (widget.nextScreen != null) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => widget.nextScreen!),
      );
    } else {
      widget.onSuccess();
    }
  }

  void _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    final key = event.logicalKey;
    if (key.keyId >= LogicalKeyboardKey.digit0.keyId &&
        key.keyId <= LogicalKeyboardKey.digit9.keyId) {
      _press(String.fromCharCode(key.keyId));
    } else if (key.keyId >= LogicalKeyboardKey.numpad0.keyId &&
        key.keyId <= LogicalKeyboardKey.numpad9.keyId) {
      _press((key.keyId - LogicalKeyboardKey.numpad0.keyId).toString());
    } else if (key == LogicalKeyboardKey.backspace) {
      _press('delete');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    Widget body;
    if (_settingBackup) {
      body = _BackupSetup(
        enableBiometric: _enableBiometric,
        biometricAvailable: _biometricAvailable,
        onBiometricChanged: (v) => setState(() => _enableBiometric = v),
        onBackupChanged: (v) => setState(() => _backupPassword = v),
        onDone: _finishSetup,
      );
    } else {
      body = _buildPinInput(t);
    }

    final scaffold = Scaffold(
      backgroundColor: t.background,
      body: SafeArea(child: body),
    );

    if (_showBackupInput || _settingBackup) return scaffold;
    return KeyboardListener(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: scaffold,
    );
  }

  Widget _buildPinInput(AppTheme t) {
    final current = _isConfirming ? _confirmPin : _pin;

    final String title;
    final String subtitle;
    if (widget.mode == PinScreenMode.setup) {
      if (_isConfirming) {
        title = l10n(context, 'pin.confirm.title');
        subtitle = l10n(context, 'pin.confirm.subtitle');
      } else {
        title = l10n(context, 'pin.setup.title');
        subtitle = l10n(context, 'pin.setup.subtitle');
      }
    } else {
      if (_showBackupInput) {
        title = l10n(context, 'pin.backup.title');
        subtitle = l10n(context, 'pin.backup.subtitle');
      } else {
        title = l10n(context, 'pin.verify.title');
        subtitle = l10n(context, 'pin.verify.subtitle');
      }
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.space6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // brand
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: t.surface,
                  borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                  border: Border.all(color: t.border),
                ),
                alignment: Alignment.center,
                child: Text('>_',
                    style: t.mono(
                        size: 18,
                        weight: FontWeight.w700,
                        color: t.accent)),
              ),
              const SizedBox(height: AppTheme.space4),
              Text(title, style: t.display(size: 20, weight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(subtitle,
                  style: t.body(color: t.textSecondary, size: 12.5)),
              const SizedBox(height: AppTheme.space6),

              // input
              if (_showBackupInput)
                _buildBackupField(t)
              else
                AnimatedBuilder(
                  animation: _shake,
                  builder: (_, child) {
                    final dx = _shake.isAnimating
                        ? 10 *
                            (_shake.value * 10).toInt().isEven.toInt() *
                            (1 - _shake.value)
                        : 0.0;
                    return Transform.translate(
                        offset: Offset(dx, 0), child: child);
                  },
                  child: _buildPinDots(t, current),
                ),

              if (_error.isNotEmpty) ...[
                const SizedBox(height: AppTheme.space3),
                Text(_error,
                    style: t.body(size: 12, color: t.danger)),
              ],

              const SizedBox(height: AppTheme.space6),
              if (!_showBackupInput) _buildNumpad(t),
              const SizedBox(height: AppTheme.space5),
              _buildFooter(t),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPinDots(AppTheme t, String current) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(6, (i) {
        final filled = i < current.length;
        return AnimatedContainer(
          duration: AppTheme.motionFast,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: filled ? t.accent : Colors.transparent,
            border: Border.all(
              color: filled ? t.accent : t.borderStrong,
              width: 1.2,
            ),
            borderRadius: BorderRadius.circular(3),
          ),
        );
      }),
    );
  }

  Widget _buildNumpad(AppTheme t) {
    final d = _numpadOrder;
    final rows = [d.sublist(0, 3), d.sublist(3, 6), d.sublist(6, 9)];
    final last = d[9];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ...rows.map((r) => Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: r.map((n) => _NumKey(label: n.toString(), onTap: _press)).toList(),
            )),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(width: 64), // placeholder
            _NumKey(label: last.toString(), onTap: _press),
            _NumKey(label: 'delete', onTap: _press),
          ],
        ),
      ],
    );
  }

  Widget _buildBackupField(AppTheme t) {
    return SizedBox(
      width: 280,
      child: AppTextField(
        controller: _backupController,
        autofocus: true,
        obscure: true,
        mono: true,
        hint: 'backup password',
        prefixIcon: Icons.shield_outlined,
        onChanged: (v) => setState(() => _backupPassword = v),
        onSubmitted: (_) {
          if (_backupPassword.isNotEmpty) _handleBackupVerify();
        },
      ),
    );
  }

  Widget _buildFooter(AppTheme t) {
    return Column(
      children: [
        if (widget.mode == PinScreenMode.verify && _biometricAvailable) ...[
          AppButton.ghost(
            label: l10n(context, 'pin.biometric.use'),
            icon: Icons.fingerprint,
            onPressed: _tryBiometric,
          ),
        ],
        if (widget.mode == PinScreenMode.verify && !_showBackupInput)
          TextButton(
            onPressed: () async {
              final has = await _securityService.hasBackupPassword();
              if (has) {
                setState(() => _showBackupInput = true);
              } else {
                setState(() => _error = 'No backup password set');
              }
            },
            child: Text(l10n(context, 'pin.forgot'),
                style: t.caption(color: t.textSecondary)),
          ),
        if (_showBackupInput)
          TextButton(
            onPressed: () => setState(() {
              _showBackupInput = false;
              _backupPassword = '';
              _backupController.clear();
              _error = '';
            }),
            child: Text(l10n(context, 'pin.back_to_pin'),
                style: t.caption(color: t.textSecondary)),
          ),
        if (widget.mode == PinScreenMode.setup)
          TextButton(
            onPressed: () async {
              await _securityService.markSetupCompleted();
              if (widget.nextScreen != null && mounted) {
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute(builder: (_) => widget.nextScreen!),
                );
              } else {
                widget.onSkip?.call();
              }
            },
            child: Text(l10n(context, 'pin.skip'),
                style: t.caption(color: t.textTertiary)),
          ),
      ],
    );
  }
}

class _NumKey extends StatefulWidget {
  final String label;
  final void Function(String) onTap;
  const _NumKey({required this.label, required this.onTap});
  @override
  State<_NumKey> createState() => _NumKeyState();
}

class _NumKeyState extends State<_NumKey> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 100),
  );
  bool _hover = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final isDelete = widget.label == 'delete';
    return Padding(
      padding: const EdgeInsets.all(4),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: () async {
            await _c.forward();
            _c.reverse();
            widget.onTap(widget.label);
          },
          child: ScaleTransition(
            scale: Tween<double>(begin: 1.0, end: 0.94).animate(_c),
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: isDelete
                    ? (_hover ? t.surfaceElevated : Colors.transparent)
                    : (_hover ? t.surfaceElevated : t.surface),
                borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                border: isDelete
                    ? null
                    : Border.all(
                        color: _hover ? t.borderStrong : t.border),
              ),
              alignment: Alignment.center,
              child: isDelete
                  ? Icon(Icons.backspace_outlined,
                      size: 16, color: t.textSecondary)
                  : Text(widget.label,
                      style: t.mono(
                          size: 20,
                          weight: FontWeight.w500,
                          color: t.textPrimary)),
            ),
          ),
        ),
      ),
    );
  }
}

class _BackupSetup extends StatelessWidget {
  final bool enableBiometric;
  final bool biometricAvailable;
  final ValueChanged<bool> onBiometricChanged;
  final ValueChanged<String> onBackupChanged;
  final VoidCallback onDone;

  const _BackupSetup({
    required this.enableBiometric,
    required this.biometricAvailable,
    required this.onBiometricChanged,
    required this.onBackupChanged,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.space6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: t.surface,
                  borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                  border: Border.all(color: t.border),
                ),
                alignment: Alignment.center,
                child: Icon(Icons.check_circle_outline,
                    size: 20, color: t.success),
              ),
              const SizedBox(height: AppTheme.space4),
              Text(l10n(context, 'pin.saved'),
                  style: t.display(size: 20, weight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(
                // TODO(i18n): long explanatory copy — kept English-only for now
                // since nobody's asked for the pro/enterprise phrasing yet.
                'Optionally set a recovery method. You can change this later in Settings.',
                style: t.body(color: t.textSecondary, size: 12.5),
              ),

              const SizedBox(height: AppTheme.space6),

              AppTextField(
                label: 'Backup password (optional)',
                hint: 'used if you forget your PIN',
                obscure: true,
                mono: true,
                prefixIcon: Icons.key_outlined,
                onChanged: onBackupChanged,
              ),

              if (biometricAvailable) ...[
                const SizedBox(height: AppTheme.space4),
                AppCard(
                  child: Row(children: [
                    Icon(Icons.fingerprint, size: 16, color: t.accent),
                    const SizedBox(width: AppTheme.space3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n(context, 'pin.biometric.enable'),
                              style: t.body(
                                  size: 13, weight: FontWeight.w500)),
                          // TODO(i18n): Windows Hello / Touch ID is a
                          // brand-name string — platform-specific, leave as-is.
                          Text(
                              'Unlock with Windows Hello / Touch ID',
                              style: t.caption()),
                        ],
                      ),
                    ),
                    AppSwitch(
                      value: enableBiometric,
                      onChanged: onBiometricChanged,
                    ),
                  ]),
                ),
              ],

              const SizedBox(height: AppTheme.space6),
              AppButton.primary(
                label: l10n(context, 'common.continue'),
                size: AppButtonSize.lg,
                expand: true,
                shortcut: '↵',
                onPressed: onDone,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

extension on bool {
  int toInt() => this ? 1 : -1;
}
