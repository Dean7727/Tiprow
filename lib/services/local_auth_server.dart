import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';

class LocalAuthServer {
  final String _sessionId = _generateSessionId();

  static String _generateSessionId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  bool _cancelled = false;

  /// 獲取 session ID
  String get sessionId => _sessionId;

  /// 輪詢伺服器等待 OAuth token
  Future<String?> startAndWaitForToken() async {
    print('[OAuthPoller] Started polling with session: $_sessionId');

    // 輪詢 120 秒，每 2 秒檢查一次
    const maxAttempts = 60;
    const pollInterval = Duration(seconds: 2);

    for (int i = 0; i < maxAttempts && !_cancelled; i++) {
      try {
        final response = await http.get(
          Uri.parse('${ApiConfig.baseUrl}${ApiConfig.oauthToken}?session_id=$_sessionId'),
          headers: ApiConfig.headers,
        ).timeout(const Duration(seconds: 5));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          if (data['token'] != null && data['token'].toString().isNotEmpty) {
            print('[OAuthPoller] Token received');
            return data['token'];
          }
        }
        // 繼續輪詢
      } catch (e) {
        print('[OAuthPoller] Poll error: $e');
      }

      await Future.delayed(pollInterval);
    }

    print('[OAuthPoller] Timeout or cancelled');
    return null;
  }

  /// 取消輪詢
  void stop() {
    _cancelled = true;
    print('[OAuthPoller] Stopped');
  }
}
