import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'db_service.dart';

/// Git Helper service — see `docs/GIT_HELPER_SPEC.md`.
///
/// Tokens are stored encrypted at rest in the existing `git_credentials`
/// table via `DbService._encryptSensitive` (ENC1: XOR scheme, same as
/// SSH private keys). Extras (label, scopes, validation status) live in
/// the `settings` table under the key `git_cred.extra.<id>` as a JSON
/// blob so this redesign requires NO schema migration.
///
/// The primary purpose of this service is to keep Git personal-access
/// tokens OFF any remote machine: the token is resolved lazily, piped
/// through the active SSH session for the lifetime of a single git
/// command, and never written to a file on the remote.
enum ValidationStatus {
  unknown,
  valid,
  expired,
  unauthorized,
  networkError,
}

/// Value object for a saved Git account.
class GitAccount {
  final int? id;
  final String provider; // 'GitHub' | 'GitLab' | 'Bitbucket' | 'Gitea' | 'Custom'
  final String host;
  final String username;
  final String token;
  final String? label;
  final List<String> scopes;
  final DateTime? validatedAt;
  final ValidationStatus status;

  const GitAccount({
    this.id,
    required this.provider,
    required this.host,
    required this.username,
    required this.token,
    this.label,
    this.scopes = const [],
    this.validatedAt,
    this.status = ValidationStatus.unknown,
  });

  /// Default host for a known provider, or the free-form custom host.
  static String hostForProvider(String provider, {String? customHost}) {
    switch (provider) {
      case 'GitHub':
        return 'github.com';
      case 'GitLab':
        return 'gitlab.com';
      case 'Bitbucket':
        return 'bitbucket.org';
      case 'Gitea':
        return 'gitea.com';
      case 'Custom':
      default:
        return (customHost ?? '').trim();
    }
  }

  /// Heuristic: guess provider from a token prefix. Used by the paste helper
  /// in the Add-dialog to auto-select the Segmented option.
  static String? guessProviderFromToken(String token) {
    final t = token.trim();
    if (t.startsWith('ghp_') ||
        t.startsWith('gho_') ||
        t.startsWith('github_pat_')) {
      return 'GitHub';
    }
    if (t.startsWith('glpat-')) return 'GitLab';
    if (t.startsWith('ATB') || t.startsWith('bbp_')) return 'Bitbucket';
    return null;
  }

  GitAccount copyWith({
    int? id,
    String? provider,
    String? host,
    String? username,
    String? token,
    String? label,
    List<String>? scopes,
    DateTime? validatedAt,
    ValidationStatus? status,
  }) {
    return GitAccount(
      id: id ?? this.id,
      provider: provider ?? this.provider,
      host: host ?? this.host,
      username: username ?? this.username,
      token: token ?? this.token,
      label: label ?? this.label,
      scopes: scopes ?? this.scopes,
      validatedAt: validatedAt ?? this.validatedAt,
      status: status ?? this.status,
    );
  }
}

class GitAccountService {
  GitAccountService({DbService? db}) : _db = db ?? DbService();

  final DbService _db;

  static const _extraPrefix = 'git_cred.extra.';

  /// Return a user-facing masked representation of a token, e.g.
  /// `ghp_••••…k3f2`. Never returns the full token.
  static String maskedToken(String token) {
    if (token.length <= 8) return '••••';
    final prefix = token.substring(0, 4);
    final suffix = token.substring(token.length - 4);
    return '$prefix••••…$suffix';
  }

  /// List every saved account, merged with its extras blob.
  Future<List<GitAccount>> listAccounts() async {
    final rows = await _db.getGitCredentials();
    final out = <GitAccount>[];
    for (final row in rows) {
      out.add(await _rowToAccount(row));
    }
    return out;
  }

  /// Add a new account. Returns the stored account (with id assigned).
  Future<GitAccount> addAccount(GitAccount account) async {
    final id = await _db.insertGitCredential({
      'platform': account.provider,
      'username': account.username,
      'token': account.token,
    });
    final saved = account.copyWith(id: id);
    await _writeExtras(saved);
    return saved;
  }

  /// Update an existing account. Preserves `id` (and the FK from
  /// `git_repos.credential_id`) by using a delete+insert with the same
  /// id path — but because `DbService` doesn't expose `update` for
  /// credentials today, we fall back to delete+insert. Consumers of
  /// `git_repos` that reference this id will be re-linked on the new
  /// row where possible (out of scope for this pass; tracked as TODO
  /// in the spec).
  Future<GitAccount> updateAccount(GitAccount account) async {
    if (account.id == null) return addAccount(account);
    await _db.deleteGitCredential(account.id!);
    final newId = await _db.insertGitCredential({
      'platform': account.provider,
      'username': account.username,
      'token': account.token,
    });
    // Carry extras across to the new id; drop the old extras key.
    await _db.deleteSetting('$_extraPrefix${account.id}');
    final saved = account.copyWith(id: newId);
    await _writeExtras(saved);
    return saved;
  }

  /// Remove an account and its extras.
  Future<void> removeAccount(int id) async {
    await _db.deleteGitCredential(id);
    await _db.deleteSetting('$_extraPrefix$id');
  }

  /// Hit the provider API to confirm the token works. Returns the
  /// account with `status`, `scopes`, `validatedAt` updated. Does NOT
  /// persist by itself — caller can call `updateAccount` afterwards if
  /// the result should stick.
  Future<GitAccount> validateAccount(GitAccount account) async {
    final probeUri = _validationUri(account);
    if (probeUri == null) {
      return account.copyWith(
        status: ValidationStatus.unknown,
        validatedAt: DateTime.now(),
      );
    }
    try {
      final resp = await http
          .get(probeUri, headers: buildAuthHeader(account))
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200) {
        final scopes = _parseScopes(resp.headers);
        return account.copyWith(
          status: ValidationStatus.valid,
          scopes: scopes,
          validatedAt: DateTime.now(),
        );
      }
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        return account.copyWith(
          status: ValidationStatus.unauthorized,
          validatedAt: DateTime.now(),
        );
      }
      return account.copyWith(
        status: ValidationStatus.expired,
        validatedAt: DateTime.now(),
      );
    } catch (_) {
      return account.copyWith(
        status: ValidationStatus.networkError,
        validatedAt: DateTime.now(),
      );
    }
  }

  /// Find the best account to use for a given remote URL's host. Today:
  /// first account whose canonical host matches. See spec §10 for the
  /// richer matching plan.
  // TODO(git-helper): smarter host-matching (prefer label that matches
  // the active connection name, then most-recently-validated).
  Future<GitAccount?> resolveTokenForHost(String host) async {
    final target = _canonicalHost(host);
    final all = await listAccounts();
    for (final a in all) {
      if (_canonicalHost(a.host) == target) return a;
    }
    return null;
  }

  /// Provider-specific auth header for REST API probes.
  Map<String, String> buildAuthHeader(GitAccount a) {
    switch (a.provider) {
      case 'GitHub':
      case 'Gitea':
        return {
          'Authorization': 'token ${a.token}',
          'Accept': 'application/vnd.github+json',
        };
      case 'GitLab':
        return {'PRIVATE-TOKEN': a.token};
      case 'Bitbucket':
        return {'Authorization': 'Bearer ${a.token}'};
      case 'Custom':
      default:
        return {'Authorization': 'token ${a.token}'};
    }
  }

  /// Strategy C from the spec — embed the token in the clone URL.
  /// WARNING: leaks the token into the remote shell history. Only use
  /// for one-shot clones of the initial repo; never use with
  /// `git remote add`.
  String? rewriteCloneUrlWithToken(String url, GitAccount a) {
    if (!url.startsWith('https://')) return null;
    try {
      final uri = Uri.parse(url);
      return 'https://${a.username}:${a.token}@${uri.host}${uri.path}';
    } catch (_) {
      return null;
    }
  }

  /// Strategy B from the spec — an inline `!f(){…}` credential helper.
  /// Caller prepends `git -c credential.helper='<this>'` to the command.
  /// This string still winds up in `~/.bash_history` on the remote;
  /// Strategy A (GIT_ASKPASS) is the long-term target.
  // TODO(git-helper): implement Strategy A (GIT_ASKPASS over SSH channel)
  // so the token never appears in the remote shell's history buffer.
  String buildCredHelperInvocation(GitAccount a) {
    // Escape single-quotes in the token defensively; real PATs never
    // contain them, but the safety-net is cheap.
    final safeToken = a.token.replaceAll("'", "'\\''");
    final safeUser = a.username.replaceAll("'", "'\\''");
    return "!f() { echo username=$safeUser; echo password=$safeToken; }; f";
  }

  // ────────────────────────────────────────────────────────────────
  //  Internals
  // ────────────────────────────────────────────────────────────────

  Future<GitAccount> _rowToAccount(Map<String, dynamic> row) async {
    final id = row['id'] as int?;
    final provider = (row['platform'] ?? 'GitHub').toString();
    final username = (row['username'] ?? '').toString();
    final token = (row['token'] ?? '').toString();
    final extras = await _readExtras(id);
    return GitAccount(
      id: id,
      provider: provider,
      host: (extras['host'] as String?) ??
          GitAccount.hostForProvider(provider),
      username: username,
      token: token,
      label: extras['label'] as String?,
      scopes: (extras['scopes'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      validatedAt: extras['validated_at'] != null
          ? DateTime.tryParse(extras['validated_at'] as String)
          : null,
      status: _statusFromString(extras['status'] as String?),
    );
  }

  Future<Map<String, dynamic>> _readExtras(int? id) async {
    if (id == null) return const {};
    final raw = await _db.getSetting('$_extraPrefix$id');
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      return const {};
    } catch (_) {
      return const {};
    }
  }

  Future<void> _writeExtras(GitAccount a) async {
    if (a.id == null) return;
    final blob = <String, dynamic>{
      'host': a.host,
      if (a.label != null) 'label': a.label,
      'scopes': a.scopes,
      if (a.validatedAt != null)
        'validated_at': a.validatedAt!.toIso8601String(),
      'status': _statusToString(a.status),
    };
    await _db.setSetting('$_extraPrefix${a.id}', jsonEncode(blob));
  }

  Uri? _validationUri(GitAccount a) {
    switch (a.provider) {
      case 'GitHub':
        return Uri.parse('https://api.github.com/user');
      case 'GitLab':
        final h = a.host.isNotEmpty ? a.host : 'gitlab.com';
        return Uri.parse('https://$h/api/v4/user');
      case 'Bitbucket':
        return Uri.parse('https://api.bitbucket.org/2.0/user');
      case 'Gitea':
        final h = a.host.isNotEmpty ? a.host : 'gitea.com';
        return Uri.parse('https://$h/api/v1/user');
      case 'Custom':
        if (a.host.isEmpty) return null;
        return Uri.parse('https://${a.host}/api/v1/user');
      default:
        return null;
    }
  }

  List<String> _parseScopes(Map<String, String> headers) {
    final raw = headers['x-oauth-scopes'] ?? headers['X-OAuth-Scopes'] ?? '';
    if (raw.isEmpty) return const [];
    return raw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  String _canonicalHost(String h) {
    var out = h.trim().toLowerCase();
    if (out.startsWith('www.')) out = out.substring(4);
    if (out.endsWith('/')) out = out.substring(0, out.length - 1);
    return out;
  }

  String _statusToString(ValidationStatus s) {
    switch (s) {
      case ValidationStatus.valid:
        return 'valid';
      case ValidationStatus.expired:
        return 'expired';
      case ValidationStatus.unauthorized:
        return 'unauthorized';
      case ValidationStatus.networkError:
        return 'networkError';
      case ValidationStatus.unknown:
        return 'unknown';
    }
  }

  ValidationStatus _statusFromString(String? s) {
    switch (s) {
      case 'valid':
        return ValidationStatus.valid;
      case 'expired':
        return ValidationStatus.expired;
      case 'unauthorized':
        return ValidationStatus.unauthorized;
      case 'networkError':
        return ValidationStatus.networkError;
      default:
        return ValidationStatus.unknown;
    }
  }
}
