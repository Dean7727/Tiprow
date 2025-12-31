class ApiConfig {
  // TODO: 上線時改成你的正式 API 網址
  // 使用 ngrok 轉發地址
  static const String baseUrl = 'https://techgenius.tiprow.ngrok.app/api';

  // OAuth callback URL (遠端伺服器處理)
  static String get oauthCallbackUrl => '$baseUrl/auth/callback';

  // API Endpoints
  static const String login = '/auth/login';
  static const String register = '/auth/register';
  static const String verifyToken = '/auth/verify';
  static const String refreshToken = '/auth/refresh';
  static const String userInfo = '/user/me';
  static const String oauthToken = '/auth/oauth/token';  // 輪詢取得 token

  // Headers
  static Map<String, String> get headers => {
    'Content-Type': 'application/json',
  };

  static Map<String, String> authHeaders(String token) => {
    'Content-Type': 'application/json',
    'Authorization': 'Bearer $token',
  };
}
