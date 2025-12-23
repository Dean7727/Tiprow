import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/auth_service.dart';
import '../services/local_auth_server.dart';
import '../config/api_config.dart';
import 'terminal_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _authService = AuthService();
  bool _isLoading = false;
  String? _errorMessage;
  String? _statusMessage;

  Future<void> _handleOAuthLogin(String provider) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = 'Starting $provider login...';
    });

    try {
      // 啟動本地伺服器
      final localServer = LocalAuthServer();

      setState(() => _statusMessage = 'Waiting for browser login...');

      // 開啟瀏覽器到 OAuth 頁面（帶上 callback URL）
      final callbackUrl = Uri.encodeComponent(LocalAuthServer.callbackUrl);
      final authUrl = Uri.parse(
        '${ApiConfig.baseUrl}/auth/$provider?callback=$callbackUrl'
      );

      if (await canLaunchUrl(authUrl)) {
        await launchUrl(authUrl, mode: LaunchMode.externalApplication);

        // 等待本地伺服器接收 token
        final token = await localServer.startAndWaitForToken();
        print('[LoginScreen] Received token: ${token?.substring(0, 20) ?? "null"}...');

        if (token != null && token.isNotEmpty) {
          setState(() => _statusMessage = 'Verifying token...');

          // 用 token 登入
          print('[LoginScreen] Calling verifyAndLogin...');
          final result = await _authService.verifyAndLogin(token);
          print('[LoginScreen] Result: success=${result.success}, message=${result.message}');

          if (result.success && result.user != null) {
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
                Icon(
                  Icons.terminal,
                  size: 80,
                  color: Colors.blue.shade400,
                ),
                const SizedBox(height: 16),
                Text(
                  'Tiprow',
                  style: GoogleFonts.firaCode(
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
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
