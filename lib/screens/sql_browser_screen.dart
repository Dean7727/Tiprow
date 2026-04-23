// lib/screens/sql_browser_screen.dart
//
// SQL Browser — connected-session UI for a SQL connection row.
//
// Three panes:
//   - Breadcrumb bar (42 px)       — back / status / dialect pill / disconnect
//   - Left pane (280 px)           — tables tree with filter
//   - Center column (flex)         — query editor (150 px) + results grid
//   - Status bar (26 px)           — row-count / timing / tunnel port
//
// Phase 1 behavior only. See docs/SQL_FEATURE_SPEC.md for phased plan.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/sql_connection_service.dart';
import '../widgets/ui/app_ui.dart' as ui;

class SqlBrowserScreen extends StatefulWidget {
  final Map<String, dynamic> conn;
  final VoidCallback onBack;

  const SqlBrowserScreen({
    super.key,
    required this.conn,
    required this.onBack,
  });

  @override
  State<SqlBrowserScreen> createState() => _SqlBrowserScreenState();
}

class _SqlBrowserScreenState extends State<SqlBrowserScreen> {
  late final SqlConnectionService _svc = SqlConnectionService(widget.conn);

  bool _loading = true;
  String? _error;
  SqlConnectPhase? _errorPhase;

  // Tables tree
  List<TableInfo> _tables = const [];
  String _treeFilter = '';
  String? _activeTable;
  String? _activeSchema;

  // Results
  QueryResult? _result;
  bool _running = false;
  int _page = 0;
  int? _totalRows; // null = unknown / not fetched

  // Editor
  final TextEditingController _sqlCtrl = TextEditingController();

  // Session-local query history (newest first). Phase 3 persists.
  final List<String> _history = [];
  bool _historyOpen = false;

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void dispose() {
    _svc.disconnect();
    _sqlCtrl.dispose();
    super.dispose();
  }

  // ─── Lifecycle helpers ──────────────────────────────────────────────────

  Future<void> _connect() async {
    setState(() {
      _loading = true;
      _error = null;
      _errorPhase = null;
    });
    try {
      await _svc.connect();
      final tables = await _svc.listTables();
      if (!mounted) return;
      setState(() {
        _tables = tables;
        _loading = false;
      });
    } on SqlConnectionException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
        _errorPhase = e.phase;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
        _errorPhase = SqlConnectPhase.dbConnect;
      });
    }
  }

  Future<void> _openTable(TableInfo t) async {
    final qualified = _svc.isPostgres
        ? '"${t.schema}"."${t.name}"'
        : '`${t.name}`';
    final sql = 'SELECT * FROM $qualified LIMIT 100 OFFSET 0;';
    _sqlCtrl.text = sql;
    setState(() {
      _activeTable = t.name;
      _activeSchema = t.schema;
      _page = 0;
      _totalRows = t.rowCountEstimate;
    });
    await _runQuery();
    // Fire a count() in the background so the status bar can show "of N".
    unawaited(_refreshCount(t));
  }

  Future<void> _refreshCount(TableInfo t) async {
    try {
      final qualified = _svc.isPostgres
          ? '"${t.schema}"."${t.name}"'
          : '`${t.name}`';
      final r = await _svc.runQuery('SELECT count(*) FROM $qualified');
      if (!mounted) return;
      final v = r.rows.isNotEmpty ? r.rows.first.first : null;
      setState(() {
        _totalRows = (v is int) ? v : int.tryParse(v?.toString() ?? '');
      });
    } catch (_) {
      // Count failed — leave _totalRows untouched.
    }
  }

  Future<void> _runQuery() async {
    final sql = _sqlCtrl.text.trim();
    if (sql.isEmpty) return;
    setState(() {
      _running = true;
    });
    try {
      final r = await _svc.runQuery(sql);
      if (!mounted) return;
      setState(() {
        _result = r;
        _running = false;
        if (_history.isEmpty || _history.first != sql) {
          _history.insert(0, sql);
          if (_history.length > 50) _history.removeLast();
        }
      });
    } on SqlConnectionException catch (e) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = e.message;
        _errorPhase = e.phase;
      });
    }
  }

  // ─── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            _runQuery,
      },
      child: Focus(
        autofocus: true,
        child: Container(
          color: t.surface,
          child: Column(
            children: [
              _buildBreadcrumb(t),
              if (_error != null) _buildErrorBanner(t),
              Expanded(
                child: _loading
                    ? _buildLoading(t)
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildLeftPane(t),
                          Expanded(child: _buildCenter(t)),
                        ],
                      ),
              ),
              _buildStatusBar(t),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Breadcrumb bar ─────────────────────────────────────────────────────

  Widget _buildBreadcrumb(ui.AppTheme t) {
    final name = widget.conn['name']?.toString() ?? '';
    final db = _svc.databaseName.isEmpty ? '—' : _svc.databaseName;
    final tbl = _activeTable ?? '—';
    final dialectLabel = _svc.isMysql ? 'MY' : (_svc.isPostgres ? 'PG' : 'SQ');
    return Container(
      height: 42,
      decoration: BoxDecoration(
        color: t.surfaceSunken,
        border: Border(bottom: BorderSide(color: t.border)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          ui.AppButton.ghost(
            label: 'back',
            icon: Icons.arrow_back_rounded,
            size: ui.AppButtonSize.sm,
            onPressed: widget.onBack,
          ),
          const SizedBox(width: 16),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _svc.connected ? t.success : t.textTertiary,
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              '$name · $db · $tbl',
              style: t.mono(size: 13),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Spacer(),
          ui.StatusPill.compact(
            label: dialectLabel,
            kind: ui.StatusKind.info,
          ),
          const SizedBox(width: 12),
          ui.AppButton.ghost(
            label: 'disconnect',
            size: ui.AppButtonSize.sm,
            onPressed: () async {
              await _svc.disconnect();
              if (mounted) widget.onBack();
            },
          ),
        ],
      ),
    );
  }

  // ─── Error banner ───────────────────────────────────────────────────────

  Widget _buildErrorBanner(ui.AppTheme t) {
    final phaseLabel = switch (_errorPhase) {
      SqlConnectPhase.sshSocket => 'SSH tunnel',
      SqlConnectPhase.sshAuth => 'SSH auth',
      SqlConnectPhase.tunnelBind => 'Local port',
      SqlConnectPhase.dbConnect => 'Database',
      SqlConnectPhase.query => 'Query',
      null => 'Error',
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: t.danger.withOpacity(0.12),
        border: Border(bottom: BorderSide(color: t.border)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 14, color: t.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$phaseLabel failed: $_error',
              style: t.mono(size: 12, color: t.textPrimary),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 12),
          ui.AppButton.ghost(
            label: 'retry',
            size: ui.AppButtonSize.sm,
            onPressed: _connect,
          ),
          const SizedBox(width: 8),
          ui.AppButton.ghost(
            label: 'dismiss',
            size: ui.AppButtonSize.sm,
            onPressed: () => setState(() => _error = null),
          ),
        ],
      ),
    );
  }

  // ─── Loading ────────────────────────────────────────────────────────────

  Widget _buildLoading(ui.AppTheme t) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 1.6,
              color: t.accent,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _svc.viaSsh
                ? 'opening ssh tunnel…'
                : 'connecting to database…',
            style: t.mono(size: 12, color: t.textSecondary),
          ),
        ],
      ),
    );
  }

  // ─── Left pane (tables tree) ────────────────────────────────────────────

  Widget _buildLeftPane(ui.AppTheme t) {
    final filtered = _tables.where((tb) {
      if (_treeFilter.isEmpty) return true;
      final q = _treeFilter.toLowerCase();
      return tb.name.toLowerCase().contains(q) ||
          tb.schema.toLowerCase().contains(q);
    }).toList();

    // Group by schema
    final bySchema = <String, List<TableInfo>>{};
    for (final tb in filtered) {
      bySchema.putIfAbsent(tb.schema, () => []).add(tb);
    }

    return Container(
      width: 280,
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: t.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'TABLES · ${_tables.length}',
              style: t.eyebrow(),
            ),
          ),
          Container(height: 1, color: t.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: ui.AppTextField(
              hint: 'filter…',
              mono: true,
              onChanged: (v) => setState(() => _treeFilter = v),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 4),
              children: [
                for (final entry in bySchema.entries) ...[
                  _buildSchemaHeader(t, entry.key),
                  for (final tb in entry.value) _buildTableRow(t, tb),
                ],
                if (bySchema.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '-- no tables --',
                      style: t.mono(size: 12, color: t.textTertiary),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSchemaHeader(ui.AppTheme t, String schema) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Text(
        '▸ $schema',
        style: t.mono(size: 11, color: t.textSecondary,
            weight: FontWeight.w600),
      ),
    );
  }

  Widget _buildTableRow(ui.AppTheme t, TableInfo tb) {
    final active = _activeTable == tb.name && _activeSchema == tb.schema;
    return InkWell(
      onTap: () => _openTable(tb),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        decoration: BoxDecoration(
          color: active ? t.accentSubtle : Colors.transparent,
          border: Border(
            left: BorderSide(
              color: active ? t.accent : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '· ${tb.name}',
                style: t.mono(size: 13, color: t.textPrimary),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (tb.rowCountEstimate != null) ...[
              const SizedBox(width: 8),
              Text(
                _fmtCount(tb.rowCountEstimate!),
                style: t.mono(size: 11, color: t.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _fmtCount(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
    return n.toString();
  }

  // ─── Center column ──────────────────────────────────────────────────────

  Widget _buildCenter(ui.AppTheme t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildQueryEditor(t),
        Expanded(child: _buildResultsArea(t)),
      ],
    );
  }

  Widget _buildQueryEditor(ui.AppTheme t) {
    return Container(
      height: 150,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.borderSubtle)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 6),
            child: Row(
              children: [
                Text('QUERY', style: t.eyebrow()),
                const Spacer(),
                if (_history.isNotEmpty)
                  ui.AppButton.ghost(
                    label: _historyOpen ? '▾ history' : '▸ history',
                    size: ui.AppButtonSize.sm,
                    onPressed: () =>
                        setState(() => _historyOpen = !_historyOpen),
                  ),
                const SizedBox(width: 8),
                ui.AppButton.primary(
                  label: 'Run',
                  size: ui.AppButtonSize.sm,
                  icon: Icons.play_arrow_rounded,
                  shortcut: '⌃↵',
                  loading: _running,
                  onPressed: _running ? null : _runQuery,
                ),
              ],
            ),
          ),
          Container(height: 1, color: t.border),
          Expanded(
            child: _historyOpen
                ? _buildHistoryList(t)
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: TextField(
                      controller: _sqlCtrl,
                      maxLines: null,
                      expands: true,
                      style: t.mono(size: 13),
                      cursorColor: t.accent,
                      textAlignVertical: TextAlignVertical.top,
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.all(8),
                        hintText: 'SELECT * FROM …',
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryList(ui.AppTheme t) {
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: _history.length,
      itemBuilder: (_, i) {
        final q = _history[i];
        return InkWell(
          onTap: () {
            setState(() {
              _sqlCtrl.text = q;
              _historyOpen = false;
            });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: t.borderSubtle)),
            ),
            child: Text(
              q.length > 120 ? '${q.substring(0, 120)}…' : q,
              style: t.mono(size: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      },
    );
  }

  // ─── Results grid ───────────────────────────────────────────────────────

  Widget _buildResultsArea(ui.AppTheme t) {
    final r = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 6),
          child: Row(
            children: [
              Text(
                r == null
                    ? 'RESULTS'
                    : 'RESULTS · ${r.rows.length} rows · '
                        '${r.elapsed.inMilliseconds} ms',
                style: t.eyebrow(),
              ),
              const Spacer(),
              // Phase 2: prev / next page buttons go here.
            ],
          ),
        ),
        Container(height: 1, color: t.border),
        Expanded(child: _buildGrid(t, r)),
      ],
    );
  }

  Widget _buildGrid(ui.AppTheme t, QueryResult? r) {
    if (r == null) {
      return Center(
        child: Text(
          '-- run a query --',
          style: t.mono(size: 12, color: t.textTertiary),
        ),
      );
    }
    if (r.rows.isEmpty) {
      return Center(
        child: Text(
          '-- no rows --',
          style: t.mono(size: 12, color: t.textTertiary),
        ),
      );
    }

    // Fixed-width columns (Phase 1). Phase 2 introduces resize drag.
    final colWidths = r.columns.map((c) {
      final len = c.length * 10 + 24;
      return len.clamp(120, 280).toDouble();
    }).toList();

    final totalWidth = colWidths.fold<double>(0, (a, b) => a + b);

    return Scrollbar(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: totalWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildGridHeader(t, r.columns, colWidths),
              Expanded(
                child: ListView.builder(
                  itemCount: r.rows.length,
                  itemBuilder: (_, i) =>
                      _buildGridRow(t, r.rows[i], colWidths, i),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGridHeader(
      ui.AppTheme t, List<String> columns, List<double> widths) {
    return Container(
      height: 32,
      decoration: BoxDecoration(
        color: t.surfaceSunken,
        border: Border(bottom: BorderSide(color: t.border)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < columns.length; i++)
            Container(
              width: widths[i],
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                border: Border(
                  right: BorderSide(color: t.borderSubtle),
                ),
              ),
              // TODO Phase 2: wrap in InkWell to trigger sort.
              child: Text(
                columns[i],
                style:
                    t.mono(size: 11, weight: FontWeight.w600),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGridRow(
      ui.AppTheme t, List<Object?> row, List<double> widths, int idx) {
    return Container(
      height: 32,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.borderSubtle)),
        color: idx.isOdd ? t.surfaceSunken.withOpacity(0.35) : null,
      ),
      child: Row(
        children: [
          for (var i = 0; i < widths.length; i++)
            Container(
              width: widths[i],
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: t.borderSubtle)),
              ),
              child: _buildCell(t, i < row.length ? row[i] : null),
            ),
        ],
      ),
    );
  }

  Widget _buildCell(ui.AppTheme t, Object? value) {
    if (value == null) {
      return Text(
        'NULL',
        style: t.mono(size: 13, color: t.textTertiary).copyWith(
              fontStyle: FontStyle.italic,
            ),
      );
    }
    String text;
    if (value is DateTime) {
      text = value.toIso8601String().replaceFirst('T', ' ').split('.').first;
    } else if (value is List<int>) {
      text = '⟨${value.length} bytes⟩';
    } else {
      text = value.toString();
    }
    final truncated = text.length > 80 ? '${text.substring(0, 80)}…' : text;
    return Tooltip(
      message: text.length > 80 ? text : '',
      waitDuration: const Duration(milliseconds: 400),
      child: Text(
        truncated,
        style: t.mono(size: 13),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  // ─── Status bar ─────────────────────────────────────────────────────────

  // unawaited is imported from dart:async above.

  Widget _buildStatusBar(ui.AppTheme t) {
    final r = _result;
    final rows = r?.rows.length ?? 0;
    final total = _totalRows;
    final from = rows == 0 ? 0 : _page * 100 + 1;
    final to = _page * 100 + rows;
    final totalStr = total == null ? '?' : total.toString();
    final tunnel = _svc.tunnelLocalPort;
    final parts = <String>[
      'rows $from–$to of $totalStr',
      if (r != null) 'query ${r.elapsed.inMilliseconds} ms',
      if (tunnel != null) 'tunnel :$tunnel',
    ];
    return Container(
      height: 26,
      decoration: BoxDecoration(
        color: t.surfaceSunken,
        border: Border(top: BorderSide(color: t.border)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              parts.join(' · '),
              style: t.mono(size: 11, color: t.textSecondary),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          // Phase 3: wire onPressed to CSV export.
          Text(
            '⇣ csv',
            style: t.mono(size: 11, color: t.textTertiary),
          ),
        ],
      ),
    );
  }
}

