import 'package:flutter/material.dart';
import '../../config/theme.dart';
import '../../l10n/strings.dart';
import 'app_ui.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ConnectionCard
//
// Auto-height card matching the HTML reference design:
//   [14] padding all sides
//   cc-head: type badge + timestamp (space-between)
//   [6]  gap
//   cc-name: connection name (13.5 px, semibold)
//   [3]  gap
//   cc-host: host string (JetBrains Mono 11.5 px, text-secondary)
//   [8]  gap
//   cc-foot: dns icon + type label | right: latency dot+ms (idle) / SFTP+Edit (hover)
//
// Whole card is the click target (= connect).
// SFTP and Edit icons fade in on hover, replacing the latency indicator.
// Hover produces a subtle −1 px translateY lift.
// ═══════════════════════════════════════════════════════════════════════════

class ConnectionCard extends StatefulWidget {
  final Map<String, dynamic> conn;
  final String timeAgo;
  /// Optional latency in ms — shows colored dot when not null.
  final int? latency;
  final VoidCallback onConnect;
  final VoidCallback onEdit;
  /// Null for non-SSH connections — hides the SFTP button.
  final VoidCallback? onSftp;

  const ConnectionCard({
    super.key,
    required this.conn,
    required this.timeAgo,
    this.latency,
    required this.onConnect,
    required this.onEdit,
    this.onSftp,
  });

  @override
  State<ConnectionCard> createState() => _ConnectionCardState();
}

class _ConnectionCardState extends State<ConnectionCard>
    with SingleTickerProviderStateMixin {
  bool _hover = false;
  late final AnimationController _ctrl;
  late final Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
    );
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onEnter(_) {
    setState(() => _hover = true);
    _ctrl.forward();
  }

  void _onExit(_) {
    setState(() => _hover = false);
    _ctrl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final conn = widget.conn;
    final type = (conn['type'] ?? 'ssh').toString();
    final name = (conn['name'] ?? conn['host'] ?? '').toString();
    final host = (conn['host'] ?? '').toString();
    final user = (conn['username'] ?? '').toString();
    final port = conn['port']?.toString() ?? '22';
    final address = user.isNotEmpty ? '$user@$host:$port' : '$host:$port';

    final (typeLabel, typeColor) = _typeInfo(type);
    final isSsh = type == 'ssh';
    final footerLabel = type == 'ssh' ? 'Shell' : typeLabel;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: _onEnter,
      onExit: _onExit,
      child: GestureDetector(
        onTap: widget.onConnect,
        child: AnimatedBuilder(
          animation: _anim,
          builder: (context, _) {
            return Transform.translate(
              offset: Offset(0, -1.0 * _anim.value),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: Color.lerp(t.surfaceElevated, t.rowHover, _anim.value),
                  borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                  border: Border.all(
                    color: Color.lerp(t.border, t.borderStrong, _anim.value)!,
                    width: 1,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── cc-head: type badge + timestamp ─────────────────
                    Row(
                      children: [
                        _TypeBadge(label: typeLabel, color: typeColor),
                        const Spacer(),
                        Text(
                          widget.timeAgo,
                          style: t.caption(size: 10, color: t.textTertiary),
                        ),
                      ],
                    ),

                    const SizedBox(height: 4),

                    // ── cc-name ──────────────────────────────────────────
                    Text(
                      name,
                      style: t.body(
                        size: 13,
                        weight: FontWeight.w600,
                        color: t.textPrimary,
                      ).copyWith(height: 1.2),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),

                    const SizedBox(height: 2),

                    // ── cc-host ──────────────────────────────────────────
                    Text(
                      address,
                      style: t.mono(size: 11, color: t.textSecondary).copyWith(height: 1.2),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),

                    const SizedBox(height: 6),

                    // ── cc-foot ──────────────────────────────────────────
                    Row(
                      children: [
                        Icon(Icons.dns_outlined, size: 10, color: t.textTertiary),
                        const SizedBox(width: 4),
                        Text(
                          footerLabel,
                          style: t.label(
                            size: 10,
                            color: t.textTertiary,
                            weight: FontWeight.w500,
                          ).copyWith(height: 1.0),
                        ),
                        const Spacer(),
                        // Right side: idle = latency dot, hover = SFTP + Edit icons
                        SizedBox(
                          height: 16,
                          child: Stack(
                            alignment: Alignment.centerRight,
                            children: [
                              // Latency indicator (fades out on hover)
                              if (widget.latency != null)
                                Opacity(
                                  opacity: 1.0 - _anim.value,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: _latencyColor(widget.latency!),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '${widget.latency}ms',
                                        style: t.mono(
                                          size: 10,
                                          color: t.textTertiary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              // SFTP + Edit icons (fade in on hover)
                              Opacity(
                                opacity: _anim.value,
                                child: IgnorePointer(
                                  ignoring: !_hover,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (isSsh && widget.onSftp != null) ...[
                                        _HoverIcon(
                                          icon: Icons.folder_open_rounded,
                                          color: const Color(0xFF64D2FF),
                                          tooltip: 'SFTP',
                                          onTap: widget.onSftp!,
                                        ),
                                        const SizedBox(width: 4),
                                      ],
                                      _HoverIcon(
                                        icon: Icons.edit_outlined,
                                        color: const Color(0xFFAEAEB2),
                                        tooltip: '編輯',
                                        onTap: widget.onEdit,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // Exact colors from HTML CSS (.chip.ssh/mysql/postgres/sqlite)
  static (String, Color) _typeInfo(String type) {
    return switch (type) {
      'ssh'          => ('SSH',    const Color(0xFF34D158)),
      'sql_mysql'    => ('MySQL',  const Color(0xFF5AC8FA)),
      'sql_postgres' => ('PgSQL',  const Color(0xFFBF5AF2)),
      'sql_sqlite'   => ('SQLite', const Color(0xFFFFB340)),
      _              => (type.toUpperCase(), const Color(0xFF8E8E93)),
    };
  }

  static Color _latencyColor(int ms) {
    if (ms < 30) return const Color(0xFF30D158);
    if (ms < 80) return const Color(0xFFFFB340);
    return const Color(0xFFFF6961);
  }
}

// ─── Type badge pill ────────────────────────────────────────────────────────

class _TypeBadge extends StatelessWidget {
  final String label;
  final Color color;

  const _TypeBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(AppTheme.radiusXs),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: color,
          letterSpacing: 0.02,
          height: 1.2,
        ),
      ),
    );
  }
}

// ─── Hover icon button (SFTP, Edit) ─────────────────────────────────────────

class _HoverIcon extends StatefulWidget {
  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  const _HoverIcon({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
  });

  @override
  State<_HoverIcon> createState() => _HoverIconState();
}

class _HoverIconState extends State<_HoverIcon> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: _hover
                  ? widget.color.withValues(alpha: 0.15)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(widget.icon, size: 12, color: widget.color),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ConnectionListPage
//
// Full page layout with type filter chips:
//   • 24 px horizontal padding, 20 px top padding
//   • Header row: title + subtitle | "新增連線" capsule button
//   • 16 px gap
//   • QuickConnectCard
//   • 20 px gap
//   • Filter row: "最近連線" + 全部/SSH/MySQL/Postgres + count
//   • 8 px gap
//   • Auto-height card grid (repeat(auto-fill, minmax(260px, 1fr)))
// ═══════════════════════════════════════════════════════════════════════════

class ConnectionListPage extends StatefulWidget {
  final List<Map<String, dynamic>> connections;
  final int keyCount;
  final String Function(dynamic) timeAgo;
  final void Function(Map<String, dynamic>) onConnect;
  final void Function(Map<String, dynamic>) onEdit;
  final void Function(Map<String, dynamic>)? onSftp;
  final VoidCallback onAddConnection;
  final Widget quickConnectBody;
  final Widget? emptyState;

  const ConnectionListPage({
    super.key,
    required this.connections,
    required this.keyCount,
    required this.timeAgo,
    required this.onConnect,
    required this.onEdit,
    this.onSftp,
    required this.onAddConnection,
    required this.quickConnectBody,
    this.emptyState,
  });

  @override
  State<ConnectionListPage> createState() => _ConnectionListPageState();
}

class _ConnectionListPageState extends State<ConnectionListPage> {
  String _filterType = 'all';

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);

    final sorted = [...widget.connections]
      ..sort((a, b) {
        final au = (a['updated_at'] ?? a['created_at'] ?? '').toString();
        final bu = (b['updated_at'] ?? b['created_at'] ?? '').toString();
        return bu.compareTo(au);
      });

    final visible = sorted.where((c) {
      final tp = (c['type'] ?? 'ssh').toString();
      if (_filterType == 'ssh') return tp == 'ssh';
      if (_filterType == 'mysql') return tp == 'sql_mysql';
      if (_filterType == 'postgres') return tp == 'sql_postgres';
      return tp == 'ssh' || tp.startsWith('sql_');
    }).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Page header ──────────────────────────────────────────────────
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n(context, 'dashboard.title'),
                      style: t.heading(size: 19, weight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.connections.isEmpty
                          ? l10n(context, 'dashboard.subtitle.empty')
                          : l10n(context, 'dashboard.subtitle')
                              .replaceAll('{count}', '${widget.connections.length}')
                              .replaceAll('{keys}', '${widget.keyCount}'),
                      style: t.body(size: 12, color: t.textSecondary),
                    ),
                  ],
                ),
              ),
              AppButton.primary(
                label: l10n(context, 'dashboard.add'),
                icon: Icons.add_rounded,
                size: AppButtonSize.sm,
                onPressed: widget.onAddConnection,
              ),
            ],
          ),

          const SizedBox(height: 16),

          // ── Quick connect card ───────────────────────────────────────────
          _QuickConnectCard(child: widget.quickConnectBody),

          // ── Connection grid or empty state ───────────────────────────────
          if (widget.connections.isEmpty) ...[
            const SizedBox(height: 40),
            Center(
              child: widget.emptyState ??
                  _DefaultEmptyState(onAdd: widget.onAddConnection),
            ),
          ] else ...[
            const SizedBox(height: 20),

            // Filter row
            Row(
              children: [
                Text(
                  l10n(context, 'dashboard.recent'),
                  style: t.label(
                    size: 11,
                    weight: FontWeight.w600,
                    color: t.textTertiary,
                  ),
                ),
                const SizedBox(width: 12),
                _FilterChips(
                  selected: _filterType,
                  onSelect: (v) => setState(() => _filterType = v),
                ),
                const Spacer(),
                Text(
                  l10n(context, 'dashboard.count').replaceAll('{n}', '${visible.length}'),
                  style: t.body(size: 11, color: t.textTertiary),
                ),
              ],
            ),

            const SizedBox(height: 8),

            // Responsive card grid — auto-height (no SizedBox height constraint)
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth > 860
                    ? 4
                    : constraints.maxWidth > 560
                        ? 3
                        : constraints.maxWidth > 340
                            ? 2
                            : 1;
                const gutter = 10.0;
                final cardW =
                    (constraints.maxWidth - gutter * (cols - 1)) / cols;

                return Wrap(
                  spacing: gutter,
                  runSpacing: gutter,
                  children: visible
                      .map((c) => SizedBox(
                            width: cardW,
                            child: ConnectionCard(
                              conn: c,
                              latency: c['latency'] as int?,
                              timeAgo: widget.timeAgo(
                                  c['updated_at'] ?? c['created_at']),
                              onConnect: () => widget.onConnect(c),
                              onEdit: () => widget.onEdit(c),
                              onSftp: (c['type'] == 'ssh' &&
                                      widget.onSftp != null)
                                  ? () => widget.onSftp!(c)
                                  : null,
                            ),
                          ))
                      .toList(),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Filter chips segmented control ─────────────────────────────────────────

class _FilterChips extends StatelessWidget {
  final String selected;
  final void Function(String) onSelect;

  static const _filterKeys = ['all', 'ssh', 'mysql', 'postgres'];
  static const _filterStaticLabels = ['', 'SSH', 'MySQL', 'Postgres'];

  const _FilterChips({required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final allLabel = l10n(context, 'dashboard.filter.all');
    final labels = [allLabel, ..._filterStaticLabels.skip(1)];
    return Container(
      height: 24,
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(_filterKeys.length, (i) {
          final key = _filterKeys[i];
          final label = labels[i];
          final active = selected == key;
          return MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => onSelect(key),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding: const EdgeInsets.symmetric(horizontal: 9),
                height: 24,
                decoration: BoxDecoration(
                  color: active
                      ? t.accent.withValues(alpha: 0.15)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(7),
                ),
                alignment: Alignment.center,
                child: Text(
                  label,
                  style: t.label(
                    size: 11,
                    weight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active ? t.accent : t.textSecondary,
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

// ─── Add connection button ─────────────────────────────────────────────────

class _AddConnectionButton extends StatefulWidget {
  final String label;
  final VoidCallback onTap;

  const _AddConnectionButton({required this.label, required this.onTap});

  @override
  State<_AddConnectionButton> createState() => _AddConnectionButtonState();
}

class _AddConnectionButtonState extends State<_AddConnectionButton> {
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
          duration: const Duration(milliseconds: 110),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: _hover ? t.accentHover : t.accent,
            borderRadius: BorderRadius.circular(99),
            boxShadow: _hover
                ? [
                    BoxShadow(
                      color: t.accent.withValues(alpha: 0.30),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    )
                  ]
                : [],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.add_rounded, size: 13, color: Colors.white),
              const SizedBox(width: 5),
              Text(
                widget.label,
                style: t.label(
                  size: 12,
                  weight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Quick connect card wrapper ─────────────────────────────────────────────

class _QuickConnectCard extends StatelessWidget {
  final Widget child;
  const _QuickConnectCard({required this.child});
  @override
  Widget build(BuildContext context) => child;
}

// ─── Default empty state ─────────────────────────────────────────────────────

class _DefaultEmptyState extends StatelessWidget {
  final VoidCallback onAdd;

  const _DefaultEmptyState({required this.onAdd});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Column(
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: t.surfaceElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: t.border),
          ),
          child: Icon(Icons.dns_outlined, size: 26, color: t.textTertiary),
        ),
        const SizedBox(height: 16),
        Text(
          l10n(context, 'dashboard.empty.title'),
          style: t.subheading(size: 14, color: t.textSecondary),
        ),
        const SizedBox(height: 4),
        Text(
          l10n(context, 'dashboard.empty.subtitle'),
          style: t.body(size: 12, color: t.textTertiary),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// SftpPanel
//
// 320 px right-side drawer. Not a drawer widget — rendered inline as a
// sibling to the main content inside a Row. The caller controls visibility
// with a bool flag.
// ═══════════════════════════════════════════════════════════════════════════

class SftpPanel extends StatelessWidget {
  final String connName;
  final String? hostInfo;
  final String currentPath;
  final List<Map<String, dynamic>> files;
  final bool loading;
  final String? error;
  final String? selectedPath;
  final String localDownloadPath;

  final VoidCallback onClose;
  final VoidCallback onUpload;
  final void Function(String path) onNavigate;
  final VoidCallback onNavigateUp;
  final VoidCallback onRefresh;
  final void Function(String path) onPathSubmit;
  final void Function(Map<String, dynamic> file) onFileTap;
  final VoidCallback? onDownloadSelected;
  final void Function(Map<String, dynamic> file)? onDownloadFile;

  final TextEditingController pathController;

  const SftpPanel({
    super.key,
    required this.connName,
    this.hostInfo,
    required this.currentPath,
    required this.files,
    required this.loading,
    this.error,
    this.selectedPath,
    required this.localDownloadPath,
    required this.onClose,
    required this.onUpload,
    required this.onNavigate,
    required this.onNavigateUp,
    required this.onRefresh,
    required this.onPathSubmit,
    required this.onFileTap,
    this.onDownloadSelected,
    this.onDownloadFile,
    required this.pathController,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);

    return Container(
      decoration: BoxDecoration(
        color: t.surfaceElevated,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 24,
            offset: const Offset(-4, 0),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PanelHeader(connName: connName, hostInfo: hostInfo, onUpload: onUpload, onClose: onClose),
          Container(height: 1, color: t.border),
          _PathBar(
            currentPath: currentPath,
            controller: pathController,
            onUp: onNavigateUp,
            onRefresh: onRefresh,
            onSubmit: onPathSubmit,
          ),
          Container(height: 1, color: t.borderSubtle),
          Expanded(child: _buildBody(context, t)),
          Container(height: 1, color: t.borderSubtle),
          _PanelFooter(
            localPath: localDownloadPath,
            selectedPath: selectedPath,
            onDownload: onDownloadSelected,
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, AppTheme t) {
    if (loading) {
      return Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 1.6, color: t.accent),
        ),
      );
    }
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(error!, style: t.body(size: 11, color: t.danger),
              textAlign: TextAlign.center),
        ),
      );
    }
    if (files.isEmpty) {
      return Center(
        child: Text('空目錄', style: t.body(size: 12, color: t.textTertiary)),
      );
    }
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: files.length,
      itemBuilder: (context, i) {
        final f = files[i];
        final isDir = f['isDir'] as bool;
        final isSelected = selectedPath == f['path'];
        return _FileRow(
          file: f,
          isDir: isDir,
          isSelected: isSelected,
          onTap: () => onFileTap(f),
          onDownload: onDownloadFile != null ? () => onDownloadFile!(f) : null,
        );
      },
    );
  }
}

// ─── Panel header ────────────────────────────────────────────────────────────

class _PanelHeader extends StatelessWidget {
  final String connName;
  final String? hostInfo;
  final VoidCallback onUpload;
  final VoidCallback onClose;

  const _PanelHeader({
    required this.connName,
    this.hostInfo,
    required this.onUpload,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return SizedBox(
      height: hostInfo != null ? 54 : 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Icon(Icons.folder_rounded, size: 15, color: t.info),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(connName.isEmpty ? 'SFTP' : connName,
                      style: t.label(size: 12, weight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis),
                  if (hostInfo != null) ...[
                    const SizedBox(height: 2),
                    Text(hostInfo!,
                        style: t.label(size: 10, color: t.textSecondary),
                        overflow: TextOverflow.ellipsis),
                  ],
                ],
              ),
            ),
            _PanelIconBtn(icon: Icons.upload_rounded, tooltip: '上傳檔案', onTap: onUpload),
            const SizedBox(width: 2),
            _PanelIconBtn(icon: Icons.close_rounded, tooltip: '關閉', onTap: onClose),
          ],
        ),
      ),
    );
  }
}

// ─── Path bar ────────────────────────────────────────────────────────────────

class _PathBar extends StatelessWidget {
  final String currentPath;
  final TextEditingController controller;
  final VoidCallback onUp;
  final VoidCallback onRefresh;
  final void Function(String) onSubmit;

  const _PathBar({
    required this.currentPath, required this.controller,
    required this.onUp, required this.onRefresh, required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return SizedBox(
      height: 36,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            _PanelIconBtn(
              icon: Icons.arrow_upward_rounded, tooltip: '上一層',
              onTap: currentPath == '/' ? null : onUp,
            ),
            _PanelIconBtn(icon: Icons.refresh_rounded, tooltip: l10n(context, 'sftp.refresh'), onTap: onRefresh),
            const SizedBox(width: 4),
            Expanded(
              child: TextField(
                controller: controller,
                style: t.mono(size: 10, color: t.textPrimary),
                cursorColor: t.accent,
                cursorWidth: 1.2,
                decoration: InputDecoration(
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                  filled: true,
                  fillColor: t.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                    borderSide: BorderSide(color: t.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                    borderSide: BorderSide(color: t.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                    borderSide: BorderSide(color: t.accent, width: 1.2),
                  ),
                ),
                onSubmitted: (v) { if (v.trim().isNotEmpty) onSubmit(v.trim()); },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── File row ────────────────────────────────────────────────────────────────

class _FileRow extends StatefulWidget {
  final Map<String, dynamic> file;
  final bool isDir;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback? onDownload;

  const _FileRow({
    required this.file, required this.isDir,
    required this.isSelected, required this.onTap,
    this.onDownload,
  });

  @override
  State<_FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<_FileRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final name = (widget.file['name'] ?? '').toString();
    final size = widget.file['size'] as int? ?? 0;

    Color bgColor = Colors.transparent;
    if (widget.isSelected) {
      bgColor = t.info.withValues(alpha: 0.10);
    } else if (_hover) {
      bgColor = t.rowHover;
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 80),
          height: 36,
          color: bgColor,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(
                widget.isDir ? Icons.folder_rounded : Icons.insert_drive_file_rounded,
                size: 14,
                color: widget.isDir ? const Color(0xFFFFBF47) : t.textTertiary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(name, style: t.body(size: 12, color: t.textPrimary),
                    overflow: TextOverflow.ellipsis, maxLines: 1),
              ),
              // On hover: show download button. At rest: show file size for files.
              if (_hover && widget.onDownload != null)
                _RowDownloadBtn(onTap: widget.onDownload!)
              else if (!widget.isDir && !_hover) ...[
                const SizedBox(width: 8),
                Text(_formatSize(size), style: t.monoSm(size: 9, color: t.textTertiary)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}

class _RowDownloadBtn extends StatefulWidget {
  final VoidCallback onTap;
  const _RowDownloadBtn({required this.onTap});
  @override
  State<_RowDownloadBtn> createState() => _RowDownloadBtnState();
}

class _RowDownloadBtnState extends State<_RowDownloadBtn> {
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
          duration: const Duration(milliseconds: 90),
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: _hover ? t.accent.withValues(alpha: 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Icon(
            Icons.download_rounded,
            size: 14,
            color: _hover ? t.accent : t.textSecondary,
          ),
        ),
      ),
    );
  }
}

// ─── Panel footer ────────────────────────────────────────────────────────────

class _PanelFooter extends StatelessWidget {
  final String localPath;
  final String? selectedPath;
  final VoidCallback? onDownload;

  const _PanelFooter({required this.localPath, this.selectedPath, this.onDownload});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return SizedBox(
      height: 40,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Icon(Icons.save_alt_rounded, size: 11, color: t.textTertiary),
            const SizedBox(width: 5),
            Expanded(
              child: Text(localPath,
                  style: t.monoSm(size: 9, color: t.textTertiary),
                  overflow: TextOverflow.ellipsis),
            ),
            if (selectedPath != null && onDownload != null) ...[
              const SizedBox(width: 8),
              _DownloadChip(onTap: onDownload!),
            ],
          ],
        ),
      ),
    );
  }
}

class _DownloadChip extends StatefulWidget {
  final VoidCallback onTap;
  const _DownloadChip({required this.onTap});

  @override
  State<_DownloadChip> createState() => _DownloadChipState();
}

class _DownloadChipState extends State<_DownloadChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final green = t.success;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: _hover ? green.withValues(alpha: 0.18) : green.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(AppTheme.radiusSm),
            border: Border.all(
              color: _hover ? green.withValues(alpha: 0.40) : green.withValues(alpha: 0.24),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.download_rounded, size: 12, color: green),
              const SizedBox(width: 4),
              Text('下載', style: t.label(size: 11, weight: FontWeight.w600, color: green)),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Reusable icon button for panel header / path bar ────────────────────────

class _PanelIconBtn extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  const _PanelIconBtn({required this.icon, required this.tooltip, this.onTap});

  @override
  State<_PanelIconBtn> createState() => _PanelIconBtnState();
}

class _PanelIconBtnState extends State<_PanelIconBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final disabled = widget.onTap == null;

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: disabled ? SystemMouseCursors.forbidden : SystemMouseCursors.click,
        onEnter: disabled ? null : (_) => setState(() => _hover = true),
        onExit: disabled ? null : (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _hover ? t.rowHover : Colors.transparent,
              borderRadius: BorderRadius.circular(AppTheme.radiusSm),
            ),
            child: Icon(
              widget.icon,
              size: 14,
              color: disabled
                  ? t.textTertiary.withValues(alpha: 0.40)
                  : t.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
