// lib/services/sql_connection_service.dart
//
// Manages the full lifecycle of a single SQL session:
//   1. (Optional) Open an SSH tunnel via dartssh2 `forwardLocal`.
//   2. Connect a dialect-specific client (mysql_client / postgres).
//   3. Expose uniform query / metadata APIs.
//   4. Tear everything down in reverse on dispose.
//
// Phase 1 scope: MySQL + Postgres only. SQLite is documented in
// docs/SQL_FEATURE_SPEC.md §2.1 and left as a TODO marker here.
//
// Design notes:
//  - One instance per SqlBrowserScreen. The screen owns lifecycle; this
//    service does not do global state.
//  - Errors use a single `SqlConnectionException` so UI banners can
//    carry a consistent message + phase tag.
//  - SSH identity resolution (password / key / passphrase) is deliberately
//    simplified in Phase 1 — we lean on `connections.password` only. If
//    the SSH row uses an SSH key, Phase 2 will reuse terminal_screen.dart's
//    existing `_loadSSHKeyById` logic (currently private — will be
//    extracted into an SshIdentityService).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:mysql_client/mysql_client.dart';
import 'package:postgres/postgres.dart';

import 'db_service.dart';

/// What phase of connect() raised the error. The SQL Browser banner
/// uses this to pick the right message copy.
enum SqlConnectPhase { sshSocket, sshAuth, tunnelBind, dbConnect, query }

class SqlConnectionException implements Exception {
  final SqlConnectPhase phase;
  final String message;
  final Object? cause;
  SqlConnectionException(this.phase, this.message, [this.cause]);
  @override
  String toString() => 'SqlConnectionException(${phase.name}): $message';
}

/// Normalized result of `runQuery` — dialect-agnostic.
class QueryResult {
  final List<String> columns;
  final List<List<Object?>> rows;
  final int affected;
  final Duration elapsed;
  QueryResult({
    required this.columns,
    required this.rows,
    required this.affected,
    required this.elapsed,
  });
}

/// One entry in the left-pane tables tree.
class TableInfo {
  final String schema;
  final String name;
  final int? rowCountEstimate; // null = unknown / not fetched
  TableInfo({required this.schema, required this.name, this.rowCountEstimate});
}

/// Dialect-neutral column description used when the tree is expanded.
class ColumnInfo {
  final String name;
  final String type;
  final bool nullable;
  ColumnInfo({required this.name, required this.type, required this.nullable});
}

class SqlConnectionService {
  /// The sidebar connection row being opened (type: sql_mysql / sql_postgres).
  final Map<String, dynamic> sqlConn;

  /// Resolved tunnel state — populated by `connect()` if via_ssh=true.
  SSHClient? _sshClient;
  ServerSocket? _tunnelServer;
  int? _tunnelLocalPort;

  MySQLConnection? _mysqlConn;
  Connection? _pgConn;

  bool _connected = false;
  bool _disposed = false;

  SqlConnectionService(this.sqlConn);

  // ─── Getters ────────────────────────────────────────────────────────────

  String get dialect => (sqlConn['type'] as String? ?? '').split('_').last;
  bool get isMysql => sqlConn['type'] == 'sql_mysql';
  bool get isPostgres => sqlConn['type'] == 'sql_postgres';
  bool get connected => _connected;
  int? get tunnelLocalPort => _tunnelLocalPort;

  Map<String, dynamic> get _extra {
    final raw = sqlConn['extra_config'];
    if (raw == null || raw.toString().isEmpty) return {};
    try {
      return Map<String, dynamic>.from(jsonDecode(raw.toString()));
    } catch (_) {
      return {};
    }
  }

  bool get viaSsh => _extra['via_ssh'] == true;
  int? get sshConnId {
    final v = _extra['ssh_conn_id'];
    if (v is int) return v;
    return int.tryParse(v?.toString() ?? '');
  }

  String get databaseName => (_extra['database_name'] ?? '').toString();

  // ─── Lifecycle ──────────────────────────────────────────────────────────

  /// End-to-end connect: SSH tunnel (if needed) → DB client.
  /// Throws [SqlConnectionException] tagged with the phase that failed.
  Future<void> connect() async {
    if (_connected) return;
    if (_disposed) {
      throw SqlConnectionException(
          SqlConnectPhase.dbConnect, 'service already disposed');
    }

    final dbHost = (sqlConn['host'] as String? ?? '').trim();
    final dbPort = (sqlConn['port'] as num?)?.toInt() ?? _defaultPort();
    final dbUser = (sqlConn['username'] as String? ?? '').trim();
    final dbPass = (sqlConn['password'] as String? ?? '');

    String resolvedHost = dbHost;
    int resolvedPort = dbPort;

    if (viaSsh) {
      await _openSshTunnel(dbHost, dbPort);
      resolvedHost = '127.0.0.1';
      resolvedPort = _tunnelLocalPort!;
    }

    try {
      if (isMysql) {
        await _connectMysql(resolvedHost, resolvedPort, dbUser, dbPass);
      } else if (isPostgres) {
        await _connectPostgres(resolvedHost, resolvedPort, dbUser, dbPass);
      } else {
        throw SqlConnectionException(SqlConnectPhase.dbConnect,
            'Unsupported dialect: ${sqlConn['type']}');
      }
      _connected = true;
    } catch (e) {
      await _safeCloseTunnel();
      if (e is SqlConnectionException) rethrow;
      throw SqlConnectionException(
          SqlConnectPhase.dbConnect, e.toString(), e);
    }
  }

  Future<void> disconnect() async {
    _connected = false;
    _disposed = true;

    try {
      await _mysqlConn?.close();
    } catch (_) {}
    _mysqlConn = null;

    try {
      await _pgConn?.close();
    } catch (_) {}
    _pgConn = null;

    await _safeCloseTunnel();
  }

  Future<void> _safeCloseTunnel() async {
    try {
      await _tunnelServer?.close();
    } catch (_) {}
    _tunnelServer = null;
    try {
      _sshClient?.close();
    } catch (_) {}
    _sshClient = null;
    _tunnelLocalPort = null;
  }

  // ─── SSH tunnel ─────────────────────────────────────────────────────────

  Future<void> _openSshTunnel(String remoteDbHost, int remoteDbPort) async {
    final sshId = sshConnId;
    if (sshId == null) {
      throw SqlConnectionException(SqlConnectPhase.sshSocket,
          'via_ssh is true but no SSH connection selected');
    }

    final sshRow = await DbService().getConnectionById(sshId);
    if (sshRow == null) {
      throw SqlConnectionException(SqlConnectPhase.sshSocket,
          'SSH connection #$sshId not found');
    }

    final sshHost = (sshRow['host'] as String? ?? '').trim();
    final sshPort = (sshRow['port'] as num?)?.toInt() ?? 22;
    final sshUser = (sshRow['username'] as String? ?? '').trim();
    final sshPass = (sshRow['password'] as String? ?? '');

    // 1. Socket + SSHClient (password auth only in Phase 1).
    //    Phase 2 will add SSH-key path via the same logic terminal_screen
    //    uses; today that logic is private to that file, so we keep the
    //    tunnel auth surface narrow.
    SSHSocket socket;
    try {
      socket = await SSHSocket.connect(sshHost, sshPort)
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      throw SqlConnectionException(
          SqlConnectPhase.sshSocket, 'SSH socket: $e', e);
    }

    try {
      _sshClient = SSHClient(
        socket,
        username: sshUser,
        onPasswordRequest: () => sshPass.isNotEmpty ? sshPass : null,
      );
      // Force the handshake to fail fast on bad creds before we bind
      // the local forward server.
      await _sshClient!.authenticated;
    } catch (e) {
      try { socket.close(); } catch (_) {}
      throw SqlConnectionException(
          SqlConnectPhase.sshAuth, 'SSH auth: $e', e);
    }

    // 2. Local forward server — OS picks a free port when we pass 0.
    final extraLocal = _extra['tunnel_local_port'];
    final requestedLocal = (extraLocal is int && extraLocal > 0)
        ? extraLocal
        : 0;

    try {
      _tunnelServer = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        requestedLocal,
      );
      _tunnelLocalPort = _tunnelServer!.port;
    } catch (e) {
      throw SqlConnectionException(
          SqlConnectPhase.tunnelBind, 'Local bind: $e', e);
    }

    _tunnelServer!.listen((Socket clientSocket) async {
      try {
        final channel = await _sshClient!
            .forwardLocal(remoteDbHost, remoteDbPort);
        clientSocket.listen(
          (data) => channel.sink.add(data),
          onDone: () => channel.sink.close(),
          onError: (_) => channel.sink.close(),
        );
        channel.stream.listen(
          (data) => clientSocket.add(data),
          onDone: () => clientSocket.close(),
          onError: (_) => clientSocket.close(),
        );
      } catch (_) {
        // Remote side rejected the channel — close this client socket
        // and keep listening for the next attempt.
        try { clientSocket.close(); } catch (_) {}
      }
    });
  }

  // ─── MySQL ──────────────────────────────────────────────────────────────

  Future<void> _connectMysql(
      String host, int port, String user, String pass) async {
    final secure = !viaSsh; // tunneled traffic is already encrypted
    final conn = await MySQLConnection.createConnection(
      host: host,
      port: port,
      userName: user,
      password: pass,
      secure: secure,
      databaseName: databaseName.isEmpty ? null : databaseName,
    );
    await conn.connect(timeoutMs: 10000);
    _mysqlConn = conn;
  }

  // ─── Postgres ───────────────────────────────────────────────────────────

  Future<void> _connectPostgres(
      String host, int port, String user, String pass) async {
    final db = databaseName.isEmpty ? 'postgres' : databaseName;
    final sslRaw = (_extra['ssl_mode'] as String? ?? 'require').toLowerCase();
    final SslMode ssl = switch (sslRaw) {
      'disable' => SslMode.disable,
      'verifyfull' || 'verify_full' => SslMode.verifyFull,
      _ => SslMode.require,
    };
    _pgConn = await Connection.open(
      Endpoint(
        host: host,
        port: port,
        database: db,
        username: user,
        password: pass,
      ),
      settings: ConnectionSettings(
        // Tunneled Postgres on localhost usually cannot negotiate SSL —
        // we default to require per spec §8 but allow override.
        sslMode: viaSsh ? SslMode.disable : ssl,
      ),
    );
  }

  // ─── Metadata queries ───────────────────────────────────────────────────

  /// Returns the list of user databases (MySQL) or schemas (Postgres).
  Future<List<String>> listDatabases() async {
    _ensureConnected();
    if (isMysql) {
      // SHOW DATABASES respects per-user GRANT visibility — more reliable
      // than information_schema.schemata on restricted accounts.
      final r = await runQuery('SHOW DATABASES');
      const excluded = {
        'information_schema', 'performance_schema', 'mysql', 'sys'
      };
      return r.rows
          .map((row) => row[0]?.toString() ?? '')
          .where((s) => s.isNotEmpty && !excluded.contains(s))
          .toList();
    }
    if (isPostgres) {
      final r = await runQuery('''
        SELECT nspname
          FROM pg_catalog.pg_namespace
         WHERE nspname NOT IN ('pg_catalog','information_schema','pg_toast')
           AND nspname NOT LIKE 'pg_%'
         ORDER BY nspname
      ''');
      return r.rows
          .map((row) => row[0]?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
    }
    return [];
  }

  /// Returns tables belonging to a specific database / schema.
  /// Returns the primary key column names for a table.
  Future<List<String>> primaryKeys(String schema, String table) async {
    _ensureConnected();
    if (isMysql) {
      final r = await runQuery('''
        SELECT column_name
          FROM information_schema.key_column_usage
         WHERE table_schema = '$schema'
           AND table_name   = '$table'
           AND constraint_name = 'PRIMARY'
         ORDER BY ordinal_position
      ''');
      return r.rows.map((row) => row[0]?.toString() ?? '').where((s) => s.isNotEmpty).toList();
    }
    if (isPostgres) {
      final r = await runQuery('''
        SELECT a.attname
          FROM pg_index i
          JOIN pg_attribute a
            ON a.attrelid = i.indrelid AND a.attnum = ANY(i.indkey)
         WHERE i.indrelid = '"$schema"."$table"'::regclass
           AND i.indisprimary
      ''');
      return r.rows.map((row) => row[0]?.toString() ?? '').where((s) => s.isNotEmpty).toList();
    }
    return [];
  }

  Future<List<TableInfo>> listTablesForDatabase(String schema) async {
    _ensureConnected();
    if (isMysql) {
      final r = await runQuery('''
        SELECT table_schema, table_name, table_rows
          FROM information_schema.tables
         WHERE table_schema = '$schema'
         ORDER BY table_name
      ''');
      return r.rows
          .map((row) => TableInfo(
                schema: row[0]?.toString() ?? '',
                name: row[1]?.toString() ?? '',
                rowCountEstimate: (row[2] is int)
                    ? row[2] as int
                    : int.tryParse(row[2]?.toString() ?? ''),
              ))
          .toList();
    }
    if (isPostgres) {
      final r = await runQuery('''
        SELECT schemaname, tablename
          FROM pg_catalog.pg_tables
         WHERE schemaname = '$schema'
         ORDER BY tablename
      ''');
      return r.rows
          .map((row) => TableInfo(
                schema: row[0]?.toString() ?? '',
                name: row[1]?.toString() ?? '',
                rowCountEstimate: null,
              ))
          .toList();
    }
    return [];
  }

  Future<List<TableInfo>> listTables() async {
    _ensureConnected();
    if (isMysql) {
      final String sql;
      if (databaseName.isNotEmpty) {
        sql = '''
          SELECT table_schema, table_name, table_rows
            FROM information_schema.tables
           WHERE table_schema = '$databaseName'
           ORDER BY table_name
        ''';
      } else {
        // No database selected — show all user tables across all schemas.
        sql = '''
          SELECT table_schema, table_name, table_rows
            FROM information_schema.tables
           WHERE table_schema NOT IN ('information_schema','performance_schema','mysql','sys')
           ORDER BY table_schema, table_name
        ''';
      }
      final r = await runQuery(sql);
      return r.rows.map((row) => TableInfo(
        schema: row[0]?.toString() ?? '',
        name: row[1]?.toString() ?? '',
        rowCountEstimate: (row[2] is int) ? row[2] as int : int.tryParse(row[2]?.toString() ?? ''),
      )).toList();
    }
    if (isPostgres) {
      const sql = '''
        SELECT schemaname, tablename
          FROM pg_catalog.pg_tables
         WHERE schemaname NOT IN ('pg_catalog', 'information_schema')
         ORDER BY schemaname, tablename
      ''';
      final r = await runQuery(sql);
      return r.rows.map((row) => TableInfo(
        schema: row[0]?.toString() ?? '',
        name: row[1]?.toString() ?? '',
        rowCountEstimate: null,
      )).toList();
    }
    return const [];
  }

  Future<List<ColumnInfo>> describeTable(String schema, String table) async {
    _ensureConnected();
    if (isMysql) {
      final sql = '''
        SELECT column_name, column_type, is_nullable
          FROM information_schema.columns
         WHERE table_schema = '$schema' AND table_name = '$table'
         ORDER BY ordinal_position
      ''';
      final r = await runQuery(sql);
      return r.rows.map((row) => ColumnInfo(
        name: row[0]?.toString() ?? '',
        type: row[1]?.toString() ?? '',
        nullable: (row[2]?.toString().toUpperCase() ?? '') == 'YES',
      )).toList();
    }
    if (isPostgres) {
      final sql = '''
        SELECT column_name, data_type, is_nullable
          FROM information_schema.columns
         WHERE table_schema = '$schema' AND table_name = '$table'
         ORDER BY ordinal_position
      ''';
      final r = await runQuery(sql);
      return r.rows.map((row) => ColumnInfo(
        name: row[0]?.toString() ?? '',
        type: row[1]?.toString() ?? '',
        nullable: (row[2]?.toString().toUpperCase() ?? '') == 'YES',
      )).toList();
    }
    return const [];
  }

  // ─── Query execution ────────────────────────────────────────────────────

  Future<QueryResult> runQuery(String sql) async {
    _ensureConnected();
    final sw = Stopwatch()..start();
    try {
      if (isMysql) {
        final rs = await _mysqlConn!.execute(sql);
        sw.stop();
        final cols = rs.cols.map((c) => c.name).toList();
        final rows = <List<Object?>>[];
        for (final r in rs.rows) {
          rows.add(cols.map<Object?>((c) => r.colByName(c)).toList());
        }
        return QueryResult(
          columns: cols,
          rows: rows,
          affected: rs.affectedRows.toInt(),
          elapsed: sw.elapsed,
        );
      }
      if (isPostgres) {
        final rs = await _pgConn!.execute(sql);
        sw.stop();
        final cols = rs.schema.columns
            .map((c) => c.columnName ?? '')
            .toList();
        final rows = <List<Object?>>[];
        for (final r in rs) {
          rows.add(r.toList());
        }
        return QueryResult(
          columns: cols,
          rows: rows,
          affected: rs.affectedRows,
          elapsed: sw.elapsed,
        );
      }
    } catch (e) {
      sw.stop();
      throw SqlConnectionException(SqlConnectPhase.query, e.toString(), e);
    }
    throw SqlConnectionException(
        SqlConnectPhase.query, 'Unsupported dialect for runQuery');
  }

  // ─── Helpers ────────────────────────────────────────────────────────────

  int _defaultPort() => isMysql ? 3306 : (isPostgres ? 5432 : 0);

  void _ensureConnected() {
    if (!_connected) {
      throw SqlConnectionException(
          SqlConnectPhase.dbConnect, 'not connected');
    }
  }

  // Phase 2 TODO: add `sql_sqlite` path. Will construct a
  // `sqflite_common_ffi` database from `_extra['sqlite_path']` and
  // adapt PRAGMA queries into the TableInfo/ColumnInfo shape.
}
