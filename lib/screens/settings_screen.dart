import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user.dart';
import '../services/auth_service.dart';
import '../services/localization_service.dart';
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

  @override
  void initState() {
    super.initState();
    _loadSettings();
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
}
