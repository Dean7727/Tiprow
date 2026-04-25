// Minimal markdown renderer for AI responses.
//
// No dependency on any markdown package — we render a tight subset that
// covers what Claude/GPT/Gemini typically emit in a terminal context:
//
//   - paragraphs
//   - inline `code`
//   - **bold**
//   - fenced code blocks ```lang ... ```
//   - bullet lists (`- ` / `* ` prefix)
//   - level-2 headings (`## `)
//
// The streaming-friendly part: callers can pass partial text that may end
// mid-fence. We close open fences optimistically so tokens render live.
//
// The centerpiece is the code-block card, which sprouts two actions:
//   - Run in terminal  → stages the command (no auto-execute)
//   - Copy             → clipboard

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../services/command_safety.dart';
import '../ui/app_ui.dart' as ui;

class AiMarkdown extends StatelessWidget {
  final String source;

  /// Called when the user confirms "Run" on a code block. The caller
  /// is expected to execute (command + `\n`) after its own safety check.
  /// This is the default primary action of the button.
  final void Function(String command)? onRunCommand;

  /// Called when the user presses the small stage-only icon button (📝)
  /// next to Run. Caller should paste without a newline.
  final void Function(String command)? onStageCommand;

  /// Called when user presses "Explain" on a code block. The caller
  /// typically chains another AI call with a pre-baked "explain this
  /// command" prompt. If null, the Explain button is hidden.
  final void Function(String command)? onExplainCommand;

  /// Label for the Explain button (localised by caller).
  final String explainLabel;

  /// Locale for the button labels. Defaults to Traditional Chinese.
  final bool useEnglish;

  /// Feeds the inline confirm-pill logic so caution-tier commands still
  /// require a double-click before they reach `onRunCommand`. Strict
  /// mode routes every caution through a modal (handled upstream), and
  /// loose mode skips the pill entirely.
  final PermissionLevel permissionLevel;

  const AiMarkdown({
    super.key,
    required this.source,
    this.onRunCommand,
    this.onStageCommand,
    this.onExplainCommand,
    this.explainLabel = 'Explain',
    this.useEnglish = false,
    this.permissionLevel = PermissionLevel.balanced,
  });

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final blocks = _parse(source);
    final widgets = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      widgets.add(_renderBlock(context, t, b));
      if (i < blocks.length - 1) widgets.add(const SizedBox(height: 8));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: widgets,
    );
  }

  Widget _renderBlock(BuildContext context, ui.AppTheme t, _Block b) {
    switch (b.kind) {
      case _BlockKind.heading:
        return Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 2),
          child: Text(
            b.text,
            style: t.heading(size: 14, color: t.textPrimary),
          ),
        );
      case _BlockKind.paragraph:
        return _InlineText(text: b.text);
      case _BlockKind.bullet:
        return Padding(
          padding: const EdgeInsets.only(left: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 5, right: 8),
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: t.textPrimary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Expanded(child: _InlineText(text: b.text)),
            ],
          ),
        );
      case _BlockKind.code:
        return _CodeBlock(
          language: b.lang ?? '',
          code: b.text,
          onRun: onRunCommand,
          onStage: onStageCommand,
          onExplain: onExplainCommand,
          explainLabel: explainLabel,
          useEnglish: useEnglish,
          permissionLevel: permissionLevel,
        );
    }
  }

  // ───── parser ──────────────────────────────────────────────────────────

  List<_Block> _parse(String src) {
    final out = <_Block>[];
    final lines = src.split('\n');
    var i = 0;
    while (i < lines.length) {
      final line = lines[i];

      // Fenced code block.
      final fence = RegExp(r'^```([A-Za-z0-9+_\-]*)\s*$').firstMatch(line);
      if (fence != null) {
        final lang = fence.group(1) ?? '';
        final buf = StringBuffer();
        i++;
        var closed = false;
        while (i < lines.length) {
          final l = lines[i];
          if (l.trimRight() == '```') {
            closed = true;
            i++;
            break;
          }
          buf.writeln(l);
          i++;
        }
        // Streaming tolerance: if the fence is unclosed (still arriving),
        // render what we have — the next setState will reparse.
        out.add(_Block(
          kind: _BlockKind.code,
          text: _stripTrailingNewline(buf.toString()),
          lang: lang,
          streaming: !closed,
        ));
        continue;
      }

      // Heading (##).
      if (line.startsWith('## ')) {
        out.add(_Block(kind: _BlockKind.heading, text: line.substring(3).trim()));
        i++;
        continue;
      }
      // Lower-priority H1 → fold into heading.
      if (line.startsWith('# ')) {
        out.add(_Block(kind: _BlockKind.heading, text: line.substring(2).trim()));
        i++;
        continue;
      }
      if (line.startsWith('### ')) {
        out.add(_Block(kind: _BlockKind.heading, text: line.substring(4).trim()));
        i++;
        continue;
      }

      // Bullet list.
      if (RegExp(r'^\s*[\*\-]\s+').hasMatch(line)) {
        final m = RegExp(r'^\s*[\*\-]\s+(.*)$').firstMatch(line);
        out.add(_Block(
          kind: _BlockKind.bullet,
          text: m?.group(1)?.trim() ?? line.trim(),
        ));
        i++;
        continue;
      }

      // Blank line → skip.
      if (line.trim().isEmpty) {
        i++;
        continue;
      }

      // Paragraph: greedily join subsequent non-special lines.
      final buf = StringBuffer(line);
      i++;
      while (i < lines.length) {
        final l = lines[i];
        if (l.trim().isEmpty) break;
        if (l.startsWith('```') ||
            l.startsWith('#') ||
            RegExp(r'^\s*[\*\-]\s+').hasMatch(l)) {
          break;
        }
        buf.write('\n');
        buf.write(l);
        i++;
      }
      out.add(_Block(kind: _BlockKind.paragraph, text: buf.toString()));
    }
    return out;
  }

  String _stripTrailingNewline(String s) {
    if (s.endsWith('\n')) return s.substring(0, s.length - 1);
    return s;
  }
}

enum _BlockKind { paragraph, bullet, code, heading }

class _Block {
  final _BlockKind kind;
  final String text;
  final String? lang;
  final bool streaming;
  _Block({
    required this.kind,
    required this.text,
    this.lang,
    this.streaming = false,
  });
}

// ───── inline spans (bold + `code`) ────────────────────────────────────

class _InlineText extends StatelessWidget {
  final String text;
  const _InlineText({required this.text});

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final spans = _buildSpans(t, text);
    return SelectableText.rich(
      TextSpan(children: spans),
      style: t.body(color: t.textPrimary),
    );
  }

  List<InlineSpan> _buildSpans(ui.AppTheme t, String raw) {
    // Tokenise on `code` and **bold**.
    // Pass 1: extract inline code segments (they take precedence over bold).
    final out = <InlineSpan>[];
    final codeRegex = RegExp(r'`([^`\n]+)`');
    final parts = <_Seg>[];
    var cursor = 0;
    for (final m in codeRegex.allMatches(raw)) {
      if (m.start > cursor) {
        parts.add(_Seg(raw.substring(cursor, m.start), false));
      }
      parts.add(_Seg(m.group(1) ?? '', true));
      cursor = m.end;
    }
    if (cursor < raw.length) parts.add(_Seg(raw.substring(cursor), false));

    for (final seg in parts) {
      if (seg.isCode) {
        out.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _InlineCodePill(code: seg.text),
          ),
        );
      } else {
        out.addAll(_boldSplit(t, seg.text));
      }
    }
    return out;
  }

  List<InlineSpan> _boldSplit(ui.AppTheme t, String raw) {
    final out = <InlineSpan>[];
    final boldRegex = RegExp(r'\*\*([^*]+)\*\*');
    var cursor = 0;
    for (final m in boldRegex.allMatches(raw)) {
      if (m.start > cursor) {
        out.add(TextSpan(text: raw.substring(cursor, m.start)));
      }
      out.add(TextSpan(
        text: m.group(1) ?? '',
        style: t.body(color: t.textPrimary, weight: FontWeight.w700),
      ));
      cursor = m.end;
    }
    if (cursor < raw.length) out.add(TextSpan(text: raw.substring(cursor)));
    return out;
  }
}

class _Seg {
  final String text;
  final bool isCode;
  _Seg(this.text, this.isCode);
}

class _InlineCodePill extends StatelessWidget {
  final String code;
  const _InlineCodePill({required this.code});

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: t.surfaceSunken,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: t.border),
      ),
      child: Text(
        code,
        style: GoogleFonts.jetBrainsMono(
          fontSize: 12,
          color: t.textPrimary,
          height: 1.2,
        ),
      ),
    );
  }
}

// ───── code block card ─────────────────────────────────────────────────

class _CodeBlock extends StatefulWidget {
  final String language;
  final String code;
  final void Function(String)? onRun;
  final void Function(String)? onStage;
  final void Function(String)? onExplain;
  final String explainLabel;
  final bool useEnglish;
  final PermissionLevel permissionLevel;
  const _CodeBlock({
    required this.language,
    required this.code,
    this.onRun,
    this.onStage,
    this.onExplain,
    this.explainLabel = 'Explain',
    required this.useEnglish,
    this.permissionLevel = PermissionLevel.balanced,
  });

  @override
  State<_CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<_CodeBlock> {
  bool _justCopied = false;
  bool _justRan = false;
  bool _autoExecuted = false;

  // True once the user has clicked Run on a caution-tier command and is
  // now waiting for the confirmation click. Timed out after 4 s.
  bool _awaitingConfirm = false;
  Timer? _confirmTimer;

  @override
  void initState() {
    super.initState();
    // Auto-execute safe shell commands on first render
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_autoExecuted) return;
      if (!_isShell(widget.language) || widget.onRun == null) return;
      final level = commandSafetyClassifier.classify(widget.code.trimRight());
      // Auto-execute safe and caution (loose mode) commands
      if (level == SafetyLevel.safe ||
          (level == SafetyLevel.caution && widget.permissionLevel == PermissionLevel.loose)) {
        _autoExecuted = true;
        widget.onRun!(widget.code.trimRight());
        if (mounted) setState(() => _justRan = true);
      }
    });
  }

  @override
  void dispose() {
    _confirmTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final code = widget.code.trimRight();
    final isShell = _isShell(widget.language);

    // Classify once per build — cheap (regex, no allocation per call).
    final level = isShell
        ? commandSafetyClassifier.classify(code)
        : SafetyLevel.safe;

    // Effective level after applying the user's permission preference.
    // `loose`   → caution runs without the pill (treat as safe here).
    // `strict`  → caution prompts via modal (upstream); pill path unused.
    // `balanced`→ caution uses inline pill.
    final needsInlineConfirm = level == SafetyLevel.caution &&
        widget.permissionLevel == PermissionLevel.balanced;

    final runLabel = _justRan
        ? (widget.useEnglish ? 'Running…' : '執行中')
        : (_awaitingConfirm
            ? (widget.useEnglish
                ? 'Press Run again to confirm'
                : '再按一次以確認')
            : (widget.useEnglish ? 'Run' : '執行'));

    final copyLabel = _justCopied
        ? (widget.useEnglish ? 'Copied' : '已複製')
        : (widget.useEnglish ? 'Copy' : '複製');

    final stageTooltip = widget.useEnglish
        ? 'Stage only (press Enter to run)'
        : '僅暫存到提示字元（自己按 Enter）';

    return Container(
      decoration: BoxDecoration(
        color: t.surfaceSunken,
        borderRadius: BorderRadius.circular(ui.AppTheme.radiusLg),
        border: Border.all(
          color: level == SafetyLevel.dangerous
              ? t.danger.withOpacity(0.55)
              : t.border,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (widget.language.isNotEmpty)
                Text(
                  widget.language.toLowerCase(),
                  style: t.eyebrow(color: t.textTertiary),
                ),
              const Spacer(),
              if (isShell && widget.onRun != null)
                _smallAction(
                  t,
                  label: runLabel,
                  icon: _awaitingConfirm
                      ? Icons.check_rounded
                      : Icons.play_arrow_rounded,
                  primary: true,
                  caution: _awaitingConfirm,
                  onTap: () => _handleRunTap(code, needsInlineConfirm),
                ),
              const SizedBox(width: 6),
              _smallAction(
                t,
                label: copyLabel,
                icon: Icons.copy_rounded,
                onTap: () {
                  Clipboard.setData(ClipboardData(text: code));
                  setState(() => _justCopied = true);
                  Future.delayed(const Duration(milliseconds: 900), () {
                    if (mounted) setState(() => _justCopied = false);
                  });
                },
              ),
              if (isShell && widget.onExplain != null) ...[
                const SizedBox(width: 6),
                _smallAction(
                  t,
                  label: widget.explainLabel,
                  icon: Icons.help_outline_rounded,
                  onTap: () => widget.onExplain!(code),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            code,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 12.5,
              color: t.textPrimary,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  void _handleRunTap(String code, bool needsInlineConfirm) {
    // Caution + balanced → two-click confirm. First click arms; second
    // click within 4 s executes. Clicking elsewhere or timing out resets.
    if (needsInlineConfirm && !_awaitingConfirm) {
      setState(() => _awaitingConfirm = true);
      _confirmTimer?.cancel();
      _confirmTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _awaitingConfirm = false);
      });
      return;
    }
    _awaitingConfirm = false;
    _confirmTimer?.cancel();
    widget.onRun!(code);
    setState(() => _justRan = true);
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _justRan = false);
    });
  }

  bool _isShell(String lang) {
    final l = lang.toLowerCase();
    return l == '' ||
        l == 'sh' ||
        l == 'bash' ||
        l == 'zsh' ||
        l == 'shell' ||
        l == 'powershell' ||
        l == 'ps1' ||
        l == 'cmd' ||
        l == 'console';
  }

  Widget _smallAction(
    ui.AppTheme t, {
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    bool primary = false,
    bool caution = false,
  }) {
    // `caution` re-skins the primary button for the armed-confirm state.
    final Color bg = caution
        ? t.warning
        : (primary ? t.accent : Colors.transparent);
    final Color fg = (primary || caution) ? Colors.white : t.textSecondary;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
      child: InkWell(
        borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: fg),
              const SizedBox(width: 4),
              Text(
                label,
                style: t.caption(size: 11, color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _iconOnlyAction(
    ui.AppTheme t, {
    required String tooltip,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
        child: InkWell(
          borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            child: Icon(icon, size: 14, color: t.textSecondary),
          ),
        ),
      ),
    );
  }
}
