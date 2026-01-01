import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

/// RDP 連線畫面 - 提供統一的 RDP 連線介面
class RDPConnectionScreen extends StatefulWidget {
  final String? host;
  final int? port;
  final String? username;
  final String? password;
  final String? domain;
  final String? connectionName;
  final bool fullscreen;
  final int screenWidth;
  final int screenHeight;
  final int colorDepth;
  final bool useWebAccount;

  const RDPConnectionScreen({
    Key? key,
    this.host,
    this.port,
    this.username,
    this.password,
    this.domain,
    this.connectionName,
    this.fullscreen = false,
    this.screenWidth = 1920,
    this.screenHeight = 1080,
    this.colorDepth = 32,
    this.useWebAccount = false,
  }) : super(key: key);

  @override
  State<RDPConnectionScreen> createState() => _RDPConnectionScreenState();
}

class _RDPConnectionScreenState extends State<RDPConnectionScreen> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _hostController;
  late TextEditingController _portController;
  late TextEditingController _usernameController;
  late TextEditingController _passwordController;
  late TextEditingController _domainController;

  bool _isConnecting = false;
  String? _error;
  bool _fullscreen = false;
  bool _useWebAccount = false;
  int _screenWidth = 1920;
  int _screenHeight = 1080;
  int _colorDepth = 32;
  bool _saveCredentials = true;

  @override
  void initState() {
    super.initState();
    _hostController = TextEditingController(text: widget.host);
    _portController = TextEditingController(text: (widget.port ?? 3389).toString());
    _usernameController = TextEditingController(text: widget.username);
    _passwordController = TextEditingController(text: widget.password);
    _domainController = TextEditingController(text: widget.domain);
    _fullscreen = widget.fullscreen;
    _useWebAccount = widget.useWebAccount;
    _screenWidth = widget.screenWidth;
    _screenHeight = widget.screenHeight;
    _colorDepth = widget.colorDepth;
  }

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _domainController.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isConnecting = true;
      _error = null;
    });

    try {
      final host = _hostController.text.trim();
      final port = int.tryParse(_portController.text) ?? 3389;
      final username = _usernameController.text.trim();
      final password = _passwordController.text;
      final domain = _domainController.text.trim();

      if (Platform.isWindows) {
        await _connectWindows(host, port, username, password, domain);
      } else if (Platform.isMacOS) {
        await _connectMacOS(host, port, username, password, domain);
      } else if (Platform.isLinux) {
        await _connectLinux(host, port, username, password, domain);
      } else {
        throw Exception('不支援的平台');
      }

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      setState(() {
        _error = e.toString();
        _isConnecting = false;
      });
    }
  }

  Future<void> _connectWindows(String host, int port, String username, String password, String domain) async {
    // 建立 .rdp 檔案
    final tempDir = await getTemporaryDirectory();
    final rdpFilePath = '${tempDir.path}\\tiprow_rdp_temp.rdp';
    final rdpFile = File(rdpFilePath);

    final webAccountSettings = _useWebAccount
        ? 'enablecredsspsupport:i:0\nenablerdsaadauth:i:1\n'
        : '';

    final rdpContent = '''full address:s:$host:$port
username:s:$username
screen mode id:i:${_fullscreen ? 2 : 1}
desktopwidth:i:$_screenWidth
desktopheight:i:$_screenHeight
session bpp:i:$_colorDepth
domain:s:$domain
prompt for credentials:i:${password.isNotEmpty && _saveCredentials ? 0 : 1}
authentication level:i:2
negotiate security layer:i:1
$webAccountSettings''';

    await rdpFile.writeAsString(rdpContent);
    debugPrint('[RDP] Created RDP file: $rdpFilePath');

    // 如果有密碼，使用 cmdkey 儲存
    if (password.isNotEmpty && _saveCredentials) {
      final target = 'TERMSRV/$host';
      final fullUsername = domain.isNotEmpty ? '$domain\\$username' : username;

      await Process.run('cmdkey', [
        '/generic:$target',
        '/user:$fullUsername',
        '/pass:$password',
      ]);
      debugPrint('[RDP] Stored credentials for $target');
    }

    // 啟動 mstsc
    await Process.start('mstsc', [rdpFilePath], runInShell: true);
    debugPrint('[RDP] Started mstsc');

    // 等待 mstsc 讀取檔案後刪除
    await Future.delayed(const Duration(seconds: 3));
    try {
      if (await rdpFile.exists()) {
        await rdpFile.delete();
      }
    } catch (_) {}
  }

  Future<void> _connectMacOS(String host, int port, String username, String password, String domain) async {
    // macOS 使用 Microsoft Remote Desktop 或 open 命令
    // rdp:// URL scheme
    final fullUsername = domain.isNotEmpty ? '$domain\\$username' : username;

    // 嘗試使用 Microsoft Remote Desktop
    try {
      // 檢查是否安裝 Microsoft Remote Desktop
      final checkResult = await Process.run('mdfind', [
        'kMDItemCFBundleIdentifier == "com.microsoft.rdc.macos"'
      ]);

      if (checkResult.stdout.toString().trim().isNotEmpty) {
        // 使用 URL scheme 開啟
        final rdpUrl = 'rdp://full%20address=s:$host:$port&username=s:${Uri.encodeComponent(fullUsername)}';
        await Process.run('open', [rdpUrl]);
        debugPrint('[RDP] Opened with Microsoft Remote Desktop');
        return;
      }
    } catch (_) {}

    // 備用：嘗試 FreeRDP
    try {
      final args = [
        '/v:$host:$port',
        if (username.isNotEmpty) '/u:$username',
        if (password.isNotEmpty) '/p:$password',
        if (domain.isNotEmpty) '/d:$domain',
        '/w:$_screenWidth',
        '/h:$_screenHeight',
        '/bpp:$_colorDepth',
        if (_fullscreen) '/f',
      ];

      await Process.start('xfreerdp', args);
      debugPrint('[RDP] Started xfreerdp');
      return;
    } catch (_) {}

    throw Exception('請安裝 Microsoft Remote Desktop 或 FreeRDP');
  }

  Future<void> _connectLinux(String host, int port, String username, String password, String domain) async {
    // Linux 使用 xfreerdp 或 remmina
    final args = <String>[
      '/v:$host:$port',
      if (username.isNotEmpty) '/u:$username',
      if (password.isNotEmpty) '/p:$password',
      if (domain.isNotEmpty) '/d:$domain',
      '/w:$_screenWidth',
      '/h:$_screenHeight',
      '/bpp:$_colorDepth',
      if (_fullscreen) '/f',
      '/cert:ignore', // 忽略證書警告
    ];

    // 嘗試 xfreerdp
    try {
      await Process.start('xfreerdp', args);
      debugPrint('[RDP] Started xfreerdp');
      return;
    } catch (_) {}

    // 嘗試 xfreerdp3
    try {
      await Process.start('xfreerdp3', args);
      debugPrint('[RDP] Started xfreerdp3');
      return;
    } catch (_) {}

    // 嘗試 remmina
    try {
      final remminaArgs = [
        '-c',
        'rdp://${username.isNotEmpty ? "$username@" : ""}$host:$port',
      ];
      await Process.start('remmina', remminaArgs);
      debugPrint('[RDP] Started remmina');
      return;
    } catch (_) {}

    throw Exception('請安裝 xfreerdp 或 remmina');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1A1A2E),
      appBar: AppBar(
        backgroundColor: Colors.grey[900],
        title: Text(
          widget.connectionName ?? 'RDP 連線',
          style: const TextStyle(fontSize: 16),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline),
            onPressed: () => _showHelpDialog(),
            tooltip: '說明',
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 主機和埠
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          controller: _hostController,
                          decoration: _inputDecoration('主機', Icons.computer),
                          style: const TextStyle(color: Colors.white),
                          validator: (v) => v == null || v.trim().isEmpty ? '請輸入主機' : null,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 1,
                        child: TextFormField(
                          controller: _portController,
                          decoration: _inputDecoration('埠', Icons.settings_ethernet),
                          style: const TextStyle(color: Colors.white),
                          keyboardType: TextInputType.number,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 使用者名稱
                  TextFormField(
                    controller: _usernameController,
                    decoration: _inputDecoration('使用者名稱', Icons.person),
                    style: const TextStyle(color: Colors.white),
                  ),
                  const SizedBox(height: 16),

                  // 密碼
                  TextFormField(
                    controller: _passwordController,
                    decoration: _inputDecoration('密碼', Icons.lock),
                    style: const TextStyle(color: Colors.white),
                    obscureText: true,
                  ),
                  const SizedBox(height: 16),

                  // 網域
                  TextFormField(
                    controller: _domainController,
                    decoration: _inputDecoration('網域 (選填)', Icons.domain),
                    style: const TextStyle(color: Colors.white),
                  ),
                  const SizedBox(height: 16),

                  // 選項
                  CheckboxListTile(
                    title: const Text('全螢幕', style: TextStyle(color: Colors.white)),
                    value: _fullscreen,
                    onChanged: (v) => setState(() => _fullscreen = v ?? false),
                    activeColor: Colors.blue,
                  ),
                  CheckboxListTile(
                    title: const Text('儲存認證', style: TextStyle(color: Colors.white)),
                    subtitle: const Text('下次連線時自動登入', style: TextStyle(color: Colors.grey, fontSize: 12)),
                    value: _saveCredentials,
                    onChanged: (v) => setState(() => _saveCredentials = v ?? true),
                    activeColor: Colors.blue,
                  ),
                  if (Platform.isWindows)
                    CheckboxListTile(
                      title: const Text('使用 Web 帳戶登入', style: TextStyle(color: Colors.white)),
                      subtitle: const Text('Azure AD / Microsoft 帳戶', style: TextStyle(color: Colors.grey, fontSize: 12)),
                      value: _useWebAccount,
                      onChanged: (v) => setState(() => _useWebAccount = v ?? false),
                      activeColor: Colors.blue,
                    ),

                  const SizedBox(height: 8),

                  // 進階選項
                  ExpansionTile(
                    title: const Text('進階選項', style: TextStyle(color: Colors.white)),
                    iconColor: Colors.white,
                    collapsedIconColor: Colors.grey,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: Column(
                          children: [
                            // 解析度
                            Row(
                              children: [
                                const Text('解析度: ', style: TextStyle(color: Colors.grey)),
                                const SizedBox(width: 8),
                                DropdownButton<String>(
                                  value: '${_screenWidth}x$_screenHeight',
                                  dropdownColor: const Color(0xFF2A2A3E),
                                  items: [
                                    '1024x768',
                                    '1280x720',
                                    '1366x768',
                                    '1600x900',
                                    '1920x1080',
                                    '2560x1440',
                                    '3840x2160',
                                  ].map((r) => DropdownMenuItem(
                                    value: r,
                                    child: Text(r, style: const TextStyle(color: Colors.white)),
                                  )).toList(),
                                  onChanged: (v) {
                                    if (v != null) {
                                      final parts = v.split('x');
                                      setState(() {
                                        _screenWidth = int.parse(parts[0]);
                                        _screenHeight = int.parse(parts[1]);
                                      });
                                    }
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            // 色彩深度
                            Row(
                              children: [
                                const Text('色彩深度: ', style: TextStyle(color: Colors.grey)),
                                const SizedBox(width: 8),
                                DropdownButton<int>(
                                  value: _colorDepth,
                                  dropdownColor: const Color(0xFF2A2A3E),
                                  items: [15, 16, 24, 32].map((d) => DropdownMenuItem(
                                    value: d,
                                    child: Text('$d-bit', style: const TextStyle(color: Colors.white)),
                                  )).toList(),
                                  onChanged: (v) {
                                    if (v != null) setState(() => _colorDepth = v);
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 24),

                  // 錯誤訊息
                  if (_error != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: Colors.red.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.red.withOpacity(0.5)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline, color: Colors.red),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(color: Colors.red),
                            ),
                          ),
                        ],
                      ),
                    ),

                  // 連線按鈕
                  SizedBox(
                    height: 48,
                    child: ElevatedButton.icon(
                      onPressed: _isConnecting ? null : _connect,
                      icon: _isConnecting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.desktop_windows),
                      label: Text(_isConnecting ? '連線中...' : '連線'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue.shade600,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String label, IconData icon) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: Colors.grey),
      prefixIcon: Icon(icon, color: Colors.grey),
      filled: true,
      fillColor: const Color(0xFF2A2A3E),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Colors.blue),
      ),
    );
  }

  void _showHelpDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: const Text('RDP 連線說明', style: TextStyle(color: Colors.white)),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _helpSection('Windows', '使用內建的 mstsc.exe 遠端桌面連線。'),
              const SizedBox(height: 12),
              _helpSection('macOS', '需要安裝 Microsoft Remote Desktop 或 FreeRDP。'),
              const SizedBox(height: 12),
              _helpSection('Linux', '需要安裝 xfreerdp 或 remmina。'),
              const SizedBox(height: 12),
              _helpSection('Web 帳戶登入',
                '用於連線到加入 Azure AD 的電腦，或使用 Microsoft 帳戶登入。'),
              const SizedBox(height: 12),
              _helpSection('網域',
                '如果連線到加入網域的電腦，請輸入網域名稱。格式：DOMAIN\\username 或 username@domain.com'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('關閉', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Widget _helpSection(String title, String content) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(color: Colors.blue, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(content, style: const TextStyle(color: Colors.grey)),
      ],
    );
  }
}
