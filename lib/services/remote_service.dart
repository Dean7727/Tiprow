import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';

class RemoteConnection {
  final int id;
  final String name;
  final String type; // 'rdp' or 'vnc'
  final String host;
  final int port;
  final String? username;
  final bool hasPassword;
  final String? password; // Only populated when connecting
  final String? domain;
  final int colorDepth;
  final int screenWidth;
  final int screenHeight;
  final bool fullscreen;
  final bool useWebAccount; // Use Web Account to log in (Azure AD/Microsoft Account)
  final DateTime? lastConnected;
  final DateTime? createdAt;

  RemoteConnection({
    required this.id,
    required this.name,
    required this.type,
    required this.host,
    required this.port,
    this.username,
    this.hasPassword = false,
    this.password,
    this.domain,
    this.colorDepth = 32,
    this.screenWidth = 1920,
    this.screenHeight = 1080,
    this.fullscreen = false,
    this.useWebAccount = false,
    this.lastConnected,
    this.createdAt,
  });

  factory RemoteConnection.fromJson(Map<String, dynamic> json) {
    return RemoteConnection(
      id: json['id'],
      name: json['name'],
      type: json['type'],
      host: json['host'],
      port: json['port'],
      username: json['username'],
      hasPassword: json['has_password'] ?? false,
      password: json['password'],
      domain: json['domain'],
      colorDepth: json['color_depth'] ?? 32,
      screenWidth: json['screen_width'] ?? 1920,
      screenHeight: json['screen_height'] ?? 1080,
      fullscreen: json['fullscreen'] ?? false,
      useWebAccount: json['use_web_account'] ?? false,
      lastConnected: json['last_connected'] != null
          ? DateTime.parse(json['last_connected'])
          : null,
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'type': type,
      'host': host,
      'port': port,
      'username': username,
      'password': password,
      'domain': domain,
      'color_depth': colorDepth,
      'screen_width': screenWidth,
      'screen_height': screenHeight,
      'fullscreen': fullscreen,
      'use_web_account': useWebAccount,
    };
  }
}

class RemoteService {
  String? _authToken;

  // Singleton
  static final RemoteService _instance = RemoteService._internal();
  factory RemoteService() => _instance;
  RemoteService._internal();

  void setAuthToken(String token) {
    _authToken = token;
  }

  /// 獲取所有遠端連線
  Future<List<RemoteConnection>> getConnections({String? type}) async {
    if (_authToken == null) return [];

    try {
      String url = '${ApiConfig.baseUrl}/remote/connections';
      if (type != null) {
        url += '?type=$type';
      }

      final response = await http.get(
        Uri.parse(url),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          return (data['connections'] as List)
              .map((c) => RemoteConnection.fromJson(c))
              .toList();
        }
      }
    } catch (e) {
      print('[RemoteService] Error getting connections: $e');
    }
    return [];
  }

  /// 建立新連線
  Future<RemoteConnection?> createConnection(RemoteConnection connection) async {
    if (_authToken == null) {
      print('[RemoteService] createConnection failed: auth token is null');
      return null;
    }

    try {
      final url = '${ApiConfig.baseUrl}/remote/connections';
      print('[RemoteService] Creating connection: POST $url');
      print('[RemoteService] Connection data: ${connection.toJson()}');

      final response = await http.post(
        Uri.parse(url),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode(connection.toJson()),
      ).timeout(const Duration(seconds: 10));

      print('[RemoteService] Response status: ${response.statusCode}');
      print('[RemoteService] Response body: ${response.body}');

      if (response.statusCode == 201) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['connection'] != null) {
          return RemoteConnection(
            id: data['connection']['id'],
            name: data['connection']['name'],
            type: data['connection']['type'],
            host: data['connection']['host'],
            port: data['connection']['port'],
          );
        } else {
          print('[RemoteService] Response success=${data['success']}, connection=${data['connection']}');
        }
      } else {
        print('[RemoteService] Unexpected status code: ${response.statusCode}');
      }
    } catch (e, stack) {
      print('[RemoteService] Error creating connection: $e');
      print('[RemoteService] Stack: $stack');
    }
    return null;
  }

  /// 更新連線
  Future<bool> updateConnection(int id, Map<String, dynamic> updates) async {
    if (_authToken == null) return false;

    try {
      final response = await http.put(
        Uri.parse('${ApiConfig.baseUrl}/remote/connections/$id'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode(updates),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
    } catch (e) {
      print('[RemoteService] Error updating connection: $e');
    }
    return false;
  }

  /// 刪除連線
  Future<bool> deleteConnection(int id) async {
    if (_authToken == null) return false;

    try {
      final response = await http.delete(
        Uri.parse('${ApiConfig.baseUrl}/remote/connections/$id'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
    } catch (e) {
      print('[RemoteService] Error deleting connection: $e');
    }
    return false;
  }

  /// 取得連線資訊（包含密碼）並標記為已連線
  Future<RemoteConnection?> connect(int id) async {
    if (_authToken == null) return null;

    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/remote/connections/$id/connect'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['connection'] != null) {
          return RemoteConnection.fromJson(data['connection']);
        }
      }
    } catch (e) {
      print('[RemoteService] Error connecting: $e');
    }
    return null;
  }

  /// 啟動 RDP 連線 (Windows)
  Future<bool> launchRDP(RemoteConnection connection) async {
    try {
      // 建立 .rdp 檔案在使用者 temp 目錄
      final tempDir = Directory.systemTemp;
      final rdpFilePath = '${tempDir.path}${Platform.pathSeparator}tiprow_rdp_${connection.id}.rdp';
      final rdpFile = File(rdpFilePath);

      print('[RemoteService] Creating RDP file: $rdpFilePath');
      print('[RemoteService] Host: ${connection.host}:${connection.port}');
      print('[RemoteService] Username: ${connection.username}');
      print('[RemoteService] Has password: ${connection.password != null && connection.password!.isNotEmpty}');

      // RDP 內容 - 使用標準 RDP 格式
      final webAccountSettings = connection.useWebAccount
          ? '''enablecredsspsupport:i:0
enablerdsaadauth:i:1
'''
          : '';

      final rdpContent = '''full address:s:${connection.host}:${connection.port}
username:s:${connection.username ?? ''}
screen mode id:i:${connection.fullscreen ? 2 : 1}
desktopwidth:i:${connection.screenWidth}
desktopheight:i:${connection.screenHeight}
session bpp:i:${connection.colorDepth}
domain:s:${connection.domain ?? ''}
prompt for credentials:i:${connection.password != null && connection.password!.isNotEmpty ? 0 : 1}
authentication level:i:2
negotiate security layer:i:1
$webAccountSettings''';

      await rdpFile.writeAsString(rdpContent);
      print('[RemoteService] RDP file created successfully');

      // 使用 cmdkey 儲存認證 (如果有密碼)
      if (connection.password != null && connection.password!.isNotEmpty) {
        final target = 'TERMSRV/${connection.host}';
        print('[RemoteService] Storing credentials for: $target');

        final cmdkeyResult = await Process.run('cmdkey', [
          '/generic:$target',
          '/user:${connection.username ?? ''}',
          '/pass:${connection.password!}',
        ]);

        print('[RemoteService] cmdkey exit code: ${cmdkeyResult.exitCode}');
        if (cmdkeyResult.exitCode != 0) {
          print('[RemoteService] cmdkey stderr: ${cmdkeyResult.stderr}');
        }
      }

      // 啟動 mstsc
      print('[RemoteService] Starting mstsc with file: $rdpFilePath');
      await Process.start('mstsc', [rdpFilePath], runInShell: true);

      // 等待一下讓 mstsc 讀取檔案
      await Future.delayed(const Duration(seconds: 3));

      // 刪除臨時 .rdp 檔案
      try {
        if (await rdpFile.exists()) {
          await rdpFile.delete();
          print('[RemoteService] RDP file deleted');
        }
      } catch (e) {
        print('[RemoteService] Could not delete RDP file: $e');
      }

      return true;
    } catch (e, stack) {
      print('[RemoteService] Error launching RDP: $e');
      print('[RemoteService] Stack trace: $stack');
      return false;
    }
  }

  /// 啟動 VNC 連線
  Future<bool> launchVNC(RemoteConnection connection) async {
    try {
      print('[RemoteService] Launching VNC to ${connection.host}:${connection.port}');

      // 嘗試尋找已安裝的 VNC 客戶端
      final vncViewers = [
        'C:\\Program Files\\TightVNC\\tvnviewer.exe',
        'C:\\Program Files (x86)\\TightVNC\\tvnviewer.exe',
        'C:\\Program Files\\RealVNC\\VNC Viewer\\vncviewer.exe',
        'C:\\Program Files (x86)\\RealVNC\\VNC Viewer\\vncviewer.exe',
        'C:\\Program Files\\TigerVNC\\vncviewer.exe',
        'C:\\Program Files (x86)\\TigerVNC\\vncviewer.exe',
        // UltraVNC
        'C:\\Program Files\\uvnc bvba\\UltraVNC\\vncviewer.exe',
        'C:\\Program Files (x86)\\uvnc bvba\\UltraVNC\\vncviewer.exe',
      ];

      String? vncPath;
      for (final path in vncViewers) {
        if (await File(path).exists()) {
          vncPath = path;
          print('[RemoteService] Found VNC client: $path');
          break;
        }
      }

      if (vncPath != null) {
        // 使用找到的 VNC 客戶端
        final args = <String>['${connection.host}:${connection.port}'];

        // 根據不同的 VNC 客戶端使用不同的密碼參數
        if (connection.password != null && connection.password!.isNotEmpty) {
          if (vncPath.toLowerCase().contains('tightvnc')) {
            args.add('-password=${connection.password}');
          } else if (vncPath.toLowerCase().contains('tigervnc')) {
            args.add('-passwd=${connection.password}');
          }
          // RealVNC 和 UltraVNC 需要手動輸入密碼或預先儲存
        }

        print('[RemoteService] Launching VNC: $vncPath with args: $args');
        await Process.start(vncPath, args, runInShell: true);
        return true;
      } else {
        // 如果沒有找到 VNC 客戶端
        print('[RemoteService] No VNC client found');
        return false;
      }
    } catch (e, stack) {
      print('[RemoteService] Error launching VNC: $e');
      print('[RemoteService] Stack trace: $stack');
      return false;
    }
  }
}
