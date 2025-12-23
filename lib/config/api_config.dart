class ApiConfig {
  // TODO: 上線時改成你的正式 API 網址
  // 使用 127.0.0.1 而非 localhost 以確保 Windows 相容性
  static const String baseUrl = 'http://127.0.0.1:9327/api';

  // API Endpoints
  static const String login = '/auth/login';
  static const String register = '/auth/register';
  static const String verifyToken = '/auth/verify';
  static const String refreshToken = '/auth/refresh';
  static const String userInfo = '/user/me';

  // Headers
  static Map<String, String> get headers => {
    'Content-Type': 'application/json',
  };

  static Map<String, String> authHeaders(String token) => {
    'Content-Type': 'application/json',
    'Authorization': 'Bearer $token',
  };
}
