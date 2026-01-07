import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/api_config.dart';
import 'encryption_service.dart';

/// Service for syncing data to/from server
/// All sensitive data is encrypted using email-based encryption
class SyncService {
  static final SyncService _instance = SyncService._internal();
  factory SyncService() {
    print('[SyncService] Factory called, returning instance: ${_instance.hashCode}');
    return _instance;
  }
  SyncService._internal() {
    print('[SyncService] Instance created with hashCode: $hashCode');
  }

  String? _authToken;
  final _encryption = EncryptionService();

  /// 檢查是否有 auth token
  bool get hasAuthToken => _authToken != null;

  void setAuthToken(String token) {
    _authToken = token;
    print('[SyncService] Auth token SET on instance ${hashCode}: ${token.substring(0, 20)}...');
  }

  void clear() {
    _authToken = null;
  }

  // ==================== SSH Keys ====================

  /// Get all SSH keys from server
  Future<List<Map<String, dynamic>>> getSSHKeys() async {
    print('[SyncService] getSSHKeys called, _authToken is ${_authToken == null ? "NULL" : "SET"}');
    if (_authToken == null) return [];

    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/sync/ssh-keys'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          final keys = List<Map<String, dynamic>>.from(data['keys'] ?? []);
          // Decrypt private keys and passphrases
          for (var key in keys) {
            final encryptedKey = key['privateKey'] ?? key['private_key_encrypted'];
            if (encryptedKey != null && _encryption.isInitialized) {
              try {
                key['privateKey'] = _encryption.decrypt(encryptedKey);
              } catch (e) {
                key['privateKey'] = null;
              }
            }
            // Decrypt passphrase if present
            final encryptedPassphrase = key['passphrase'] ?? key['passphrase_encrypted'];
            if (encryptedPassphrase != null && _encryption.isInitialized) {
              try {
                key['passphrase'] = _encryption.decrypt(encryptedPassphrase);
              } catch (e) {
                key['passphrase'] = null;
              }
            }
          }
          return keys;
        }
      }
    } catch (e) {
      print('[SyncService] Error getting SSH keys: $e');
    }
    return [];
  }

  /// Save SSH key to server
  Future<bool> saveSSHKey({
    required String name,
    required String keyType,
    required String publicKey,
    required String privateKey,
    bool hasPassphrase = false,
    String? passphrase,  // 新增 passphrase 參數
  }) async {
    print('[SyncService] saveSSHKey called: name=$name');
    print('[SyncService] _authToken is ${_authToken == null ? "NULL" : "SET"}');
    print('[SyncService] _encryption.isInitialized = ${_encryption.isInitialized}');

    if (_authToken == null || !_encryption.isInitialized) {
      print('[SyncService] FAILED: authToken or encryption not ready!');
      return false;
    }

    try {
      // Encrypt private key before sending
      final encryptedPrivateKey = _encryption.encrypt(privateKey);
      // Encrypt passphrase if provided
      final encryptedPassphrase = passphrase != null && passphrase.isNotEmpty
          ? _encryption.encrypt(passphrase)
          : null;

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/sync/ssh-keys'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({
          'name': name,
          'key_type': keyType,
          'public_key': publicKey,
          'private_key_encrypted': encryptedPrivateKey,
          'has_passphrase': hasPassphrase,
          'passphrase_encrypted': encryptedPassphrase,  // 加密後的 passphrase
        }),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
    } catch (e) {
      print('[SyncService] Error saving SSH key: $e');
    }
    return false;
  }

  /// Delete SSH key from server
  Future<bool> deleteSSHKey(int keyId) async {
    if (_authToken == null) return false;

    try {
      final response = await http.delete(
        Uri.parse('${ApiConfig.baseUrl}/sync/ssh-keys/$keyId'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
    } catch (e) {
      print('[SyncService] Error deleting SSH key: $e');
    }
    return false;
  }

  // ==================== Connections ====================

  /// Get all connections from server
  Future<List<Map<String, dynamic>>> getConnections() async {
    print('>>> [SyncService] getConnections CALLED <<<');
    print('[SyncService] authToken: ${_authToken != null ? "SET (${_authToken!.substring(0, 20)}...)" : "NULL"}');

    if (_authToken == null) {
      print('[SyncService] getConnections: No auth token! Returning empty list');
      return [];
    }

    try {
      final url = '${ApiConfig.baseUrl}/sync/connections';
      print('[SyncService] getConnections: Calling $url');
      print('[SyncService] getConnections: Headers: ${ApiConfig.authHeaders(_authToken!)}');

      final response = await http.get(
        Uri.parse(url),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      print('[SyncService] getConnections: Response status ${response.statusCode}');
      print('[SyncService] getConnections: Response body (first 500 chars): ${response.body.substring(0, response.body.length > 500 ? 500 : response.body.length)}');

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final connectionsList = data['connections'] as List?;
        print('[SyncService] getConnections: success=${data['success']}, connections count=${connectionsList?.length ?? 0}');

        if (data['success'] == true) {
          final connections = List<Map<String, dynamic>>.from(connectionsList ?? []);
          print('[SyncService] getConnections: Parsed ${connections.length} connections');

          // 解密密碼
          for (var conn in connections) {
            print('[SyncService] Connection: ${conn['name']}, ssh_key_id: ${conn['ssh_key_id']}');
            if (conn['password_encrypted'] != null && _encryption.isInitialized) {
              try {
                conn['password'] = _encryption.decrypt(conn['password_encrypted']);
              } catch (e) {
                conn['password'] = null;
              }
            }
          }
          print('[SyncService] getConnections: Returning ${connections.length} connections');
          return connections;
        } else {
          print('[SyncService] getConnections: success is not true!');
        }
      } else {
        print('[SyncService] getConnections: Bad status code: ${response.statusCode}');
        print('[SyncService] getConnections: Response body: ${response.body}');
      }
    } catch (e, stackTrace) {
      print('[SyncService] getConnections ERROR: $e');
      print('[SyncService] getConnections Stack: $stackTrace');
    }
    print('[SyncService] getConnections: Returning empty list (fallthrough)');
    return [];
  }

  /// 修復連線中的 SSH 金鑰 ID（將名稱轉換為 ID）
  Future<Map<String, dynamic>?> fixSSHKeyIds() async {
    if (_authToken == null) return null;

    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/sync/connections/fix-ssh-keys'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      print('[SyncService] fixSSHKeyIds: Response status ${response.statusCode}');
      print('[SyncService] fixSSHKeyIds: Response body: ${response.body}');

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data;
      }
    } catch (e) {
      print('[SyncService] Error fixing SSH key IDs: $e');
    }
    return null;
  }

  /// Save connection to server
  Future<Map<String, dynamic>?> saveConnection({
    required String groupName,
    String? groupIcon,
    required String name,
    required String host,
    required int port,
    required String username,
    String? password,
    String authMethod = 'password',
    int? sshKeyId,
    String type = 'SSH',
    dynamic serverId,  // 如果有值就更新，沒有就新增
  }) async {
    if (_authToken == null) return null;

    try {
      // 加密密碼
      String? encryptedPassword;
      if (password != null && password.isNotEmpty && _encryption.isInitialized) {
        encryptedPassword = _encryption.encrypt(password);
      }

      final requestBody = {
        'group_name': groupName,
        'group_icon': groupIcon,
        'name': name,
        'host': host,
        'port': port,
        'username': username,
        'password_encrypted': encryptedPassword,
        'auth_method': authMethod,
        'ssh_key_id': sshKeyId,
        'type': type,
        if (serverId != null) 'id': serverId,  // 用於更新
      };
      print('[SyncService] Saving connection: $name, type: $type, group: $groupName, serverId: $serverId, sshKeyId: $sshKeyId, authMethod: $authMethod');

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/sync/connections'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode(requestBody),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          return data['connection'];
        }
      }
    } catch (e) {
      print('[SyncService] Error saving connection: $e');
    }
    return null;
  }

  /// Delete connection from server
  Future<bool> deleteConnection(dynamic connectionId) async {
    if (_authToken == null) {
      print('[SyncService] deleteConnection: No auth token');
      return false;
    }

    print('[SyncService] Deleting connection ID: $connectionId');

    try {
      final response = await http.delete(
        Uri.parse('${ApiConfig.baseUrl}/sync/connections/$connectionId'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      print('[SyncService] Delete response: ${response.statusCode} - ${response.body}');

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
    } catch (e) {
      print('[SyncService] Error deleting connection: $e');
    }
    return false;
  }

  /// Diagnose connection issues - show current user and database state
  Future<Map<String, dynamic>?> diagnoseConnections() async {
    if (_authToken == null) {
      print('[SyncService] diagnoseConnections: No auth token');
      return null;
    }

    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/sync/connections/diagnose'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      print('[SyncService] Diagnose response: ${response.statusCode} - ${response.body}');

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      print('[SyncService] Error diagnosing connections: $e');
    }
    return null;
  }

  /// Migrate connections from another user to current user
  Future<Map<String, dynamic>?> migrateConnections(int sourceUserId) async {
    if (_authToken == null) {
      print('[SyncService] migrateConnections: No auth token');
      return null;
    }

    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/sync/connections/migrate'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({'source_user_id': sourceUserId}),
      ).timeout(const Duration(seconds: 10));

      print('[SyncService] Migrate response: ${response.statusCode} - ${response.body}');

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      print('[SyncService] Error migrating connections: $e');
    }
    return null;
  }

  /// Sync all local connections to server
  Future<void> syncConnectionsToServer(List<Map<String, dynamic>> localConnections) async {
    for (var conn in localConnections) {
      await saveConnection(
        groupName: conn['group_name'] ?? 'Default',
        groupIcon: conn['group_icon'],
        name: conn['name'] ?? '',
        host: conn['host'] ?? '',
        port: conn['port'] ?? 22,
        username: conn['username'] ?? '',
        authMethod: conn['auth_method'] ?? 'password',
        sshKeyId: conn['ssh_key_id'],
        type: conn['type'] ?? 'SSH',
      );
    }
  }

  // ==================== Settings ====================

  /// Get user settings from server
  Future<Map<String, dynamic>?> getSettings() async {
    if (_authToken == null) return null;

    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/sync/settings'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          return data['settings'];
        }
      }
    } catch (e) {
      print('[SyncService] Error getting settings: $e');
    }
    return null;
  }

  /// Save user settings to server
  Future<bool> saveSettings({
    required String theme,
    required String fontFamily,
    required double fontSize,
    required bool copyOnSelect,
    required String language,
  }) async {
    if (_authToken == null) return false;

    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/sync/settings'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({
          'theme': theme,
          'font_family': fontFamily,
          'font_size': fontSize,
          'copy_on_select': copyOnSelect,
          'language': language,
        }),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
    } catch (e) {
      print('[SyncService] Error saving settings: $e');
    }
    return false;
  }

  // ==================== Groups ====================

  /// Get user groups from server
  Future<List<Map<String, dynamic>>> getGroups() async {
    if (_authToken == null) return [];

    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/sync/groups'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          return List<Map<String, dynamic>>.from(data['groups'] ?? []);
        }
      }
    } catch (e) {
      print('[SyncService] Error getting groups: $e');
    }
    return [];
  }

  /// Save user groups to server
  Future<bool> saveGroups(List<Map<String, dynamic>> groups) async {
    print('[SyncService] ========== saveGroups 開始 ==========');
    print('[SyncService] saveGroups called with ${groups.length} groups');
    print('[SyncService] Groups data: $groups');
    print('[SyncService] authToken: ${_authToken != null ? "SET (${_authToken!.substring(0, 20)}...)" : "NULL"}');

    if (_authToken == null) {
      print('[SyncService] saveGroups: authToken is NULL, skipping!!!');
      return false;
    }

    try {
      final requestBody = jsonEncode({'groups': groups});
      print('[SyncService] Sending groups to server: $requestBody');

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/sync/groups'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: requestBody,
      ).timeout(const Duration(seconds: 10));

      print('[SyncService] saveGroups response: ${response.statusCode} ${response.body}');

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
    } catch (e) {
      print('[SyncService] Error saving groups: $e');
    }
    return false;
  }

  // ==================== Remote Connections (RDP/VNC) ====================

  /// Get remote connections from server
  Future<List<Map<String, dynamic>>> getRemoteConnections() async {
    if (_authToken == null) return [];

    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/remote/connections'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          final connections = List<Map<String, dynamic>>.from(data['connections'] ?? []);
          // 解密密碼
          for (var conn in connections) {
            if (conn['password_encrypted'] != null && _encryption.isInitialized) {
              try {
                conn['password'] = _encryption.decrypt(conn['password_encrypted']);
              } catch (e) {
                conn['password'] = null;
              }
            }
          }
          return connections;
        }
      }
    } catch (e) {
      print('[SyncService] Error getting remote connections: $e');
    }
    return [];
  }

  /// Save remote connection to server
  Future<Map<String, dynamic>?> saveRemoteConnection({
    required String name,
    required String type, // 'rdp' or 'vnc'
    required String host,
    required int port,
    String? username,
    String? password,
    String? domain,
    int colorDepth = 32,
    int screenWidth = 1920,
    int screenHeight = 1080,
    bool fullscreen = false,
  }) async {
    if (_authToken == null) return null;

    try {
      // 加密密碼
      String? encryptedPassword;
      if (password != null && password.isNotEmpty && _encryption.isInitialized) {
        encryptedPassword = _encryption.encrypt(password);
      }

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/remote/connections'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({
          'name': name,
          'type': type,
          'host': host,
          'port': port,
          'username': username,
          'password_encrypted': encryptedPassword,
          'domain': domain,
          'color_depth': colorDepth,
          'screen_width': screenWidth,
          'screen_height': screenHeight,
          'fullscreen': fullscreen,
        }),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          print('[SyncService] Saved remote connection: $name ($type)');
          return data['connection'];
        }
      }
    } catch (e) {
      print('[SyncService] Error saving remote connection: $e');
    }
    return null;
  }

  /// Delete remote connection from server
  Future<bool> deleteRemoteConnection(int connectionId) async {
    if (_authToken == null) return false;

    try {
      final response = await http.delete(
        Uri.parse('${ApiConfig.baseUrl}/remote/connections/$connectionId'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
    } catch (e) {
      print('[SyncService] Error deleting remote connection: $e');
    }
    return false;
  }

  // ==================== AI Settings ====================

  /// Get AI settings from server
  Future<Map<String, dynamic>?> getAISettings() async {
    if (_authToken == null) return null;

    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/ai/settings'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          return data['settings'];
        }
      }
    } catch (e) {
      print('[SyncService] Error getting AI settings: $e');
    }
    return null;
  }

  /// Save AI settings to server
  Future<bool> saveAISettings({
    required String defaultModel,
    String? systemPrompt,
  }) async {
    if (_authToken == null) return false;

    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/ai/settings'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({
          'default_model': defaultModel,
          'system_prompt': systemPrompt,
        }),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        print('[SyncService] Saved AI settings: model=$defaultModel');
        return data['success'] == true;
      }
    } catch (e) {
      print('[SyncService] Error saving AI settings: $e');
    }
    return false;
  }

  /// Sync all data from server (call on login)
  /// Returns all user data: settings (theme, font, language), SSH keys,
  /// connections, groups, remote connections, AI settings
  Future<Map<String, dynamic>> syncAllFromServer() async {
    if (_authToken == null) {
      return {'success': false, 'message': 'No auth token'};
    }

    try {
      // 並行獲取所有資料
      final results = await Future.wait([
        getSettings(),          // theme, font, font_size, language, copy_on_select, shell
        getSSHKeys(),           // SSH 金鑰（私鑰已解密）
        getConnections(),       // SSH/DB 連線（密碼已解密）
        getGroups(),            // 群組設定（圖示、顏色、順序）
        getRemoteConnections(), // RDP/VNC 遠端連線（密碼已解密）
        getAISettings(),        // AI 模型、prompt、權限設定
      ]);

      print('[SyncService] ====== 從伺服器同步完成 ======');
      print('[SyncService] 設定: ${results[0]}');
      print('[SyncService] SSH 金鑰: ${(results[1] as List).length} 個');
      print('[SyncService] 連線: ${(results[2] as List).length} 個');
      print('[SyncService] 群組: ${(results[3] as List).length} 個');
      print('[SyncService] 遠端連線: ${(results[4] as List).length} 個');
      print('[SyncService] AI 設定: ${results[5]}');

      return {
        'success': true,
        'settings': results[0],
        'sshKeys': results[1],
        'connections': results[2],
        'groups': results[3],
        'remoteConnections': results[4],
        'aiSettings': results[5],
      };
    } catch (e) {
      print('[SyncService] Error syncing all data: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Sync all data TO server (call when user makes changes)
  Future<bool> syncAllToServer({
    Map<String, dynamic>? settings,
    List<Map<String, dynamic>>? groups,
  }) async {
    if (_authToken == null) return false;

    try {
      final futures = <Future<bool>>[];

      // 同步設定
      if (settings != null) {
        futures.add(saveSettings(
          theme: settings['theme'] ?? 'Dracula',
          fontFamily: settings['font_family'] ?? 'Fira Code',
          fontSize: (settings['font_size'] ?? 14.0).toDouble(),
          copyOnSelect: settings['copy_on_select'] ?? true,
          language: settings['language'] ?? 'zh',
        ));
      }

      // 同步群組
      if (groups != null) {
        futures.add(saveGroups(groups));
      }

      if (futures.isEmpty) return true;

      final results = await Future.wait(futures);
      return results.every((r) => r);
    } catch (e) {
      print('[SyncService] Error syncing all to server: $e');
      return false;
    }
  }

  // ==================== Session Management ====================

  /// 產生裝置 ID
  String _generateDeviceId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// 取得或建立裝置 ID
  Future<String> _getDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var deviceId = prefs.getString('device_id');
    if (deviceId == null) {
      deviceId = _generateDeviceId();
      await prefs.setString('device_id', deviceId);
    }
    return deviceId;
  }

  /// 取得裝置名稱
  String _getDeviceName() {
    if (Platform.isWindows) return 'Windows Desktop';
    if (Platform.isMacOS) return 'macOS Desktop';
    if (Platform.isLinux) return 'Linux Desktop';
    return 'Unknown Device';
  }

  /// 註冊 session (登入後呼叫)
  /// 返回: null=成功, Map=有其他裝置登入
  Future<Map<String, dynamic>?> registerSession() async {
    if (_authToken == null) return null;

    try {
      final deviceId = await _getDeviceId();
      final deviceName = _getDeviceName();

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/sync/session'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({
          'device_id': deviceId,
          'device_name': deviceName,
        }),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          return null; // 成功
        } else if (data['code'] == 'ANOTHER_DEVICE') {
          return data; // 有其他裝置登入
        }
      }
    } catch (e) {
      print('[SyncService] Error registering session: $e');
    }
    return null;
  }

  /// 強制登入 (踢掉其他裝置)
  Future<bool> forceSession() async {
    if (_authToken == null) return false;

    try {
      final deviceId = await _getDeviceId();
      final deviceName = _getDeviceName();

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/sync/session/force'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({
          'device_id': deviceId,
          'device_name': deviceName,
        }),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
    } catch (e) {
      print('[SyncService] Error forcing session: $e');
    }
    return false;
  }
}
