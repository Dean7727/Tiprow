# AI Dialog Specification

Scope: the in-app AI companion for an active terminal session in Tiprow Personal.
Target users: devs inside an SSH/local shell who need "what does this error mean"
or "write me a command that does X" without leaving the pane.

This is not a chatbot. It is a terminal sidekick. It shares the screen with a
live shell; every interaction must respect that.

---

## 1. Trigger & placement

### Invocation
- **Primary shortcut: `Ctrl+J`** (Windows/Linux) / `Cmd+J` (mac, future parity).
  Single-hand reachable from a typing posture; does not collide with any
  Tiprow shortcut (`Ctrl+Shift+C` copy, `Ctrl+Shift+V` paste, `Ctrl+T` new tab,
  `Ctrl+W` close tab, `Ctrl+Tab` switch tab). `Ctrl+J` is globally free in
  cmd.exe, PowerShell, and bash.
- **Secondary: the floating AI FAB** on the right-rail of the terminal pane
  (`Icons.psychology_rounded` at `home_screen.dart:1921`). Kept for mouse
  users and discoverability. Clicking it toggles the dialog open.
- **Tertiary: `/ai <prompt>` command in the shell input** — deferred, not in
  v1 of this spec.

### Placement — floating overlay anchored bottom-right

We considered three shapes:

| Shape | Pros | Cons | Decision |
|---|---|---|---|
| Modal center dialog | Maximum focus | Blocks the terminal the user is asking about | Rejected |
| Inline injected above prompt | Feels native | Fights PTY redraw; hard to clear | Rejected |
| Floating panel bottom-right | Doesn't occlude scrollback; easy dismiss | Needs scrim for focus | **Adopted** |

The panel sits at `right: 16, bottom: 16`, expanded height ≤ 560px, width
420px. It floats over terminal output. The terminal below remains live —
scrollback is not frozen.

When the dialog holds keyboard focus, we render a soft scrim over the
terminal (`t.overlay` at 35% opacity). Click outside → dismiss. `Esc` →
dismiss. Clicking through the scrim ALSO dismisses.

### Dismissal
- `Esc` always dismisses, including mid-stream (see §6).
- Clicking outside the panel dismisses.
- After sending "run this" to the terminal, the panel stays open (so the
  user can read the surrounding explanation) but focus returns to the
  terminal so the staged command can be edited or committed with Enter.

---

## 2. Conversation shape

**Single question → single answer is the default loop.** Not multi-turn by
default — terminals move fast, histories rot, and the user almost always
wants one actionable result.

### Happy path, frame by frame

**Frame 0 — Idle (panel closed)**
- Terminal fullscreen. Only the AI FAB and Git FAB visible on right rail.

**Frame 1 — Open (Ctrl+J or FAB)**
- Panel animates in (opacity + 8px slide from right, 180ms `t.motionEase`).
- Input row has focus, cursor blinking.
- Empty state shows context chips: e.g. `[Last 50 lines] [cwd: /home/u]
  [host: prod-01]`. See §3.
- Placeholder: "Ask about this terminal — Ctrl+J to toggle".

**Frame 2 — Submit (Enter)**
- User message appears right-aligned as a bubble on `t.accentSubtle`.
- Below it: a typing cursor (a single `█` in `t.accent`, blinking at 1.2Hz).
- Within ~300ms first token arrives. Typing cursor now trails the last
  rendered char. Scroll auto-pins to bottom.

**Frame 3 — Streaming**
- Prose renders progressively.
- Code blocks render as they complete (we detect `\n```` close markers and
  swap the chunk from plain-mono into the code block widget with the
  "Run this" / "Copy" action bar).
- A persistent `[Stop]` button in the lower-right of the panel replaces
  `[Send]`.

**Frame 4 — Done**
- Typing cursor disappears.
- `[Send]` returns. Input re-focuses and is empty (for the next question).
- The full response stays in the panel until dismissal.

### "Follow up" expansion (optional)
After the first answer, a small `[Ask follow-up]` ghost link appears under
the answer. Clicking it turns the panel into multi-turn mode for the
current session only: the prior turn is sent back as context. Dismissing
the panel resets everything — there is no persistent chat history.

---

## 3. Context-awareness

By default, every prompt is prefixed with:

1. **Recent terminal output** — last **80 lines** of the active tab's scroll
   buffer, via `TerminalScreen.getScreenText()`. Truncated to 8000 chars
   from the tail (protect token spend; most errors are at the bottom).
2. **Active connection host** — `conn['host']` or `conn['name']` when an
   SSH session is active. Omitted for local shells.
3. **Working directory** — best-effort: parse the last prompt line for a
   `cwd-ish` token (`$ ` or `> ` preceded by a path). If we cannot parse,
   we leave it out.
4. **Shell kind** — `powershell`, `bash`, `zsh`, derived from the tab
   metadata.

The context block is injected into the model's user message like:

```
<context>
host: prod-01
cwd: /var/www/app
shell: bash
recent_output:
<last 80 lines truncated to 8000 chars>
</context>

<user_question>
what does this error mean
</user_question>
```

### Opt-out
A chip in the input row reads `[Context: 80 lines +]` with an `×` to
remove context. Clicking × toggles "Ask without context" — the prompt is
sent bare. The chip visually toggles to a muted `[No context]` state so
the user always knows which mode they are in. Toggle persists for the
current panel open; reset on dismissal.

---

## 4. Response rendering

### Elements supported
- **Paragraphs** — `t.body(color: t.textPrimary)` (white, per user
  directive).
- **Inline code** — surrounded by backticks in markdown. Renders as
  `GoogleFonts.jetBrainsMono` on a subtle `t.surfaceSunken` background
  with 3px radius and 4px horizontal padding.
- **Fenced code blocks** — triple-backtick. Render as a distinct card:
  - Background `t.surfaceSunken`.
  - Border `t.border`.
  - 8px internal padding, 10px radius.
  - Monospace body via `t.mono(size: 12.5, color: t.textPrimary)`.
  - Top-right action bar: `[Run in terminal]` primary, `[Copy]` ghost.
  - Language tag pill ("bash", "sh", "ps1") on top-left, `t.eyebrow()`.
- **Bullet lists** — `•` + body. No nested lists.
- **Headings** (`## ...`) — `t.heading(size: 14)`, top margin 12px.
- **Bold** (`**text**`) — rendered as FontWeight.w600. Inline only.

### "Run in terminal" — the headline feature
Clicking the `[Run in terminal]` button on a code block:
1. Calls `TerminalScreen.sendCommand(command)` **without a trailing
   newline** — i.e. stages the command at the prompt, does NOT execute.
   (Our current `sendCommand` appends `\n`. We'll add a
   `sendCommandStaged(String)` helper that writes the raw text only.)
2. Brings focus to the terminal.
3. The panel stays open. A tiny 1.5s toast at the command block reads
   "Staged — press Enter in terminal to run".

**Rationale**: auto-executing AI output is how machines die. User must
eyeball it and commit explicitly with Enter.

Copy-to-clipboard is the safe secondary action. Label: "Copy". On tap,
replace label with "Copied" for 1s, then revert.

---

## 5. Error states

The user's current bug is `Exception: Anthropic API 錯誤 (401): invalid
x-api-key`. That's a stack trace bleeding through UI. Dead. The new error
taxonomy:

| Error class | Trigger | Human message (EN) | CTA |
|---|---|---|---|
| `AiAuthError` | 401 / 403 from any provider | "Your `{provider}` API key is invalid or expired." | `Open AI settings` → jumps to settings (index 2) |
| `AiRateLimitError` | 429 | "`{provider}` is rate-limiting you. Wait a moment and try again." | `Retry` |
| `AiQuotaError` | 402 / "insufficient_quota" in body | "Your `{provider}` account is out of quota." | `Open {provider}` (external link to billing) |
| `AiNetworkError` | SocketException / HandshakeException / no DNS | "Can't reach `{provider}`. Check your connection." | `Retry` |
| `AiTimeoutError` | request > 60s | "The model took too long to respond." | `Retry` |
| `AiServerError` | 5xx | "`{provider}` is having issues (HTTP `{status}`). Try again shortly." | `Retry` |
| `AiUnknownError` | anything else | "Something went wrong: `{short reason}`." | `Open AI settings` |

### Rendering
Error card replaces the pending assistant turn. Layout:
- `t.surfaceElevated` background.
- Left border 3px, `t.danger`.
- Icon: `Icons.error_outline_rounded` in `t.danger`.
- Headline: `t.body(weight: FontWeight.w600)` — the human message above.
- No sub-text for the raw API payload. Never. That includes: no
  `x-api-key` string, no bearer token prefix, no stack frames. A tiny
  ghost `[Details]` chevron expands a collapsed `t.mono()` block with
  the raw exception message for support workflows — collapsed by default.
- CTA row at the bottom: the action button as listed above.

---

## 6. Streaming

### Transport
- Anthropic: use `stream: true` on `/v1/messages` and parse SSE
  (`event: content_block_delta` → `data.delta.text`).
- OpenAI: use `stream: true` and parse SSE `data: {...}` chunks;
  concatenate `choices[0].delta.content`.
- Gemini: use `streamGenerateContent` endpoint, which returns NDJSON-ish
  chunks; concatenate `candidates[0].content.parts[0].text`.
- Ollama: already supports `stream: true` with newline-delimited JSON.

### UX
- First token must land ≤ 1s perceived. We achieve this by (a) streaming
  and (b) optimistically showing the user's bubble and the typing cursor
  immediately after Enter.
- Typing cursor: `█` in `t.accent`, 1.2Hz blink, trails the last char.
- Stop button (`[Stop]`) aborts the HTTP client (`_httpClient?.close()`)
  and keeps the partial response in the pane. Label changes back to
  `[Send]`, input re-enables.
- `Esc` also stops.

---

## 7. Visual spec

### Dimensions
- Panel width: **420px** closed-input / **420px** expanded-response.
- Panel max-height: **560px**. When content exceeds, inner list scrolls.
- Padding: 12px outer.
- Radius: `t.radiusLg` = 10px.

### Colors (dark default)
- Background: `t.surfaceElevated` (`#141414`).
- Border: `t.border` (`#1F1F1F`), 1px.
- No shadow (shadows killed by VISUAL_DIRECTIVE §8).
- Text: `t.textPrimary` (`#FFFFFF`) — WHITE, never `textSecondary` or
  `textTertiary` for any message body. User-asserted.
- Code/monospace inside prose: also white (`t.textPrimary`) — no gray.
- Input bar: bottom of panel, separated by 1px `t.border` divider.
- Input text: `t.textPrimary` white. Placeholder: `t.textTertiary`.
- Typing cursor: `t.accent` (`#FF8C00`).
- User bubble: background `t.accentSubtle`, text white, radius 10px,
  right-aligned with max-width 70%.
- AI answer: transparent background, full width, left-aligned. No
  "assistant" label next to it — we're always the only other speaker.

### Spacing
- 12px between turns.
- 8px between paragraphs inside one turn.
- 10px between code block and surrounding prose.

### Scrim (when open)
- `t.overlay` at 35% opacity over the entire parent Stack, behind the
  panel, catching outside clicks.

### Motion
- Open: 180ms ease, opacity 0→1, translateX 8→0.
- Close: 120ms ease, opacity 1→0.
- Token arrival: no animation per-char (too busy). Animate only cursor.

---

## 8. Microcopy

### English (primary)
- Input placeholder: `"Ask about this terminal — Ctrl+J to toggle"`
- Empty-state helper: `"I can read the last 80 lines of output. Ask what
  an error means, or describe what you want and I'll write the command."`
- Send button aria: `"Send (Enter)"`
- Stop button: `"Stop"`
- Run-this button: `"Run in terminal"`
- After run: `"Staged — press Enter in terminal to run"`
- Copy button: `"Copy"` / after tap: `"Copied"`
- Context chip (on): `"Context: 80 lines"`
- Context chip (off): `"No context"`
- Follow-up link: `"Ask a follow-up"`
- Settings CTA (in error): `"Open AI settings"`
- Retry CTA: `"Retry"`
- Billing CTA: `"Open {provider}"`
- Details disclosure: `"Details"`
- Error — auth: `"Your {provider} API key is invalid or expired."`
- Error — rate limit: `"{provider} is rate-limiting you. Wait a moment
  and try again."`
- Error — quota: `"Your {provider} account is out of quota."`
- Error — network: `"Can't reach {provider}. Check your connection."`
- Error — timeout: `"The model took too long to respond."`
- Error — server: `"{provider} is having issues (HTTP {status}). Try again
  shortly."`
- Error — unknown: `"Something went wrong."`

### Traditional Chinese (secondary — app's current default locale)
- Input placeholder: `「詢問這個終端機 — Ctrl+J 開關」`
- Empty-state helper: `「我可以讀取最近 80 行輸出。問我錯誤的意思，或描述你要什麼，我會寫出指令。」`
- Send: `「送出」`
- Stop: `「停止」`
- Run-this: `「在終端執行」`
- After run: `「已送到終端 — 按 Enter 執行」`
- Copy: `「複製」` / `「已複製」`
- Context on: `「已附帶脈絡：80 行」`
- Context off: `「不附脈絡」`
- Follow-up: `「追問」`
- Settings CTA: `「打開 AI 設定」`
- Retry: `「重試」`
- Billing: `「打開 {provider}」`
- Details: `「詳細資訊」`
- Error — auth: `「你的 {provider} API Key 無效或已過期。」`
- Error — rate limit: `「{provider} 正在限制你的請求速率，稍後再試。」`
- Error — quota: `「你的 {provider} 帳戶已用盡配額。」`
- Error — network: `「無法連線到 {provider}，請檢查網路。」`
- Error — timeout: `「模型回應太慢。」`
- Error — server: `「{provider} 發生問題 (HTTP {status})，稍後再試。」`
- Error — unknown: `「發生未知錯誤。」`

Locale selection: read `_language` setting (already plumbed in
home_screen). Default `zh_TW` in this app; English only if the user
switched. The widget accepts a `locale` enum.

---

## 9. Non-goals (v1)

- Persistent chat history across sessions — out.
- Multi-turn as a first-class feature — hidden behind "Ask follow-up".
- Rendering tables, images, or LaTeX — out.
- Auto-execute "safe" commands — explicitly out; user always presses Enter.
- Inline suggestions as the user types (Copilot-style) — out.
- Voice input — out.

---

## 10. Success metrics

- Time-to-first-token ≤ 1000ms p50 on a broadband link.
- Error recovery rate: a user hitting 401 and clicking "Open AI settings"
  lands on the provider config page in one click — not a scavenger hunt.
- "Run in terminal" click-through on answered questions > 40% (indicator
  the AI output is actionable).
- Zero raw `x-api-key` strings reaching end-user text.
