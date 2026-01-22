import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/api_config.dart';
import '../models/user.dart';

class AuthResult {
  final bool success;
  final String? message;
  final User? user;
  final String? token;

  AuthResult({
    required this.success,
    this.message,
    this.user,
    this.token,
  });
}

class AuthService {
  static const String _tokenKey = 'auth_token';
  static const String _userKey = 'user_data';

  // 登入
  Future<AuthResult> login(String email, String password) async {
    try {
      print('[AuthService] Attempting login for: $email');
      print('[AuthService] API URL: ${ApiConfig.baseUrl}${ApiConfig.login}');

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}${ApiConfig.login}'),
        headers: ApiConfig.headers,
        body: jsonEncode({
          'email': email,
          'password': password,
        }),
      ).timeout(const Duration(seconds: 15));

      print('[AuthService] Response status: ${response.statusCode}');
      final data = jsonDecode(response.body);

      if (response.statusCode == 200 && data['success'] == true) {
        final token = data['token'];
        final user = User.fromJson(data['user']);

        // 儲存 token 和用戶資料到本地
        await _saveAuthData(token, data['user']);

        // 檢查金鑰是否有效
        if (!user.hasValidLicense) {
          return AuthResult(
            success: false,
            message: '您的授權已過期，請前往網站購買或續約',
          );
        }

        return AuthResult(
          success: true,
          user: user,
          token: token,
        );
      } else {
        return AuthResult(
          success: false,
          message: data['message'] ?? '登入失敗',
        );
      }
    } on TimeoutException {
      print('[AuthService] Login timeout');
      return AuthResult(
        success: false,
        message: '連線逾時，請檢查網路連線後重試',
      );
    } catch (e) {
      print('[AuthService] Login error: $e');
      return AuthResult(
        success: false,
        message: '無法連接伺服器: ${e.toString().substring(0, e.toString().length > 50 ? 50 : e.toString().length)}',
      );
    }
  }

  // Google 登入
  Future<AuthResult> googleLogin({
    required String googleId,
    required String email,
    required String username,
  }) async {
    try {
      print('[AuthService] Google login for: $email');

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/auth/google/app'),
        headers: ApiConfig.headers,
        body: jsonEncode({
          'google_id': googleId,
          'email': email,
          'username': username,
        }),
      ).timeout(const Duration(seconds: 15));

      print('[AuthService] Google login response: ${response.statusCode}');
      final data = jsonDecode(response.body);

      if (response.statusCode == 200 && data['success'] == true) {
        final token = data['token'];
        final user = User.fromJson(data['user']);

        await _saveAuthData(token, data['user']);

        if (!user.hasValidLicense) {
          return AuthResult(
            success: false,
            message: '您的授權已過期，請前往網站購買或續約',
          );
        }

        return AuthResult(
          success: true,
          user: user,
          token: token,
        );
      } else {
        return AuthResult(
          success: false,
          message: data['message'] ?? '登入失敗',
        );
      }
    } catch (e) {
      return AuthResult(
        success: false,
        message: '無法連接伺服器，請檢查網路連線',
      );
    }
  }

  // Discord 登入 (使用 token 從 callback)
  Future<AuthResult> discordLogin(String authCode) async {
    try {
      print('[AuthService] Discord login with code');

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/auth/discord/callback'),
        headers: ApiConfig.headers,
        body: jsonEncode({'code': authCode}),
      ).timeout(const Duration(seconds: 15));

      print('[AuthService] Discord login response: ${response.statusCode}');
      final data = jsonDecode(response.body);

      if (response.statusCode == 200 && data['success'] == true) {
        final token = data['token'];
        final user = User.fromJson(data['user']);

        await _saveAuthData(token, data['user']);

        if (!user.hasValidLicense) {
          return AuthResult(
            success: false,
            message: '您的授權已過期，請前往網站購買或續約',
          );
        }

        return AuthResult(
          success: true,
          user: user,
          token: token,
        );
      } else {
        return AuthResult(
          success: false,
          message: data['message'] ?? '登入失敗',
        );
      }
    } catch (e) {
      return AuthResult(
        success: false,
        message: '無法連接伺服器，請檢查網路連線',
      );
    }
  }

  // 註冊 (保留但不使用)
  Future<AuthResult> register(String email, String username, String password) async {
    try {
      print('[AuthService] Register for: $email');

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}${ApiConfig.register}'),
        headers: ApiConfig.headers,
        body: jsonEncode({
          'email': email,
          'username': username,
          'password': password,
        }),
      ).timeout(const Duration(seconds: 15));

      print('[AuthService] Register response: ${response.statusCode}');
      final data = jsonDecode(response.body);

      if (response.statusCode == 201 && data['success'] == true) {
        final token = data['token'];
        final user = User.fromJson(data['user']);

        await _saveAuthData(token, data['user']);

        return AuthResult(
          success: true,
          user: user,
          token: token,
          message: '註冊成功！您有 14 天免費試用期',
        );
      } else {
        return AuthResult(
          success: false,
          message: data['message'] ?? '註冊失敗',
        );
      }
    } catch (e) {
      return AuthResult(
        success: false,
        message: '無法連接伺服器，請檢查網路連線',
      );
    }
  }

  // 使用 Token 登入（從網頁 OAuth 回調複製的 token）
  Future<AuthResult> verifyAndLogin(String token) async {
    try {
      print('[AuthService] Verifying token: ${token.substring(0, 20)}...');
      print('[AuthService] API URL: ${ApiConfig.baseUrl}${ApiConfig.verifyToken}');

      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}${ApiConfig.verifyToken}'),
        headers: ApiConfig.authHeaders(token),
      ).timeout(const Duration(seconds: 10));

      print('[AuthService] Response status: ${response.statusCode}');
      print('[AuthService] Response body: ${response.body}');

      final data = jsonDecode(response.body);

      if (response.statusCode == 200 && data['success'] == true) {
        final user = User.fromJson(data['user']);

        // 儲存 token 和用戶資料到本地
        await _saveAuthData(token, data['user']);

        // 即使授權過期也允許登入，但顯示警告
        if (!user.hasValidLicense) {
          return AuthResult(
            success: true,  // 允許登入
            user: user,
            token: token,
            message: '您的授權已過期，部分功能將受限。請前往官網續約。',
          );
        }

        return AuthResult(
          success: true,
          user: user,
          token: token,
        );
      } else {
        return AuthResult(
          success: false,
          message: data['message'] ?? 'Invalid token',
        );
      }
    } catch (e) {
      print('[AuthService] Error: $e');
      return AuthResult(
        success: false,
        message: 'Cannot connect to server: $e',
      );
    }
  }

  // 驗證現有 token（App 啟動時呼叫）
  Future<AuthResult> verifySession() async {
    try {
      final token = await getToken();
      if (token == null) {
        return AuthResult(success: false, message: '尚未登入');
      }

      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}${ApiConfig.verifyToken}'),
        headers: ApiConfig.authHeaders(token),
      ).timeout(const Duration(seconds: 10));

      final data = jsonDecode(response.body);

      if (response.statusCode == 200 && data['success'] == true) {
        final user = User.fromJson(data['user']);

        // 更新本地用戶資料
        await _saveAuthData(token, data['user']);

        // 即使授權過期也允許使用，但顯示警告
        if (!user.hasValidLicense) {
          return AuthResult(
            success: true,  // 允許使用
            user: user,
            token: token,
            message: '您的授權已過期，部分功能將受限。',
          );
        }

        return AuthResult(
          success: true,
          user: user,
          token: token,
        );
      } else {
        // Token 無效，清除本地資料
        await logout();
        return AuthResult(
          success: false,
          message: data['message'] ?? '登入已過期，請重新登入',
        );
      }
    } catch (e) {
      // 網路錯誤時，嘗試使用本地快取
      final cachedUser = await getCachedUser();
      if (cachedUser != null) {
        return AuthResult(
          success: true,
          user: cachedUser,
          message: cachedUser.hasValidLicense ? '離線模式' : '離線模式（授權已過期）',
        );
      }
      return AuthResult(
        success: false,
        message: '無法連接伺服器',
      );
    }
  }

  // 登出 - 清除認證資料，但保留用戶數據（等同步到 server 後才安全清除）
  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();

    // 只清除認證資料
    await prefs.remove(_tokenKey);
    await prefs.remove(_userKey);

    // 注意：不清除 ssh_keys 和 connection_groups
    // 因為這些數據可能還沒同步到 server
    // 下次不同帳號登入時，會從 server 載入該帳號的數據覆蓋

    print('[AuthService] Auth data cleared on logout');
  }

  // 取得儲存的 token
  Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_tokenKey);
  }

  // 取得快取的用戶資料
  Future<User?> getCachedUser() async {
    final prefs = await SharedPreferences.getInstance();
    final userJson = prefs.getString(_userKey);
    if (userJson != null) {
      return User.fromJson(jsonDecode(userJson));
    }
    return null;
  }

  // 儲存認證資料
  Future<void> _saveAuthData(String token, Map<String, dynamic> userData) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
    await prefs.setString(_userKey, jsonEncode(userData));
  }
}
