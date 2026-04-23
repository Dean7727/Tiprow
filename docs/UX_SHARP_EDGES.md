# Tiprow Personal — UX Sharp Edges

**Audience:** Frontend engineer + Product. Companion to `docs/VISUAL_DIRECTIVE.md` (pixels).
**Scope:** Friction, not pixels. Every item ends with an exact fix.
**Baseline:** current `main` as of 2026-04-22, after the engineer's passphrase + `SSHAuthFailError` classification patch and after Recent was moved from the sidebar onto the Dashboard.
**Stance:** the user said "UI 感覺沒變" — the reason is that the changes so far were structural (moves, not interactions). The items below change what _clicking_ feels like, which is what registers as "different."

---

## 1. The "point at a saved host, hit enter, I'm in" loop

Walking every frame from cold launch to remote prompt. Dead moments enumerated. Fix per item.

### 1.1 Frame 0 — app mounts, hero shows
`home_screen.dart:602–617` chooses the page by `_selectedIndex` + `_activeConnection`. On launch `_activeConnection == null`, so the Connections page renders the Dashboard (Hero + Recent + At-a-glance). Good.

**Dead moment:** the `_loadConnectionsPageData` future in `home_screen.dart:657–666` blocks the whole page behind a centered spinner (`home_screen.dart:633–640`) on first paint — so the user launches the app and sees nothing _Tiprow-shaped_ for 100–400 ms. The shell chrome paints but the main pane is a lone 22 px circle. On a fresh install the spinner is the app's first impression.

**Fix:** paint the Dashboard skeleton optimistically with `_cachedConns`, `_cachedSshKeys`, `_cachedGroups`. Resolve the future in the background and `setState` when done. The user sees chrome-accurate placeholders (skeleton rows, dimmed stat cards) instead of a spinner. If `_cachedConns` is empty AND it is the first ever launch (detect via `SharedPreferences` `first_launch_complete` flag), skip the skeleton and render the empty-state onboarding directly — do not flicker the empty state through a spinner.

### 1.2 Frame 1 — hover a Recent card or a sidebar row
`ConnListRow.onTap` at `home_screen.dart:449` → `_activateConnection(c)`. `RecentCard.onTap` at `home_screen.dart:756` does the same. Both are single-click-connect. Good — matches the UX_FLOWS decision.

**Dead moment:** the cursor does not change to `click` on `RecentCard`, and there is no chevron or secondary affordance to signal "this is a launcher, not a static info card." New users read the Recent strip as a read-only history widget and hover without clicking.

**Fix:** wrap `RecentCard` body in `MouseRegion(cursor: SystemMouseCursors.click)` and render a 12 px right-edge chevron (hidden by default, `AnimatedOpacity` 0 → 1 on hover, 120 ms). Exact same affordance as `ConnListRow` — one mental model for "connect on click."

### 1.3 Frame 2 — click fires, pane swaps to terminal
`_activateConnection` at `home_screen.dart:454–467` does: (a) build the SSH command string, (b) set `_openSftpOnConnect = false`, (c) `setState` with `_activeConnection = c`, `_selectedSidebarConn = c`, `_selectedIndex = 0`. `_buildPage(0)` then sees `_activeConnection != null` and returns `_buildTerminalPage()` at `home_screen.dart:606`.

**Dead moment:** `_buildTerminalPage()` at `home_screen.dart:1857` mounts `TerminalScreen` (see `home_screen.dart:1928`) whose `initState` at `terminal_screen.dart:2186` schedules `_runAutoConnect(..., initialDelayMs: 800)`. **The user waits 800 ms staring at a black terminal pane with nothing but a cursor** before any network activity starts. The 800 ms exists to let xterm.js mount; functionally correct but perceptually horrible.

**Fix:** drop the `initialDelayMs: 800` to **100 ms** AND emit a pre-connect banner into the terminal buffer the instant the tab mounts. Format (mono, rendered inline in the terminal):
```
Tiprow · connecting to prod-web
  host  10.2.4.1:22
  user  root
  auth  key · id_ed25519
  ··· resolving
```
Each step ticks forward as it completes. The user's eye has something to track during the 800–2000 ms handshake window. This is cheaper than the `ConnectingPane` primitive proposed in `UX_FLOWS.md §1.3` and solves 80% of the perceived-latency problem in-terminal.

### 1.4 Frame 3 — SSH handshake in progress
`_connectSSH` at `terminal_screen.dart:26678` runs the socket → `SSHClient` → `authenticated` dance. The in-terminal chatter it writes is inconsistent: `'[嘗試密碼認證...]'` at `terminal_screen.dart:26908`, `'[認證成功!]'` at `:26918`, etc. Mix of Chinese and brackets-as-chrome. Also: the session toolbar above the terminal shows `'返回'` in Chinese as its only string (`home_screen.dart:1892`).

**Dead moment:** mid-handshake, the user can't tell whether Tiprow is hung or working. The terminal shows old content from the shell placeholder (see `terminal_screen.dart:2183 _startShellForTab`) mixed with the connection log. There is no uptime counter, no persistent status, no "this is happening right now" indicator in the chrome.

**Fix:** (a) gate terminal writes through a single `TerminalLog.step()` helper that prints `[HH:MM:SS] resolving host` / `[HH:MM:SS] handshaking` / `[HH:MM:SS] authenticated` in English with consistent bracket color — green for success, red for fail, dim grey for pending; (b) replace the green LED at `home_screen.dart:1901–1908` with a three-state `StatusDot`: amber pulsing during connect, green steady once `tab.isConnected = true` at `:26965`, red on failure. The dot's meaning becomes load-bearing.

### 1.5 Frame 4 — passphrase dialog appears
`_showPassphraseDialog` at `terminal_screen.dart:19592–19652`. It shows key name only: `'金鑰「$keyName」需要密碼短語 (Passphrase)'` at `:19613`. The dialog is a raw `AlertDialog` with a bespoke `0xFF2A2A3E` background and `Colors.grey.shade*` borders, unlike anything else in the app.

**Dead moments, in order:**
1. **Dialog appears with no host context.** The user may have just chosen "connect to prod-web" and separately "connect to staging" in rapid succession. The passphrase dialog says "id_ed25519 needs a passphrase" — which session is asking? If passphrase is wrong and the user retries, they have no guarantee they're typing for the right host.
2. **Dialog is asymmetric:** `輸入金鑰密碼` (title Chinese), `Passphrase` (hint English), `解鎖` (action Chinese), `t('cancel')` (i18n-sourced — so potentially English). Three languages, one dialog.
3. **The dialog blocks modally.** If the user hits Escape to dismiss, the connection fails silently (because `passphrase == null` causes `lastKeyError = 'passphrase required (cancelled)'` at `terminal_screen.dart:26834`) — but the error appears in the terminal, not in the dialog's orbit. User sees dialog close, then a red line 200 ms later in the terminal below. Reads as a bug.
4. **No "remember for this session" checkbox.** The decrypted `SSHKeyPair` is cached invisibly (via `_savePassphraseToKey` at `terminal_screen.dart:26852` writing into the DB — i.e. disk, not session). The user has no idea their passphrase was just written to disk. This is also a trust issue, not just a UX one.

**Fix:** rewrite `_showPassphraseDialog` to accept both `keyName` and `{host, user, port}`:
```
Unlock id_ed25519
for root@10.2.4.1:22
[ passphrase input, 42 px, mono, obscured, autofocus ]
[x] Remember for this key  (default ON; user can uncheck to decline persistence)
[ Cancel ]                               [ Unlock ↵ ]
```
Strings all English (i18n-key them). If Escape fires, treat it as `Cancel` — write the error inline in the dialog ("cancelled — connection aborted") for 800 ms before dismissing, not silently into the terminal. If passphrase is wrong, the dialog stays open, the input shakes 2× 6 px for 180 ms, and the caption under the input flips to red mono `wrong passphrase — try again`. The dialog does NOT dismiss on failure.

### 1.6 Frame 5 — SSHAuthFail with "echo >> authorized_keys" snippet
`terminal_screen.dart:26923–26934`. When the server rejects all auth methods and `authMode == 'sshkey'`, the terminal writes (Chinese):
```
[認證失敗: 伺服器拒絕所有認證方式]
  └─ 金鑰「id_ed25519」的 public key 可能不在遠端 ~/.ssh/authorized_keys
  └─ 請在遠端執行：
       echo "<你的 public key>" >> ~/.ssh/authorized_keys
       chmod 600 ~/.ssh/authorized_keys
```

**Dead moments:**
1. **The snippet is not copyable as one chunk.** The user has to drag-select two lines inside a terminal buffer that is actively reading input. Mouse users can copy, but if they miss a character they get a broken command.
2. **`<你的 public key>` is a literal placeholder** — the user must then run a _second_ command to obtain their public key, then substitute it. Two steps, un-hinted.
3. **Chinese output drops context:** the user who speaks English reads "�金鑰" and bails.
4. **No follow-up affordance:** once the snippet is printed, the terminal session is torn down (see `_startShellForTab(tab)` at `:26943` which re-opens a blank local shell). The user re-clicks the host, fails again, still sees the snippet, still no path forward.

**Fix:** replace the raw terminal write with a **pinned failure banner at the top of the main pane**, above the terminal (not a toast, not a dialog — the banner stays until dismissed):
```
┌─ AUTH FAILED · root@10.2.4.1:22 ─────────────────────────────────────┐
│ Server rejected id_ed25519. Public key is probably not installed     │
│ on the host. Paste this on the remote shell:                         │
│                                                                       │
│ ┌─────────────────────────────────────────────────────────── [Copy] ─┐
│ │ echo 'ssh-ed25519 AAAA…qXyz tiprow' >> ~/.ssh/authorized_keys     │
│ │ chmod 600 ~/.ssh/authorized_keys                                   │
│ └────────────────────────────────────────────────────────────────────┘
│                                                                       │
│ [ Retry ]  [ Try password ]  [ Edit connection ]       [ Dismiss ]   │
└───────────────────────────────────────────────────────────────────────┘
```
- The public key body is inlined (look it up from `_cachedSshKeys` by the id that just failed). No `<placeholder>`.
- `[Copy]` is one click and copies both lines as a single newline-joined string. Toast confirms.
- `Retry` reuses `_runAutoConnect` with `initialDelayMs: 0`.
- `Try password` flips `authMode` to `password` and re-dispatches.
- Classifying by `SSHAuthFailError` vs `SSHAuthAbortError` (current code already does this at `terminal_screen.dart:26923, :26935`) controls which banner text shows.

The terminal-inline version remains as a fallback **only** for users who minimize the banner.

### 1.7 Frame 6 — clicking a second host while connected
`terminal_screen.dart:2215–2223` (`didUpdateWidget`): if `autoConnect` map differs, `_disconnectCurrentTabSSH()` and immediately `_runAutoConnect(..., initialDelayMs: 150)`. **No confirmation. No guard. If the user was mid-typing on host A, that keystroke session is gone.**

`UX_FLOWS.md §1.5` specifies a 3-option modal. Not yet built.

**Dead moments:** the transition is technically correct but emotionally sudden. The user also has no way to "peek" at another host's metadata — hovering a row does not reveal the uptime / group / last-connected info they might use to pick the right second host.

**Fix, phased:**
- **v1 now:** if the active session's terminal has unflushed input (non-empty inline buffer, tracked by wrapping the PTY write path), show the `ConflictModal` from `UX_FLOWS.md §9.4`. If the buffer is empty (user is at a shell prompt, idle for > 2 s), switch silently as today — but animate the terminal pane as a crossfade (120 ms opacity 1 → 0, swap, 0 → 1). Crossfade is the "something happened" signal.
- **v1.1:** session tabs; no more switch-in-place.

Also add a hover tooltip on every `ConnListRow` and `RecentCard` showing `name · user@host:port · last connected 3m ago` after 400 ms hover delay, so the user can confirm which row is which before committing the click.

---

## 2. Dashboard (main pane) — interaction spec

Recent moved here (per the user's request). The Dashboard now has three stacked blocks: Hero, Recent strip, At-a-glance. Rules below make the block boundaries behave consistently.

### 2.1 Click semantics
- **Recent card click** → `_activateConnection(c)` immediately. No confirm. Mirrors `ConnListRow`. Already wired at `home_screen.dart:756`. Keep.
- **Hero "Connect" button** → builds a transient connection map and calls `_activateConnection` (`home_screen.dart:682–689`). The `id: -DateTime.now().millisecondsSinceEpoch` trick intentionally negative-IDs it so it doesn't collide with saved connections. Keep.
- **Hero "Save as" button** → opens the add-connection dialog pre-filled (`home_screen.dart:690–709`). Does not connect. Keep, but rename (§7).

One rule for the whole dashboard: **clicking anything on this page that represents a host, connects.** The Save path is exactly one button, labelled as the exception.

### 2.2 Tab focus order
Today the shell wraps everything in a single `Focus` (implied by `_onShellKey` at `home_screen.dart:167`) — Tab traversal is undefined. Users cannot "reach" the hero via keyboard without mouse-clicking in first.

**Fix — authoritative Tab chain on Dashboard (top-to-bottom, left-to-right):**
1. CommandBar search (already focusable via `⌘K`, but the Tab path into it is broken).
2. IconRail (focus the currently selected item; arrow keys move between tiles).
3. ListSidebar filter input (when built, v1.1).
4. ListSidebar first host row.
5. **Dashboard Hero protocol segmented** (SSH/VNC/RDP).
6. **Hero host input** — focused by default on Dashboard mount, so Tab-6 is redundant but the order must still be deterministic.
7. Hero Advanced expand toggle.
8. Hero auth-mode segmented (password/key/agent).
9. Hero password / key dropdown (conditional).
10. Hero "Save as" button.
11. Hero "Connect" button.
12. First Recent card.
13. Remaining Recent cards (→ arrow inside the strip).
14. At-a-glance first card.
15. StatusBar theme toggle.

Wire via explicit `FocusNode`s chained with `focusNode.onKeyEvent` where Tab = `KeyEventResult.ignored` (let Flutter handle) and Shift-Tab walks backward.

### 2.3 Pressing `⌘K` when the Hero is focused
`_onShellKey` at `home_screen.dart:167–197` intercepts `⌘K` at the shell level — it runs regardless of which descendant has focus, because `HardwareKeyboard.instance.isMetaPressed || isControlPressed` is a global check and `return KeyEventResult.handled` at `:173` stops propagation.

**But:** the Hero's host input is a `TextField`. A `TextField` eats keystrokes before the `Focus` shell's `onKey` gets to run, because Flutter's focus model sends raw key events to the focused field first. If the user has focus on the host input and types `⌘K`, the field may receive a `Cmd+K` that it swallows as "no-op" before `_onShellKey` sees it.

**Test first, then fix:** empirically verify whether `⌘K` in the Hero input triggers the palette. If yes, leave alone. If no, wrap the Hero input's `TextField` in a `Shortcuts` widget mapping `Cmd/Ctrl+K` to a no-op intent — which causes the field to bubble the keystroke up. Then `_onShellKey` catches it.

**Also fix:** when `⌘K` fires from an input field, the palette opens on top of the field. Focus must transfer cleanly — after palette closes, restore focus to the host input (currently it's lost; user has to click back).

### 2.4 Default state of Hero input after returning from a session
`home_screen.dart:1881` disconnect handler: `setState(() { _activeConnection = null; _cachedSSHCommand = null; })`. It does NOT pre-fill the Hero input. The user lands back on a blank Hero.

**Decision — pre-fill with last-connected host.** Rationale: the muscle memory flow is "disconnect → re-enter same host a minute later." Showing `root@10.2.4.1:22` pre-populated and parsed into chips lets the user hit Enter to reconnect in one keystroke.

**Fix:** on disconnect, set `_lastConnectedString` to `user@host:port` (derived from `_activeConnection`). In `QuickConnectHero`, accept an optional `initialHost: String?` prop and, on first mount when the prop is non-null, set `_hostCtrl.text = prop` and fire the parser. Add a small clear-button (`×`) in the input trailing slot that wipes it — hovering the button shows `Clear (Esc)` as a tooltip.

### 2.5 Dashboard vs session — the "where am I?" signal
`_buildPage(0)` at `home_screen.dart:604–608` is a binary: active connection → terminal, otherwise → Dashboard. No tab strip, no breadcrumb, no minimize. The session is teleported in and teleported out. See §8 for the full spec; for the Dashboard surface specifically: when a session is live and the user manually navigates back to nav-item 0 (hypothetical keyboard path), they currently just see the terminal — there is no "return to Dashboard with session in background" concept.

**Fix:** add a "Dashboard" pill inside the session toolbar that lives next to "返回" — but `返回 = Disconnect` and the new `Dashboard` button = minimize (keep session alive, show Dashboard). See §8.

---

## 3. 5-second clarity audit

For each surface: could a new user tell in 5 seconds what they can DO here? Score 1–5, one fix to 5.

| # | Surface | Score | The fix that bumps it to 5 |
|---|---------|------:|----------------------------|
| 1 | **CommandBar — faux-search input** | 3 | The placeholder `Search connections, run commands…` (`primitives_v2.dart:1061`) reads as a search field but clicking it opens the palette. The user expects to type inline. Fix: replace placeholder with `⌘K Command palette` and treat the whole chip as a button-with-shortcut, not a text field mimic. |
| 2 | **Icon rail** | 2 | Icons-only rail, tooltips only on hover. New user sees five unlabelled glyphs. Fix: on `⌘` key held, expand the rail to 140 px with inline labels for 1 s after key release (peek mode). No modal, no click needed. |
| 3 | **List sidebar** | 3 | Shows `CONNECTIONS · N` header + a list of hosts. Fix: under the header, add a 24 px-tall dim row `filter · ⌘F` as a persistent hint when the filter is unused. Doubles as a click target that focuses the (still-to-build) filter input. |
| 4 | **Dashboard hero** | 4 | Already solid — one big input, a clear Connect button, parser chips. Fix: add a single caption line under the Connect button — `↵ to connect · ⌘S to save as` — so the two paths are both visible without hover. |
| 5 | **Recent strip (dashboard)** | 3 | Cards render host + time-ago. No verb. New user doesn't know tapping reconnects. Fix: show a tiny `connect ↵` hint on the card that's keyboard-focused, and on hover. Also: cap strip at 5 cards (already done, `home_screen.dart:733`) and add a right-edge gradient fade so overflow is obvious. |
| 6 | **At-a-glance stats** | 2 | Three numbers with muted labels, no trends, no links. Stats that do nothing. Fix: make each stat card a _click_ — clicking `N hosts` opens the Connections list focused, clicking `K keys` jumps to Keys page. Numbers become nav. |
| 7 | **Status bar** | 2 | Renders `● N hosts · 0 active · K keys · navLabel` (`home_screen.dart:534–545`). User skims it as chrome. Fix: make the middle `navLabel` slot rotate every 30 s between ambient hints (`⌘K to search`, `⌘N to add a connection`, `⌘, for settings`) when no session is active. Per `UX_FLOWS.md §6.4`. |
| 8 | **SSH Keys sub-page** | 2 | `_buildSSHKeyPage()` at `home_screen.dart:1122` opens a list of key cards with accent-tinted left tiles. User sees a generic list, can't tell which key is default, can't tell which is used by which host. Fix: single primary action "Generate key" in the top-right, star glyph flush-left on the default key, and a trailing caption on each row `used by 3 connections` that is itself clickable (opens the connection list filtered to those hosts). |
| 9 | **AI Settings sub-page** | 1 | Bespoke green card `Color(0xFF1C3A2A)` saved-state (`home_screen.dart:2220` region), disappears after 10 s (acts as a toast in disguise). Page is a wall of inputs without grouping. Fix: three grouped SettingsCard blocks — Provider / Credentials / Model — per `UX_FLOWS.md §4` and `TECH_UI_SPEC.md §6.3`. Explicit `AI READY` / `NOT CONFIGURED` StatusPill below the Model card. |
| 10 | **Theme sub-page** | 3 | Grid of 17 swatches + font card. User can tell what to do but the "currently selected" state is a 1 px border — low contrast. Fix: the selected swatch gets a 2 px accent border + a 18 px circled check glyph top-right. Unambiguous "this is the active one." |

---

## 4. Keyboard survey

Every wired shortcut + every one that should exist. "Hinted" = visible somewhere without hover.

| Shortcut | Action | Works today? | Hinted where | Verdict |
|----------|--------|--------------|--------------|---------|
| `⌘/Ctrl+K` | Command palette | Yes, `home_screen.dart:171` | CommandBar faux-search (`KeyHint`) | OK |
| `⌘/Ctrl+N` | New connection dialog | Yes, `home_screen.dart:175` | Not hinted anywhere on dashboard | **Missing hint** — add caption under Hero "↵ connect · ⌘N new · ⌘S save as" |
| `⌘/Ctrl+,` | Settings | Yes, `home_screen.dart:179` | Only palette result | **Add tooltip** on IconRail gear |
| `⌘/Ctrl+1..5` | Switch nav section | Yes, `home_screen.dart:186–194` | Icon rail tooltips show number | OK |
| `⌘/Ctrl+D` | Disconnect active session | **No** | — | **Wire it.** Intercept in shell `_onShellKey` when `_activeConnection != null`; set `_activeConnection = null`. Show inline dialog only if session < 5 s old (fat-finger guard). |
| `⌘/Ctrl+W` | Close session (same as disconnect in v1) | **No** | — | **Wire it.** Same handler as `⌘D`. |
| `⌘/Ctrl+F` | Focus list-sidebar filter | **No** | — | **Wire it when filter input ships.** Low priority until filter exists. |
| `⌘/Ctrl+Shift+P` | AI panel toggle inside session | Partially — handled in terminal key event | In-session toolbar tooltip | **Add `KeyHint` to AI FAB** tooltip. |
| `⌘/Ctrl+G` | Git panel toggle inside session | **No** | — | **Wire it.** |
| `↵` on focused `ConnListRow` | Connect | **No** — rows are not focus-receivers | — | **Wire it.** `ConnListRow` needs a `FocusNode`, `onKeyEvent` for `Enter`, `Delete`, `e`. Arrow up/down moves between rows. |
| `↵` on Hero host input | Connect | Yes (via `onSubmitted` inside `QuickConnectHero`) | Input trailing `KeyHint(↵)` | OK |
| `Esc` inside passphrase dialog | Cancel | Yes (barrierDismissible: false though — hits Cancel button) | Not labeled | **Add keyhint** `Esc` on Cancel button. |
| `Esc` inside command palette | Close | Should work (dialog dismiss) | Footer strip (spec) | **Footer strip not built** — add. |
| `Esc` inside live terminal | Sent to shell (correct) | Yes | — | OK. Keep. Never use Esc to tear a session down. |
| `↑ ↓` on command palette | Move selection | Yes (palette already wires) | Footer strip (spec) | **Build footer.** |
| `↑ ↓` on sidebar | Move selection | **No** | — | **Wire it.** Coupled with `FocusNode` on rows. |
| `Ctrl/⌘+C` in terminal | Copy selection (not interrupt) | Handled per `UX_FLOWS.md §6.3` | — | Verify wiring — the test is: select text in terminal, hit `⌘C`, then paste into host input and confirm clipboard got the text not an `^C`. |
| `Ctrl/⌘+V` in terminal | Paste | Handled | — | OK. |

**One additional change:** every `KeyHint` inside a tooltip must render with a 12 px body font, not 10 px — the current 10 px at `primitives_v2.dart` is illegible inside tooltips on 1440p displays. This is the UI Designer's call on exact size, but the _rule_ ("tooltips must be readable at arm's length") is behavioural.

---

## 5. Error handling UX — commit to a pattern per error class

No "surface the error" vagueness. Each error class gets one UI pattern, and only one.

| Error class | Where it surfaces today | Ideal pattern | Why |
|-------------|-------------------------|---------------|-----|
| **Host unreachable / TCP timeout** | Inline red text in terminal via `terminal_screen.dart:26939` | **Pinned banner** at top of main pane, above terminal | User can't fix this from inside the terminal (there's no shell yet). Banner stays until dismissed, has Retry + Edit CTAs. Terminal pane stays blank underneath. |
| **Auth failed — SSH key rejected** (`SSHAuthFailError` with `authMode == 'sshkey'`) | Inline Chinese text with echo snippet (`:26926–26929`) | **Pinned banner** with inlined public key + one-click copy + [Retry / Try password / Edit] | Already covered in §1.6. Banner, not toast — user needs to read the snippet, act, come back. A toast disappears. |
| **Auth failed — wrong password** (`SSHAuthFailError` with `authMode == 'password'`) | Inline Chinese text `:26933` | **Red inline block at top of terminal + Retry inline button** | Lower stakes than a key problem — user knows they typo'd. Inline-in-terminal is fine. Terminal writes `[auth failed — wrong password] [retry ↵] [cancel]` as a _rendered_ 3-line block that the terminal keyboard handler intercepts Enter on. When they hit Enter the banner collapses and reconnect kicks off. |
| **Passphrase wrong** | Silent — dialog dismisses, next attempt fails | **In-dialog shake + red caption, dialog stays open** | Covered in §1.5. Don't ever dismiss the passphrase dialog on failure. |
| **Passphrase cancel by user** | Terminal writes `passphrase required (cancelled)` (`:26834`) | **Toast** (3 s) + terminal pane returns to Dashboard | User made a choice. They need a gentle confirmation, not a permanent block. Toast `Cancelled — id_ed25519 not unlocked.` |
| **Host key mismatch** | Not yet handled — `onVerifyHostKey: (host, key) => true` at `:26905` auto-accepts | **Modal dialog** with full fingerprint comparison and `Accept new key (hold 2s)` + `Cancel` | Security-critical. Modal is the right pattern because it halts the flow. Dialog must render the old fingerprint and the new fingerprint side-by-side in mono, with a red border. |
| **Connection aborted (network flake during handshake)** (`SSHAuthAbortError`) | Inline red text `:26936` | **Red inline block at top of terminal** + auto-retry-with-countdown | Transient errors deserve auto-retry. `retrying in 3… 2… 1…` with a `Cancel` button. One retry only. If the retry fails, escalate to pinned banner. |
| **Key file unreadable / key missing from DB** | `lastKeyError` printed via terminal write | **Pinned banner** with "Pick a different key" + "Open Keys page" | User's fix is outside the terminal (needs to go to Keys page). Banner routes them. |
| **Clipboard copy succeeded** (e.g., copy host string) | Toast (already wired via `showAppToast` at `home_screen.dart:492`) | **Toast** (current) | Correct. Keep. |
| **Config save succeeded** (AI settings, theme, etc.) | Currently inline green card at `home_screen.dart:2220`, 10 s timeout | **Toast** | Change it. One toast system everywhere. The 10-s inline card is a bug. |
| **Update check failed** | Toast (already `showAppToast` at `:3558`) | **Toast** | Correct. Keep. |

**Rule:** toasts are for side-channel confirmations; banners are for errors that block the user's primary flow; modals are for security and destructive actions; inline terminal blocks are for errors _inside a running session_ that the user can resolve with one keystroke.

---

## 6. One interaction to obsess over

**The first keystroke in the Hero host input.**

The interaction: user opens the app. Hero is focused. They type `r`. Before the character lands visually, the parser has already run on `r` and the three chips below the input have updated:
- `user` → `—` (dim)
- `host` → `r` (bright, 600 weight, mono)
- `port` → `22` (dim, inferred default)

They type `o`. Chips update in-place: `host → ro`. Zero layout shift.

They type `@`. The parser now recognizes the `@` and **reflows the chips**:
- `user` → `ro` (bright, migrated from host)
- `host` → `—` (dim, waiting)
- `port` → `22`

This reflow happens in a single 120 ms cross-fade — `AnimatedDefaultTextStyle` on each chip's text. The user sees their typing become structured data in real time. Every keystroke proves the app understood them.

They finish typing `root@prod-web:2222`. The chips read: `root · prod-web · 2222`. All three bright. The `KeyHint(↵)` inside the input flips from dim to accent, signalling "you can connect now." They hit Enter. Connection fires.

**Frame-by-frame wins:**
- 0 ms — keystroke received.
- 16 ms — chip text changed and redrawn next frame.
- Between 16–136 ms — chips fade between parse states if the parse shape changed.
- 136 ms — Enter becomes valid once all three chips have bright values.

**Design affordances required:**
- `ParsedHost` debounce at 0 ms (not a typical 200 ms debounce — the chips must feel synchronous).
- Chip rendering uses `AnimatedSwitcher` with a 120 ms crossfade, not a position slide.
- The Enter `KeyHint` has two states: dim (no valid parse) and accent (valid). The transition is a color-only change, 120 ms.
- The host input cursor must stay on-line through the reflow — no blink reset, no focus loss.

Why this interaction: it is the _first thing_ a user does in Tiprow, and it sets the trust bar. If the app proves it understands `root@prod-web:2222` as three distinct parts _while the user is still typing_, every subsequent interaction is graded on a higher curve. Missing this interaction is why the user said "UI 感覺沒變" — the current hero shows the chips, but the chips update on blur or after a debounce, so typing feels disconnected from the feedback. Make the chips live.

Implementation note: this is exactly what `HostInput` at `primitives_v2.dart:191–399` is supposed to do. Verify it's actually firing on every `onChanged`, not debounced. If debounced, remove the debounce. This single behaviour change is worth more than any color swap.

---

## 7. Strings / microcopy audit

Every user-facing string, rated. Bilingual-safe means: translates cleanly to zh_TW without becoming ugly or losing meaning.

| # | String | File:line | Rating | Proposed rewrite |
|---|--------|-----------|-------:|------------------|
| 1 | `Search connections, run commands…` | `primitives_v2.dart:1061` | 3/5 | `⌘K  Command palette` — stops pretending to be a search field. |
| 2 | `QUICK CONNECT` | `primitives_v2.dart:1405` | 5/5 | Keep. |
| 3 | `RECENT` | `home_screen.dart:740` | 5/5 | Keep. |
| 4 | `AT A GLANCE` | ~`home_screen.dart` at-a-glance block | 5/5 | Keep. |
| 5 | `CONNECTIONS · N` | sidebar header | 5/5 | Keep. |
| 6 | `返回` | `home_screen.dart:1892` | 1/5 — only Chinese string in English chrome, ambiguous (back? close? minimize?) | `Disconnect ⌘D` when session active, routed via i18n key `action.disconnect`. See §8 for minimize vs disconnect split. |
| 7 | `輸入金鑰密碼` (passphrase dialog title) | `terminal_screen.dart:19605` | 2/5 — language-mixed dialog | `Unlock id_ed25519` — dynamic with key name, i18n key `dialog.passphrase.title`. |
| 8 | `金鑰「$keyName」需要密碼短語 (Passphrase)` | `terminal_screen.dart:19613` | 2/5 | `for root@host:port  ·  key is passphrase-protected` — two lines, mono host. |
| 9 | `解鎖` | `terminal_screen.dart:19647` | 2/5 | `Unlock ↵` with KeyHint. |
| 10 | `取消` (in same dialog) | `terminal_screen.dart:19640` via `t('cancel')` | 4/5 — at least i18n'd | Keep; ensure `cancel` key resolves to English when `_language == 'en'`. |
| 11 | `[嘗試密碼認證...]` | `terminal_screen.dart:26908` | 2/5 — brackets-as-chrome, Chinese only | `· trying password auth` — mono dim in terminal. |
| 12 | `[認證成功!]` | `terminal_screen.dart:26918` | 2/5 | `✓ authenticated` with green color code. |
| 13 | `[認證失敗: 伺服器拒絕所有認證方式]` | `terminal_screen.dart:26924` | 2/5 | `✗ auth failed — server rejected all methods` in red. |
| 14 | `└─ 金鑰「...」的 public key 可能不在遠端 ~/.ssh/authorized_keys` | `:26926` | 2/5 | Replace with the pinned banner (§1.6). Kill this string in terminal output. |
| 15 | `No connections yet — Ctrl+N to create` | (sidebar empty state — check) | 3/5 — user asks "where is Ctrl+N discoverable?" | `No hosts yet` (title), `[+ New connection]` as an actual button with `KeyHint(⌘N)` right-aligned. Stop relying on users memorizing `Ctrl+N` from an empty-state hint. |
| 16 | `使用金鑰` (key selector label somewhere in legacy paths) | search for it | 2/5 — just "use key" with no object | `Auth · key`  or  `Authenticate with key`, depending on whether it's a label or a segmented option. |
| 17 | `了解` (fluent ContentDialog OK button in some dialogs) | `fluent.ContentDialog` callsites | 1/5 — ambiguous, means "understood" in Chinese but renders as "okay" | `OK` or `Got it`. Better: every fluent dialog is rewritten as `AppDialog` per `TECH_UI_SPEC.md §8.7`, which uses `AppButton` with explicit labels. |
| 18 | `儲存連線` (save connection dialog CTA) | `home_screen.dart:1810, 2418, 2451` | 3/5 — OK in Chinese, English equivalent needed | `Save connection`. |
| 19 | `取消` (all fluent dialog cancel) | `:1112, :1519, :1809, :2332, :2361, :2417, :2450, :3184, :3643` | 3/5 | `Cancel`. Route through i18n. |
| 20 | `SYNC` pill label | `home_screen.dart:526` | 4/5 | OK. Consider `SYNCED` when steady-state, `SYNCING…` during an active push (currently always `SYNC`, decoration-only). |
| 21 | `PERSONAL` pill | brand mark | 5/5 | Keep. |
| 22 | `Save as connection` (hero button) | `QuickConnectHero` | 3/5 — "as connection" is filler | `Save as…` — the `…` hint that a dialog follows. |
| 23 | `Connect` (hero primary) | `QuickConnectHero` | 5/5 | Keep, add `↵` KeyHint inside. |
| 24 | `keys · $keyCount stored`, `ai · settings`, `git · integration`, `theme` (navLabel) | `home_screen.dart:539–545` | 3/5 — inconsistent (some have count, some don't, some have subtitle, some don't) | Normalize to `<section> · <count or verb>`: `connections · 12 hosts`, `keys · 4 stored`, `ai · configured`, `git · 2 accounts`, `theme · nord active`. Every nav label tells the user a fact. |
| 25 | `● N hosts · 0 active · K keys` (statusbar left) | `home_screen.dart:534` area | 4/5 | When `activeCount > 0`, make `1 active` bright green; when 0, dim. Signal earns its place. |
| 26 | Passphrase cancel-fallback `'passphrase required (cancelled)'` | `terminal_screen.dart:26834` | 1/5 — reads as a crash, appears only in terminal | Replace with a toast `Unlock cancelled — id_ed25519 not loaded.` Terminal writes nothing about this case. |
| 27 | Auto-connect fail `'[自動連線失敗: 主機或使用者名稱為空 host="$h" user="$u"]'` | `terminal_screen.dart:2259` | 1/5 — should never surface to user | This is a programmer error path (autoConnect without host/user). Show a banner `Connection is missing host or username. Edit connection?` with an [Edit] button. Never dump the raw `host=""` to the terminal. |
| 28 | `Copied $str` toast | `home_screen.dart:492` | 4/5 | Keep. |
| 29 | `SSH 金鑰已刪除` (key delete confirm toast) | `terminal_screen.dart:19703` | 3/5 | `SSH key deleted`. i18n. |
| 30 | `[不需儲存密碼: needToSave=...]` debug string | `terminal_screen.dart:26356` | 0/5 — debug in user-facing terminal | **Delete.** Move to `debugPrint`. |

---

## 8. Dashboard ↔ session split

Today: `_buildPage(0)` is a binary — either Dashboard OR Terminal, never both. The transition is `setState(() { _activeConnection = c | null })` which teleports the entire main pane contents. No animation, no tab strip, no minimize.

Fixes in three parts:

### 8.1 Re-entering Dashboard while session is live
**Today:** disconnect button at `home_screen.dart:1881` does `_activeConnection = null`, which kills the SSH client (TerminalScreen is disposed). There is no way to go "back to Dashboard without disconnecting."

**Fix — split "back" from "disconnect":**
- Add a small "Dashboard" ghost button to the session toolbar at `home_screen.dart:1875`, left of the status cluster. Icon `Icons.dashboard_outlined`, tooltip `Dashboard (⌘B)`.
- Clicking it or pressing `⌘B` sets a new flag `_minimizedSession = _activeConnection` and clears `_activeConnection = null` — **but keeps the `TerminalScreen` widget alive** via an `Offstage`-wrapped keep-alive. The main pane renders Dashboard on top; the terminal is paused (not disposed) underneath.
- The ListSidebar row for `_minimizedSession` renders with a pulsing green dot and a "LIVE" chip in the trailing slot — the visual signal that "this one is still running."
- Clicking the LIVE row restores `_activeConnection = _minimizedSession` and hides Dashboard. The terminal reappears with all state, cursor where it was.

### 8.2 Disconnect remains destructive
- The existing `返回` button is renamed `Disconnect` and given `KeyHint(⌘D)`. It tears down the SSH client as it does today.
- `Dashboard (⌘B)` is the new minimize button.
- This resolves `UX_FLOWS.md §3.3`'s concern about the current code conflating back-and-disconnect (`home_screen.dart:1881`).

### 8.3 Returning to the session from Dashboard
Three paths, all must work:
1. Click the sidebar row that represents the live session → `_activateConnection` detects the row matches `_minimizedSession` and restores instead of re-creating the TerminalScreen.
2. Click the matching Recent card on Dashboard → same restore logic.
3. `⌘Shift+B` → toggle back to the minimized session. If no minimized session, no-op (or a toast `No minimized session`).

### 8.4 Transition motion (borderline behaviour, not pixels)
The Dashboard↔Terminal swap today is instant. Per `UX_FLOWS.md §5.3` only hover / state changes animate, and page transitions are 0 ms. Keep that. **But:** on connect (Dashboard → Terminal), fade the terminal pane in over 120 ms (opacity 0 → 1) so the eye registers the change. On disconnect, no fade — hard cut back to Dashboard so the user doesn't wait during a context switch.

### 8.5 Keyboard path between Dashboard and session
- In Dashboard, `⌘B` → restore minimized session if one exists; otherwise no-op.
- In session, `⌘B` → minimize, return to Dashboard (session stays alive).
- `⌘D` → Disconnect (destructive) from session. From Dashboard, `⌘D` when no session is active is a no-op.
- `⌘W` → alias for `⌘D`.
- `⌘K` → palette from anywhere, including inside a session.
- `Esc` inside session → passed to shell (never minimize, never disconnect).

This four-key set (`⌘B`, `⌘D`, `⌘K`, `⌘W`) is memorizable and non-conflicting.

---

## 9. Priority triage — what the engineer picks up first

Ranked by impact-per-hour-of-work. If you do nothing else:

1. **Drop `initialDelayMs: 800` to 100 ms** (`terminal_screen.dart:2187`). Single-line change, 700 ms perceived speedup on every connect.
2. **Rewrite the passphrase dialog** (`terminal_screen.dart:19592–19652`) to include host context + "remember for this key" checkbox + in-dialog wrong-passphrase handling. 2 hours, removes the single biggest post-recent-fix pain point.
3. **Replace the SSHAuthFail echo-snippet terminal write** with a pinned banner (§1.6). 3–4 hours. This was the user's explicit complaint about the auth-fail UX.
4. **Rename `返回` → `Disconnect ⌘D`** and split minimize vs disconnect (§8). 2 hours.
5. **Wire `⌘D` and `⌘W`** to disconnect (§4). 30 min.
6. **Pre-fill Hero input with last-connected host** on session exit (§2.4). 1 hour.
7. **Hover cursor + chevron on RecentCard** (§1.2). 30 min.
8. **Make At-a-glance cards clickable** (§3, item 6). 1 hour.
9. **Live-update the HostInput chips on every keystroke** (§6). Verify first; if debounced, remove debounce.

Everything else in this document is worth doing but these nine items are what the user will _feel_ as "UI 感覺變了."

---

**UX Researcher:** sessioned 2026-04-22.
**Reads:** `docs/UX_FLOWS.md` (behavior base), `docs/TECH_UI_SPEC.md` (visual language), current code in `lib/screens/home_screen.dart` and `lib/screens/terminal_screen.dart`.
**Hands off to:** UI Designer for §3 visual-pattern decisions, Frontend for §1–§2 and §4–§8 wiring.
