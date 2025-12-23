import 'dart:async';
import 'dart:io';

class LocalAuthServer {
  HttpServer? _server;
  final Completer<String?> _tokenCompleter = Completer<String?>();

  /// 啟動本地伺服器等待 OAuth 回調
  Future<String?> startAndWaitForToken() async {
    try {
      // 啟動本地伺服器
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 9876);
      print('[LocalAuthServer] Started on port 9876');

      // 設定 30 秒超時
      Timer(const Duration(seconds: 120), () {
        if (!_tokenCompleter.isCompleted) {
          _tokenCompleter.complete(null);
          stop();
        }
      });

      // 監聽請求
      _server!.listen((HttpRequest request) async {
        if (request.uri.path == '/callback') {
          final token = request.uri.queryParameters['token'];

          // 回傳成功頁面給瀏覽器
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.html
            ..write('''
<!DOCTYPE html>
<html>
<head>
  <title>Login Success</title>
  <style>
    body {
      font-family: Arial;
      background: #1E1E2E;
      color: white;
      text-align: center;
      padding-top: 100px;
    }
    .success { color: #50FA7B; font-size: 48px; }
  </style>
</head>
<body>
  <div class="success">✓</div>
  <h1>Login Successful!</h1>
  <p>You can close this window and return to Tiprow.</p>
  <script>setTimeout(() => window.close(), 2000);</script>
</body>
</html>
''');
          await request.response.close();

          // 回傳 token
          if (!_tokenCompleter.isCompleted) {
            _tokenCompleter.complete(token);
          }
          stop();
        } else {
          request.response
            ..statusCode = HttpStatus.notFound
            ..write('Not Found');
          await request.response.close();
        }
      });

      return await _tokenCompleter.future;
    } catch (e) {
      print('[LocalAuthServer] Error: $e');
      if (!_tokenCompleter.isCompleted) {
        _tokenCompleter.complete(null);
      }
      return null;
    }
  }

  /// 停止伺服器
  void stop() {
    _server?.close(force: true);
    _server = null;
    print('[LocalAuthServer] Stopped');
  }

  /// 獲取回調 URL
  static String get callbackUrl => 'http://localhost:9876/callback';
}
