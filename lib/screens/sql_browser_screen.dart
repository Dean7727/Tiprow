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

  // Left pane — database tree
  List<String> _databases = const [];
  final Set<String> _expandedDbs = {};
  final Map<String, List<TableInfo>> _tablesByDb = {};
  final Map<String, bool> _loadingDb = {};
  String _treeFilter = '';
  String? _activeTable;
  String? _activeSchema;

  // Results
  QueryResult? _result;
  List<double> _colWidths = const [];
  bool _running = false;
  int _page = 0;
  int? _totalRows; // null = unknown / not fetched

  // Cell editing
  (int, int)? _editingCell;
  final TextEditingController _cellEditCtrl = TextEditingController();
  List<String> _pkColumns = [];

  // Editor
  final TextEditingController _sqlCtrl = TextEditingController();

  // Session-local query history (newest first). Phase 3 persists.
  final List<String> _history = [];
  bool _historyOpen = false;

  final ScrollController _hScrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void dispose() {
    _svc.disconnect();
    _sqlCtrl.dispose();
    _cellEditCtrl.dispose();
    _hScrollCtrl.dispose();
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
      final dbs = await _svc.listDatabases();
      if (!mounted) return;
      setState(() {
        _databases = dbs;
        _loading = false;
      });
      // Auto-expand: configured db first, otherwise expand if only one db.
      final target = _svc.databaseName.isNotEmpty && dbs.contains(_svc.databaseName)
          ? _svc.databaseName
          : (dbs.length == 1 ? dbs.first : null);
      if (target != null) unawaited(_expandDatabase(target));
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

  Future<void> _expandDatabase(String db) async {
    if (_expandedDbs.contains(db)) {
      setState(() => _expandedDbs.remove(db));
      return;
    }
    if (_tablesByDb.containsKey(db)) {
      setState(() => _expandedDbs.add(db));
      return;
    }
    setState(() {
      _expandedDbs.add(db);
      _loadingDb[db] = true;
    });
    try {
      final tables = await _svc.listTablesForDatabase(db);
      if (!mounted) return;
      setState(() {
        _tablesByDb[db] = tables;
        _loadingDb.remove(db);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _tablesByDb[db] = [];
        _loadingDb.remove(db);
      });
    }
  }

  Future<void> _openTable(TableInfo t) async {
    final qualified = _svc.isPostgres
        ? '"${t.schema}"."${t.name}"'
        : '`${t.schema}`.`${t.name}`';
    final sql = 'SELECT * FROM $qualified LIMIT 100 OFFSET 0;';
    _sqlCtrl.text = sql;
    setState(() {
      _activeTable = t.name;
      _activeSchema = t.schema;
      _editingCell = null;
      _pkColumns = [];
      _page = 0;
      _totalRows = t.rowCountEstimate;
    });
    await _runQuery();
    unawaited(_refreshCount(t));
    unawaited(_fetchPrimaryKeys(t));
  }

  Future<void> _fetchPrimaryKeys(TableInfo t) async {
    try {
      final pks = await _svc.primaryKeys(t.schema, t.name);
      if (mounted) setState(() => _pkColumns = pks);
    } catch (_) {}
  }

  Future<void> _refreshCount(TableInfo t) async {
    try {
      final qualified = _svc.isPostgres
          ? '"${t.schema}"."${t.name}"'
          : '`${t.schema}`.`${t.name}`';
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
        _colWidths = _defaultColWidths(r.columns);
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

  List<double> _defaultColWidths(List<String> cols) => cols
      .map((c) => (c.length * 10 + 24.0).clamp(120.0, 280.0))
      .toList();

  // ─── Cell editing ───────────────────────────────────────────────────────

  void _startCellEdit(int rowIdx, int colIdx, Object? currentValue) {
    if (currentValue is List<int>) return; // binary — skip
    _cellEditCtrl.text = currentValue == null ? '' : currentValue.toString();
    _cellEditCtrl.selection =
        TextSelection(baseOffset: 0, extentOffset: _cellEditCtrl.text.length);
    setState(() => _editingCell = (rowIdx, colIdx));
  }

  void _cancelCellEdit() => setState(() => _editingCell = null);

  Future<void> _commitCellEdit(String newValue) async {
    final cell = _editingCell;
    final r = _result;
    if (cell == null || r == null || _activeTable == null) return;
    final (rowIdx, colIdx) = cell;
    setState(() => _editingCell = null);

    final row = r.rows[rowIdx];
    final col = r.columns[colIdx];

    // Build WHERE using PKs if available, else all columns.
    final whereCols = _pkColumns.isNotEmpty ? _pkColumns : r.columns;
    final whereFragments = whereCols.map((wc) {
      final idx = r.columns.indexOf(wc);
      if (idx < 0) return null;
      return _sqlWhereFragment(wc, idx < row.length ? row[idx] : null);
    }).whereType<String>().toList();

    if (whereFragments.isEmpty) return;
    final where = whereFragments.join(' AND ');

    final qualified = _svc.isPostgres
        ? '"$_activeSchema"."$_activeTable"'
        : '`$_activeSchema`.`$_activeTable`';
    final colQ = _svc.isPostgres ? '"$col"' : '`$col`';
    final setVal = newValue.isEmpty
        ? 'NULL'
        : "'${newValue.replaceAll("'", "''")}'";
    final limit = _svc.isMysql ? ' LIMIT 1' : '';
    final sql = 'UPDATE $qualified SET $colQ = $setVal WHERE $where$limit';

    try {
      await _svc.runQuery(sql);
      if (!mounted) return;
      // Patch local result so the grid reflects the change immediately.
      final newRow = List<Object?>.from(row);
      newRow[colIdx] = newValue.isEmpty ? null : newValue;
      final newRows = List<List<Object?>>.from(r.rows);
      newRows[rowIdx] = newRow;
      setState(() {
        _result = QueryResult(
          columns: r.columns,
          rows: newRows,
          affected: r.affected,
          elapsed: r.elapsed,
        );
      });
    } on SqlConnectionException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _errorPhase = e.phase;
      });
    }
  }

  String _sqlWhereFragment(String col, Object? val) {
    final c = _svc.isPostgres ? '"$col"' : '`$col`';
    if (val == null) return '$c IS NULL';
    if (val is int || val is double) return '$c = $val';
    return "$c = '${val.toString().replaceAll("'", "''")}'";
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

  // ─── Left pane (database → table tree) ─────────────────────────────────

  Widget _buildLeftPane(ui.AppTheme t) {
    final q = _treeFilter.toLowerCase();
    final filtered = _databases.where((db) {
      if (_treeFilter.isEmpty) return true;
      if (db.toLowerCase().contains(q)) return true;
      // Keep db visible if any of its loaded tables match.
      return (_tablesByDb[db] ?? [])
          .any((tb) => tb.name.toLowerCase().contains(q));
    }).toList();

    return Container(
      width: 260,
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: t.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Icon(Icons.storage_rounded, size: 13, color: t.textTertiary),
                const SizedBox(width: 6),
                Text('DATABASES', style: t.eyebrow()),
                const Spacer(),
                Text(
                  '${_databases.length}',
                  style: t.mono(size: 11, color: t.textTertiary),
                ),
              ],
            ),
          ),
          Container(height: 1, color: t.border),
          // Filter — only visible when there's something to filter
          if (_databases.length > 3)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
              child: ui.AppTextField(
                hint: 'filter…',
                mono: true,
                onChanged: (v) => setState(() => _treeFilter = v),
              ),
            ),
          // Tree
          Expanded(
            child: _databases.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.storage_rounded, size: 24, color: t.textTertiary),
                        const SizedBox(height: 10),
                        Text(
                          'no databases found',
                          style: t.mono(size: 12, color: t.textTertiary),
                        ),
                      ],
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 8),
                    children: [
                      for (final db in filtered) ...[
                        _buildDatabaseRow(t, db),
                        if (_expandedDbs.contains(db))
                          _buildDatabaseContents(t, db),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildDatabaseRow(ui.AppTheme t, String db) {
    final expanded = _expandedDbs.contains(db);
    final tableCount = _tablesByDb[db]?.length;
    return InkWell(
      onTap: () => _expandDatabase(db),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: expanded ? t.accentSubtle : Colors.transparent,
        ),
        child: Row(
          children: [
            Icon(
              expanded ? Icons.folder_open_rounded : Icons.folder_rounded,
              size: 15,
              color: expanded ? t.accent : t.textSecondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                db,
                style: t.mono(
                  size: 13,
                  color: expanded ? t.textPrimary : t.textSecondary,
                  weight: expanded ? FontWeight.w600 : FontWeight.w400,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (tableCount != null) ...[
              Text(
                '$tableCount',
                style: t.mono(size: 11, color: t.textTertiary),
              ),
              const SizedBox(width: 4),
            ],
            Icon(
              expanded ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_right_rounded,
              size: 16,
              color: t.textTertiary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDatabaseContents(ui.AppTheme t, String db) {
    if (_loadingDb[db] == true) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(28, 8, 16, 8),
        child: Row(
          children: [
            SizedBox(
              width: 11,
              height: 11,
              child: CircularProgressIndicator(strokeWidth: 1.2, color: t.accent),
            ),
            const SizedBox(width: 8),
            Text('loading…', style: t.mono(size: 11, color: t.textTertiary)),
          ],
        ),
      );
    }
    final tables = _tablesByDb[db] ?? [];
    if (tables.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(28, 6, 16, 6),
        child: Text('-- empty --', style: t.mono(size: 11, color: t.textTertiary)),
      );
    }
    final q = _treeFilter.toLowerCase();
    final shown = _treeFilter.isEmpty
        ? tables
        : tables.where((tb) => tb.name.toLowerCase().contains(q)).toList();
    return Column(
      children: [
        for (final tb in shown) _buildTableRow(t, tb),
      ],
    );
  }

  Widget _buildTableRow(ui.AppTheme t, TableInfo tb) {
    final active = _activeTable == tb.name && _activeSchema == tb.schema;
    return InkWell(
      onTap: () => _openTable(tb),
      child: Container(
        height: 32,
        padding: const EdgeInsets.only(left: 28, right: 10),
        decoration: BoxDecoration(
          color: active ? t.accentSubtle : Colors.transparent,
          border: active
              ? Border(left: BorderSide(color: t.accent, width: 2))
              : null,
        ),
        child: Row(
          children: [
            Icon(
              Icons.table_rows_rounded,
              size: 12,
              color: active ? t.accent : t.textTertiary,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                tb.name,
                style: t.mono(
                  size: 13,
                  color: active ? t.textPrimary : t.textSecondary,
                  weight: active ? FontWeight.w600 : FontWeight.w400,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (tb.rowCountEstimate != null)
              Text(
                _fmtCount(tb.rowCountEstimate!),
                style: t.mono(size: 11, color: t.textTertiary),
              ),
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
      height: 180,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.borderSubtle)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
            child: Row(
              children: [
                Text('QUERY', style: t.eyebrow()),
                const SizedBox(width: 8),
                Text(
                  _running ? 'running…' : '⌃↵ to run',
                  style: t.mono(size: 11, color: _running ? t.accent : t.textTertiary),
                ),
                const Spacer(),
                if (_history.isNotEmpty)
                  ui.AppButton.ghost(
                    label: _historyOpen ? '▾ history' : '▸ history',
                    size: ui.AppButtonSize.sm,
                    onPressed: () =>
                        setState(() => _historyOpen = !_historyOpen),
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
                    child: Focus(
                      onKeyEvent: (_, event) {
                        if (event is KeyDownEvent &&
                            event.logicalKey == LogicalKeyboardKey.enter &&
                            (HardwareKeyboard.instance.isControlPressed ||
                                HardwareKeyboard.instance.isMetaPressed)) {
                          if (!_running) _runQuery();
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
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

    final widths = _colWidths.length == r.columns.length
        ? _colWidths
        : _defaultColWidths(r.columns);
    final totalWidth = widths.fold<double>(0, (a, b) => a + b);

    return Scrollbar(
      controller: _hScrollCtrl,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _hScrollCtrl,
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: totalWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildGridHeader(t, r.columns, widths),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: r.rows.length,
                  itemBuilder: (_, i) =>
                      _buildGridRow(t, r.rows[i], widths, i),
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
      height: 34,
      decoration: BoxDecoration(
        color: t.surfaceSunken,
        border: Border(bottom: BorderSide(color: t.border, width: 1.5)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < columns.length; i++)
            SizedBox(
              width: widths[i],
              height: 34,
              child: Stack(
                children: [
                  // Label
                  Positioned.fill(
                    child: Container(
                      padding: const EdgeInsets.only(left: 10, right: 14),
                      alignment: Alignment.centerLeft,
                      decoration: BoxDecoration(
                        border: Border(right: BorderSide(color: t.border)),
                      ),
                      child: Text(
                        columns[i],
                        style: t.mono(
                            size: 12,
                            weight: FontWeight.w600,
                            color: t.textSecondary),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  // Resize handle — right edge
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: 6,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragUpdate: (d) {
                          setState(() {
                            _colWidths[i] =
                                (_colWidths[i] + d.delta.dx).clamp(60.0, 800.0);
                          });
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGridRow(
      ui.AppTheme t, List<Object?> row, List<double> widths, int idx) {
    final canEdit = _activeTable != null;
    return Container(
      height: 34,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.borderSubtle)),
        color: idx.isOdd ? t.surfaceSunken.withOpacity(0.5) : null,
      ),
      child: Row(
        children: [
          for (var i = 0; i < widths.length; i++) ...[
            if (_editingCell == (idx, i))
              _buildCellEditor(t, widths[i])
            else
              GestureDetector(
                onDoubleTap: canEdit
                    ? () => _startCellEdit(idx, i, i < row.length ? row[i] : null)
                    : null,
                child: Container(
                  width: widths[i],
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  alignment: Alignment.centerLeft,
                  decoration: BoxDecoration(
                    border: Border(right: BorderSide(color: t.borderSubtle)),
                  ),
                  child: _buildCell(t, i < row.length ? row[i] : null),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildCellEditor(ui.AppTheme t, double width) {
    return Container(
      width: width,
      height: 34,
      decoration: BoxDecoration(
        color: t.accentSubtle,
        border: Border.all(color: t.accent, width: 1),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: Alignment.centerLeft,
      child: Focus(
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            _cancelCellEdit();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: TextField(
          controller: _cellEditCtrl,
          autofocus: true,
          style: t.mono(size: 13),
          cursorColor: t.accent,
          decoration: const InputDecoration(
            border: InputBorder.none,
            isDense: true,
            contentPadding: EdgeInsets.zero,
          ),
          onSubmitted: _commitCellEdit,
          onTapOutside: (_) => _cancelCellEdit(),
        ),
      ),
    );
  }

  Widget _buildCell(ui.AppTheme t, Object? value) {
    if (value == null) {
      return Text(
        'NULL',
        style: t.mono(size: 13, color: t.textTertiary)
            .copyWith(fontStyle: FontStyle.italic),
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

