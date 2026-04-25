import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'app_ui.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Segmented — pill-style 2–4 option picker
// ═══════════════════════════════════════════════════════════════════════════

class Segmented<T> extends StatelessWidget {
  final List<T> options;
  final List<String> labels;
  final T value;
  final ValueChanged<T> onChange;
  final double? width;
  final AppButtonSize size;

  const Segmented({
    super.key,
    required this.options,
    required this.labels,
    required this.value,
    required this.onChange,
    this.width,
    this.size = AppButtonSize.md,
  }) : assert(options.length == labels.length);

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final double h = switch (size) {
      AppButtonSize.sm => 26.0,
      AppButtonSize.md => 30.0,
      AppButtonSize.lg => 36.0,
    };
    return Container(
      width: width,
      height: h,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.surfaceSunken,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: t.border, width: 1),
      ),
      child: Row(
        children: [
          for (int i = 0; i < options.length; i++)
            Expanded(
              child: _SegmentedItem(
                label: labels[i],
                selected: options[i] == value,
                onTap: () => onChange(options[i]),
              ),
            ),
        ],
      ),
    );
  }
}

class _SegmentedItem extends StatefulWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _SegmentedItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  @override
  State<_SegmentedItem> createState() => _SegmentedItemState();
}

class _SegmentedItemState extends State<_SegmentedItem> {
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
          duration: AppTheme.motionBase,
          curve: AppTheme.motionEase,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: widget.selected
                ? t.surface
                : (_hover ? t.rowHover : Colors.transparent),
            borderRadius: BorderRadius.circular(AppTheme.radiusSm),
            border: widget.selected
                ? Border.all(color: t.border, width: 1)
                : Border.all(color: Colors.transparent, width: 1),
          ),
          child: Text(
            widget.label,
            style: t.body(
              size: 13,
              color: widget.selected ? t.textPrimary : t.textSecondary,
              weight: widget.selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ParsedHost + HostInput
// ═══════════════════════════════════════════════════════════════════════════

enum ConnectionType { ssh, mysql, postgres, sqlite, serial, proxy }

extension ConnectionTypeX on ConnectionType {
  int get defaultPort => switch (this) {
        ConnectionType.ssh      => 22,
        ConnectionType.mysql    => 3306,
        ConnectionType.postgres => 5432,
        ConnectionType.sqlite   => 0,
        ConnectionType.serial   => 0,
        ConnectionType.proxy    => 1080,
      };

  String get labelUpper => switch (this) {
        ConnectionType.ssh      => 'SSH',
        ConnectionType.mysql    => 'MySQL',
        ConnectionType.postgres => 'Postgres',
        ConnectionType.sqlite   => 'SQLite',
        ConnectionType.serial   => 'Serial',
        ConnectionType.proxy    => 'Proxy',
      };

  IconData get glyph => switch (this) {
        ConnectionType.ssh      => Icons.terminal_outlined,
        ConnectionType.mysql    => Icons.storage_rounded,
        ConnectionType.postgres => Icons.storage_rounded,
        ConnectionType.sqlite   => Icons.storage_rounded,
        ConnectionType.serial   => Icons.usb_rounded,
        ConnectionType.proxy    => Icons.vpn_lock_rounded,
      };

  String get placeholder => switch (this) {
        ConnectionType.ssh      => 'user@host.example.com:22',
        ConnectionType.mysql    => 'user@host.example.com:3306',
        ConnectionType.postgres => 'user@host.example.com:5432',
        ConnectionType.sqlite   => '/path/to/database.db',
        ConnectionType.serial   => 'COM3  or  /dev/ttyUSB0',
        ConnectionType.proxy    => 'user@proxy-host.example.com:1080',
      };

  String get dbTypeName => switch (this) {
        ConnectionType.ssh      => 'ssh',
        ConnectionType.mysql    => 'sql_mysql',
        ConnectionType.postgres => 'sql_postgres',
        ConnectionType.sqlite   => 'sql_sqlite',
        ConnectionType.serial   => 'serial',
        ConnectionType.proxy    => 'proxy',
      };
}

class ParsedHost {
  final String? user;
  final String host;
  final int port;
  final bool portExplicit;
  const ParsedHost({
    this.user,
    required this.host,
    required this.port,
    this.portExplicit = false,
  });
}

ParsedHost? parseHostString(String raw, ConnectionType type) {
  final input = raw.trim();
  if (input.isEmpty) return null;
  if (input.contains(RegExp(r'[\s\t]'))) return null;

  // SQLite / Serial: any non-empty, non-whitespace string is valid
  if (type == ConnectionType.sqlite || type == ConnectionType.serial) {
    return ParsedHost(host: input, port: 0, portExplicit: false);
  }

  String? user;
  String rest = input;
  if (input.contains('@')) {
    final i = input.lastIndexOf('@');
    user = input.substring(0, i);
    rest = input.substring(i + 1);
    if (user.isEmpty || rest.isEmpty) return null;
  }
  String host = rest;
  int port = type.defaultPort;
  bool portExplicit = false;
  if (rest.contains(':')) {
    final i = rest.lastIndexOf(':');
    host = rest.substring(0, i);
    final portStr = rest.substring(i + 1);
    final parsed = int.tryParse(portStr);
    if (parsed == null || parsed <= 0 || parsed > 65535) return null;
    port = parsed;
    portExplicit = true;
  }
  if (host.isEmpty) return null;
  if (host.contains(RegExp(r'[^A-Za-z0-9\.\-_\[\]]'))) return null;
  return ParsedHost(user: user, host: host, port: port, portExplicit: portExplicit);
}

class HostInput extends StatefulWidget {
  final TextEditingController controller;
  final ConnectionType type;
  final ValueChanged<ParsedHost?> onParsed;
  final VoidCallback? onSubmit;
  final bool enabled;

  const HostInput({
    super.key,
    required this.controller,
    required this.type,
    required this.onParsed,
    this.onSubmit,
    this.enabled = true,
  });

  @override
  State<HostInput> createState() => _HostInputState();
}

class _HostInputState extends State<HostInput> {
  late final FocusNode _focus = FocusNode();
  ParsedHost? _parsed;
  bool _errored = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
    widget.controller.addListener(_onChanged);
    _reparse();
  }

  @override
  void didUpdateWidget(covariant HostInput old) {
    super.didUpdateWidget(old);
    if (old.type != widget.type) _reparse();
  }

  void _onChanged() => _reparse();

  void _reparse() {
    final raw = widget.controller.text;
    final p = parseHostString(raw, widget.type);
    setState(() {
      _parsed = p;
      _errored = raw.trim().isNotEmpty && p == null;
    });
    // Defer the parent callback: calling it synchronously from initState
    // or didUpdateWidget triggers "setState called during build" in the
    // parent. Scheduling a post-frame callback lets the current build
    // complete first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onParsed(p);
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final focused = _focus.hasFocus;
    final borderColor = _errored
        ? t.danger
        : focused
            ? t.accent
            : t.border;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedContainer(
          duration: AppTheme.motionFast,
          curve: AppTheme.motionEase,
          height: 56, // VISUAL_DIRECTIVE §6.2 — hero mono input is 56 px tall
          decoration: BoxDecoration(
            color: widget.enabled ? t.surface : t.surfaceSunken,
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            border: Border.all(color: borderColor, width: focused ? 1.4 : 1),
            boxShadow: focused && !_errored
                ? [
                    // Flat 3 px accent ring on focus — no blur, accent tint
                    // is the only opacity exception per the directive.
                    BoxShadow(
                      color: t.accent.withOpacity(0.18),
                      blurRadius: 0,
                      spreadRadius: 3,
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              const SizedBox(width: 16),
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focus,
                  enabled: widget.enabled,
                  cursorColor: t.accent,
                  cursorWidth: 2,
                  style: t.mono(
                    size: 32,
                    color: t.textPrimary,
                    weight: FontWeight.w500,
                  ),
                  decoration: InputDecoration(
                    hintText: widget.type.placeholder,
                    hintStyle: t.mono(
                      size: 32,
                      color: t.textTertiary,
                      weight: FontWeight.w400,
                    ),
                    border: InputBorder.none,
                    isCollapsed: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  onSubmitted: (_) {
                    if (_parsed != null) widget.onSubmit?.call();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Tooltip(
                  message: 'Connect',
                  child: KeyHint(keys: '↵'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (_errored)
          Text(
            "Couldn't parse — expected user@host:port",
            style: t.caption(color: t.danger),
          )
        else
          _ParsedChipRow(parsed: _parsed, type: widget.type),
      ],
    );
  }
}

class _ParsedChipRow extends StatelessWidget {
  final ParsedHost? parsed;
  final ConnectionType type;
  const _ParsedChipRow({required this.parsed, required this.type});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final items = <({String k, String v, bool isDefault})>[];
    items.add((
      k: 'user',
      v: parsed?.user ?? '—',
      isDefault: parsed?.user == null,
    ));
    items.add((
      k: 'host',
      v: parsed?.host ?? '—',
      isDefault: parsed?.host == null,
    ));
    final port = parsed?.port ?? type.defaultPort;
    final portIsDefault = parsed == null || !parsed!.portExplicit;
    items.add((
      k: 'port',
      v: portIsDefault ? '$port (default)' : '$port',
      isDefault: portIsDefault,
    ));
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final it in items)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: t.surfaceSunken,
              borderRadius: BorderRadius.circular(AppTheme.radiusXs),
              border: Border.all(color: t.borderSubtle, width: 1),
            ),
            child: RichText(
              text: TextSpan(
                style: t.mono(
                  size: 10.5,
                  color: t.textTertiary,
                ),
                children: [
                  TextSpan(
                    text: '${it.k}: ',
                    style: t.mono(size: 10.5, color: t.textTertiary),
                  ),
                  TextSpan(
                    text: it.v,
                    style: t.mono(
                      size: 10.5,
                      weight: FontWeight.w600,
                      color: it.isDefault ? t.textTertiary : t.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// TreeSection — collapsible group header + indented children
// ═══════════════════════════════════════════════════════════════════════════

class TreeSection extends StatefulWidget {
  final String title;
  final int? count;
  final bool expanded;
  final ValueChanged<bool> onToggle;
  final List<Widget> children;
  final double childIndent;

  const TreeSection({
    super.key,
    required this.title,
    this.count,
    required this.expanded,
    required this.onToggle,
    required this.children,
    this.childIndent = 16,
  });

  @override
  State<TreeSection> createState() => _TreeSectionState();
}

class _TreeSectionState extends State<TreeSection> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: () => widget.onToggle(!widget.expanded),
            child: AnimatedContainer(
              duration: AppTheme.motionFast,
              height: 28,
              padding: const EdgeInsets.only(left: 12, right: 10),
              color: _hover ? t.rowHover : Colors.transparent,
              child: Row(
                children: [
                  AnimatedRotation(
                    turns: widget.expanded ? 0 : -0.25,
                    duration: AppTheme.motionBase,
                    curve: AppTheme.motionEase,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 14,
                      color: t.textTertiary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: t.label(
                        size: 11,
                        weight: FontWeight.w600,
                        color: _hover ? t.textPrimary : t.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.count != null)
                    Text(
                      widget.count!.toString(),
                      style: t.mono(size: 10.5, color: t.textTertiary),
                    ),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: AppTheme.motionBase,
          curve: AppTheme.motionEase,
          alignment: Alignment.topCenter,
          child: widget.expanded
              ? Padding(
                  padding: EdgeInsets.only(left: widget.childIndent),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: widget.children,
                  ),
                )
              : const SizedBox(width: double.infinity, height: 0),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ConnListRow — dense 34 px connection row
// ═══════════════════════════════════════════════════════════════════════════

class ConnListRow extends StatefulWidget {
  final Map<String, dynamic> conn;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<String>? onContextAction;
  final StatusKind? overrideStatus;
  final bool isActiveSession;

  const ConnListRow({
    super.key,
    required this.conn,
    required this.selected,
    required this.onTap,
    this.onContextAction,
    this.overrideStatus,
    this.isActiveSession = false,
  });

  @override
  State<ConnListRow> createState() => _ConnListRowState();
}

class _ConnListRowState extends State<ConnListRow> {
  bool _hover = false;

  ConnectionType _typeOf(String s) => ConnectionType.ssh;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final c = widget.conn;
    final type = _typeOf((c['type'] ?? 'ssh').toString());
    final name = (c['name'] ?? '').toString();
    final host = (c['host'] ?? '').toString();
    final port = c['port'] is int ? c['port'] as int : type.defaultPort;
    final username = (c['username'] ?? '').toString();

    // Status dot color
    final Color dotColor = switch (widget.overrideStatus) {
      StatusKind.success => t.success,
      StatusKind.warning => t.warning,
      StatusKind.danger => t.danger,
      StatusKind.info => t.info,
      StatusKind.accent => t.accent,
      StatusKind.neutral => t.textSecondary,
      null => t.textTertiary,
    };

    // Type chip kind
    const StatusKind typeKind = StatusKind.success;

    // Background
    Color bg;
    if (widget.selected) {
      bg = t.accentSubtle;
    } else if (_hover) {
      bg = t.rowHover;
    } else {
      bg = Colors.transparent;
    }

    // Host string
    final String hostPart = port == type.defaultPort ? host : '$host:$port';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onSecondaryTapDown: (details) {
          _showContextMenu(context, details.globalPosition);
        },
        child: AnimatedContainer(
          duration: AppTheme.motionFast,
          curve: AppTheme.motionEase,
          height: 48,
          decoration: BoxDecoration(color: bg),
          child: Stack(
            children: [
              // Selection indicator bar
              AnimatedPositioned(
                duration: AppTheme.motionBase,
                curve: AppTheme.motionEase,
                left: 0,
                top: 10,
                bottom: 10,
                child: AnimatedContainer(
                  duration: AppTheme.motionBase,
                  width: widget.selected ? 2 : 0,
                  decoration: BoxDecoration(
                    color: t.accent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 10, right: 10),
                child: Row(
                  children: [
                    // Icon column: type glyph with status dot overlay
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Center(
                            child: Icon(type.glyph,
                                size: 15, color: t.textSecondary),
                          ),
                          Positioned(
                            right: -1,
                            bottom: -1,
                            child: Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: dotColor,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: bg == Colors.transparent
                                      ? t.sidebarBackground
                                      : bg,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    // Name + host stacked (two-line) — takes all remaining
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name.isEmpty ? host : name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.label(
                              size: 13,
                              weight: FontWeight.w500,
                              color: t.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          RichText(
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            text: TextSpan(
                              style: t.mono(
                                  size: 11, color: t.textTertiary),
                              children: [
                                if (username.isNotEmpty)
                                  TextSpan(text: '$username@'),
                                TextSpan(text: hostPart),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    // Trailing: type chip (always visible) + hover chevron
                    StatusPill.compact(
                      label: type.labelUpper,
                      kind: typeKind,
                    ),
                    AnimatedContainer(
                      duration: AppTheme.motionFast,
                      width: (_hover || widget.selected) ? 18 : 0,
                      alignment: Alignment.centerRight,
                      child: (_hover || widget.selected)
                          ? Icon(
                              Icons.chevron_right_rounded,
                              size: 14,
                              color: t.textTertiary,
                            )
                          : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showContextMenu(BuildContext context, Offset position) async {
    final t = AppTheme.of(context);
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final result = await showMenu<String>(
      context: context,
      color: t.surfaceElevated,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        overlay.size.width - position.dx,
        overlay.size.height - position.dy,
      ),
      items: [
        const PopupMenuItem(value: 'connect', child: Text('Connect')),
        const PopupMenuItem(value: 'edit', child: Text('Edit…')),
        const PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
        const PopupMenuItem(value: 'copy', child: Text('Copy host')),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'delete',
          child: Text('Delete', style: TextStyle(color: Color(0xFFFF6E6E))),
        ),
      ],
    );
    if (result != null) {
      widget.onContextAction?.call(result);
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// RecentCard — 180 × 84 recent-connection card
// ═══════════════════════════════════════════════════════════════════════════

class RecentCard extends StatefulWidget {
  final Map<String, dynamic> conn;
  final String timeAgo;
  final VoidCallback onTap;
  const RecentCard({
    super.key,
    required this.conn,
    required this.timeAgo,
    required this.onTap,
  });

  @override
  State<RecentCard> createState() => _RecentCardState();
}

class _RecentCardState extends State<RecentCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final c = widget.conn;
    final typeStr = (c['type'] ?? 'ssh').toString();
    const type = ConnectionType.ssh;
    const kind = StatusKind.success;
    final name = (c['name'] ?? '').toString();
    final host = (c['host'] ?? '').toString();
    final port = c['port'] is int ? c['port'] as int : type.defaultPort;
    final hostPart = port == type.defaultPort ? host : '$host:$port';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppTheme.motionFast,
          curve: AppTheme.motionEase,
          width: 200,
          height: 88, // VISUAL_DIRECTIVE §6.3 — fixed height, no reflow
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: t.surface,
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
            border: Border.all(
              color: _hover ? t.borderStrong : t.border,
              width: 1,
            ),
            // No shadow, no y-translate — hover is border-color only.
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: t.textTertiary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.label(size: 13, weight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                hostPart,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.mono(size: 11, color: t.textSecondary),
              ),
              const Spacer(),
              Row(
                children: [
                  StatusPill.compact(label: type.labelUpper, kind: kind),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '· ${widget.timeAgo}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.mono(size: 11, color: t.textTertiary),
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
}

// ═══════════════════════════════════════════════════════════════════════════
// AvatarChip — 22 × 22 circle with initial
// ═══════════════════════════════════════════════════════════════════════════

class AvatarChip extends StatelessWidget {
  final String email;
  final double size;
  const AvatarChip({super.key, required this.email, this.size = 22});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final initial = email.isEmpty ? '?' : email.substring(0, 1).toUpperCase();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: t.accent,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: t.body(
          size: size * 0.5,
          weight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// CommandBar — top 48 px shell bar
// ═══════════════════════════════════════════════════════════════════════════

class CommandBar extends StatelessWidget {
  final VoidCallback onSearchOpen;
  final VoidCallback onThemeToggle;
  final bool isDark;

  const CommandBar({
    super.key,
    required this.onSearchOpen,
    required this.onThemeToggle,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final isMac = Platform.isMacOS;
    final shortcut = isMac ? '⌘K' : 'Ctrl+K';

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
          color: t.background,
          border: Border(bottom: BorderSide(color: t.border, width: 1)),
        ),
        child: Row(
          children: [
            if (isMac) ...[
              // macOS: leave space for traffic lights, then search, then brand on right
              const SizedBox(width: 78),
              Expanded(
                child: Center(
                  child: _FauxSearchInput(
                    onTap: onSearchOpen,
                    shortcut: shortcut,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _CommandBarIconBtn(
                icon: isDark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
                tooltip: 'Toggle theme',
                onTap: onThemeToggle,
              ),
              const SizedBox(width: 8),
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: t.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                  border: Border.all(color: t.border),
                ),
                alignment: Alignment.center,
                child: Text(
                  '>_',
                  style: t.mono(
                    size: 10,
                    weight: FontWeight.w700,
                    color: t.accent,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'tiprow',
                style: t.display(size: 13, weight: FontWeight.w700),
              ),
              const SizedBox(width: 6),
              const StatusPill(label: 'PERSONAL', kind: StatusKind.accent),
              const SizedBox(width: 12),
            ] else ...[
              // Windows/Linux: brand on left, search center, window controls right
              const SizedBox(width: 16),
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: t.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                  border: Border.all(color: t.border),
                ),
                alignment: Alignment.center,
                child: Text(
                  '>_',
                  style: t.mono(
                    size: 10,
                    weight: FontWeight.w700,
                    color: t.accent,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'tiprow',
                style: t.display(size: 13, weight: FontWeight.w700),
              ),
              const SizedBox(width: 6),
              const StatusPill(label: 'PERSONAL', kind: StatusKind.accent),
              const SizedBox(width: 20),
              Expanded(
                child: Center(
                  child: _FauxSearchInput(
                    onTap: onSearchOpen,
                    shortcut: shortcut,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _CommandBarIconBtn(
                icon: isDark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
                tooltip: 'Toggle theme',
                onTap: onThemeToggle,
              ),
              const SizedBox(width: 4),
              _CmdWinBtn(
                icon: Icons.remove_rounded,
                onTap: () => windowManager.minimize(),
              ),
              _CmdWinBtn(
                icon: Icons.crop_square_rounded,
                onTap: () async {
                  if (await windowManager.isMaximized()) {
                    windowManager.unmaximize();
                  } else {
                    windowManager.maximize();
                  }
                },
              ),
              _CmdWinBtn(
                icon: Icons.close_rounded,
                danger: true,
                onTap: () => windowManager.close(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FauxSearchInput extends StatefulWidget {
  final VoidCallback onTap;
  final String shortcut;
  const _FauxSearchInput({required this.onTap, required this.shortcut});

  @override
  State<_FauxSearchInput> createState() => _FauxSearchInputState();
}

class _FauxSearchInputState extends State<_FauxSearchInput> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Responsive: clamp 240–560, else take half the Expanded slot.
        final slot = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 560.0;
        final width = slot.clamp(240.0, 560.0);
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: AppTheme.motionFast,
              width: width,
              height: 32,
              padding: const EdgeInsets.only(left: 10, right: 8),
              decoration: BoxDecoration(
                color: t.surface,
                borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                border: Border.all(
                  color: _hover ? t.borderStrong : t.border,
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 14, color: t.textTertiary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Command palette',
                      style: t.body(size: 13, color: t.textTertiary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  KeyHint(keys: widget.shortcut),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CommandBarIconBtn extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  const _CommandBarIconBtn({
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  @override
  State<_CommandBarIconBtn> createState() => _CommandBarIconBtnState();
}

class _CommandBarIconBtnState extends State<_CommandBarIconBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final child = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppTheme.motionFast,
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: _hover ? t.surfaceElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(AppTheme.radiusSm),
          ),
          alignment: Alignment.center,
          child: Icon(widget.icon, size: 14, color: t.textSecondary),
        ),
      ),
    );
    if (widget.tooltip != null) {
      return Tooltip(message: widget.tooltip!, child: child);
    }
    return child;
  }
}

class _CmdWinBtn extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
  const _CmdWinBtn({
    required this.icon,
    required this.onTap,
    this.danger = false,
  });

  @override
  State<_CmdWinBtn> createState() => _CmdWinBtnState();
}

class _CmdWinBtnState extends State<_CmdWinBtn> {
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
        child: Container(
          width: 44,
          height: 48,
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

// ═══════════════════════════════════════════════════════════════════════════
// StatusBar — bottom 26 px info strip
// ═══════════════════════════════════════════════════════════════════════════

class StatusBar extends StatelessWidget {
  final int hostCount;
  final int activeCount;
  final int keyCount;
  final int groupCount;
  final String navContextLabel;
  final String version;
  final VoidCallback? onThemeToggle;
  final bool isDark;

  const StatusBar({
    super.key,
    required this.hostCount,
    required this.activeCount,
    required this.keyCount,
    required this.groupCount,
    required this.navContextLabel,
    required this.version,
    this.onThemeToggle,
    this.isDark = true,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final mono10 = t.mono(size: 10.5, color: t.textTertiary);
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: t.background,
        border: Border(top: BorderSide(color: t.border, width: 1)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: t.success,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Text('$hostCount hosts', style: mono10),
                Text(' · ', style: mono10),
                RichText(
                  text: TextSpan(
                    style: mono10,
                    children: [
                      TextSpan(
                        text: '$activeCount',
                        style: activeCount > 0
                            ? t.mono(
                                size: 10.5,
                                color: t.success,
                                weight: FontWeight.w600,
                              )
                            : mono10,
                      ),
                      const TextSpan(text: ' active'),
                    ],
                  ),
                ),
                Text(' · ', style: mono10),
                Text('$keyCount keys', style: mono10),
                Text(' · ', style: mono10),
                Text('$groupCount groups', style: mono10),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: Text(
                navContextLabel,
                style: mono10,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text('v$version', style: mono10),
                const SizedBox(width: 10),
                if (onThemeToggle != null)
                  _StatusMicroBtn(
                    icon: isDark
                        ? Icons.dark_mode_outlined
                        : Icons.light_mode_outlined,
                    tooltip: 'Toggle theme',
                    onTap: onThemeToggle!,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusMicroBtn extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _StatusMicroBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  State<_StatusMicroBtn> createState() => _StatusMicroBtnState();
}

class _StatusMicroBtnState extends State<_StatusMicroBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover ? t.surfaceElevated : Colors.transparent,
              borderRadius: BorderRadius.circular(AppTheme.radiusXs),
            ),
            child: Icon(widget.icon, size: 12, color: t.textTertiary),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// QuickConnectHero — the hero card in MainPane (§5.1)
// ═══════════════════════════════════════════════════════════════════════════

class QuickConnectHero extends StatefulWidget {
  final ValueChanged<Map<String, dynamic>> onConnect;
  final void Function(Map<String, dynamic>)? onSaveAs;
  final List<Map<String, dynamic>> sshKeys;

  const QuickConnectHero({
    super.key,
    required this.onConnect,
    this.onSaveAs,
    this.sshKeys = const [],
  });

  @override
  State<QuickConnectHero> createState() => _QuickConnectHeroState();
}

class _QuickConnectHeroState extends State<QuickConnectHero> {
  ConnectionType _type = ConnectionType.ssh;
  final TextEditingController _hostCtrl = TextEditingController();
  ParsedHost? _parsed;
  bool _advancedOpen = false;
  String _authMode = 'password'; // password | sshkey | agent
  final TextEditingController _passwordCtrl = TextEditingController();
  int? _selectedKeyId;
  bool _connecting = false;

  @override
  void dispose() {
    _hostCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  void _connect() {
    if (_parsed == null || _connecting) return;
    setState(() => _connecting = true);
    final extraConfig = <String, dynamic>{
      'auth_mode': _authMode,
      if (_authMode == 'sshkey' && _selectedKeyId != null)
        'ssh_key_id': _selectedKeyId,
    };
    widget.onConnect({
      'name': _parsed!.host,
      'type': _type.dbTypeName,
      'host': _parsed!.host,
      'port': _parsed!.port,
      'username': _parsed!.user ?? '',
      'password': _passwordCtrl.text,
      'extra_config': jsonEncode(extraConfig),
    });
    // Let the host screen flip out of "home" mode; no need to reset state.
    Future.delayed(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _connecting = false);
    });
  }

  void _saveAs() {
    if (_parsed == null) return;
    widget.onSaveAs?.call({
      'name': _parsed!.host,
      'type': _type.dbTypeName,
      'host': _parsed!.host,
      'port': _parsed!.port,
      'username': _parsed!.user ?? '',
    });
  }

  void _reparse() {
    final p = parseHostString(_hostCtrl.text, _type);
    if (mounted) setState(() => _parsed = p);
  }

  @override
  void initState() {
    super.initState();
    _hostCtrl.addListener(_reparse);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final canConnect = _parsed != null && !_connecting;
    final placeholder = _type.placeholder;

    return Container(
      decoration: BoxDecoration(
        color: t.surfaceElevated,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: t.border, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── qc-head ─────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 0),
            child: Row(
              children: [
                Icon(Icons.bolt_rounded, size: 12, color: t.accent),
                const SizedBox(width: 6),
                Text('快速連線',
                    style: t.label(size: 12, weight: FontWeight.w600)),
                const Spacer(),
                Text('One-line · ⌘↵ to connect',
                    style: t.label(size: 11, color: t.textTertiary)),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // ── Type seg + Advanced ──────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                for (final ct in ConnectionType.values) ...[
                  if (ct != ConnectionType.values.first) const SizedBox(width: 4),
                  _TypePill(
                    label: ct.labelUpper,
                    active: _type == ct,
                    onTap: () => setState(() {
                      _type = ct;
                      if (ct != ConnectionType.ssh) _advancedOpen = false;
                      _reparse();
                    }),
                  ),
                ],
                const Spacer(),
                if (_type == ConnectionType.ssh)
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => setState(() => _advancedOpen = !_advancedOpen),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedRotation(
                            turns: _advancedOpen ? 0.25 : 0,
                            duration: AppTheme.motionBase,
                            curve: AppTheme.motionEase,
                            child: Icon(Icons.chevron_right_rounded,
                                size: 11, color: t.textTertiary),
                          ),
                          const SizedBox(width: 3),
                          Text('Advanced',
                              style: t.label(size: 11, color: t.textTertiary)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // ── Advanced body ────────────────────────────────────────
          AnimatedSize(
            duration: AppTheme.motionBase,
            curve: AppTheme.motionEase,
            alignment: Alignment.topCenter,
            child: _advancedOpen && _type == ConnectionType.ssh
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                    child: _AdvancedBody(
                      authMode: _authMode,
                      onAuthModeChange: (m) => setState(() => _authMode = m),
                      passwordCtrl: _passwordCtrl,
                      sshKeys: widget.sshKeys,
                      selectedKeyId: _selectedKeyId,
                      onKeyChange: (id) => setState(() => _selectedKeyId = id),
                    ),
                  )
                : const SizedBox(width: double.infinity, height: 0),
          ),

          const SizedBox(height: 8),

          // ── qc-row: input + Save as + Connect ───────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Compact mono input
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: TextField(
                      controller: _hostCtrl,
                      style: t.mono(size: 12),
                      onSubmitted: (_) => _connect(),
                      decoration: InputDecoration(
                        hintText: placeholder,
                        hintStyle: t.mono(size: 12, color: t.textTertiary),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        filled: true,
                        fillColor: t.surfaceSunken,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide(color: t.border, width: 1),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide(color: t.border, width: 1),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide(color: t.accent, width: 1.4),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AppButton.ghost(
                  label: 'Save as…',
                  icon: Icons.bookmark_border_rounded,
                  size: AppButtonSize.sm,
                  onPressed: canConnect ? _saveAs : null,
                ),
                const SizedBox(width: 6),
                AppButton.primary(
                  label: 'Connect',
                  icon: Icons.arrow_forward_rounded,
                  size: AppButtonSize.sm,
                  loading: _connecting,
                  onPressed: canConnect ? _connect : null,
                ),
              ],
            ),
          ),

          if (_connecting) const _IndeterminateBar(),
        ],
      ),
    );
  }
}

class _TypePill extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _TypePill({required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: active ? t.accent.withValues(alpha: 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: active ? t.accent.withValues(alpha: 0.5) : t.border,
              width: 1,
            ),
          ),
          child: Text(
            label,
            style: t.label(
              size: 11,
              weight: FontWeight.w600,
              color: active ? t.accent : t.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _AdvancedBody extends StatelessWidget {
  final String authMode;
  final ValueChanged<String> onAuthModeChange;
  final TextEditingController passwordCtrl;
  final List<Map<String, dynamic>> sshKeys;
  final int? selectedKeyId;
  final ValueChanged<int?> onKeyChange;

  const _AdvancedBody({
    required this.authMode,
    required this.onAuthModeChange,
    required this.passwordCtrl,
    required this.sshKeys,
    required this.selectedKeyId,
    required this.onKeyChange,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 280,
          child: Segmented<String>(
            options: const ['password', 'sshkey', 'agent'],
            labels: const ['Password', 'Key', 'Agent'],
            value: authMode,
            onChange: onAuthModeChange,
            size: AppButtonSize.sm,
          ),
        ),
        const SizedBox(height: 12),
        if (authMode == 'password')
          AppTextField(
            controller: passwordCtrl,
            hint: '••••••••',
            obscure: true,
            mono: true,
          )
        else if (authMode == 'sshkey') ...[
          if (sshKeys.isEmpty)
            Text(
              'No SSH keys found — import one in the Keys section first.',
              style: t.caption(color: t.warning),
            )
          else
            DropdownButtonFormField<int?>(
              // ignore: deprecated_member_use
              value: selectedKeyId,
              isExpanded: true,
              dropdownColor: t.surfaceElevated,
              style: t.body(size: 13, color: t.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: t.surface,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  borderSide: BorderSide(color: t.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  borderSide: BorderSide(color: t.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  borderSide: BorderSide(color: t.accent, width: 1.4),
                ),
              ),
              items: [
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text('Use default'),
                ),
                ...sshKeys.map((k) => DropdownMenuItem<int?>(
                      value: k['id'] as int?,
                      child: Text(k['name']?.toString() ?? '—'),
                    )),
              ],
              onChanged: onKeyChange,
            ),
        ] else
          Text(
            'Uses local ssh-agent.',
            style: t.caption(color: t.textTertiary),
          ),
      ],
    );
  }
}

class _IndeterminateBar extends StatefulWidget {
  const _IndeterminateBar();
  @override
  State<_IndeterminateBar> createState() => _IndeterminateBarState();
}

class _IndeterminateBarState extends State<_IndeterminateBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return SizedBox(
      height: 2,
      width: double.infinity,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          return LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final barW = w * 0.3;
              final pos = (_ctrl.value * (w + barW)) - barW;
              return Stack(
                children: [
                  Container(color: t.borderSubtle),
                  Positioned(
                    left: pos,
                    top: 0,
                    bottom: 0,
                    width: barW,
                    child: Container(color: t.accent),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// CommandPaletteDialog — opens from ⌘K
// ═══════════════════════════════════════════════════════════════════════════

class CommandPaletteDialog extends StatefulWidget {
  final List<Map<String, dynamic>> connections;
  final ValueChanged<Map<String, dynamic>> onPickConnection;

  const CommandPaletteDialog({
    super.key,
    required this.connections,
    required this.onPickConnection,
  });

  @override
  State<CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<CommandPaletteDialog> {
  final TextEditingController _ctrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final q = _query.toLowerCase();
    final filtered = q.isEmpty
        ? widget.connections
        : widget.connections.where((c) {
            final name = (c['name'] ?? '').toString().toLowerCase();
            final host = (c['host'] ?? '').toString().toLowerCase();
            return name.contains(q) || host.contains(q);
          }).toList();

    return AppDialog(
      title: 'Command palette',
      subtitle: 'Jump to a connection or run a command.',
      maxWidth: 560,
      child: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppTextField(
              controller: _ctrl,
              autofocus: true,
              prefixIcon: Icons.search_rounded,
              hint: 'Search connections, run commands…',
              onChanged: (v) => setState(() => _query = v),
              onSubmitted: (_) {
                if (filtered.isNotEmpty) {
                  Navigator.of(context).pop();
                  widget.onPickConnection(filtered.first);
                }
              },
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: filtered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: Text(
                          'No matches',
                          style: t.body(size: 12, color: t.textTertiary),
                        ),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => Divider(
                        color: t.borderSubtle,
                        height: 1,
                      ),
                      itemBuilder: (context, i) {
                        final c = filtered[i];
                        return ConnListRow(
                          conn: c,
                          selected: false,
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onPickConnection(c);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
