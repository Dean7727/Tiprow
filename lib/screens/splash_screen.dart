import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/auth_service.dart';
import '../services/encryption_service.dart';
import '../services/sync_service.dart';
import '../services/ai_service.dart';
import 'login_screen.dart';
import 'terminal_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  final _authService = AuthService();
  final _encryptionService = EncryptionService();
  final _syncService = SyncService();
  final _aiService = AIService();
  String _statusText = '正在驗證...';

  @override
  void initState() {
    super.initState();
    _checkAuth();
  }

  Future<void> _checkAuth() async {
    await Future.delayed(const Duration(milliseconds: 500));

    setState(() => _statusText = '正在連接伺服器...');

    final result = await _authService.verifySession();

    if (result.success && result.user != null && result.token != null) {
      setState(() => _statusText = '初始化服務...');

      // 初始化加密服務（用於資料同步加密）
      _encryptionService.initialize(result.user!.email, result.user!.createdAt);

      // 初始化同步服務
      _syncService.setAuthToken(result.token!);

      // 初始化 AI 服務
      _aiService.setAuthToken(result.token!);

      setState(() => _statusText = '同步資料中...');

      // 預先載入同步資料（SSH keys, connections）會在 TerminalScreen 中使用
      await Future.delayed(const Duration(milliseconds: 200));

      setState(() => _statusText = '驗證成功！');
      await Future.delayed(const Duration(milliseconds: 300));

      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (context) => TerminalScreen(user: result.user!),
          ),
        );
      }
    } else {
      setState(() => _statusText = result.message ?? '請登入');
      await Future.delayed(const Duration(milliseconds: 500));

      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (context) => const LoginScreen()),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1E1E2E),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.terminal,
              size: 100,
              color: Colors.blue.shade400,
            ),
            const SizedBox(height: 24),
            Text(
              'Tiprow',
              style: GoogleFonts.firaCode(
                fontSize: 36,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 40),
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.blue.shade400,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _statusText,
              style: GoogleFonts.notoSansTc(
                color: Colors.grey.shade400,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
