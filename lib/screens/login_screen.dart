import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/auth_service.dart';
import '../services/local_auth_server.dart';
import '../services/deep_link_service.dart';
import '../services/encryption_service.dart';
import '../services/sync_service.dart';
import '../services/ai_service.dart';
import '../config/api_config.dart';
import 'terminal_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _authService = AuthService();
  final _deepLinkService = DeepLinkService();
  final _encryptionService = EncryptionService();
  final _syncService = SyncService();
  final _aiService = AIService();
  bool _isLoading = false;
  String? _errorMessage;
  String? _statusMessage;
  StreamSubscription<String>? _deepLinkSubscription;

  @override
  void initState() {
    super.initState();
    _listenForDeepLinks();
    _checkInitialDeepLink();
  }

  @override
  void dispose() {
    _deepLinkSubscription?.cancel();
    super.dispose();
  }

  // 監聽 Deep Link token
  void _listenForDeepLinks() {
    _deepLinkSubscription = _deepLinkService.tokenStream.listen((token) {
      _handleTokenFromDeepLink(token);
    });
  }

  // 檢查是否有初始 Deep Link
  void _checkInitialDeepLink() {
    final initialUri = _deepLinkService.initialUri;
    if (initialUri != null && initialUri.scheme == DeepLinkService.scheme) {
      final token = initialUri.queryParameters['token'];
      if (token != null && token.isNotEmpty) {
        _handleTokenFromDeepLink(token);
      }
    }
  }

  // 處理從 Deep Link 收到的 token
  Future<void> _handleTokenFromDeepLink(String token) async {
    if (_isLoading) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = 'Verifying token...';
    });

    try {
      final result = await _authService.verifyAndLogin(token);

      if (result.success && result.user != null) {
        // 初始化服務
        _encryptionService.initialize(result.user!.email, result.user!.createdAt);
        _syncService.setAuthToken(token);
        _aiService.setAuthToken(token);

        if (mounted) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (context) => TerminalScreen(user: result.user!),
            ),
          );
        }
      } else {
        setState(() {
          _isLoading = false;
          _errorMessage = result.message ?? 'Login failed';
          _statusMessage = null;
        });
      }
    } catch (e) {
      setState(() {
        _isLoading = false;
        _errorMessage = 'Login failed: $e';
        _statusMessage = null;
      });
    }
  }

  Future<void> _handleOAuthLogin(String provider) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = 'Starting $provider login...';
    });

    try {
      // 建立輪詢器
      final authPoller = LocalAuthServer();

      setState(() => _statusMessage = 'Waiting for browser login...');

      // 開啟瀏覽器到 OAuth 頁面（帶上 session_id）
      final authUrl = Uri.parse(
        '${ApiConfig.baseUrl}/auth/$provider?session_id=${authPoller.sessionId}'
      );

      if (await canLaunchUrl(authUrl)) {
        await launchUrl(authUrl, mode: LaunchMode.externalApplication);

        // 輪詢伺服器等待 token
        final token = await authPoller.startAndWaitForToken();
        print('[LoginScreen] Received token: ${token?.substring(0, 20) ?? "null"}...');

        if (token != null && token.isNotEmpty) {
          setState(() => _statusMessage = 'Verifying token...');

          // 用 token 登入
          print('[LoginScreen] Calling verifyAndLogin...');
          final result = await _authService.verifyAndLogin(token);
          print('[LoginScreen] Result: success=${result.success}, message=${result.message}');

          if (result.success && result.user != null) {
            // 初始化服務
            _encryptionService.initialize(result.user!.email, result.user!.createdAt);
            _syncService.setAuthToken(token);
            _aiService.setAuthToken(token);

            // 註冊 session (單一登入限制)
            final sessionResult = await _syncService.registerSession();
            if (sessionResult != null && sessionResult['code'] == 'ANOTHER_DEVICE') {
              // 有其他裝置登入，詢問是否踢掉
              if (mounted) {
                final forceLogin = await _showOtherDeviceDialog(
                  sessionResult['existing_device'] ?? 'Unknown Device'
                );
                if (forceLogin == true) {
                  await _syncService.forceSession();
                } else {
                  setState(() {
                    _isLoading = false;
                    _errorMessage = null;
                    _statusMessage = null;
                  });
                  return;
                }
              }
            }

            if (mounted) {
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(
                  builder: (context) => TerminalScreen(user: result.user!),
                ),
              );
            }
            return;
          } else {
            setState(() {
              _isLoading = false;
              _errorMessage = result.message ?? 'Login failed';
              _statusMessage = null;
            });
          }
        } else {
          setState(() {
            _isLoading = false;
            _errorMessage = 'Login timeout or cancelled';
            _statusMessage = null;
          });
        }
      } else {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Cannot open browser';
          _statusMessage = null;
        });
      }
    } catch (e) {
      setState(() {
        _isLoading = false;
        _errorMessage = 'Login failed: $e';
        _statusMessage = null;
      });
    }
  }

  Future<bool?> _showOtherDeviceDialog(String deviceName) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.orange.shade400),
            const SizedBox(width: 12),
            Text('其他裝置已登入', style: GoogleFonts.notoSansTc(color: Colors.white)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '您的帳號目前已在以下裝置登入：',
              style: TextStyle(color: Colors.grey.shade400),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E2E),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(Icons.computer, color: Colors.blue.shade400),
                  const SizedBox(width: 12),
                  Text(deviceName, style: const TextStyle(color: Colors.white)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '是否要登出該裝置並在此裝置登入？',
              style: TextStyle(color: Colors.grey.shade400),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('取消', style: TextStyle(color: Colors.grey.shade400)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue.shade600,
              foregroundColor: Colors.white,
            ),
            child: const Text('登入此裝置'),
          ),
        ],
      ),
    );
  }

  /// 顯示試用期過期對話框
  Future<void> _showTrialExpiredDialog(String? redirectUrl) async {
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.access_time, color: Colors.red.shade400),
            const SizedBox(width: 12),
            Text('試用期已過期', style: GoogleFonts.notoSansTc(color: Colors.white)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '您的 14 天免費試用已結束。',
              style: TextStyle(color: Colors.grey.shade300, fontSize: 15),
            ),
            const SizedBox(height: 12),
            Text(
              '請購買訂閱以繼續使用 Tiprow 的完整功能：',
              style: TextStyle(color: Colors.grey.shade400, fontSize: 14),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E2E),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.blue.shade600.withOpacity(0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.check_circle, color: Colors.green.shade400, size: 18),
                      const SizedBox(width: 8),
                      const Text('無限 SSH 連線', style: TextStyle(color: Colors.white)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(Icons.check_circle, color: Colors.green.shade400, size: 18),
                      const SizedBox(width: 8),
                      const Text('AI 指令助手', style: TextStyle(color: Colors.white)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(Icons.check_circle, color: Colors.green.shade400, size: 18),
                      const SizedBox(width: 8),
                      const Text('雲端同步設定', style: TextStyle(color: Colors.white)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(Icons.check_circle, color: Colors.green.shade400, size: 18),
                      const SizedBox(width: 8),
                      const Text('多裝置支援', style: TextStyle(color: Colors.white)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('關閉', style: TextStyle(color: Colors.grey.shade400)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(context);
              final url = Uri.parse(redirectUrl ?? 'https://techgenius.tiprow.ngrok.app/#pricing');
              if (await canLaunchUrl(url)) {
                await launchUrl(url, mode: LaunchMode.externalApplication);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue.shade600,
              foregroundColor: Colors.white,
            ),
            child: const Text('查看定價方案'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1E1E2E),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Logo
                Image.asset(
                  'assets/logo.png',
                  width: 80,
                  height: 80,
                ),
                const SizedBox(height: 16),
                Image.asset(
                  'assets/font.png',
                  height: 40,
                ),
                const SizedBox(height: 8),
                Text(
                  'Modern Terminal Application',
                  style: GoogleFonts.notoSansTc(
                    fontSize: 14,
                    color: Colors.grey.shade400,
                  ),
                ),
                const SizedBox(height: 40),

                // Error Message
                if (_errorMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.red.shade300),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline, color: Colors.red.shade300),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(color: Colors.red.shade300),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                ],

                // Loading State
                if (_isLoading) ...[
                  CircularProgressIndicator(color: Colors.blue.shade400),
                  const SizedBox(height: 16),
                  if (_statusMessage != null)
                    Text(
                      _statusMessage!,
                      style: TextStyle(color: Colors.grey.shade400),
                    ),
                  const SizedBox(height: 24),
                ],

                // Login Buttons
                if (!_isLoading) ...[
                  // Google
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed: () => _handleOAuthLogin('google'),
                      icon: Image.network(
                        'https://www.google.com/favicon.ico',
                        height: 24,
                        width: 24,
                        errorBuilder: (_, __, ___) =>
                            const Icon(Icons.g_mobiledata, size: 24),
                      ),
                      label: const Text(
                        'Sign in with Google',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black87,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Discord
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed: () => _handleOAuthLogin('discord'),
                      icon: const Icon(Icons.discord, size: 24),
                      label: const Text(
                        'Sign in with Discord',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF5865F2),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 40),

                  // Info
                  Text(
                    'First login will auto-register\nwith 14-day free trial',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.notoSansTc(
                      fontSize: 12,
                      color: Colors.grey.shade500,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
