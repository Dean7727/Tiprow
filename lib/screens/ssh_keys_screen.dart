import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:convert';
import '../models/user.dart';

class SSHKeysScreen extends StatefulWidget {
  final User user;

  const SSHKeysScreen({super.key, required this.user});

  @override
  State<SSHKeysScreen> createState() => _SSHKeysScreenState();
}

class _SSHKeysScreenState extends State<SSHKeysScreen> {
  List<SSHKey> _sshKeys = [];
  bool _isGenerating = false;

  @override
  void initState() {
    super.initState();
    _loadSSHKeys();
  }

  Future<void> _loadSSHKeys() async {
    final prefs = await SharedPreferences.getInstance();
    final keysJson = prefs.getString('ssh_keys');
    if (keysJson != null) {
      final List<dynamic> decoded = jsonDecode(keysJson);
      setState(() {
        _sshKeys = decoded.map((e) => SSHKey.fromJson(e)).toList();
      });
    }
  }

  Future<void> _saveSSHKeys() async {
    final prefs = await SharedPreferences.getInstance();
    final keysJson = jsonEncode(_sshKeys.map((e) => e.toJson()).toList());
    await prefs.setString('ssh_keys', keysJson);
  }

  void _showGenerateKeyDialog() {
    final nameController = TextEditingController();
    final passphraseController = TextEditingController();
    String selectedType = 'ed25519';

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF2A2A3E),
          title: Row(
            children: [
              Icon(Icons.vpn_key, color: Colors.blue.shade400),
              const SizedBox(width: 12),
              Text('Generate SSH Key', style: GoogleFonts.notoSansTc(color: Colors.white)),
            ],
          ),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Key Name
                Text('Key Name', style: TextStyle(color: Colors.grey.shade400, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: nameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'my-server-key',
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey.shade600),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.blue.shade400),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                ),
                const SizedBox(height: 16),

                // Key Type
                Text('Key Type', style: TextStyle(color: Colors.grey.shade400, fontSize: 12)),
                const SizedBox(height: 4),
                DropdownButtonFormField<String>(
                  value: selectedType,
                  dropdownColor: const Color(0xFF3A3A4E),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey.shade600),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.blue.shade400),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'ed25519', child: Text('ED25519 (Recommended)')),
                    DropdownMenuItem(value: 'rsa', child: Text('RSA (4096 bits)')),
                    DropdownMenuItem(value: 'ecdsa', child: Text('ECDSA')),
                  ],
                  onChanged: (value) {
                    setDialogState(() => selectedType = value!);
                  },
                ),
                const SizedBox(height: 16),

                // Passphrase
                Text('Passphrase (optional)', style: TextStyle(color: Colors.grey.shade400, fontSize: 12)),
                const SizedBox(height: 4),
                TextField(
                  controller: passphraseController,
                  obscureText: true,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Leave empty for no passphrase',
                    hintStyle: TextStyle(color: Colors.grey.shade600),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey.shade600),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.blue.shade400),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Passphrase protects your private key with a password',
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Cancel', style: TextStyle(color: Colors.grey.shade400)),
            ),
            ElevatedButton(
              onPressed: _isGenerating
                  ? null
                  : () async {
                      if (nameController.text.trim().isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Please enter a key name')),
                        );
                        return;
                      }
                      setDialogState(() => _isGenerating = true);

                      final result = await _generateSSHKey(
                        nameController.text.trim(),
                        selectedType,
                        passphraseController.text,
                      );

                      setDialogState(() => _isGenerating = false);

                      if (result != null) {
                        Navigator.pop(context);
                        _showKeyCreatedDialog(result);
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade600,
                foregroundColor: Colors.white,
              ),
              child: _isGenerating
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                    )
                  : const Text('Generate'),
            ),
          ],
        ),
      ),
    );
  }

  Future<SSHKey?> _generateSSHKey(String name, String type, String passphrase) async {
    try {
      // Get app documents directory for storing keys
      final appDir = await getApplicationDocumentsDirectory();
      final sshDir = Directory('${appDir.path}/Tiprow/ssh');
      if (!await sshDir.exists()) {
        await sshDir.create(recursive: true);
      }

      final keyPath = '${sshDir.path}/$name';

      // Build ssh-keygen command
      List<String> args = [
        '-t', type,
        '-f', keyPath,
        '-N', passphrase, // passphrase (empty string for no passphrase)
        '-C', 'tiprow-$name',
      ];

      if (type == 'rsa') {
        args.addAll(['-b', '4096']);
      }

      // Run ssh-keygen
      final result = await Process.run('ssh-keygen', args);

      if (result.exitCode == 0) {
        // Read the generated keys
        final privateKey = await File(keyPath).readAsString();
        final publicKey = await File('$keyPath.pub').readAsString();

        final sshKey = SSHKey(
          name: name,
          type: type,
          privateKeyPath: keyPath,
          publicKey: publicKey,
          hasPassphrase: passphrase.isNotEmpty,
          createdAt: DateTime.now(),
        );

        setState(() {
          _sshKeys.add(sshKey);
        });
        await _saveSSHKeys();

        return sshKey;
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to generate key: ${result.stderr}')),
        );
        return null;
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
      return null;
    }
  }

  void _showKeyCreatedDialog(SSHKey key) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Row(
          children: [
            Icon(Icons.check_circle, color: Colors.blue.shade400),
            const SizedBox(width: 12),
            Text('Key Created!', style: GoogleFonts.notoSansTc(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Your SSH key "${key.name}" has been created.',
                style: TextStyle(color: Colors.grey.shade400),
              ),
              const SizedBox(height: 16),
              Text('Public Key:', style: TextStyle(color: Colors.grey.shade400, fontSize: 12)),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1E2E),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        key.publicKey,
                        style: GoogleFonts.firaCode(color: Colors.white, fontSize: 10),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy, size: 18),
                      color: Colors.grey.shade400,
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: key.publicKey));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Public key copied to clipboard')),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Add this public key to your server\'s ~/.ssh/authorized_keys',
                style: TextStyle(color: Colors.grey.shade500, fontSize: 11),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Done', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _deleteSSHKey(int index) {
    final key = _sshKeys[index];
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Text('Delete SSH Key', style: GoogleFonts.notoSansTc(color: Colors.white)),
        content: Text(
          'Are you sure you want to delete "${key.name}"?\nThis will also delete the key files.',
          style: TextStyle(color: Colors.grey.shade400),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel', style: TextStyle(color: Colors.grey.shade400)),
          ),
          ElevatedButton(
            onPressed: () async {
              // Delete key files
              try {
                final privateKeyFile = File(key.privateKeyPath);
                final publicKeyFile = File('${key.privateKeyPath}.pub');
                if (await privateKeyFile.exists()) await privateKeyFile.delete();
                if (await publicKeyFile.exists()) await publicKeyFile.delete();
              } catch (e) {
                // Ignore file deletion errors
              }

              setState(() {
                _sshKeys.removeAt(index);
              });
              await _saveSSHKeys();
              Navigator.pop(context);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1E1E2E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2A2A3E),
        title: Text('SSH Keys', style: GoogleFonts.notoSansTc(color: Colors.white)),
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          ElevatedButton.icon(
            onPressed: _showGenerateKeyDialog,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Generate Key'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue.shade600,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16),
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: _sshKeys.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.vpn_key_off, size: 64, color: Colors.grey.shade600),
                  const SizedBox(height: 16),
                  Text(
                    'No SSH Keys',
                    style: GoogleFonts.notoSansTc(color: Colors.grey.shade400, fontSize: 18),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Click "Generate Key" to create your first SSH key',
                    style: GoogleFonts.notoSansTc(color: Colors.grey.shade600, fontSize: 14),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _sshKeys.length,
              itemBuilder: (context, index) {
                final key = _sshKeys[index];
                return Card(
                  color: const Color(0xFF2A2A3E),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Colors.blue.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.vpn_key, color: Colors.blue.shade400),
                    ),
                    title: Text(key.name, style: const TextStyle(color: Colors.white)),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${key.type.toUpperCase()} • ${key.hasPassphrase ? "Protected" : "No passphrase"}',
                          style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                        ),
                        Text(
                          'Created: ${key.createdAt.toString().substring(0, 10)}',
                          style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                        ),
                      ],
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.copy, size: 18),
                          color: Colors.grey.shade400,
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: key.publicKey));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Public key copied to clipboard')),
                            );
                          },
                          tooltip: 'Copy Public Key',
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete, size: 18),
                          color: Colors.red.shade400,
                          onPressed: () => _deleteSSHKey(index),
                          tooltip: 'Delete Key',
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class SSHKey {
  final String name;
  final String type;
  final String privateKeyPath;
  final String publicKey;
  final bool hasPassphrase;
  final DateTime createdAt;

  SSHKey({
    required this.name,
    required this.type,
    required this.privateKeyPath,
    required this.publicKey,
    required this.hasPassphrase,
    required this.createdAt,
  });

  factory SSHKey.fromJson(Map<String, dynamic> json) {
    return SSHKey(
      name: json['name'],
      type: json['type'] ?? 'ed25519',
      privateKeyPath: json['privateKeyPath'] ?? '',
      publicKey: json['publicKey'] ?? '',
      hasPassphrase: json['hasPassphrase'] ?? false,
      createdAt: DateTime.parse(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'type': type,
      'privateKeyPath': privateKeyPath,
      'publicKey': publicKey,
      'hasPassphrase': hasPassphrase,
      'createdAt': createdAt.toIso8601String(),
    };
  }
}
