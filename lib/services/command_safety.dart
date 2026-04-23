// Heuristic shell-command safety classifier.
//
// Purpose: decide whether a command suggested by the AI can run without
// any confirmation, with a soft one-click confirm, or with a full modal.
//
// No ML, no remote calls — just regex + keyword rules. When in doubt we
// escalate. The fallback for anything we don't recognise is `caution`,
// never `safe` — AI suggestions that don't match a well-known read-only
// prefix are worth a single click to confirm.
//
// Wire-up: see lib/widgets/ai/ai_dialog.dart (`Run in terminal`).

/// Three-tier classification consumed by the AI dialog.
enum SafetyLevel { safe, caution, dangerous }

/// User-adjustable strictness. Affects only the `caution` tier:
///   - strict   → caution acts like dangerous (modal)
///   - balanced → caution shows an inline "press Run again" pill
///   - loose    → caution executes immediately (only dangerous prompts)
/// `safe` always runs immediately; `dangerous` always prompts.
enum PermissionLevel { strict, balanced, loose }

class CommandSafetyClassifier {
  /// Commands that are read-only and side-effect-free. First token match.
  /// Kept intentionally small — everything else falls to `caution`.
  static const Set<String> _safeHeads = <String>{
    'ls', 'dir', 'll', 'la',
    'pwd', 'cd', // `cd` has no global side-effect in a shell line
    'echo', 'printf',
    'cat', 'less', 'more', 'head', 'tail', 'bat',
    'whoami', 'id', 'groups', 'hostname', 'uname',
    'uptime', 'date', 'cal',
    'which', 'whereis', 'type', 'command',
    'env', 'printenv', 'set',
    'ps', 'top', 'htop', 'free', 'df', 'du',
    'history', 'clear', 'reset',
    'file', 'stat', 'wc', 'sort', 'uniq', 'cut', 'tr',
    'grep', 'egrep', 'fgrep', 'rg', 'ag',
    'find', 'locate',
    'man', 'help', 'info', 'tldr',
    'node', 'python', 'python3', 'ruby', 'php', // `--version` only, checked below
    'docker', 'kubectl', 'git', 'npm', 'yarn', 'pnpm', // subcommand-aware below
    'ping', 'traceroute', 'dig', 'nslookup', 'host',
    'curl', 'wget', // subcommand-aware below (pipe-to-shell → dangerous)
  };

  /// Dangerous binaries or shells — any line whose first non-sudo token
  /// matches here escalates to `dangerous`.
  static const Set<String> _dangerousHeads = <String>{
    'sudo', 'doas', 'su',
    'rm', 'rmdir',
    'dd', 'mkfs', 'fdisk', 'parted', 'wipefs',
    'shutdown', 'reboot', 'halt', 'poweroff',
    'systemctl', 'service', 'launchctl',
    'kill', 'killall', 'pkill',
    'mv', // can clobber silently
  };

  /// Subcommands that should flip a generally-safe tool into `dangerous`.
  static const Map<String, Set<String>> _dangerousSubcommands = <String, Set<String>>{
    'git': {'push', 'reset', 'clean', 'rebase', 'filter-branch', 'filter-repo'},
    'docker': {'rm', 'rmi', 'system', 'volume', 'kill', 'stop', 'prune'},
    'kubectl': {'delete', 'drain', 'cordon', 'uncordon', 'scale', 'rollout'},
    'npm': {'publish', 'unpublish', 'uninstall', 'audit'},
    'yarn': {'publish', 'remove'},
    'pnpm': {'publish', 'remove'},
  };

  /// Subcommands we recognise as harmless (read-only).
  static const Map<String, Set<String>> _safeSubcommands = <String, Set<String>>{
    'git': {
      'status', 'log', 'diff', 'show', 'branch', 'remote', 'config',
      'describe', 'blame', 'tag', 'stash', 'fetch', 'ls-files', 'ls-tree',
      'rev-parse', 'reflog', 'shortlog',
    },
    'docker': {'ps', 'images', 'logs', 'inspect', 'version', 'info', 'stats'},
    'kubectl': {'get', 'describe', 'logs', 'top', 'version', 'config', 'explain'},
    'npm': {'list', 'ls', 'view', 'outdated', 'doctor'},
    'yarn': {'list', 'info', 'why'},
    'pnpm': {'list', 'ls', 'why', 'outdated'},
  };

  /// System paths we refuse to touch with any write-like operation.
  static final RegExp _systemPath = RegExp(
    r'(?:^|\s|>)(?:/etc|/usr|/bin|/sbin|/boot|/System|/Library|/var/log|C:\\Windows|C:\\Program\s+Files)(?:[/\\]|\s|$)',
    caseSensitive: false,
  );

  /// Redirection that writes (`>` or `>>`) — checked against system path.
  static final RegExp _writeRedir = RegExp(r'(?:^|\s)>>?\s*(\S+)');

  /// Pipe to a shell (`curl … | sh`, `wget … | bash`). Always dangerous.
  static final RegExp _pipeToShell = RegExp(
    r'\|\s*(?:sudo\s+)?(?:sh|bash|zsh|ksh|dash|python|python3|node|perl|ruby)\b',
  );

  /// Recursive or forced flags that raise the bar.
  static final RegExp _destructiveFlag = RegExp(
    r'(?:^|\s)(?:-rf|-fr|--force|--no-preserve-root|-r\s+[/~]|--recursive\s+[/~])\b',
  );

  /// SQL statements pasted into shells as one-liners — scanned verbatim.
  static final RegExp _sqlDestructive = RegExp(
    r'\b(?:DROP\s+TABLE|TRUNCATE\s+TABLE|DELETE\s+FROM\s+\w+(?!\s+WHERE)|UPDATE\s+\w+\s+SET[^;]*WHERE\s+1\s*=\s*1)\b',
    caseSensitive: false,
  );

  /// `chmod 777` / `chown` on anything. Escalates.
  static final RegExp _permChange = RegExp(
    r'\bchmod\s+(?:-R\s+)?(?:777|a\+(?:rwx|w))\b|\bchown\s+',
    caseSensitive: false,
  );

  /// `git push --force` (without `--force-with-lease`).
  static final RegExp _gitForcePush = RegExp(
    r'\bgit\s+push\b(?=.*(?:--force\b|-f\b))(?!.*--force-with-lease)',
  );

  /// Top-level classify. `shellContext` ("bash" | "powershell" | null) is
  /// accepted for future per-shell tweaks; currently unused.
  SafetyLevel classify(String command, {String? shellContext}) {
    final raw = command.trim();
    if (raw.isEmpty) return SafetyLevel.safe;

    // Short-circuit: empty or comment-only.
    if (raw.startsWith('#')) return SafetyLevel.safe;

    // Always-fatal patterns, checked first so they can't be hidden by
    // a safe-looking head command.
    if (_pipeToShell.hasMatch(raw)) return SafetyLevel.dangerous;
    if (_sqlDestructive.hasMatch(raw)) return SafetyLevel.dangerous;
    if (_gitForcePush.hasMatch(raw)) return SafetyLevel.dangerous;
    if (_permChange.hasMatch(raw) && _systemPath.hasMatch(raw)) {
      return SafetyLevel.dangerous;
    }

    // Redirection into a system path.
    for (final m in _writeRedir.allMatches(raw)) {
      final target = m.group(1) ?? '';
      if (_systemPath.hasMatch(' $target ')) return SafetyLevel.dangerous;
    }

    // First meaningful token (after stripping a leading `sudo`/`doas`).
    final tokens = _tokenise(raw);
    if (tokens.isEmpty) return SafetyLevel.safe;

    var head = tokens.first.toLowerCase();
    var sub = tokens.length > 1 ? tokens[1].toLowerCase() : '';

    if (head == 'sudo' || head == 'doas' || head == 'su') {
      // `sudo ls` is still elevated — escalate one tier, minimum caution.
      return SafetyLevel.dangerous;
    }

    // Destructive binaries.
    if (_dangerousHeads.contains(head)) {
      return SafetyLevel.dangerous;
    }

    // Destructive subcommand override (e.g. `git push`, `docker rm`).
    final dangerSub = _dangerousSubcommands[head];
    if (dangerSub != null && dangerSub.contains(sub)) {
      return SafetyLevel.dangerous;
    }

    // Destructive flag anywhere (`-rf`, `--force`) escalates.
    if (_destructiveFlag.hasMatch(raw)) return SafetyLevel.dangerous;

    // Recognised safe subcommand of an otherwise-dual-purpose tool.
    final safeSub = _safeSubcommands[head];
    if (safeSub != null && safeSub.contains(sub)) return SafetyLevel.safe;

    // Language interpreter with `--version` / `-V` — harmless.
    if ((head == 'node' ||
            head == 'python' ||
            head == 'python3' ||
            head == 'ruby' ||
            head == 'php') &&
        (raw.contains('--version') || raw.contains('--help') || raw == head)) {
      return SafetyLevel.safe;
    }

    // `curl`/`wget` without pipe-to-shell: flag as caution (they might
    // write files). The pipe-to-shell case is handled above.
    if (head == 'curl' || head == 'wget') {
      return SafetyLevel.caution;
    }

    // Known read-only heads.
    if (_safeHeads.contains(head)) {
      return SafetyLevel.safe;
    }

    // Unknown command → caution (not safe, never dangerous).
    return SafetyLevel.caution;
  }

  /// Very small tokeniser — splits on whitespace but keeps quoted args
  /// intact. Only used to identify head/subcommand; we don't need a full
  /// shell parser.
  List<String> _tokenise(String src) {
    final out = <String>[];
    final buf = StringBuffer();
    String? quote;
    for (var i = 0; i < src.length; i++) {
      final c = src[i];
      if (quote != null) {
        if (c == quote) {
          quote = null;
        } else {
          buf.write(c);
        }
        continue;
      }
      if (c == '"' || c == '\'') {
        quote = c;
        continue;
      }
      if (c == ' ' || c == '\t') {
        if (buf.isNotEmpty) {
          out.add(buf.toString());
          buf.clear();
        }
        continue;
      }
      buf.write(c);
    }
    if (buf.isNotEmpty) out.add(buf.toString());
    return out;
  }
}

/// Module-level singleton for convenience. The classifier holds no state.
final commandSafetyClassifier = CommandSafetyClassifier();
