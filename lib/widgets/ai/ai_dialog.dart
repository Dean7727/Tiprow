// In-session AI dialog — the terminal companion.
//
// See docs/AI_DIALOG_SPEC_V2.md for the full behavioral spec. Short version:
//
//   - Answer-first layout (headline, prose, code block, source attribution).
//   - Focus is TRAPPED inside the dialog while visible — keys CANNOT reach
//     the PTY. The terminal guards its own handlers against
//     `AiDialogController.isOpen`. See terminal_screen.dart for the other
//     half of the contract.
//   - `AiService.stream()` is the ONLY path. The user's question is never
//     piped into the terminal (that was Bug A).
//   - Session-local prompt history (20 entries, ↑/↓ in input).
//   - "Run in terminal" stages commands; never auto-runs.
//   - "Explain this command" chains a second AI call under the code block.
//   - White text throughout on dark panes (user directive).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/ai_service.dart';
import '../../services/command_safety.dart';
import '../ui/app_ui.dart' as ui;
import 'ai_error.dart';
import 'ai_markdown.dart';

/// Global open/closed flag read by `terminal_screen.dart` to suppress its
/// own keyboard handlers while the AI dialog has focus. This is the lever
/// that fixes Bug A: without it, keystrokes leak into the PTY even when
/// the dialog is rendered above the terminal.
class AiDialogController {
  AiDialogController._();
  static bool _isOpen = false;
  static bool get isOpen => _isOpen;

  // ignore: use_setters_to_change_properties
  static void setOpen(bool value) {
    _isOpen = value;
  }
}

/// Callback: send `command` to the active terminal tab.
///
/// `execute: true`  → command + `\n` (runs immediately).
/// `execute: false` → bare text staged at the prompt (user presses Enter).
///
/// The classifier in `command_safety.dart` decides which the dialog
/// requests; the callback itself is dumb.
typedef StageCommandCallback = void Function(String command, {bool execute});

/// Callback: read the last N lines of the active terminal.
typedef ReadTerminalCallback = String Function();

/// Callback: navigate to the AI provider settings page.
typedef OpenSettingsCallback = void Function();

/// Callback: open an external URL (billing page).
typedef OpenExternalCallback = void Function(String url);

class AiDialog extends StatefulWidget {
  final VoidCallback onDismiss;
  final StageCommandCallback onStageCommand;
  final ReadTerminalCallback? readTerminal;
  final OpenSettingsCallback onOpenSettings;
  final OpenExternalCallback? onOpenExternal;

  /// Host/name of the active SSH connection, if any. Informs the context
  /// block sent to the model.
  final String? activeHost;

  /// Shell kind ("bash", "zsh", "powershell", ...) if known.
  final String? shellKind;

  /// Whether to use English microcopy. Otherwise Traditional Chinese.
  final bool useEnglish;

  /// User-controlled strictness for the safety classifier. See the
  /// `PermissionLevel` enum doc; `balanced` is the product default.
  final PermissionLevel permissionLevel;

  const AiDialog({
    super.key,
    required this.onDismiss,
    required this.onStageCommand,
    required this.onOpenSettings,
    this.readTerminal,
    this.onOpenExternal,
    this.activeHost,
    this.shellKind,
    this.useEnglish = false,
    this.permissionLevel = PermissionLevel.balanced,
  });

  @override
  State<AiDialog> createState() => _AiDialogState();
}

class _AiDialogState extends State<AiDialog>
    with SingleTickerProviderStateMixin {
  final _service = AIService();
  final _inputController = TextEditingController();
  final _inputFocus = FocusNode(debugLabel: 'ai.input');
  final _panelScope = FocusScopeNode(debugLabel: 'ai.panel');
  final _scrollCtl = ScrollController();

  // Latest user question + streaming assistant buffer.
  String? _userQuestion;
  DateTime? _questionAt;
  String _assistantBuffer = '';
  AiError? _error;
  bool _streaming = false;
  bool _includeContext = true;
  bool _contextExpanded = false;

  // Line range of terminal buffer that was sent with the last question,
  // for the source-attribution caption.
  int? _lastCtxLineStart;
  int? _lastCtxLineEnd;
  int? _lastCtxChars;

  // Session-local prompt history (prompts only, cap 20).
  final List<String> _history = [];
  int _historyCursor = -1; // -1 = live draft
  String _liveDraft = '';

  StreamSubscription<String>? _sub;
  Timer? _cursorTimer;
  bool _cursorOn = true;
  late AnimationController _entrance;

  // Focus node restored on dismiss.
  FocusNode? _previousFocus;

  @override
  void initState() {
    super.initState();
    AiDialogController.setOpen(true);
    _previousFocus = FocusManager.instance.primaryFocus;

    _entrance = AnimationController(
      vsync: this,
      duration: ui.AppTheme.motionBase,
    )..forward();
    _cursorTimer = Timer.periodic(const Duration(milliseconds: 550), (_) {
      if (!mounted) return;
      if (_streaming) setState(() => _cursorOn = !_cursorOn);
    });

    // Focus trap — two-frame request so we land AFTER the terminal's own
    // `_terminalFocusNode.requestFocus()` post-frame callback has fired
    // (see terminal_screen.dart:2232).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _panelScope.requestFocus();
        _inputFocus.requestFocus();
      });
    });
  }

  @override
  void dispose() {
    AiDialogController.setOpen(false);
    _sub?.cancel();
    _service.cancelRequest();
    _cursorTimer?.cancel();
    _inputController.dispose();
    _inputFocus.dispose();
    _panelScope.dispose();
    _scrollCtl.dispose();
    _entrance.dispose();

    // Best-effort restore of prior focus so the terminal regains keyboard
    // control after the dialog closes.
    final prev = _previousFocus;
    if (prev != null && prev.canRequestFocus) {
      // ignore: discarded_futures
      Future.microtask(() {
        if (prev.context != null) prev.requestFocus();
      });
    }
    super.dispose();
  }

  // ───── text ────────────────────────────────────────────────────────────

  String get _placeholder => widget.useEnglish
      ? 'Ask about this terminal — Ctrl+J to toggle'
      : '詢問這個終端機 — Ctrl+J 開關';

  String get _emptyHelper => widget.useEnglish
      ? "Ask what an error means, or describe what you want and I'll write the command. I read the last 80 lines by default."
      : '問我錯誤的意思，或描述你要什麼，我會寫出指令。我預設讀取最近 80 行輸出。';

  String get _sendLabel => widget.useEnglish ? 'Send' : '送出';
  String get _stopLabel => widget.useEnglish ? 'Stop' : '停止';
  String get _youLabel => widget.useEnglish ? 'YOU' : '你';
  String get _contextOnLabel =>
      widget.useEnglish ? 'Context' : '脈絡';
  String get _contextOffLabel =>
      widget.useEnglish ? 'Context · none' : '脈絡 · 無';
  String get _turnOffLabel =>
      widget.useEnglish ? 'turn off' : '關閉';
  String get _turnOnLabel =>
      widget.useEnglish ? 'turn on' : '開啟';
  String get _explainLabel =>
      widget.useEnglish ? 'Explain' : '解釋';

  // ───── context assembly ───────────────────────────────────────────────

  String? _buildContext() {
    _lastCtxLineStart = null;
    _lastCtxLineEnd = null;
    _lastCtxChars = null;
    if (!_includeContext) return null;
    final buf = StringBuffer();
    if (widget.activeHost != null && widget.activeHost!.isNotEmpty) {
      buf.writeln('host: ${widget.activeHost}');
    }
    if (widget.shellKind != null && widget.shellKind!.isNotEmpty) {
      buf.writeln('shell: ${widget.shellKind}');
    }
    final screen = widget.readTerminal?.call() ?? '';
    if (screen.isNotEmpty) {
      final lines = screen.split('\n');
      const tailCount = 80;
      final start = lines.length > tailCount
          ? lines.length - tailCount
          : 0;
      final tail = lines.sublist(start).join('\n');
      var clipped = tail;
      if (clipped.length > 8000) {
        clipped = clipped.substring(clipped.length - 8000);
      }
      buf.writeln('recent_output:');
      buf.writeln(clipped);
      _lastCtxLineStart = start + 1;
      _lastCtxLineEnd = lines.length;
      _lastCtxChars = clipped.length;
    }
    final out = buf.toString().trim();
    return out.isEmpty ? null : out;
  }

  String _peekContextPreview() {
    final screen = widget.readTerminal?.call() ?? '';
    if (screen.isEmpty) return '';
    final lines = screen.split('\n');
    const tailCount = 80;
    final tail = lines.length > tailCount
        ? lines.sublist(lines.length - tailCount).join('\n')
        : screen;
    // For the UI preview show only last 6 lines.
    final preview = tail.split('\n');
    final previewTail = preview.length > 6
        ? preview.sublist(preview.length - 6)
        : preview;
    return previewTail.join('\n');
  }

  // ───── send / stream ──────────────────────────────────────────────────

  Future<void> _send({String? override}) async {
    final text = (override ?? _inputController.text).trim();
    if (text.isEmpty || _streaming) return;
    _inputController.clear();

    // Push to history (dedupe against most recent).
    if (_history.isEmpty || _history.first != text) {
      _history.insert(0, text);
      if (_history.length > 20) _history.removeLast();
    }
    _historyCursor = -1;
    _liveDraft = '';

    setState(() {
      _userQuestion = text;
      _questionAt = DateTime.now();
      _assistantBuffer = '';
      _error = null;
      _streaming = true;
      _cursorOn = true;
    });

    _sub?.cancel();
    _sub = _service
        .stream(userPrompt: text, context: _buildContext())
        .listen(
      (chunk) {
        if (!mounted) return;
        setState(() {
          _assistantBuffer += chunk;
        });
        _scrollToBottom();
      },
      onError: (e) {
        if (!mounted) return;
        setState(() {
          _streaming = false;
          if (e is AiCancelledError) {
            // keep partial buffer; no error card
          } else if (e is AiError) {
            _error = e;
          } else {
            _error = AiUnknownError('unknown', e.toString());
          }
        });
      },
      onDone: () {
        if (!mounted) return;
        setState(() => _streaming = false);
        _inputFocus.requestFocus();
      },
      cancelOnError: true,
    );
  }

  void _stop() {
    _service.cancelRequest();
    _sub?.cancel();
    if (mounted) setState(() => _streaming = false);
  }

  void _retry() {
    if (_userQuestion == null) return;
    final q = _userQuestion!;
    setState(() {
      _assistantBuffer = '';
      _error = null;
      _streaming = true;
    });
    _sub?.cancel();
    _sub = _service
        .stream(userPrompt: q, context: _buildContext())
        .listen(
      (chunk) {
        if (!mounted) return;
        setState(() => _assistantBuffer += chunk);
        _scrollToBottom();
      },
      onError: (e) {
        if (!mounted) return;
        setState(() {
          _streaming = false;
          if (e is AiCancelledError) {
            // cancelled — keep partial
          } else if (e is AiError) {
            _error = e;
          } else {
            _error = AiUnknownError('unknown', e.toString());
          }
        });
      },
      onDone: () {
        if (!mounted) return;
        setState(() => _streaming = false);
      },
      cancelOnError: true,
    );
  }

  // ───── safety-aware run ───────────────────────────────────────────────
  //
  // Routing:
  //   safe      → execute immediately, no UI.
  //   caution   → inline pill on the code-block (handled in ai_markdown);
  //               when the user actually confirms, we get `execute: true`.
  //   dangerous → full modal; on confirm, execute.
  //
  // Also respects `permissionLevel`:
  //   loose    → caution runs immediately (only dangerous prompts).
  //   strict   → caution is treated as dangerous (modal).
  //   balanced → default behaviour above.
  Future<void> _handleRunCommand(String command) async {
    final level = commandSafetyClassifier.classify(
      command,
      shellContext: widget.shellKind,
    );

    // `loose` downgrades caution → safe; `strict` upgrades caution → dangerous.
    var effective = level;
    if (level == SafetyLevel.caution) {
      if (widget.permissionLevel == PermissionLevel.loose) {
        effective = SafetyLevel.safe;
      } else if (widget.permissionLevel == PermissionLevel.strict) {
        effective = SafetyLevel.dangerous;
      }
    }

    if (effective == SafetyLevel.safe) {
      widget.onStageCommand(command, execute: true);
      return;
    }
    if (effective == SafetyLevel.caution) {
      // ai_markdown's _CodeBlock handles the two-click confirm pill. By
      // the time it calls onRunCommand the user has already confirmed
      // once — run.
      widget.onStageCommand(command, execute: true);
      return;
    }

    // dangerous — explicit modal.
    final confirmed = await _confirmDangerous(command);
    if (confirmed == true) {
      widget.onStageCommand(command, execute: true);
    }
  }

  Future<bool?> _confirmDangerous(String command) {
    final t = ui.AppTheme.of(context);
    final title = widget.useEnglish
        ? 'Dangerous command'
        : '危險指令';
    final subtitle = widget.useEnglish
        ? 'This command can modify or destroy data. Review it carefully before running.'
        : '這個指令可能會修改或刪除資料，請仔細確認後再執行。';
    final okLabel =
        widget.useEnglish ? 'Execute anyway' : '仍要執行';
    final cancelLabel = widget.useEnglish ? 'Cancel' : '取消';

    return showDialog<bool>(
      context: context,
      barrierColor: t.overlay.withOpacity(0.55),
      builder: (ctx) => AlertDialog(
        backgroundColor: t.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ui.AppTheme.radiusLg),
          side: BorderSide(color: t.danger.withOpacity(0.5)),
        ),
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: t.danger, size: 18),
            const SizedBox(width: 8),
            Text(
              title,
              style: t.heading(size: 14, color: t.textPrimary),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              subtitle,
              style: t.body(size: 12.5, color: t.textPrimary),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: t.surfaceSunken,
                borderRadius:
                    BorderRadius.circular(ui.AppTheme.radiusSm),
                border: Border.all(color: t.danger.withOpacity(0.4)),
              ),
              child: SelectableText(
                command,
                style: t.mono(size: 12, color: t.textPrimary),
              ),
            ),
          ],
        ),
        actions: [
          ui.AppButton(
            label: cancelLabel,
            size: ui.AppButtonSize.sm,
            variant: ui.AppButtonVariant.ghost,
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
          ui.AppButton.danger(
            label: okLabel,
            size: ui.AppButtonSize.sm,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtl.hasClients) return;
      _scrollCtl.animateTo(
        _scrollCtl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOut,
      );
    });
  }

  // ───── history nav ────────────────────────────────────────────────────

  void _historyPrev() {
    if (_history.isEmpty) return;
    if (_historyCursor == -1) {
      _liveDraft = _inputController.text;
    }
    final next = _historyCursor + 1;
    if (next >= _history.length) return;
    setState(() {
      _historyCursor = next;
      _inputController.text = _history[next];
      _inputController.selection = TextSelection.collapsed(
        offset: _inputController.text.length,
      );
    });
  }

  void _historyNext() {
    if (_historyCursor == -1) return;
    final next = _historyCursor - 1;
    setState(() {
      _historyCursor = next;
      if (next == -1) {
        _inputController.text = _liveDraft;
      } else {
        _inputController.text = _history[next];
      }
      _inputController.selection = TextSelection.collapsed(
        offset: _inputController.text.length,
      );
    });
  }

  // ───── build ──────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final locale =
        widget.useEnglish ? AiErrorLocale.en : AiErrorLocale.zhTW;

    return Stack(
      children: [
        // Scrim — opaque hit-testing so pointer events DON'T fall through
        // to the terminal below. Clicking dismisses.
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onDismiss,
            child: FadeTransition(
              opacity: _entrance,
              child: Container(color: t.overlay.withOpacity(0.35)),
            ),
          ),
        ),
        // Panel — bottom-right. FocusScope keeps keys out of the terminal.
        Positioned(
          right: 16,
          bottom: 16,
          child: FadeTransition(
            opacity: _entrance,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.05, 0),
                end: Offset.zero,
              ).animate(CurvedAnimation(
                parent: _entrance,
                curve: ui.AppTheme.motionEase,
              )),
              child: FocusScope(
                node: _panelScope,
                autofocus: true,
                canRequestFocus: true,
                child: Shortcuts(
                  shortcuts: <ShortcutActivator, Intent>{
                    const SingleActivator(LogicalKeyboardKey.escape):
                        const _DismissIntent(),
                    const SingleActivator(LogicalKeyboardKey.arrowUp):
                        const _HistoryPrevIntent(),
                    const SingleActivator(LogicalKeyboardKey.arrowDown):
                        const _HistoryNextIntent(),
                    const SingleActivator(LogicalKeyboardKey.enter,
                            control: true):
                        const _SendIntent(),
                  },
                  child: Actions(
                    actions: <Type, Action<Intent>>{
                      _DismissIntent: CallbackAction<_DismissIntent>(
                        onInvoke: (_) {
                          if (_streaming) {
                            _stop();
                          } else {
                            widget.onDismiss();
                          }
                          return null;
                        },
                      ),
                      _HistoryPrevIntent: CallbackAction<_HistoryPrevIntent>(
                        onInvoke: (_) {
                          _historyPrev();
                          return null;
                        },
                      ),
                      _HistoryNextIntent: CallbackAction<_HistoryNextIntent>(
                        onInvoke: (_) {
                          _historyNext();
                          return null;
                        },
                      ),
                      _SendIntent: CallbackAction<_SendIntent>(
                        onInvoke: (_) {
                          _send();
                          return null;
                        },
                      ),
                    },
                    child: _panel(t, locale),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _panel(ui.AppTheme t, AiErrorLocale locale) {
    return Material(
      color: Colors.transparent,
      child: Container(
        width: 460,
        constraints: const BoxConstraints(maxHeight: 520),
        decoration: BoxDecoration(
          color: t.surfaceElevated,
          borderRadius: BorderRadius.circular(ui.AppTheme.radiusLg),
          border: Border.all(color: t.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _header(t),
            Flexible(child: _body(t, locale)),
            _divider(t),
            _inputBar(t),
          ],
        ),
      ),
    );
  }

  Widget _header(ui.AppTheme t) {
    final title = widget.useEnglish ? 'AI' : 'AI 助手';
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
      child: Row(
        children: [
          Icon(Icons.auto_awesome_rounded, size: 14, color: t.accent),
          const SizedBox(width: 8),
          Text(
            title,
            style: t.label(
              size: 12,
              color: t.textPrimary,
              weight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _service.modelName,
            style: t.caption(size: 10, color: t.textTertiary),
          ),
          const Spacer(),
          IconButton(
            tooltip: widget.useEnglish ? 'Close (Esc)' : '關閉 (Esc)',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(
                minWidth: 26, minHeight: 26, maxWidth: 26, maxHeight: 26),
            icon: Icon(Icons.close_rounded, size: 14, color: t.textSecondary),
            onPressed: widget.onDismiss,
          ),
        ],
      ),
    );
  }

  Widget _divider(ui.AppTheme t) =>
      Container(height: 1, color: t.border);

  Widget _body(ui.AppTheme t, AiErrorLocale locale) {
    // Empty state
    if (_userQuestion == null && !_streaming && _error == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
        child: Text(
          _emptyHelper,
          style: t.body(size: 12.5, color: t.textPrimary),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: SingleChildScrollView(
        controller: _scrollCtl,
        physics: const ClampingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_userQuestion != null) _youEyebrow(t, _userQuestion!),
            const SizedBox(height: 6),
            if (_error != null)
              AiErrorCard(
                error: _error!,
                locale: locale,
                onOpenSettings: () {
                  widget.onOpenSettings();
                },
                onRetry: _retry,
                onOpenExternal: widget.onOpenExternal,
              )
            else
              _assistantView(t),
            if (_error == null &&
                !_streaming &&
                _assistantBuffer.isNotEmpty &&
                _lastCtxLineStart != null)
              _sourceCaption(t),
          ],
        ),
      ),
    );
  }

  Widget _youEyebrow(ui.AppTheme t, String text) {
    final hh = _questionAt?.hour.toString().padLeft(2, '0') ?? '';
    final mm = _questionAt?.minute.toString().padLeft(2, '0') ?? '';
    final stamp = _questionAt == null ? '' : ' · $hh:$mm';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$_youLabel$stamp',
          style: t.eyebrow(color: t.textTertiary),
        ),
        const SizedBox(height: 2),
        SelectableText(
          text,
          style: t.body(size: 12, color: t.textPrimary),
        ),
      ],
    );
  }

  Widget _sourceCaption(ui.AppTheme t) {
    final s = _lastCtxLineStart!;
    final e = _lastCtxLineEnd!;
    final chars = _lastCtxChars ?? 0;
    final kilo = (chars / 1000).toStringAsFixed(1);
    final label = widget.useEnglish
        ? 'Read terminal lines $s–$e · ${e - s + 1} lines · ~${kilo}k chars'
        : '讀取終端 $s–$e 行 · ${e - s + 1} 行 · 約 ${kilo}k 字元';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        label,
        style: t.caption(size: 10, color: t.textTertiary),
      ),
    );
  }

  Widget _assistantView(ui.AppTheme t) {
    if (_assistantBuffer.isEmpty && _streaming) {
      return Row(children: [_typingCursor(t)]);
    }

    // Extract headline: first **bolded** sentence, or first sentence.
    final headline = _extractHeadline(_assistantBuffer);
    final body = headline == null
        ? _assistantBuffer
        : _stripHeadline(_assistantBuffer, headline);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (headline != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8, top: 2),
            child: SelectableText(
              headline,
              style: t.mono(
                size: 13.5,
                color: t.textPrimary,
                weight: FontWeight.w700,
              ),
            ),
          ),
        AiMarkdown(
          source: body,
          useEnglish: widget.useEnglish,
          onRunCommand: (cmd) => _handleRunCommand(cmd),
          onStageCommand: (cmd) =>
              widget.onStageCommand(cmd, execute: false),
          permissionLevel: widget.permissionLevel,
          onExplainCommand: (cmd) {
            final prompt = widget.useEnglish
                ? 'Explain what this command does, step by step, concisely: $cmd'
                : '請逐步簡潔說明這個指令的作用：$cmd';
            _send(override: prompt);
          },
          explainLabel: _explainLabel,
        ),
        if (_streaming)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 2),
            child: _typingCursor(t),
          ),
      ],
    );
  }

  String? _extractHeadline(String src) {
    if (src.isEmpty) return null;
    final boldMatch = RegExp(r'\*\*([^*]+)\*\*').firstMatch(src);
    if (boldMatch != null && boldMatch.start < 80) {
      final h = boldMatch.group(1)?.trim() ?? '';
      if (h.isNotEmpty && h.length <= 180) return h;
    }
    // Fallback: first sentence terminated by . ! ? 。 ！ ？
    final m = RegExp(r'^([^\n]{1,180}?[\.!?。！？])').firstMatch(src);
    if (m != null) return m.group(1)?.trim();
    // Short first line fallback.
    final firstLine = src.split('\n').first.trim();
    if (firstLine.isNotEmpty && firstLine.length <= 180) return firstLine;
    return null;
  }

  String _stripHeadline(String src, String headline) {
    // Remove the bold-delimited headline OR the first-sentence headline.
    final bold = '**$headline**';
    if (src.contains(bold)) {
      return src.replaceFirst(bold, '').trimLeft();
    }
    if (src.startsWith(headline)) {
      return src.substring(headline.length).trimLeft();
    }
    return src;
  }

  Widget _typingCursor(ui.AppTheme t) {
    return AnimatedOpacity(
      opacity: _cursorOn ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 120),
      child: Container(
        width: 8,
        height: 14,
        color: t.accent,
      ),
    );
  }

  // ───── input bar ──────────────────────────────────────────────────────

  Widget _inputBar(ui.AppTheme t) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _contextCard(t),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _inputController,
                  focusNode: _inputFocus,
                  enabled: !_streaming,
                  autofocus: true,
                  style: t.body(size: 13, color: t.textPrimary),
                  cursorColor: t.accent,
                  decoration: InputDecoration(
                    hintText: _placeholder,
                    hintStyle: t.body(size: 13, color: t.textTertiary),
                    isDense: true,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 8),
                  ),
                  onSubmitted: (_) => _send(),
                  onChanged: (v) {
                    if (_historyCursor != -1) {
                      // User started editing — drop out of history browse.
                      _historyCursor = -1;
                      _liveDraft = v;
                    }
                  },
                ),
              ),
              const SizedBox(width: 6),
              if (_streaming)
                ui.AppButton(
                  label: _stopLabel,
                  icon: Icons.stop_rounded,
                  size: ui.AppButtonSize.sm,
                  variant: ui.AppButtonVariant.danger,
                  onPressed: _stop,
                )
              else
                ui.AppButton.primary(
                  label: _sendLabel,
                  icon: Icons.arrow_upward_rounded,
                  size: ui.AppButtonSize.sm,
                  onPressed: _send,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _contextCard(ui.AppTheme t) {
    final on = _includeContext;
    final summary = _contextSummary();
    final preview = _peekContextPreview();

    return AnimatedContainer(
      duration: ui.AppTheme.motionBase,
      curve: ui.AppTheme.motionEase,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: on ? t.accentSubtle : t.surfaceSunken,
        borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
        border: Border.all(color: t.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() {
                  if (on) _contextExpanded = !_contextExpanded;
                }),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      on
                          ? (_contextExpanded
                              ? Icons.expand_more_rounded
                              : Icons.chevron_right_rounded)
                          : Icons.block_rounded,
                      size: 12,
                      color: on ? t.accent : t.textTertiary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      on ? '$_contextOnLabel  ·  $summary' : _contextOffLabel,
                      style: t.caption(
                        size: 10,
                        color: t.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() {
                  _includeContext = !_includeContext;
                  if (!_includeContext) _contextExpanded = false;
                }),
                child: Text(
                  on ? _turnOffLabel : _turnOnLabel,
                  style: t.caption(
                    size: 10,
                    color: t.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          if (on && _contextExpanded && preview.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Container(
                constraints: const BoxConstraints(maxHeight: 96),
                width: double.infinity,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: t.surfaceSunken,
                  borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
                  border: Border.all(color: t.border),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    preview,
                    style: t.mono(size: 10.5, color: t.textPrimary),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _contextSummary() {
    final parts = <String>[];
    if (widget.activeHost != null && widget.activeHost!.isNotEmpty) {
      parts.add(widget.activeHost!);
    }
    if (widget.shellKind != null && widget.shellKind!.isNotEmpty) {
      parts.add(widget.shellKind!);
    }
    parts.add(widget.useEnglish ? 'last 80 lines' : '最近 80 行');
    return parts.join(' · ');
  }
}

// ───── intents ──────────────────────────────────────────────────────────

class _DismissIntent extends Intent {
  const _DismissIntent();
}

class _HistoryPrevIntent extends Intent {
  const _HistoryPrevIntent();
}

class _HistoryNextIntent extends Intent {
  const _HistoryNextIntent();
}

class _SendIntent extends Intent {
  const _SendIntent();
}
