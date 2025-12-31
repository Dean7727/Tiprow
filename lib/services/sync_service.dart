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
  factory SyncService() => _instance;
  SyncService._internal();

  String? _authToken;
  final _encryption = EncryptionService();

  void setAuthToken(String token) {
    _authToken = token;
  }

  void clear() {
    _authToken = null;
  }

  // ==================== SSH Keys ====================

  /// Get all SSH keys from server
  Future<List<Map<String, dynamic>>> getSSHKeys() async {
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
          // Decrypt private keys
          for (var key in keys) {
            final encryptedKey = key['privateKey'] ?? key['private_key_encrypted'];
            if (encryptedKey != null && _encryption.isInitialized) {
              try {
                key['privateKey'] = _encryption.decrypt(encryptedKey);
              } catch (e) {
                key['privateKey'] = null;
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
  }) async {
    if (_authToken == null || !_encryption.isInitialized) return false;

    try {
      // Encrypt private key before sending
      final encryptedPrivateKey = _encryption.encrypt(privateKey);

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/sync/ssh-keys'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({
          'name': name,
          'key_type': keyType,
          'public_key': publicKey,
          'private_key_encrypted': encryptedPrivateKey,
          'has_passphrase': hasPassphrase,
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
    if (_authToken == null) return [];

    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/sync/connections'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          final connections = List<Map<String, dynamic>>.from(data['connections'] ?? []);
          // 解密密碼
          for (var conn in connections) {
            print('[SyncService] Loaded connection: ${conn['name']}, type: ${conn['type']}, group: ${conn['group_name']}');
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
      print('[SyncService] Error getting connections: $e');
    }
    return [];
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
      };
      print('[SyncService] Saving connection: $name, type: $type, group: $groupName');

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
