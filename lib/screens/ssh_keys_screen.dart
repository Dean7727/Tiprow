import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:convert';
import '../models/user.dart';
import '../services/db_service.dart';
import '../services/sync_service.dart';
import '../widgets/ui/app_ui.dart';
import '../l10n/strings.dart';

class SSHKeysScreen extends StatefulWidget {
  final User user;
  const SSHKeysScreen({super.key, required this.user});

  @override
  State<SSHKeysScreen> createState() => _SSHKeysScreenState();
}

class _SSHKeysScreenState extends State<SSHKeysScreen> {
  List<SSHKey> _keys = [];
  bool _loading = true;
  bool _generating = false;
  final _sync = SyncService();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final merged = <SSHKey>[];
    final names = <String>{};

    // Primary local source: the SQLite `ssh_keys` table used by the rest of
    // the app (connection key picker, auto-connect, etc). Loading from here
    // first guarantees that any key added via home_screen shows up here too,
    // and any key added here can be write-through to the same table.
    try {
      final db = DbService();
      final rows = await db.getSSHKeys();
      for (final r in rows) {
        final key = SSHKey.fromDbRow(r);
        if (!names.contains(key.name)) {
          merged.add(key);
          names.add(key.name);
        }
      }
    } catch (e) {
      // Surface to console so other agents / users can see that the DB read
      // failed (previously this was swallowed silently, which is how the
      // "found 0 keys" bug used to hide).
      // ignore: avoid_print
      print('[SSHKeysScreen] DbService.getSSHKeys failed: $e');
    }

    try {
      final remote = await _sync.getSSHKeys();
      for (final k in remote) {
        final key = SSHKey.fromServerJson(k);
        if (!names.contains(key.name)) {
          merged.add(key);
          names.add(key.name);
          // Write-through to the local DbService so other screens see it.
          await _writeThroughToDb(key);
        }
      }
    } catch (_) {}

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('ssh_keys');
      if (raw != null) {
        for (final k in (jsonDecode(raw) as List)) {
          final local = SSHKey.fromJson(k);
          if (!names.contains(local.name)) {
            merged.add(local);
            names.add(local.name);
            if (local.privateKey != null && local.privateKey!.isNotEmpty) {
              await _uploadKey(local, local.privateKey!);
              await _writeThroughToDb(local);
            }
          }
        }
      }
    } catch (_) {}

    setState(() {
      _keys = merged;
      _loading = false;
    });
    await _persist();
  }

  /// Mirror a key into DbService.ssh_keys so the connection key picker,
  /// auto-connect, and home_screen SSH Key page all see it. Skips insert
  /// when a row with the same name already exists.
  Future<void> _writeThroughToDb(SSHKey key) async {
    try {
      final db = DbService();
      final existing = await db.getSSHKeys();
      if (existing.any((e) => (e['name'] ?? '') == key.name)) return;
      await db.insertSSHKey({
        'name': key.name,
        'public_key': key.publicKey,
        'private_key': key.privateKey ?? '',
        'passphrase': '',
        'key_type': key.type,
      });
    } catch (e) {
      // ignore: avoid_print
      print('[SSHKeysScreen] write-through insert failed for ${key.name}: $e');
    }
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'ssh_keys', jsonEncode(_keys.map((e) => e.toJson()).toList()));
  }

  Future<void> _uploadKey(SSHKey key, String privateKey) async {
    try {
      await _sync.saveSSHKey(
        name: key.name,
        keyType: key.type,
        publicKey: key.publicKey,
        privateKey: privateKey,
        hasPassphrase: key.hasPassphrase,
      );
    } catch (_) {}
  }

  Future<SSHKey?> _generate(String name, String type, String passphrase) async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final sshDir = Directory('${appDir.path}/Tiprow/ssh');
      if (!await sshDir.exists()) await sshDir.create(recursive: true);
      final path = '${sshDir.path}/$name';

      final args = <String>[
        '-t', type, '-f', path, '-N', passphrase, '-C', 'tiprow-$name',
      ];
      if (type == 'rsa') args.addAll(['-b', '4096']);

      final result = await Process.run('ssh-keygen', args);
      if (result.exitCode != 0) {
        if (mounted) {
          showAppToast(context, 'ssh-keygen failed: ${result.stderr}',
              kind: StatusKind.danger);
        }
        return null;
      }

      final privateKey = await File(path).readAsString();
      final publicKey = await File('$path.pub').readAsString();
      final key = SSHKey(
        name: name,
        type: type,
        privateKeyPath: path,
        publicKey: publicKey,
        privateKey: privateKey,
        hasPassphrase: passphrase.isNotEmpty,
        createdAt: DateTime.now(),
      );

      setState(() => _keys.add(key));
      await _persist();
      await _uploadKey(key, privateKey);
      await _writeThroughToDb(key);
      return key;
    } catch (e) {
      if (mounted) {
        showAppToast(context, 'Generation error: $e', kind: StatusKind.danger);
      }
      return null;
    }
  }

  Future<void> _delete(int index) async {
    final key = _keys[index];
    final t = AppTheme.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppDialog(
        title: l10n(ctx, 'sshkeys.delete'),
        subtitle: l10n(ctx, 'sshkeys.delete.confirm'),
        child: Container(
          padding: const EdgeInsets.all(AppTheme.space3),
          decoration: BoxDecoration(
            color: t.surfaceSunken,
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            border: Border.all(color: t.border),
          ),
          child: Row(children: [
            Icon(Icons.vpn_key_outlined, size: 14, color: t.textSecondary),
            const SizedBox(width: 8),
            Text(key.name, style: t.mono(size: 12)),
            const Spacer(),
            StatusPill(label: key.type.toUpperCase(), kind: StatusKind.neutral),
          ]),
        ),
        actions: [
          AppButton.ghost(
              label: l10n(ctx, 'common.cancel'),
              onPressed: () => Navigator.pop(ctx, false)),
          AppButton.danger(
              label: l10n(ctx, 'common.delete'),
              onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true) return;

    try {
      if (key.privateKeyPath.isNotEmpty) {
        final priv = File(key.privateKeyPath);
        final pub = File('${key.privateKeyPath}.pub');
        if (await priv.exists()) await priv.delete();
        if (await pub.exists()) await pub.delete();
      }
    } catch (_) {}
    if (key.serverId != null) {
      await _sync.deleteSSHKey(key.serverId!);
    }
    // Also remove from DbService so the home_screen / picker stay in sync.
    try {
      final db = DbService();
      final rows = await db.getSSHKeys();
      for (final r in rows) {
        if ((r['name'] ?? '') == key.name) {
          await db.deleteSSHKey(r['id'] as int);
        }
      }
    } catch (e) {
      // ignore: avoid_print
      print('[SSHKeysScreen] DbService.deleteSSHKey failed: $e');
    }
    setState(() => _keys.removeAt(index));
    await _persist();
    if (mounted) {
      showAppToast(context, 'Key deleted', kind: StatusKind.neutral);
    }
  }

  void _showGenerateDialog() {
    final name = TextEditingController();
    final pass = TextEditingController();
    String type = 'ed25519';

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AppDialog(
          title: l10n(ctx, 'sshkeys.generate.title'),
          subtitle: l10n(ctx, 'sshkeys.generate.subtitle'),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppTextField(
                label: l10n(ctx, 'form.name'),
                hint: 'prod-deploy',
                mono: true,
                controller: name,
                prefixIcon: Icons.tag,
              ),
              const SizedBox(height: AppTheme.space3),
              _TypeSelector(
                value: type,
                onChanged: (v) => setDialog(() => type = v),
              ),
              const SizedBox(height: AppTheme.space3),
              AppTextField(
                label: l10n(ctx, 'form.passphrase'),
                hint: 'optional',
                obscure: true,
                mono: true,
                controller: pass,
                prefixIcon: Icons.lock_outline,
                helper: l10n(ctx, 'form.passphrase.hint'),
              ),
            ],
          ),
          actions: [
            AppButton.ghost(
                label: l10n(ctx, 'common.cancel'),
                onPressed: () => Navigator.pop(ctx)),
            AppButton.primary(
              label: l10n(ctx, 'sshkeys.generate'),
              loading: _generating,
              onPressed: _generating
                  ? null
                  : () async {
                      if (name.text.trim().isEmpty) {
                        showAppToast(ctx, l10n(ctx, 'form.error.name_required'),
                            kind: StatusKind.warning);
                        return;
                      }
                      setDialog(() => _generating = true);
                      final result = await _generate(
                          name.text.trim(), type, pass.text);
                      setDialog(() => _generating = false);
                      if (result != null && ctx.mounted) {
                        Navigator.pop(ctx);
                        _showCreatedDialog(result);
                      }
                    },
            ),
          ],
        ),
      ),
    );
  }

  void _showCreatedDialog(SSHKey key) {
    showDialog(
      context: context,
      builder: (ctx) {
        final t = AppTheme.of(ctx);
        return AppDialog(
          title: l10n(ctx, 'sshkeys.created.title'),
          subtitle: l10n(ctx, 'sshkeys.created.subtitle'),
          maxWidth: 560,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                StatusPill(
                    label: key.type.toUpperCase(), kind: StatusKind.accent),
                const SizedBox(width: 6),
                if (key.hasPassphrase)
                  StatusPill(
                      label: 'PROTECTED',
                      kind: StatusKind.success,
                      icon: Icons.lock),
              ]),
              const SizedBox(height: AppTheme.space3),
              Container(
                padding: const EdgeInsets.all(AppTheme.space3),
                decoration: BoxDecoration(
                  color: t.surfaceSunken,
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  border: Border.all(color: t.border),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: SelectableText(
                        key.publicKey.trim(),
                        style: t.mono(size: 10.5, color: t.textSecondary),
                        maxLines: 4,
                      ),
                    ),
                    IconButton(
                      splashRadius: 18,
                      icon: Icon(Icons.copy_all_outlined,
                          size: 16, color: t.textSecondary),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: key.publicKey));
                        showAppToast(ctx, 'Public key copied',
                            kind: StatusKind.success);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            AppButton.primary(
                label: l10n(ctx, 'common.done'),
                shortcut: '↵',
                onPressed: () => Navigator.pop(ctx)),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Scaffold(
      backgroundColor: t.background,
      body: SafeArea(
        child: Column(
          children: [
            _Header(onGenerate: _showGenerateDialog, count: _keys.length),
            const AppDivider(),
            Expanded(
              child: _loading
                  ? Center(
                      child: CircularProgressIndicator(
                          strokeWidth: 1.6, color: t.accent),
                    )
                  : _keys.isEmpty
                      ? AppEmptyState(
                          icon: Icons.vpn_key_outlined,
                          title: l10n(context, 'sshkeys.empty'),
                          // TODO(i18n): long explainer — deferred, low surface.
                          message:
                              'Generate your first keypair to authenticate servers without passwords.',
                          action: AppButton.primary(
                            label: l10n(context, 'sshkeys.generate'),
                            icon: Icons.add,
                            onPressed: _showGenerateDialog,
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(AppTheme.space5),
                          itemCount: _keys.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (_, i) => _KeyRow(
                            sshKey: _keys[i],
                            onCopy: () {
                              Clipboard.setData(
                                  ClipboardData(text: _keys[i].publicKey));
                              showAppToast(context, l10n(context, 'sshkeys.public_copied'),
                                  kind: StatusKind.success);
                            },
                            onDelete: () => _delete(i),
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final VoidCallback onGenerate;
  final int count;
  const _Header({required this.onGenerate, required this.count});
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppTheme.space5, AppTheme.space5, AppTheme.space5, AppTheme.space4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${l10n(context, 'sshkeys.count')} · $count', style: t.eyebrow()),
                const SizedBox(height: 4),
                Text(l10n(context, 'sshkeys.title'),
                    style: t.display(size: 20, weight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(l10n(context, 'sshkeys.subtitle'),
                    style: t.body(color: t.textSecondary)),
              ],
            ),
          ),
          AppButton.primary(
            label: l10n(context, 'sshkeys.generate'),
            icon: Icons.add,
            shortcut: 'N',
            onPressed: onGenerate,
          ),
        ],
      ),
    );
  }
}

class _KeyRow extends StatelessWidget {
  final SSHKey sshKey;
  final VoidCallback onCopy;
  final VoidCallback onDelete;
  const _KeyRow({
    required this.sshKey,
    required this.onCopy,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(
          AppTheme.space4, AppTheme.space3, AppTheme.space3, AppTheme.space3),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: t.accentSubtle,
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              border: Border.all(color: t.accent.withOpacity(0.25)),
            ),
            alignment: Alignment.center,
            child: Icon(Icons.vpn_key_outlined, size: 14, color: t.accent),
          ),
          const SizedBox(width: AppTheme.space3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Text(sshKey.name,
                      style: t.body(size: 13, weight: FontWeight.w600)),
                  const SizedBox(width: 8),
                  StatusPill(
                      label: sshKey.type.toUpperCase(),
                      kind: StatusKind.neutral),
                  if (sshKey.hasPassphrase) ...[
                    const SizedBox(width: 4),
                    StatusPill(
                      label: l10n(context, 'sshkeys.pill.protected'),
                      kind: StatusKind.success,
                      icon: Icons.lock,
                    ),
                  ],
                ]),
                const SizedBox(height: 4),
                Text(
                  _fingerprint(sshKey.publicKey),
                  style: t.mono(size: 10.5, color: t.textTertiary),
                ),
              ],
            ),
          ),
          _IconBtn(icon: Icons.copy_outlined, tooltip: l10n(context, 'sshkeys.copy_public'), onTap: onCopy),
          const SizedBox(width: 4),
          _IconBtn(
              icon: Icons.delete_outline,
              tooltip: l10n(context, 'common.delete'),
              danger: true,
              onTap: onDelete),
        ],
      ),
    );
  }

  String _fingerprint(String pub) {
    final parts = pub.trim().split(' ');
    if (parts.length < 2) return pub;
    final body = parts[1];
    if (body.length <= 28) return body;
    return '${body.substring(0, 14)}…${body.substring(body.length - 14)}';
  }
}

class _IconBtn extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool danger;
  const _IconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.danger = false,
  });
  @override
  State<_IconBtn> createState() => _IconBtnState();
}

class _IconBtnState extends State<_IconBtn> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _hover
                  ? (widget.danger
                      ? t.danger.withOpacity(0.12)
                      : t.surfaceElevated)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(AppTheme.radiusSm),
            ),
            alignment: Alignment.center,
            child: Icon(
              widget.icon,
              size: 14,
              color: widget.danger
                  ? (_hover ? t.danger : t.textTertiary)
                  : t.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _TypeSelector extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;
  const _TypeSelector({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final options = [
      ('ed25519', 'ED25519', 'Recommended — small, fast, modern'),
      ('rsa', 'RSA 4096', 'Maximum compatibility, larger keys'),
      ('ecdsa', 'ECDSA', 'Legacy, avoid for new servers'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Algorithm', style: t.label()),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            border: Border.all(color: t.border),
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            color: t.surface,
          ),
          child: Column(
            children: [
              for (int i = 0; i < options.length; i++) ...[
                InkWell(
                  onTap: () => onChanged(options[i].$1),
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  child: Padding(
                    padding: const EdgeInsets.all(AppTheme.space3),
                    child: Row(children: [
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: value == options[i].$1
                                ? t.accent
                                : t.borderStrong,
                            width: 1.5,
                          ),
                          color: value == options[i].$1
                              ? t.accent
                              : Colors.transparent,
                        ),
                        child: value == options[i].$1
                            ? Center(
                                child: Container(
                                  width: 4,
                                  height: 4,
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(width: AppTheme.space3),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(options[i].$2,
                                style: t.mono(
                                    size: 12,
                                    weight: FontWeight.w600,
                                    color: t.textPrimary)),
                            const SizedBox(height: 2),
                            Text(options[i].$3, style: t.caption()),
                          ],
                        ),
                      ),
                    ]),
                  ),
                ),
                if (i < options.length - 1)
                  Divider(color: t.borderSubtle, height: 1),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class SSHKey {
  final int? serverId;
  final String name;
  final String type;
  final String privateKeyPath;
  final String publicKey;
  final String? privateKey;
  final bool hasPassphrase;
  final DateTime createdAt;

  SSHKey({
    this.serverId,
    required this.name,
    required this.type,
    required this.privateKeyPath,
    required this.publicKey,
    this.privateKey,
    required this.hasPassphrase,
    required this.createdAt,
  });

  factory SSHKey.fromJson(Map<String, dynamic> json) {
    return SSHKey(
      serverId: json['serverId'],
      name: json['name'],
      type: json['type'] ?? 'ed25519',
      privateKeyPath: json['privateKeyPath'] ?? '',
      publicKey: json['publicKey'] ?? '',
      privateKey: json['privateKey'],
      hasPassphrase: json['hasPassphrase'] ?? false,
      createdAt: DateTime.parse(json['createdAt']),
    );
  }

  /// Build from a row returned by DbService.getSSHKeys() — fields:
  /// id, name, key_type, public_key, private_key, passphrase, created_at.
  factory SSHKey.fromDbRow(Map<String, dynamic> row) {
    final created = row['created_at']?.toString();
    DateTime parsed;
    try {
      parsed = created != null ? DateTime.parse(created) : DateTime.now();
    } catch (_) {
      parsed = DateTime.now();
    }
    return SSHKey(
      serverId: null,
      name: row['name']?.toString() ?? 'Unknown',
      type: (row['key_type'] ?? 'rsa').toString(),
      privateKeyPath: '',
      publicKey: (row['public_key'] ?? '').toString(),
      privateKey: row['private_key']?.toString(),
      hasPassphrase: (row['passphrase'] ?? '').toString().isNotEmpty,
      createdAt: parsed,
    );
  }

  factory SSHKey.fromServerJson(Map<String, dynamic> json) {
    return SSHKey(
      serverId: json['id'],
      name: json['name'] ?? 'Unknown',
      type: json['key_type'] ?? json['type'] ?? 'ed25519',
      privateKeyPath: '',
      publicKey: json['public_key'] ?? json['publicKey'] ?? '',
      privateKey: json['privateKey'],
      hasPassphrase: json['has_passphrase'] ?? json['hasPassphrase'] ?? false,
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : (json['createdAt'] != null
              ? DateTime.parse(json['createdAt'])
              : DateTime.now()),
    );
  }

  Map<String, dynamic> toJson() => {
        'serverId': serverId,
        'name': name,
        'type': type,
        'privateKeyPath': privateKeyPath,
        'publicKey': publicKey,
        'privateKey': privateKey,
        'hasPassphrase': hasPassphrase,
        'createdAt': createdAt.toIso8601String(),
      };
}
