# AI Dialog Specification — V2

Supersedes `AI_DIALOG_SPEC.md`. V1 shipped but regressed on two fronts:

1. **Input isolation failed.** The terminal's `FocusNode` kept winning the
   race with the dialog's `TextField._inputFocus`, so keystrokes were
   silently piped into the PTY while the user thought they were typing a
   question. The user reported: 每次模型對話都直接把對話輸入到 terminal 上.
2. **The answer shape was a mini-chatbot.** Warp, Claude Code, and Cursor
   have each converged on "answer-first, prose-second, command-third" for
   developer AI. V1 led with a user bubble + streaming prose. That is
   chat UX — it wastes vertical budget on the question and delays the
   actionable artifact.

V2 fixes both. Design references: Warp Agent Mode, Claude Code inline
answers, Cursor Cmd-K, Linear's Ask AI quick panel.

---

## 1. Input isolation — the focus trap

The panel MUST own the keyboard while visible. V1 left focus dangling
because `TerminalView(autofocus: true)` and the terminal's
`HardwareKeyboard.instance.addHandler` both pulled focus back on rebuild.

### V2 contract

- The dialog's root is a `Focus(canRequestFocus: true, descendantsAreFocusable: true)` with an explicit `FocusScopeNode _panelScope`.
- On mount:
  1. `_panelScope.requestFocus()` (two frames: `addPostFrameCallback`
     wraps a second `addPostFrameCallback` — the terminal's own post-frame
     `requestFocus` fires at +1 frame; we need to land at +2).
  2. `_inputFocus.requestFocus()` — inner TextField.
- Parent (`home_screen`) sets an **`AiDialogController.isOpen`** flag
  (boolean) the moment the dialog mounts. The terminal reads this flag:
  - In `_globalKeyHandler`: when `AiDialogController.isOpen == true`,
    short-circuit → return `false` (don't process shortcut, let the dialog
    eat it).
  - In `_handleTerminalKeyEvent`: when `AiDialogController.isOpen == true`,
    return `KeyEventResult.skipRemainingHandlers` so the event bubbles
    back up past the TerminalView.
  - In the post-connection `_terminalFocusNode.requestFocus()` path: skip
    when flag is true.
- On dismiss, the dialog calls `AiDialogController.isOpen = false`, then
  returns focus to the previously-focused node (captured in `initState`
  via `FocusManager.instance.primaryFocus`).
- Scrim layer is `Positioned.fill` with `HitTestBehavior.opaque` —
  pointer events on the scrim do NOT reach the terminal.

### Verification
After fix, pressing keys while the dialog is open must:
- Appear in the AI input TextField. Full stop.
- NEVER appear in the PTY.
- `Ctrl+J` again must close the dialog and return focus to the terminal.

---

## 2. Transparent context passing

Users should never wonder "what did the AI see?". V1 hid the context
behind a single chip. V2 makes it legible.

### Context card (above input row)

```
┌────────────────────────────────────────────┐
│ Context  ▸ prod-01 · bash · last 80 lines  │
│          [turn off]                        │
└────────────────────────────────────────────┘
```

- Compact one-line summary: `{host} · {shell} · last {N} lines`.
- Tap to expand: reveals the exact tail of the terminal buffer that will
  be sent, monospace, max 6 visible lines with an inner scroll. Gives the
  user visual confirmation.
- A single toggle `[turn off]` flips to `[turn on]` — when off, the
  header reads `Context ▸ none` and the chip body collapses.
- A "Pin window" button increases the tail from 80 → 200 lines for the
  next send (one-shot, resets after send). Not default — saves tokens.

### Shell detection
`shell` is derived from tab metadata. If unknown, omit the word.

---

## 3. Answer shape for DEV use (not chat)

The answer turn has FOUR stacked regions, top to bottom:

### 3a. Headline (`answer-first`)
One sentence. **Bold mono**, white, 13.5px. Max one line — truncate with
ellipsis if needed. This is the tl;dr the user reads while scanning.

Rendered from the first `**...**`-bolded sentence emitted by the model,
OR the first sentence terminated by `.`/`。` if no bold marker yet. The
model is prompted to lead with this.

### 3b. Prose explanation
Wrapped at panel width. White `t.body()`. Standard markdown: bold,
inline code, bullets. No headings in v2 (headlines cover that).

### 3c. Code block card(s)
Same as V1 but action row reorganized:

```
 [bash]                       [Run in terminal]  [Copy]  [Explain]
 ─────────────────────────────────────────────────
 sudo systemctl restart nginx
```

- **Run in terminal** — primary `accent` button. Calls
  `onStageCommand(cmd)`, sends WITHOUT newline. Label flips to "Staged"
  for 1.5s.
- **Copy** — ghost. Clipboard. Label flips to "Copied" for 0.9s.
- **Explain this command** — ghost. Chains a new AI call with prompt
  `"Explain what this command does, line by line: {cmd}"`. Opens a
  sub-panel beneath the code block (collapsed by default after it
  completes). Keeps the original turn intact.

### 3d. Source attribution ("the AI read lines X–Y")
A 10px caption at the bottom of the turn:
`Read terminal lines 124–203 · 80 lines · ~1.8k chars`.

Line range is approximate — we compute from the tail length of the
buffer at send time (`totalLines - tailCount + 1` to `totalLines`). Lets
the user jump their eyes to the correct spot.

---

## 4. Latency / streaming UI

- Typing cursor: an 8×14 `accent` rectangle that blinks at 1.2Hz
  *only while streaming*. Placed at the end of the last rendered
  character (prose) OR inline after the last code-block line.
- First-token budget: under ~300ms we show an en-dash placeholder
  `—` in place of the headline so the reader's eye has something to
  settle on.
- Stop button: the send button flips to a danger `[Stop]` while
  `_streaming == true`. Click stops; partial buffer preserved.
- Token meter (optional, dev): tiny `~42 tok · 1.1s` in the lower-right
  of the panel after stream completes. Off by default; toggle in
  settings. Not in v2 critical path.

---

## 5. Error states

Reuses the V1 `AiError` taxonomy and `AiErrorCard` renderer. V2 adds ONE
behavior:

- On `AiAuthError`, the primary CTA button text is "Open AI settings"
  and tapping it calls `onOpenSettings()` which:
  1. Closes the dialog (`onDismiss`).
  2. Sets `_selectedIndex = 2` in `_HomeScreenState`.
  3. Clears `_activeConnection` so the user is routed out of the
     terminal pane and into the settings view.

  This is already wired in `home_screen.dart:1955-1959` — the spec just
  pins it so future refactors don't break the one-click recovery flow.

No other error class changes. `Retry` CTAs remain for rate-limit / net /
timeout / server. `Open {provider}` (external link) remains for quota.

---

## 6. Keyboard model

| Key | Mode | Action |
|---|---|---|
| `Ctrl+J` | Global | Toggle dialog open/closed |
| `Esc` | Dialog open, not streaming | Close dialog |
| `Esc` | Dialog open, streaming | Stop stream. Second `Esc` closes. |
| `Enter` | Dialog input | Submit (if non-empty, not streaming) |
| `Ctrl+Enter` | Dialog input | Submit regardless of `_streaming` gate; if streaming, no-op. Same semantics as Enter in v2 — reserved for future multiline mode. |
| `↑` | Dialog input, empty or at history cursor | Previous prompt from session history |
| `↓` | Dialog input, at history cursor | Next prompt (or back to live draft) |
| `Tab` | Dialog, answer rendered | Move focus: Input → Send → Run in terminal (on latest code block) → Input |
| `Shift+Tab` | Dialog | Reverse Tab |

All bindings are declared via `CallbackShortcuts` + `Shortcuts` on the
dialog root. Nothing escapes to the terminal.

---

## 7. Visual

Unchanged from V1 except:

- Panel size: **460 × 520** (was 420 × 560). Wider for code blocks,
  shorter to not block as much terminal.
- Position: `right: 16, bottom: 16` (unchanged).
- Background: `t.surfaceElevated` (dark). Border: hairline `t.border`.
- All text WHITE (`t.textPrimary`). No `textSecondary` / `textTertiary`
  in message bodies. Captions (model name, line range, language tag) are
  still allowed in `textTertiary` since they're metadata, not content.
- Cursor and primary button: `t.accent` (#FF8C00).
- User-submitted question is NOT rendered as a bubble anymore. Instead,
  it appears as a subtle eyebrow row above the headline:
  `YOU · 14:32`  followed by the question text in white body size 12.
  This recovers vertical space for the answer, which is the thing the
  user actually wants to read.

### Scrim
Same as V1 — `t.overlay` at 35% over the terminal. Click outside →
dismiss. The scrim catches pointer events so the terminal does NOT
receive clicks while the dialog is open.

---

## 8. Session-local history

- `List<String> _history` in `_AiDialogState`, capped at 20.
- Populate: when `_send()` is called, prepend the prompt (dedupe against
  index 0).
- Navigate: `↑` / `↓` move `_historyCursor` (-1 = live draft, 0..N-1 =
  historical). Pressing `↑` captures the current live draft into
  `_liveDraft` so `↓` can restore it.
- Clear: history lives only in the State object — disposed when the
  dialog is disposed AND the app is torn down. NOT persisted.
- Does NOT include the assistant's answers. Prompt-only. Simpler and
  prevents re-sending stale assistant text.

---

## 9. Non-goals still out (from V1)

- Persistent chat across sessions.
- Multi-turn conversation by default (Explain-this-command creates a
  bounded chain, not true multi-turn).
- Tables, images, LaTeX.
- Auto-execute commands.
- Voice input.

---

## 10. Implementation map

| Concern | File | Change |
|---|---|---|
| Focus trap, scope, flag | `lib/widgets/ai/ai_dialog.dart` | Add `FocusScopeNode`, `AiDialogController`, wrap in FocusScope with `canRequestFocus: true`; two-frame focus request. |
| Short-circuit terminal key handlers when open | `lib/screens/terminal_screen.dart` | Import controller, guard `_globalKeyHandler`, guard `_handleTerminalKeyEvent`, guard post-connection `_terminalFocusNode.requestFocus()`. |
| Set/reset flag | `lib/screens/home_screen.dart` | On `_aiPanelOpen` true set `AiDialogController.isOpen = true`, on dismiss false. No behavioral change beyond the flag. |
| Make sure `stream()` is the only send path | `lib/widgets/ai/ai_dialog.dart` | Already calls `_service.stream(...)` — the bug is focus, not wiring. Keep. Add defensive assert in debug build. |
| History, headline extractor, explain-this, line range caption, new sizes | `lib/widgets/ai/ai_dialog.dart` | New code. |
| `AiService.explain(command)` helper | `lib/services/ai_service.dart` | Thin wrapper around existing `stream()` with a hardcoded prompt. |

---

## 11. Success metrics

- **Zero keystrokes from AI dialog land in PTY.** Manually test: open
  dialog, type "hello", close dialog, inspect terminal — prompt should
  be clean.
- Time-to-first-token ≤ 1000ms p50 on broadband (unchanged from V1).
- History recall latency: instant (synchronous state update).
- `flutter analyze --no-pub` passes with zero errors/warnings on
  `lib/widgets/ai/*.dart`, `lib/services/ai_service.dart`,
  `lib/screens/home_screen.dart`, `lib/screens/terminal_screen.dart`.
