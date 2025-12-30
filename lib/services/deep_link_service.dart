import 'dart:async';
import 'package:app_links/app_links.dart';

class DeepLinkService {
  static final DeepLinkService _instance = DeepLinkService._internal();
  factory DeepLinkService() => _instance;
  DeepLinkService._internal();

  final AppLinks _appLinks = AppLinks();
  StreamSubscription<Uri>? _linkSubscription;

  // 用於通知 token 接收
  final StreamController<String> _tokenController = StreamController<String>.broadcast();
  Stream<String> get tokenStream => _tokenController.stream;

  // 初始啟動時的 URI
  Uri? _initialUri;
  Uri? get initialUri => _initialUri;

  // 自訂 URL Scheme
  static const String scheme = 'tiprow';
  static const String callbackPath = '/callback';

  // 取得完整的 callback URL (用於 OAuth)
  static String get callbackUrl => '$scheme://$callbackPath';

  // 初始化
  Future<void> initialize() async {
    try {
      // 取得應用程式啟動時的初始 URI
      _initialUri = await _appLinks.getInitialLink();
      if (_initialUri != null) {
        print('[DeepLinkService] Initial URI: $_initialUri');
        _handleUri(_initialUri!);
      }

      // 監聽後續的 URI
      _linkSubscription = _appLinks.uriLinkStream.listen(
        (Uri uri) {
          print('[DeepLinkService] Received URI: $uri');
          _handleUri(uri);
        },
        onError: (err) {
          print('[DeepLinkService] Error: $err');
        },
      );
    } catch (e) {
      print('[DeepLinkService] Init error: $e');
    }
  }

  void _handleUri(Uri uri) {
    // 檢查是否是我們的 scheme
    if (uri.scheme != scheme) return;

    // 處理 callback 路徑
    if (uri.path == callbackPath || uri.path == '/callback') {
      final token = uri.queryParameters['token'];
      if (token != null && token.isNotEmpty) {
        print('[DeepLinkService] Token received: ${token.substring(0, 20)}...');
        _tokenController.add(token);
      }
    }
  }

  // 清理
  void dispose() {
    _linkSubscription?.cancel();
    _tokenController.close();
  }
}
