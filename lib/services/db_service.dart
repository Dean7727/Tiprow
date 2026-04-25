import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 本地 SQLite 資料庫服務
/// 儲存所有本地設定、連線、金鑰等資料
/// 敏感欄位（password, private_key, token, passphrase）自動加密儲存
class DbService {
  static final DbService _instance = DbService._internal();
  factory DbService() => _instance;
  DbService._internal();

  Database? _db;

  /// 資料庫版本（升級時增加）
  static const int _dbVersion = 1;

  /// 取得資料庫實例
  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _initDatabase();
    return _db!;
  }

  /// 取得資料庫檔案路徑
  Future<String> getDbPath() async {
    final appDir = await getApplicationSupportDirectory();
    return p.join(appDir.path, 'tiprow_personal.db');
  }

  /// 初始化資料庫
  Future<Database> _initDatabase() async {
    // 初始化 FFI（桌面平台需要）
    sqfliteFfiInit();
    final databaseFactory = databaseFactoryFfi;

    // 資料庫路徑
    final appDir = await getApplicationSupportDirectory();
    final dbPath = p.join(appDir.path, 'tiprow_personal.db');

    return await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: _dbVersion,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
  }

  /// 建立資料表
  Future<void> _onCreate(Database db, int version) async {
    // 1. 設定表（key-value）
    await db.execute('''
      CREATE TABLE settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    // 2. 連線群組表
    await db.execute('''
      CREATE TABLE connection_groups (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        icon TEXT DEFAULT 'folder',
        color INTEGER DEFAULT 4280391411,
        sort_order INTEGER DEFAULT 0,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // 3. 連線表
    await db.execute('''
      CREATE TABLE connections (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        group_id INTEGER,
        name TEXT NOT NULL,
        type TEXT NOT NULL DEFAULT 'ssh',
        host TEXT,
        port INTEGER DEFAULT 22,
        username TEXT,
        password TEXT,
        private_key TEXT,
        extra_config TEXT,
        sort_order INTEGER DEFAULT 0,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (group_id) REFERENCES connection_groups(id) ON DELETE SET NULL
      )
    ''');

    // 4. SSH 金鑰表
    await db.execute('''
      CREATE TABLE ssh_keys (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        public_key TEXT,
        private_key TEXT,
        passphrase TEXT,
        key_type TEXT DEFAULT 'rsa',
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // 5. Git 憑證表
    await db.execute('''
      CREATE TABLE git_credentials (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        platform TEXT NOT NULL,
        username TEXT,
        token TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // 6. Git 倉庫表
    await db.execute('''
      CREATE TABLE git_repos (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        credential_id INTEGER,
        name TEXT NOT NULL,
        url TEXT NOT NULL,
        local_path TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (credential_id) REFERENCES git_credentials(id) ON DELETE SET NULL
      )
    ''');

    // 7. AI 對話歷史表
    await db.execute('''
      CREATE TABLE ai_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id TEXT NOT NULL,
        role TEXT NOT NULL,
        content TEXT NOT NULL,
        model TEXT,
        provider TEXT,
        tokens_used INTEGER DEFAULT 0,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // 8. 安全設定表
    await db.execute('''
      CREATE TABLE security (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    // 9. 初始化預設設定值
    final defaults = {
      // 外觀
      'theme_mode': 'dark',
      'terminal_theme': 'Dracula',
      'font_family': 'Fira Code',
      'font_size': '14',
      'language': 'zh_TW',
      // Shell
      'shell_path': Platform.isWindows ? 'powershell.exe' : '/bin/zsh',
      // SFTP
      'sftp_local_path': Platform.isWindows
          ? '${Platform.environment['USERPROFILE'] ?? ''}\\Downloads'
          : '${Platform.environment['HOME'] ?? ''}/Downloads',
      // AI 權限
      'ai_perm_run_commands': 'true',
      'ai_perm_read_files': 'true',
      'ai_perm_modify_files': 'true',
      'ai_perm_require_confirm': 'true',
    };
    for (final entry in defaults.entries) {
      await db.insert('settings', {
        'key': entry.key,
        'value': _simpleEncrypt(entry.value),
      });
    }

  }

  /// 資料庫升級
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    debugPrint('[DB] Upgrading from v$oldVersion to v$newVersion');
    // 未來版本升級邏輯放這裡
  }

  // ==================== 加密輔助 ====================

  static const _sensitiveConnFields = ['name', 'host', 'username', 'password', 'private_key', 'extra_config'];
  static const _sensitiveKeyFields = ['name', 'public_key', 'private_key', 'passphrase'];
  static const _sensitiveCredFields = ['username', 'token', 'platform'];
  static const _sensitiveGroupFields = ['name'];
  static const _sensitiveRepoFields = ['name', 'url', 'local_path'];
  static const _sensitiveAiFields = ['session_id', 'content', 'model', 'provider'];

  // 固定 app-level 加密 key（不依賴 user email，確保一致性）
  static const _appSecret = 'TiprowPersonal_2024_SecureDB';

  /// 確定性加密標記：以此為前綴的欄位才會被解密。沒有前綴一律視為明文。
  /// 舊的 heuristic (base64Decode 試探 + \x00 檢查) 對於明文 "admin123"、
  /// "password"、"12345678" 這類恰好為 4 倍數且全為 base64 字元的字串會
  /// 誤判為密文並 XOR-decrypt 成亂碼，導致 SSH 密碼或 PEM 私鑰被靜默破壞。
  static const _encPrefix = 'ENC1:';

  String _simpleEncrypt(String plain) {
    final bytes = utf8.encode(plain);
    final key = utf8.encode(_appSecret);
    final result = List<int>.generate(bytes.length, (i) => bytes[i] ^ key[i % key.length]);
    return '$_encPrefix${base64Encode(result)}';
  }

  /// 解密單一欄位。
  ///
  /// 規則：
  ///   1. `ENC1:` 前綴 → 一定是我們寫入的密文，嚴格 UTF-8 解碼。
  ///   2. 看起來像 PEM（以 `-----BEGIN` 開頭）或含非 base64 字元 → 直接視為明文。
  ///   3. 其他 base64 樣貌字串 → 嘗試「legacy XOR 解密 + 嚴格 UTF-8」，
  ///      只有成功才採用。嚴格 UTF-8 會過濾掉 "admin123"、"password" 這類
  ///      明文誤判為密文的情況（XOR 結果幾乎必定含非法 UTF-8 byte）。
  ///
  /// 這個實作替換掉原本以 `\x00` 檢查為條件的 heuristic — 後者因為
  /// `utf8.decode(..., allowMalformed: true)` 會產生 U+FFFD 而非 NUL，
  /// 導致常見密碼和 PEM 被靜默 XOR 成亂碼，所有 SSH 連線失敗。
  String _decryptField(String raw) {
    if (raw.startsWith(_encPrefix)) {
      try {
        final encoded = raw.substring(_encPrefix.length);
        return _xorDecryptStrict(encoded);
      } catch (_) {
        return raw;
      }
    }
    // PEM / 明顯非 base64 的內容，直接回傳
    if (raw.startsWith('-----') || raw.contains('\n') || raw.contains(' ')) {
      return raw;
    }
    // 只有當形如 base64（長度為 4 的倍數、字元集合乾淨）才嘗試 legacy 解密
    if (raw.length >= 4 && raw.length % 4 == 0 && _looksLikeBase64(raw)) {
      try {
        final decoded = _xorDecryptStrict(raw);
        // 嚴格 UTF-8 通過 → 幾乎一定是我們的舊密文
        return decoded;
      } catch (_) {
        // 嚴格解不出 UTF-8 → 是明文（或別人加密的資料），保留原樣
      }
    }
    return raw;
  }

  /// 嚴格 UTF-8 的 XOR 解密（allowMalformed=false），失敗會 throw。
  String _xorDecryptStrict(String encoded) {
    final bytes = base64Decode(encoded);
    final key = utf8.encode(_appSecret);
    final result = List<int>.generate(bytes.length, (i) => bytes[i] ^ key[i % key.length]);
    return utf8.decode(result);
  }

  static final _b64Re = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');
  bool _looksLikeBase64(String s) => _b64Re.hasMatch(s);

  Map<String, dynamic> _encryptSensitive(Map<String, dynamic> data, List<String> fields) {
    final result = Map<String, dynamic>.from(data);
    for (final field in fields) {
      if (result[field] != null && result[field].toString().isNotEmpty) {
        final raw = result[field].toString();
        // 已經是密文就不重複加密（避免雙重加密產生無法復原的值）
        if (raw.startsWith(_encPrefix)) continue;
        try { result[field] = _simpleEncrypt(raw); } catch (_) {}
      }
    }
    return result;
  }

  Map<String, dynamic> _decryptSensitive(Map<String, dynamic> data, List<String> fields) {
    final result = Map<String, dynamic>.from(data);
    for (final field in fields) {
      if (result[field] != null && result[field].toString().isNotEmpty) {
        result[field] = _decryptField(result[field].toString());
      }
    }
    return result;
  }

  // ==================== Settings ====================

  /// 儲存設定（值自動加密）
  Future<void> setSetting(String key, String value) async {
    final db = await database;
    await db.insert(
      'settings',
      {'key': key, 'value': _simpleEncrypt(value)},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 讀取設定（自動解密）
  Future<String?> getSetting(String key) async {
    final db = await database;
    final result = await db.query('settings', where: 'key = ?', whereArgs: [key]);
    if (result.isNotEmpty) return _decryptField(result.first['value'] as String);
    return null;
  }

  /// 讀取設定（帶預設值）
  Future<String> getSettingOr(String key, String defaultValue) async {
    return await getSetting(key) ?? defaultValue;
  }

  /// 刪除設定
  Future<void> deleteSetting(String key) async {
    final db = await database;
    await db.delete('settings', where: 'key = ?', whereArgs: [key]);
  }

  /// 讀取所有設定
  Future<Map<String, String>> getAllSettings() async {
    final db = await database;
    final result = await db.query('settings');
    return {for (var row in result) row['key'] as String: row['value'] as String};
  }

  // ── Typed helpers — wrap getSetting/setSetting so callers don't have to
  //   parse strings everywhere. All values still go through the same encrypted
  //   `settings` row, so deleting the DB resets everything in one shot.

  Future<bool> getBool(String key, {bool defaultValue = false}) async {
    final v = await getSetting(key);
    if (v == null) return defaultValue;
    return v == 'true' || v == '1';
  }

  Future<void> setBool(String key, bool value) =>
      setSetting(key, value ? 'true' : 'false');

  Future<int> getInt(String key, {int defaultValue = 0}) async {
    final v = await getSetting(key);
    return int.tryParse(v ?? '') ?? defaultValue;
  }

  Future<void> setInt(String key, int value) =>
      setSetting(key, value.toString());

  Future<double> getDouble(String key, {double defaultValue = 0.0}) async {
    final v = await getSetting(key);
    return double.tryParse(v ?? '') ?? defaultValue;
  }

  Future<void> setDouble(String key, double value) =>
      setSetting(key, value.toString());

  /// Stored as an ARGB int (matches Flutter `Color.value`).
  Future<int?> getColor(String key) async {
    final v = await getSetting(key);
    return int.tryParse(v ?? '');
  }

  Future<void> setColor(String key, int? argb) async {
    if (argb == null) {
      await deleteSetting(key);
    } else {
      await setSetting(key, argb.toString());
    }
  }

  // ==================== Connection Groups ====================

  Future<int> insertGroup(Map<String, dynamic> group) async {
    final db = await database;
    return await db.insert('connection_groups', _encryptSensitive(group, _sensitiveGroupFields));
  }

  Future<List<Map<String, dynamic>>> getGroups() async {
    final db = await database;
    final results = await db.query('connection_groups', orderBy: 'sort_order ASC');
    return results.map((r) => _decryptSensitive(r, _sensitiveGroupFields)).toList();
  }

  Future<void> updateGroup(int id, Map<String, dynamic> data) async {
    final db = await database;
    await db.update('connection_groups', _encryptSensitive(data, _sensitiveGroupFields), where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteGroup(int id) async {
    final db = await database;
    await db.delete('connection_groups', where: 'id = ?', whereArgs: [id]);
  }

  // ==================== Connections ====================

  Future<int> insertConnection(Map<String, dynamic> conn) async {
    final db = await database;
    conn['updated_at'] = DateTime.now().toIso8601String();
    return await db.insert('connections', _encryptSensitive(conn, _sensitiveConnFields));
  }

  Future<List<Map<String, dynamic>>> getConnections({int? groupId}) async {
    final db = await database;
    List<Map<String, dynamic>> results;
    if (groupId != null) {
      results = await db.query('connections', where: 'group_id = ?', whereArgs: [groupId], orderBy: 'sort_order ASC');
    } else {
      results = await db.query('connections', orderBy: 'sort_order ASC');
    }
    return results.map((r) => _decryptSensitive(r, _sensitiveConnFields)).toList();
  }

  Future<void> updateConnection(int id, Map<String, dynamic> data) async {
    final db = await database;
    data['updated_at'] = DateTime.now().toIso8601String();
    await db.update(
      'connections',
      _encryptSensitive(data, _sensitiveConnFields),
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteConnection(int id) async {
    final db = await database;
    await db.delete('connections', where: 'id = ?', whereArgs: [id]);
  }

  /// Fetch a single connection row by id (decrypted). Returns null when
  /// no row matches — used by SqlConnectionService to resolve the SSH
  /// row referenced via `extra_config.ssh_conn_id` when opening a tunnel.
  Future<Map<String, dynamic>?> getConnectionById(int id) async {
    final db = await database;
    final rows = await db.query(
      'connections',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _decryptSensitive(rows.first, _sensitiveConnFields);
  }

  /// Convenience: every existing SSH connection — used to populate the
  /// "tunnel through" dropdown in the Add-SQL-Connection dialog.
  Future<List<Map<String, dynamic>>> getSshConnectionsForTunnel() async {
    final all = await getConnections();
    return all.where((c) => (c['type'] ?? 'ssh') == 'ssh').toList();
  }

  // ==================== SSH Keys ====================

  Future<int> insertSSHKey(Map<String, dynamic> key) async {
    final db = await database;
    return await db.insert('ssh_keys', _encryptSensitive(key, _sensitiveKeyFields));
  }

  Future<List<Map<String, dynamic>>> getSSHKeys() async {
    final db = await database;
    final results = await db.query('ssh_keys', orderBy: 'created_at DESC');
    return results.map((r) => _decryptSensitive(r, _sensitiveKeyFields)).toList();
  }

  Future<void> updateSSHKey(int id, Map<String, dynamic> data) async {
    final db = await database;
    await db.update(
      'ssh_keys',
      _encryptSensitive(data, _sensitiveKeyFields),
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteSSHKey(int id) async {
    final db = await database;
    await db.delete('ssh_keys', where: 'id = ?', whereArgs: [id]);
  }

  // ==================== Git Credentials ====================

  Future<int> insertGitCredential(Map<String, dynamic> cred) async {
    final db = await database;
    return await db.insert('git_credentials', _encryptSensitive(cred, _sensitiveCredFields));
  }

  Future<List<Map<String, dynamic>>> getGitCredentials() async {
    final db = await database;
    final results = await db.query('git_credentials');
    return results.map((r) => _decryptSensitive(r, _sensitiveCredFields)).toList();
  }

  Future<void> deleteGitCredential(int id) async {
    final db = await database;
    await db.delete('git_credentials', where: 'id = ?', whereArgs: [id]);
  }

  // ==================== Git Repos ====================

  Future<int> insertGitRepo(Map<String, dynamic> repo) async {
    final db = await database;
    return await db.insert('git_repos', _encryptSensitive(repo, _sensitiveRepoFields));
  }

  Future<List<Map<String, dynamic>>> getGitRepos({int? credentialId}) async {
    final db = await database;
    final results = credentialId != null
        ? await db.query('git_repos', where: 'credential_id = ?', whereArgs: [credentialId])
        : await db.query('git_repos');
    return results.map((r) => _decryptSensitive(r, _sensitiveRepoFields)).toList();
  }

  Future<void> deleteGitRepo(int id) async {
    final db = await database;
    await db.delete('git_repos', where: 'id = ?', whereArgs: [id]);
  }

  // ==================== AI History ====================

  Future<int> insertAIMessage(Map<String, dynamic> message) async {
    final db = await database;
    return await db.insert('ai_history', _encryptSensitive(message, _sensitiveAiFields));
  }

  Future<List<Map<String, dynamic>>> getAIHistory(String sessionId, {int limit = 50}) async {
    final db = await database;
    final encryptedId = _simpleEncrypt(sessionId);
    // Try both encrypted and plaintext session_id for backward compat
    var results = await db.query(
      'ai_history',
      where: 'session_id = ?',
      whereArgs: [encryptedId],
      orderBy: 'created_at ASC',
      limit: limit,
    );
    if (results.isEmpty) {
      results = await db.query(
        'ai_history',
        where: 'session_id = ?',
        whereArgs: [sessionId],
        orderBy: 'created_at ASC',
        limit: limit,
      );
    }
    return results.map((r) => _decryptSensitive(r, _sensitiveAiFields)).toList();
  }

  Future<List<Map<String, dynamic>>> getAISessions() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT session_id, MIN(created_at) as started_at, COUNT(*) as message_count
      FROM ai_history
      GROUP BY session_id
      ORDER BY started_at DESC
    ''');
    return rows.map((r) => _decryptSensitive(r, ['session_id'])).toList();
  }

  Future<void> deleteAISession(String sessionId) async {
    final db = await database;
    await db.delete('ai_history', where: 'session_id = ?', whereArgs: [sessionId]);
  }

  // ==================== Security ====================

  Future<void> setSecurityValue(String key, String value) async {
    final db = await database;
    await db.insert(
      'security',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getSecurityValue(String key) async {
    final db = await database;
    final result = await db.query('security', where: 'key = ?', whereArgs: [key]);
    if (result.isNotEmpty) return result.first['value'] as String;
    return null;
  }

  // ==================== Utils ====================

  /// 關閉資料庫
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  /// 清空所有資料（重置）
  Future<void> resetAll() async {
    final db = await database;
    await db.delete('settings');
    await db.delete('connections');
    await db.delete('connection_groups');
    await db.delete('ssh_keys');
    await db.delete('git_credentials');
    await db.delete('git_repos');
    await db.delete('ai_history');
    await db.delete('security');
    print('[DB] All data cleared');
  }
}
