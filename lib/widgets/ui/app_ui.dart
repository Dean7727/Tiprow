import 'dart:io';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import '../../config/theme.dart';

export '../../config/theme.dart';
export 'primitives_v2.dart';
export 'connection_card.dart';

// ═══════════════════════════════════════════════════════════════════════════
// AppButton — primary / secondary / ghost / danger
// ═══════════════════════════════════════════════════════════════════════════

enum AppButtonVariant { primary, secondary, ghost, danger }

enum AppButtonSize { sm, md, lg }

class AppButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final Widget? leading;
  final VoidCallback? onPressed;
  final AppButtonVariant variant;
  final AppButtonSize size;
  final bool loading;
  final bool expand;
  final String? shortcut;

  const AppButton({
    super.key,
    required this.label,
    this.icon,
    this.leading,
    this.onPressed,
    this.variant = AppButtonVariant.secondary,
    this.size = AppButtonSize.md,
    this.loading = false,
    this.expand = false,
    this.shortcut,
  });

  const AppButton.primary({
    super.key,
    required this.label,
    this.icon,
    this.leading,
    this.onPressed,
    this.size = AppButtonSize.md,
    this.loading = false,
    this.expand = false,
    this.shortcut,
  }) : variant = AppButtonVariant.primary;

  const AppButton.ghost({
    super.key,
    required this.label,
    this.icon,
    this.leading,
    this.onPressed,
    this.size = AppButtonSize.md,
    this.loading = false,
    this.expand = false,
    this.shortcut,
  }) : variant = AppButtonVariant.ghost;

  const AppButton.danger({
    super.key,
    required this.label,
    this.icon,
    this.leading,
    this.onPressed,
    this.size = AppButtonSize.md,
    this.loading = false,
    this.expand = false,
    this.shortcut,
  }) : variant = AppButtonVariant.danger;

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final disabled = widget.onPressed == null || widget.loading;

    late Color bg;
    late Color fg;
    late Color? border;

    switch (widget.variant) {
      case AppButtonVariant.primary:
        bg = _hover ? t.accentHover : t.accent;
        fg = Colors.white;
        border = null;
        break;
      case AppButtonVariant.secondary:
        bg = _hover ? t.surfaceElevated : t.surface;
        fg = t.textPrimary;
        border = _hover ? t.borderStrong : t.border;
        break;
      case AppButtonVariant.ghost:
        bg = _hover ? t.surfaceElevated : Colors.transparent;
        fg = t.textPrimary;
        border = null;
        break;
      case AppButtonVariant.danger:
        bg = _hover ? t.danger : t.danger.withOpacity(0.9);
        fg = Colors.white;
        border = null;
        break;
    }

    if (disabled) {
      bg = t.surface;
      fg = t.textTertiary;
      border = t.border;
    }

    final (double h, double px, double fs) = switch (widget.size) {
      AppButtonSize.sm => (30.0, 12.0, 12.0),
      AppButtonSize.md => (36.0, 16.0, 13.0),
      AppButtonSize.lg => (44.0, 20.0, 14.0),
    };

    final isPrimary = widget.variant == AppButtonVariant.primary;
    final isDanger = widget.variant == AppButtonVariant.danger;
    final hasShadow = (isPrimary || isDanger) && !disabled;

    Widget content = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.loading) ...[
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 1.6, color: fg),
          ),
          const SizedBox(width: 8),
        ] else if (widget.leading != null) ...[
          IconTheme(
            data: IconThemeData(color: fg, size: fs + 2),
            child: widget.leading!,
          ),
          const SizedBox(width: 8),
        ] else if (widget.icon != null) ...[
          Icon(widget.icon, size: fs + 2, color: fg),
          const SizedBox(width: 8),
        ],
        Text(
          widget.label,
          style: t.body(size: fs, color: fg, weight: FontWeight.w500),
        ),
        if (widget.shortcut != null) ...[
          const SizedBox(width: 10),
          KeyHint(keys: widget.shortcut!, muted: widget.variant == AppButtonVariant.primary || widget.variant == AppButtonVariant.danger),
        ],
      ],
    );

    return MouseRegion(
      cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTapDown: disabled ? null : (_) => setState(() => _down = true),
        onTapUp: disabled ? null : (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: disabled ? null : widget.onPressed,
        child: AnimatedContainer(
          duration: AppTheme.motionFast,
          curve: AppTheme.motionEase,
          height: h,
          width: widget.expand ? double.infinity : null,
          padding: EdgeInsets.symmetric(horizontal: px),
          transform: Matrix4.identity()..scale(_down ? 0.98 : 1.0),
          transformAlignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(6),
            border: border != null ? Border.all(color: border, width: 1) : null,
            boxShadow: hasShadow
                ? [
                    BoxShadow(
                      color: bg.withOpacity(0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: content,
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// AppTextField
// ═══════════════════════════════════════════════════════════════════════════

class AppTextField extends StatefulWidget {
  final TextEditingController? controller;
  final String? label;
  final String? hint;
  final String? helper;
  final String? error;
  final IconData? prefixIcon;
  final Widget? prefix;
  final Widget? suffix;
  final bool obscure;
  final bool autofocus;
  final bool mono;
  final TextInputType? keyboardType;
  final int? maxLines;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FormFieldValidator<String>? validator;
  final bool enabled;

  const AppTextField({
    super.key,
    this.controller,
    this.label,
    this.hint,
    this.helper,
    this.error,
    this.prefixIcon,
    this.prefix,
    this.suffix,
    this.obscure = false,
    this.autofocus = false,
    this.mono = false,
    this.keyboardType,
    this.maxLines = 1,
    this.onChanged,
    this.onSubmitted,
    this.validator,
    this.enabled = true,
  });

  @override
  State<AppTextField> createState() => _AppTextFieldState();
}

class _AppTextFieldState extends State<AppTextField> {
  late final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final hasError = widget.error != null && widget.error!.isNotEmpty;
    final focused = _focus.hasFocus;

    final Color borderColor = hasError
        ? t.danger
        : focused
            ? t.accent
            : t.border;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.label != null) ...[
          Text(widget.label!, style: t.label()),
          const SizedBox(height: 6),
        ],
        TextFormField(
          controller: widget.controller,
          focusNode: _focus,
          obscureText: widget.obscure,
          autofocus: widget.autofocus,
          enabled: widget.enabled,
          keyboardType: widget.keyboardType,
          maxLines: widget.obscure ? 1 : widget.maxLines,
          onChanged: widget.onChanged,
          onFieldSubmitted: widget.onSubmitted,
          validator: widget.validator,
          cursorColor: t.accent,
          cursorWidth: 1.4,
          style: widget.mono ? t.mono(size: 13) : t.body(size: 13),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: widget.enabled ? t.surface : t.surfaceSunken,
            hintText: widget.hint,
            hintStyle: (widget.mono ? t.mono(size: 13) : t.body(size: 13))
                .copyWith(color: t.textTertiary),
            prefixIcon: widget.prefix ??
                (widget.prefixIcon != null
                    ? Icon(widget.prefixIcon, size: 15, color: t.textTertiary)
                    : null),
            prefixIconConstraints:
                const BoxConstraints(minWidth: 36, minHeight: 34),
            suffixIcon: widget.suffix,
            contentPadding: EdgeInsets.symmetric(
              horizontal: widget.prefixIcon != null || widget.prefix != null
                  ? 0
                  : 12,
              vertical: 10,
            ),
            border: _border(borderColor),
            enabledBorder: _border(borderColor),
            focusedBorder: _border(borderColor, width: 1.4),
            errorBorder: _border(t.danger),
            focusedErrorBorder: _border(t.danger, width: 1.4),
            errorStyle: t.caption(color: t.danger).copyWith(fontSize: 11),
          ),
        ),
        if (widget.helper != null && !hasError) ...[
          const SizedBox(height: 6),
          Text(widget.helper!, style: t.caption()),
        ],
      ],
    );
  }

  OutlineInputBorder _border(Color c, {double width = 1}) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: BorderSide(color: c, width: width),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// AppCard
// ═══════════════════════════════════════════════════════════════════════════

class AppCard extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final bool elevated;
  final bool interactive;
  final Color? background;

  const AppCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(AppTheme.space4),
    this.elevated = false,
    this.interactive = true,
    this.background,
  });

  @override
  State<AppCard> createState() => _AppCardState();
}

class _AppCardState extends State<AppCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final clickable = widget.onTap != null;

    return MouseRegion(
      cursor:
          clickable ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = clickable && widget.interactive),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppTheme.motionFast,
          curve: AppTheme.motionEase,
          padding: widget.padding,
          decoration: BoxDecoration(
            color: widget.background ??
                (widget.elevated ? t.surfaceElevated : t.surface),
            borderRadius: BorderRadius.circular(4),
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

// ═══════════════════════════════════════════════════════════════════════════
// SectionHeader — eyebrow + title + trailing (optional action)
// ═══════════════════════════════════════════════════════════════════════════

class SectionHeader extends StatelessWidget {
  final String title;
  final String? eyebrow;
  final String? subtitle;
  final Widget? trailing;

  const SectionHeader({
    super.key,
    required this.title,
    this.eyebrow,
    this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (eyebrow != null) ...[
                Text(eyebrow!.toUpperCase(), style: t.eyebrow()),
                const SizedBox(height: 6),
              ],
              Text(title, style: t.heading(size: 18, weight: FontWeight.w600)),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(subtitle!, style: t.body(color: t.textSecondary)),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// KeyHint — monospace pill for keyboard shortcuts ("⌘K", "↵", "Esc")
// ═══════════════════════════════════════════════════════════════════════════

class KeyHint extends StatelessWidget {
  final String keys;
  final bool muted;
  const KeyHint({super.key, required this.keys, this.muted = false});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final parts = keys.split('+').map((s) => s.trim()).toList();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < parts.length; i++) ...[
          Container(
            constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: muted
                  ? Colors.white.withOpacity(0.12)
                  : (t.isDark ? t.surfaceElevated : t.surface),
              borderRadius: BorderRadius.circular(AppTheme.radiusXs),
              border: Border.all(
                color: muted
                    ? Colors.white.withOpacity(0.18)
                    : t.border,
                width: 1,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              parts[i],
              style: t.mono(
                size: 10.5,
                weight: FontWeight.w600,
                color: muted ? Colors.white.withOpacity(0.85) : t.textSecondary,
              ),
            ),
          ),
          if (i < parts.length - 1)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Text('+',
                  style: t.mono(size: 10, color: t.textTertiary)),
            ),
        ],
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// StatusPill — colored dot + label
// ═══════════════════════════════════════════════════════════════════════════

enum StatusKind { neutral, success, warning, danger, info, accent }

class StatusPill extends StatelessWidget {
  final String label;
  final StatusKind kind;
  final IconData? icon;
  final bool solid;
  final bool compact;
  const StatusPill({
    super.key,
    required this.label,
    this.kind = StatusKind.neutral,
    this.icon,
    this.solid = false,
  }) : compact = false;

  const StatusPill.compact({
    super.key,
    required this.label,
    this.kind = StatusKind.neutral,
    this.icon,
  })  : solid = false,
        compact = true;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final color = switch (kind) {
      StatusKind.neutral => t.textSecondary,
      StatusKind.success => t.success,
      StatusKind.warning => t.warning,
      StatusKind.danger => t.danger,
      StatusKind.info => t.info,
      StatusKind.accent => t.accent,
    };

    if (compact) {
      return Container(
        height: 16,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: BoxDecoration(
          color: color.withOpacity(0.12),
          borderRadius: BorderRadius.circular(AppTheme.radiusXs),
          border: Border.all(color: color.withOpacity(0.3), width: 1),
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 9, color: color),
              const SizedBox(width: 3),
            ],
            Text(
              label,
              style: t.mono(
                size: 9.5,
                weight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: solid ? color : color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
        border: Border.all(
          color: solid ? color : color.withOpacity(0.25),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 10, color: solid ? Colors.white : color),
            const SizedBox(width: 5),
          ] else ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: solid ? Colors.white : color,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: t.mono(
              size: 10.5,
              weight: FontWeight.w600,
              color: solid ? Colors.white : color,
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// AppDivider
// ═══════════════════════════════════════════════════════════════════════════

class AppDivider extends StatelessWidget {
  final bool vertical;
  final double? length;
  const AppDivider({super.key, this.vertical = false, this.length});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    if (vertical) {
      return Container(
        width: 1,
        height: length,
        color: t.border,
      );
    }
    return Container(
      height: 1,
      width: length,
      color: t.border,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// AppEmptyState
// ═══════════════════════════════════════════════════════════════════════════

class AppEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  final List<String>? hints;
  const AppEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.hints,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Container(
          padding: const EdgeInsets.all(AppTheme.space6),
          decoration: BoxDecoration(
            color: t.surfaceElevated,
            borderRadius: BorderRadius.circular(AppTheme.radiusXl),
            border: Border.all(color: t.border),
            // Shadow killed per VISUAL_DIRECTIVE §8.1.2.
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: t.accentSubtle,
                  borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                  border: Border.all(color: t.accent.withOpacity(0.35)),
                ),
                child: Icon(icon, size: 24, color: t.accent),
              ),
              const SizedBox(height: AppTheme.space4),
              Text(title,
                  style: t.heading(size: 18, weight: FontWeight.w600)),
              if (message != null) ...[
                const SizedBox(height: 6),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: t.body(color: t.textSecondary),
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: AppTheme.space5),
                action!,
              ],
              if (hints != null && hints!.isNotEmpty) ...[
                const SizedBox(height: AppTheme.space5),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppTheme.space3),
                  decoration: BoxDecoration(
                    color: t.surfaceSunken,
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                    border: Border.all(color: t.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (int i = 0; i < hints!.length; i++) ...[
                        if (i > 0) const SizedBox(height: 6),
                        Row(children: [
                          Text('›',
                              style:
                                  t.mono(size: 11, color: t.textTertiary)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(hints![i],
                                style: t.mono(
                                    size: 11, color: t.textSecondary)),
                          ),
                        ]),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// AppWindowTitleBar — frameless window chrome with draggable region
// ═══════════════════════════════════════════════════════════════════════════

class AppWindowTitleBar extends StatelessWidget {
  final Widget? leading;
  final Widget? center;
  final List<Widget> trailing;
  final Color? background;
  const AppWindowTitleBar({
    super.key,
    this.leading,
    this.center,
    this.trailing = const [],
    this.background,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => windowManager.startDragging(),
      onDoubleTap: () async {
        if (await windowManager.isMaximized()) {
          windowManager.unmaximize();
        } else {
          windowManager.maximize();
        }
      },
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: background ?? t.background,
          border: Border(bottom: BorderSide(color: t.border, width: 1)),
        ),
        child: Row(
          children: [
            const SizedBox(width: AppTheme.space4),
            if (leading != null) leading!,
            Expanded(
              child: Center(child: center ?? const SizedBox.shrink()),
            ),
            ...trailing,
            if (Platform.isWindows || Platform.isLinux)
              const _WindowControls(),
            if (Platform.isMacOS) const SizedBox(width: AppTheme.space4),
          ],
        ),
      ),
    );
  }
}

class _WindowControls extends StatelessWidget {
  const _WindowControls();
  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _WinBtn(
          icon: Icons.remove_rounded,
          onTap: () => windowManager.minimize(),
        ),
        _WinBtn(
          icon: Icons.crop_square_rounded,
          onTap: () async {
            if (await windowManager.isMaximized()) {
              windowManager.unmaximize();
            } else {
              windowManager.maximize();
            }
          },
        ),
        _WinBtn(
          icon: Icons.close_rounded,
          danger: true,
          onTap: () => windowManager.close(),
        ),
      ],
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
    final t = AppTheme.of(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 44,
          height: 40,
          alignment: Alignment.center,
          color: _hover
              ? (widget.danger ? t.danger : t.surfaceElevated)
              : Colors.transparent,
          child: Icon(
            widget.icon,
            size: 14,
            color: _hover && widget.danger ? Colors.white : t.textSecondary,
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// AppDialog — modal shell with header / content / footer
// ═══════════════════════════════════════════════════════════════════════════

class AppDialog extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;
  final List<Widget>? actions;
  final double maxWidth;

  const AppDialog({
    super.key,
    required this.title,
    this.subtitle,
    required this.child,
    this.actions,
    this.maxWidth = 440,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Container(
          decoration: BoxDecoration(
            color: t.surfaceElevated,
            borderRadius: BorderRadius.circular(AppTheme.radiusXl),
            border: Border.all(color: t.border),
            boxShadow: t.shadowLg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.space5,
                  AppTheme.space5,
                  AppTheme.space5,
                  AppTheme.space3,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style:
                            t.heading(size: 18, weight: FontWeight.w600)),
                    if (subtitle != null) ...[
                      const SizedBox(height: 4),
                      Text(subtitle!,
                          style: t.body(color: t.textSecondary)),
                    ],
                  ],
                ),
              ),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.space5),
                  child: child,
                ),
              ),
              if (actions != null && actions!.isNotEmpty) ...[
                const SizedBox(height: AppTheme.space5),
                Container(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.space5,
                    AppTheme.space3,
                    AppTheme.space5,
                    AppTheme.space4,
                  ),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: t.borderSubtle)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      for (int i = 0; i < actions!.length; i++) ...[
                        if (i > 0) const SizedBox(width: AppTheme.space2),
                        actions![i],
                      ],
                    ],
                  ),
                ),
              ] else
                const SizedBox(height: AppTheme.space5),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// AppToast / snackbar helper
// ═══════════════════════════════════════════════════════════════════════════

void showAppToast(BuildContext context, String message,
    {StatusKind kind = StatusKind.neutral, Duration? duration}) {
  final t = AppTheme.of(context);
  final color = switch (kind) {
    StatusKind.success => t.success,
    StatusKind.warning => t.warning,
    StatusKind.danger => t.danger,
    StatusKind.info => t.info,
    StatusKind.accent => t.accent,
    StatusKind.neutral => t.textSecondary,
  };
  final messenger = ScaffoldMessenger.of(context);
  messenger.clearSnackBars();
  messenger.showSnackBar(SnackBar(
    behavior: SnackBarBehavior.floating,
    duration: duration ?? const Duration(seconds: 3),
    backgroundColor: t.surfaceElevated,
    elevation: 0,
    margin: const EdgeInsets.all(16),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      side: BorderSide(color: t.border),
    ),
    content: Row(
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            style: t.body(color: t.textPrimary),
          ),
        ),
      ],
    ),
  ));
}

// ═══════════════════════════════════════════════════════════════════════════
// AppSwitch — tiny toggle
// ═══════════════════════════════════════════════════════════════════════════

class AppSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  const AppSwitch({super.key, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return GestureDetector(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: MouseRegion(
        cursor: onChanged == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: AppTheme.motionFast,
          width: 32,
          height: 18,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value ? t.accent : t.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: value ? t.accent : t.border),
          ),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// AppListRow — label + trailing control, single source for settings rows
// ═══════════════════════════════════════════════════════════════════════════

class AppListRow extends StatelessWidget {
  final String label;
  final String? description;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;

  const AppListRow({
    super.key,
    required this.label,
    this.description,
    this.icon,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.space4,
          vertical: AppTheme.space3,
        ),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: t.textSecondary),
              const SizedBox(width: AppTheme.space3),
            ],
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
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}
