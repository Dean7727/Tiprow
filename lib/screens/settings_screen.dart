import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user.dart';
import '../services/auth_service.dart';
import '../services/localization_service.dart';
import '../services/update_service.dart';
import '../config/api_config.dart';
import 'login_screen.dart';

class SettingsScreen extends StatefulWidget {
  final User user;

  const SettingsScreen({super.key, required this.user});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _authService = AuthService();

  // Settings
  double _fontSize = 14.0;
  String _fontFamily = 'Fira Code';
  bool _copyOnSelect = true;
  String _shellPath = 'powershell.exe';

  // Login History
  List<Map<String, dynamic>> _loginHistory = [];
  bool _isLoadingHistory = false;

  // Active Session
  Map<String, dynamic>? _activeSession;
  bool _isLoadingSession = false;

  // Update
  final _updateService = UpdateService();
  bool _isCheckingUpdate = false;
  bool _isDownloading = false;
  double _downloadProgress = 0.0;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _loadLoginHistory();
    _loadActiveSession();
  }

  Future<void> _loadActiveSession() async {
    setState(() => _isLoadingSession = true);

    try {
      final token = await _authService.getToken();
      if (token == null) return;

      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/sync/session/current'),
        headers: ApiConfig.authHeaders(token),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          setState(() {
            _activeSession = data['session'];
          });
        }
      }
    } catch (e) {
      print('[Settings] Error loading active session: $e');
    }

    setState(() => _isLoadingSession = false);
  }

  Future<void> _loadLoginHistory() async {
    setState(() => _isLoadingHistory = true);

    try {
      final token = await _authService.getToken();
      if (token == null) return;

      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/user/login-history?limit=10'),
        headers: ApiConfig.authHeaders(token),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          setState(() {
            _loginHistory = List<Map<String, dynamic>>.from(data['history'] ?? []);
          });
        }
      }
    } catch (e) {
      print('[Settings] Error loading login history: $e');
    }

    setState(() => _isLoadingHistory = false);
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _fontSize = prefs.getDouble('font_size') ?? 14.0;
      _fontFamily = prefs.getString('font_family') ?? 'Fira Code';
      _copyOnSelect = prefs.getBool('copy_on_select') ?? true;
      _shellPath = prefs.getString('shell_path') ?? 'powershell.exe';
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('font_size', _fontSize);
    await prefs.setString('font_family', _fontFamily);
    await prefs.setBool('copy_on_select', _copyOnSelect);
    await prefs.setString('shell_path', _shellPath);
  }

  Future<void> _logout() async {
    await _authService.logout();
    if (mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => const LoginScreen()),
        (route) => false,
      );
    }
  }

  Future<void> _checkForUpdates() async {
    setState(() => _isCheckingUpdate = true);

    try {
      final updateInfo = await _updateService.checkForUpdates();

      if (!mounted) return;

      if (updateInfo == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('無法檢查更新，請稍後再試')),
        );
        return;
      }

      if (updateInfo.hasUpdate) {
        // Show update dialog
        final shouldUpdate = await showDialog<bool>(
          context: context,
          barrierDismissible: !updateInfo.forceUpdate,
          builder: (context) => AlertDialog(
            backgroundColor: const Color(0xFF2A2A3E),
            title: Row(
              children: [
                Icon(Icons.system_update, color: Colors.blue.shade400),
                const SizedBox(width: 8),
                Text(
                  updateInfo.forceUpdate ? '必須更新' : '有新版本可用',
                  style: const TextStyle(color: Colors.white),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '版本 ${updateInfo.latestVersion}',
                  style: TextStyle(color: Colors.grey.shade300, fontSize: 14),
                ),
                const SizedBox(height: 8),
                Text(
                  '大小: ${updateInfo.fileSize}',
                  style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                ),
                Text(
                  '發布日期: ${updateInfo.releaseDate}',
                  style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                ),
                const SizedBox(height: 16),
                Text(
                  '更新內容:',
                  style: TextStyle(color: Colors.grey.shade300, fontSize: 13),
                ),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1E2E),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    updateInfo.releaseNotes,
                    style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                  ),
                ),
              ],
            ),
            actions: [
              if (!updateInfo.forceUpdate)
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text('稍後', style: TextStyle(color: Colors.grey.shade400)),
                ),
              ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue.shade700,
                ),
                child: const Text('立即更新'),
              ),
            ],
          ),
        );

        if (shouldUpdate == true) {
          // Start download
          setState(() {
            _isDownloading = true;
            _downloadProgress = 0.0;
          });

          await _updateService.downloadAndInstall(
            updateInfo.downloadUrl,
            onProgress: (progress) {
              if (mounted) {
                setState(() => _downloadProgress = progress);
              }
            },
          );
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('目前已是最新版本')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('檢查更新失敗: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isCheckingUpdate = false;
          _isDownloading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1E1E2E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Text(t('settings'), style: GoogleFonts.notoSansTc(color: Colors.white)),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // User Info Section
          _buildSection(
            t('account'),
            [
              _buildInfoTile(t('email'), widget.user.email),
              _buildInfoTile(t('username'), widget.user.username),
              _buildInfoTile(t('license'), widget.user.license.statusText),
              if (widget.user.isTrial)
                _buildInfoTile(t('remaining_days'), '${widget.user.remainingDays} ${t('days')}'),
            ],
          ),

          const SizedBox(height: 24),

          // Terminal Settings
          _buildSection(
            t('terminal'),
            [
              _buildSliderTile(
                t('font_size'),
                _fontSize,
                10.0,
                24.0,
                (value) {
                  setState(() => _fontSize = value);
                  _saveSettings();
                },
              ),
              _buildDropdownTile(
                t('font_family'),
                _fontFamily,
                ['Fira Code', 'JetBrains Mono', 'Consolas', 'Courier New'],
                (value) {
                  setState(() => _fontFamily = value!);
                  _saveSettings();
                },
              ),
              _buildSwitchTile(
                t('copy_on_select'),
                t('auto_copy_description'),
                _copyOnSelect,
                (value) {
                  setState(() => _copyOnSelect = value);
                  _saveSettings();
                },
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Shell Settings
          _buildSection(
            t('shell'),
            [
              _buildDropdownTile(
                t('default_shell'),
                _shellPath,
                ['powershell.exe', 'cmd.exe', 'wsl.exe', 'bash.exe'],
                (value) {
                  setState(() => _shellPath = value!);
                  _saveSettings();
                },
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Active Session Section (單一登入管理)
          _buildSection(
            '目前登入裝置',
            [
              if (_isLoadingSession)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_activeSession == null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '尚無活躍的登入裝置',
                    style: TextStyle(color: Colors.grey.shade500),
                  ),
                )
              else
                _buildActiveSessionTile(_activeSession!),
            ],
          ),

          const SizedBox(height: 24),

          // Login History Section
          _buildSection(
            '登入紀錄',
            [
              if (_isLoadingHistory)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_loginHistory.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '尚無登入紀錄',
                    style: TextStyle(color: Colors.grey.shade500),
                  ),
                )
              else
                ..._loginHistory.map((record) => _buildLoginHistoryTile(record)),
            ],
          ),

          const SizedBox(height: 24),

          // Update Section
          _buildSection(
            '更新',
            [
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.blue.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.system_update, color: Colors.blue.shade400, size: 20),
                ),
                title: Text('目前版本', style: TextStyle(color: Colors.grey.shade400, fontSize: 13)),
                subtitle: Text(
                  'v${UpdateService.currentVersion} (Build ${UpdateService.buildNumber})',
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
                trailing: _isCheckingUpdate
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : _isDownloading
                        ? SizedBox(
                            width: 100,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                LinearProgressIndicator(value: _downloadProgress),
                                const SizedBox(height: 4),
                                Text(
                                  '${(_downloadProgress * 100).toInt()}%',
                                  style: TextStyle(color: Colors.grey.shade400, fontSize: 10),
                                ),
                              ],
                            ),
                          )
                        : ElevatedButton(
                            onPressed: _checkForUpdates,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.blue.shade700,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            ),
                            child: const Text('檢查更新', style: TextStyle(fontSize: 12)),
                          ),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Logout Button
          Center(
            child: ElevatedButton.icon(
              onPressed: _logout,
              icon: const Icon(Icons.logout),
              label: Text(t('logout')),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
              ),
            ),
          ),

          const SizedBox(height: 40),

          // Version Info
          Center(
            child: Text(
              t('version'),
              textAlign: TextAlign.center,
              style: GoogleFonts.notoSansTc(
                color: Colors.grey.shade600,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSection(String title, List<Widget> children) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: GoogleFonts.notoSansTc(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: const Color(0xFF2A2A3E),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(children: children),
        ),
      ],
    );
  }

  Widget _buildInfoTile(String label, String value) {
    return ListTile(
      title: Text(label, style: TextStyle(color: Colors.grey.shade400, fontSize: 13)),
      trailing: Text(value, style: const TextStyle(color: Colors.white, fontSize: 13)),
    );
  }

  Widget _buildSliderTile(String label, double value, double min, double max, ValueChanged<double> onChanged) {
    return ListTile(
      title: Text(label, style: TextStyle(color: Colors.grey.shade400, fontSize: 13)),
      trailing: SizedBox(
        width: 200,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(
              child: Slider(
                value: value,
                min: min,
                max: max,
                activeColor: Colors.blue.shade400,
                onChanged: onChanged,
              ),
            ),
            Text(
              value.toStringAsFixed(0),
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDropdownTile(String label, String value, List<String> items, ValueChanged<String?> onChanged) {
    return ListTile(
      title: Text(label, style: TextStyle(color: Colors.grey.shade400, fontSize: 13)),
      trailing: DropdownButton<String>(
        value: value,
        dropdownColor: const Color(0xFF3A3A4E),
        style: const TextStyle(color: Colors.white, fontSize: 13),
        underline: const SizedBox(),
        items: items.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
        onChanged: onChanged,
      ),
    );
  }

  Widget _buildSwitchTile(String title, String subtitle, bool value, ValueChanged<bool> onChanged) {
    return SwitchListTile(
      title: Text(title, style: TextStyle(color: Colors.grey.shade400, fontSize: 13)),
      subtitle: Text(subtitle, style: TextStyle(color: Colors.grey.shade600, fontSize: 11)),
      value: value,
      activeColor: Colors.blue.shade400,
      onChanged: onChanged,
    );
  }

  Widget _buildActiveSessionTile(Map<String, dynamic> session) {
    final deviceName = session['device_name'] ?? 'Unknown Device';
    final ip = session['ip_address'] ?? 'Unknown';
    final city = session['city'] ?? 'Unknown';
    final country = session['country'] ?? 'Unknown';
    final lastActive = session['last_active'] != null
        ? DateTime.parse(session['last_active']).toLocal()
        : null;

    // 判斷裝置圖示
    IconData icon = Icons.computer;
    if (deviceName.toLowerCase().contains('windows')) {
      icon = Icons.laptop_windows;
    } else if (deviceName.toLowerCase().contains('mac')) {
      icon = Icons.laptop_mac;
    } else if (deviceName.toLowerCase().contains('linux')) {
      icon = Icons.laptop_chromebook;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: Colors.green.withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: Colors.green.shade400, size: 24),
            ),
            title: Row(
              children: [
                Text(
                  deviceName,
                  style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w500),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.green.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '目前裝置',
                    style: TextStyle(color: Colors.green.shade400, fontSize: 10),
                  ),
                ),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 4),
                Text(
                  '$city, $country',
                  style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                ),
                Text(
                  'IP: $ip',
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                ),
                if (lastActive != null)
                  Text(
                    '最後活動: ${_formatLoginTime(lastActive)}',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                  ),
              ],
            ),
            isThreeLine: true,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  '此帳號僅允許單一裝置登入。如果您在其他裝置登入，此裝置將自動登出。',
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLoginHistoryTile(Map<String, dynamic> record) {
    final ip = record['ip'] ?? 'Unknown';
    final city = record['city'] ?? 'Unknown';
    final country = record['country'] ?? 'Unknown';
    final deviceType = record['deviceType'] ?? 'Unknown';
    final os = record['os'] ?? 'Unknown';
    final browser = record['browser'] ?? 'Unknown';
    final loginAt = record['loginAt'] != null
        ? DateTime.parse(record['loginAt']).toLocal()
        : null;

    // 選擇圖示
    IconData icon;
    if (deviceType == 'Mobile') {
      icon = Icons.phone_android;
    } else if (deviceType == 'Tablet') {
      icon = Icons.tablet;
    } else {
      icon = Icons.computer;
    }

    return ListTile(
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: Colors.blue.withOpacity(0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: Colors.blue.shade400, size: 20),
      ),
      title: Text(
        '$city, $country',
        style: const TextStyle(color: Colors.white, fontSize: 13),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$os • $browser',
            style: TextStyle(color: Colors.grey.shade500, fontSize: 11),
          ),
          Text(
            'IP: $ip',
            style: TextStyle(color: Colors.grey.shade600, fontSize: 10),
          ),
        ],
      ),
      trailing: loginAt != null
          ? Text(
              _formatLoginTime(loginAt),
              style: TextStyle(color: Colors.grey.shade500, fontSize: 11),
            )
          : null,
      isThreeLine: true,
    );
  }

  String _formatLoginTime(DateTime time) {
    final now = DateTime.now();
    final diff = now.difference(time);

    if (diff.inMinutes < 1) {
      return '剛剛';
    } else if (diff.inMinutes < 60) {
      return '${diff.inMinutes} 分鐘前';
    } else if (diff.inHours < 24) {
      return '${diff.inHours} 小時前';
    } else if (diff.inDays < 7) {
      return '${diff.inDays} 天前';
    } else {
      return '${time.month}/${time.day} ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    }
  }
}
