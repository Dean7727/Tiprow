import 'package:mysql_client/mysql_client.dart';
import 'package:postgres/postgres.dart';

enum DatabaseType { mysql, postgresql, mariadb }

class DatabaseService {
  MySQLConnection? _mysqlConnection;
  Connection? _postgresConnection;
  DatabaseType? _currentType;
  String? _currentDatabase;

  bool get isConnected =>
      (_mysqlConnection != null && _mysqlConnection!.connected) ||
      _postgresConnection != null;
  DatabaseType? get currentType => _currentType;
  String? get currentDatabase => _currentDatabase;

  Future<bool> connectMySQL({
    required String host,
    required int port,
    required String username,
    required String password,
    String? database,
    int timeoutSeconds = 15,
  }) async {
    try {
      print('[MySQL] 嘗試連接 $host:$port 用戶: $username');

      // 先嘗試 SSL 連線（MySQL 8+ caching_sha2_password 需要）
      // 如果失敗再嘗試非 SSL
      try {
        _mysqlConnection = await MySQLConnection.createConnection(
          host: host,
          port: port,
          userName: username,
          password: password,
          databaseName: database,
          secure: true,  // 使用 SSL
          collation: 'utf8mb4_general_ci',
        );
      } catch (sslError) {
        print('[MySQL] SSL 連線失敗，嘗試非 SSL: $sslError');
        _mysqlConnection = await MySQLConnection.createConnection(
          host: host,
          port: port,
          userName: username,
          password: password,
          databaseName: database,
          secure: false,
          collation: 'utf8mb4_general_ci',
        );
      }

      print('[MySQL] 連線物件已建立，正在連接...');

      // 添加連線超時
      await _mysqlConnection!.connect().timeout(
        Duration(seconds: timeoutSeconds),
        onTimeout: () {
          print('[MySQL] 連線逾時 (${timeoutSeconds}s)');
          _mysqlConnection = null;
          throw Exception('連線逾時 (${timeoutSeconds}s)');
        },
      );

      print('[MySQL] 連線成功！');
      _currentType = DatabaseType.mysql;
      _currentDatabase = database;
      return true;
    } catch (e, stackTrace) {
      print('[MySQL] 連線錯誤: $e');
      print('[MySQL] 堆疊: $stackTrace');
      _mysqlConnection = null;
      rethrow;
    }
  }

  Future<bool> connectPostgreSQL({
    required String host,
    required int port,
    required String username,
    required String password,
    String? database,
  }) async {
    try {
      _postgresConnection = await Connection.open(
        Endpoint(
          host: host,
          port: port,
          database: database ?? 'postgres',
          username: username,
          password: password,
        ),
        settings: ConnectionSettings(sslMode: SslMode.disable),
      );
      _currentType = DatabaseType.postgresql;
      _currentDatabase = database ?? 'postgres';
      return true;
    } catch (e) {
      _postgresConnection = null;
      rethrow;
    }
  }

  Future<void> disconnect() async {
    if (_mysqlConnection != null) {
      try {
        // 只有在連線已建立時才關閉
        if (_mysqlConnection!.connected) {
          await _mysqlConnection!.close();
        }
      } catch (e) {
        // 忽略關閉時的錯誤
      }
      _mysqlConnection = null;
    }
    if (_postgresConnection != null) {
      try {
        await _postgresConnection!.close();
      } catch (e) {
        // 忽略關閉時的錯誤
      }
      _postgresConnection = null;
    }
    _currentType = null;
    _currentDatabase = null;
  }

  Future<List<String>> getDatabases() async {
    if (_mysqlConnection != null) {
      final result = await _mysqlConnection!.execute('SHOW DATABASES');
      return result.rows.map((row) => row.colAt(0)?.toString() ?? '').toList();
    } else if (_postgresConnection != null) {
      final result = await _postgresConnection!.execute(
        'SELECT datname FROM pg_database WHERE datistemplate = false',
      );
      return result.map((row) => row[0]?.toString() ?? '').toList();
    }
    return [];
  }

  Future<List<String>> getTables() async {
    if (_mysqlConnection != null) {
      final result = await _mysqlConnection!.execute('SHOW TABLES');
      return result.rows.map((row) => row.colAt(0)?.toString() ?? '').toList();
    } else if (_postgresConnection != null) {
      final result = await _postgresConnection!.execute(
        "SELECT tablename FROM pg_tables WHERE schemaname = 'public'",
      );
      return result.map((row) => row[0]?.toString() ?? '').toList();
    }
    return [];
  }

  Future<QueryResult> executeQuery(String sql) async {
    try {
      if (_mysqlConnection != null) {
        final result = await _mysqlConnection!.execute(sql);

        // Get column names
        List<String> columns = [];
        if (result.rows.isNotEmpty) {
          columns = result.cols.map((col) => col.name).toList();
        }

        // Get rows
        List<List<String>> rows = result.rows.map((row) {
          return row.assoc().values.map((v) => v?.toString() ?? 'NULL').toList();
        }).toList();

        return QueryResult(
          success: true,
          columns: columns,
          rows: rows,
          affectedRows: result.affectedRows.toInt(),
          message: 'Query executed successfully. ${result.affectedRows} rows affected.',
        );
      } else if (_postgresConnection != null) {
        final result = await _postgresConnection!.execute(sql);

        // Get column names from schema
        List<String> columns = [];
        List<List<String>> rows = [];

        if (result.isNotEmpty) {
          // Get column names from the first row's schema
          final schema = result.schema;
          columns = schema.columns.map((col) => col.columnName ?? 'column').toList();

          // Get rows
          rows = result.map((row) {
            return row.toList().map((v) => v?.toString() ?? 'NULL').toList();
          }).toList();
        }

        return QueryResult(
          success: true,
          columns: columns,
          rows: rows,
          affectedRows: result.affectedRows,
          message: 'Query executed successfully. ${result.affectedRows} rows affected.',
        );
      }

      return QueryResult(
        success: false,
        message: 'No database connection',
      );
    } catch (e) {
      return QueryResult(
        success: false,
        message: 'Error: $e',
      );
    }
  }

  Future<void> useDatabase(String database) async {
    if (_mysqlConnection != null) {
      await _mysqlConnection!.execute('USE `$database`');
      _currentDatabase = database;
    } else if (_postgresConnection != null) {
      // PostgreSQL requires reconnection to change database
      // This is a limitation of PostgreSQL
      throw Exception('PostgreSQL requires reconnection to change database');
    }
  }
}

class QueryResult {
  final bool success;
  final List<String> columns;
  final List<List<String>> rows;
  final int affectedRows;
  final String message;

  QueryResult({
    required this.success,
    this.columns = const [],
    this.rows = const [],
    this.affectedRows = 0,
    this.message = '',
  });
}
