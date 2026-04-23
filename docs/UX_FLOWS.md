# Tiprow Personal — UX Flows

**Audience:** UI Designer (colors, type, polish) + Frontend engineer (wiring, shortcuts, state).
**Scope:** Maps interaction, not pixels. Complements `UI_REDESIGN_SPEC.md` (structural) with behavioural specs. No code inside.
**Why this exists:** User said "click a host, nothing happens," "SSH keys ugly," "AI colors ugly," "sidebar names truncate," "things overflow." Those are three different failures (wiring, visual, clarity). This doc separates them.
**Target feel:** 科技感 (tech-feeling) = legibility first, data-forward, quiet chrome, zero ornament. Not dark-playful, not dashboard-cute.

---

## 0. Baseline facts from the code

- `ConnListRow.onTap` at `home_screen.dart:450` → `_activateConnection(c)` which sets `_activeConnection` and swaps MainPane to `_buildTerminalPage()` (line 607).
- `_buildTerminalPage()` hands `autoConnect` into `TerminalScreen` (line 1928).
- `TerminalScreen.initState` sleeps **800 ms** before firing `_connectSSH` (`terminal_screen.dart:2189`). During that window the pane has flipped but nothing visibly indicates connecting.
- Two SSH-key UIs exist:
  - `home_screen.dart:1122` `_buildSSHKeyPage()` — reached from nav rail item `1`. **This is the live one.**
  - `lib/screens/ssh_keys_screen.dart` — legacy, independent `SSHKeysScreen` wired to `SyncService`. **Not routed from anywhere in the shell.** Recommend: delete or convert to a data-layer helper.
- Back button from a session lives on the in-terminal toolbar (`home_screen.dart:1867`), text label "返回" — the only Chinese string in the post-redesign chrome.

> Interpretation of "click → nothing happens": the click **does** work. What fails is that the pane swap is silent, the 800 ms pre-connect delay is blank, and the SSH handshake (1–3 s typical) has no progress affordance inside the terminal pane. The user sees: list row gets a faint selection tint, pane goes black, cursor sits there. That reads as "broken."

---

## 1. Core journey — "Open Tiprow → connect to saved host in ≤ 2 s"

**Success criteria:** from cold launch, a user who already has one saved host is in an authenticated shell within 2 seconds of the second click (launch click excluded). Every intermediate state must have one visible signal of progress.

### 1.1 Happy path, mouse

| # | User action | Visible state | Interactive targets | Confirm signal |
|---|-------------|---------------|---------------------|----------------|
| 1 | Launch app | Shell paints: CommandBar, IconRail, ListSidebar with `CONNECTIONS · N`, MainPane with QuickConnectHero. StatusBar reads `● N hosts · 0 active · K keys` | Everything. Focus sits on CommandBar search (placeholder shows). | App chrome is drawn within 150 ms; no cold-paint fade. |
| 2 | Hover a saved host in ListSidebar | Row background shifts to `rowHover`, chevron fades in over 120 ms, cursor is pointer | Click = connect, right-click = context menu, hover = reveal chrome | Row affordance is unambiguous: chevron signals "this goes somewhere." |
| 3 | Click the row | Row gets accent left-bar + `accentSubtle` background. MainPane slides from Home view to a **pre-connect skeleton** (see §1.3) — not directly to the terminal black surface. StatusBar `active` count goes from `0` to `1` with the `1` tinted accent. | Disconnect button visible in skeleton. Cmd/Ctrl+K still works. | Three simultaneous confirmations: row selection, MainPane swap with skeleton, StatusBar counter. |
| 4 | ~0.4–1.5 s later | Skeleton replaced by live terminal. Terminal shows the connection banner / MOTD. The in-session toolbar reads `● hostname   user@host:port   [SSH]` with a **green pulsing dot** while handshake is still finishing. | Terminal has focus. ⌘K, ⌘N, ⌘W, ⌘⇧P now available. | Dot stops pulsing and goes solid green when the shell prompt arrives. |
| 5 | Prompt appears | Solid green dot, StatusBar center label reads `session · prod-web · up 00:00:03` | Typing works. | User types. Done. |

**Total elapsed from step 3 to step 5:** ≤ 2 s on a responsive network. The skeleton is what buys the visual budget — it fills the silence.

### 1.2 Happy path, keyboard only

```
launch → Ctrl+K → type "prod"  → ↵  (one host match, auto-pick) → prompt
launch → ↓ (focus first list row) → ↓↓ (navigate) → ↵ (connect) → prompt
launch → Ctrl+1 (jump to Connections section) → Ctrl+F (focus filter) → type → ↓ → ↵
```

- **`Ctrl/Cmd+K`** opens CommandPalette. Typing filters live. `↵` connects the top match. `Esc` dismisses.
- **`Ctrl/Cmd+F`** — not yet wired; add it to focus the ListSidebar filter input. Tab order today jumps from CommandBar search into sub-pages before ever touching the sidebar, which is wrong.
- **Arrow keys in ListSidebar:** `↑ ↓` move selection between rows (skipping group headers by default; `→` inside a focused header toggles expand). `↵` connects. `Del` prompts delete. `e` opens edit. `c` copies host string.
- **`Esc`:** inside filter = clear. Inside command palette = dismiss. Inside a live session = do nothing (don't let Esc tear a session down — that's a footgun).
- **Tab order (must fix):** CommandBar search → IconRail (top-to-bottom, arrow to traverse) → ListSidebar filter → ListSidebar rows → MainPane → StatusBar theme toggle. Right now it falls through unpredictably because `Focus` root is the whole shell.

### 1.3 The pre-connect skeleton (new primitive — proposed)

**Name:** `ConnectingPane`. Purpose: fill the 200–1500 ms between "pane-swap" and "handshake done" so the user knows the app is working, not hung.

Shape (one card, takes the full MainPane):

```
┌──────────────────────────────────────────────────────┐
│ CONNECTING → prod-web                           [✕]  │   header row, mono
│                                                      │
│   ● resolving host ..................... 1.2 ms     │   step list, one line each,
│   ● opening TCP socket .................. 42 ms     │   timestamp per step
│   ● SSH handshake ....................... ···       │   current step animates dots
│   ○ authenticating                                   │   future steps dim
│   ○ opening shell                                    │
│                                                      │
│   host   10.2.4.1:22                                 │   parsed facts, mono
│   user   root                                        │
│   auth   key · id_ed25519                            │
│                                                      │
│                                        [ Cancel ]    │
└──────────────────────────────────────────────────────┘
```

- Step list uses the same dot convention as the list (`● = done`, `● pulsing = active`, `○ = pending`, `● red = failed`). No spinners.
- Real timings are pulled from the dartssh2 client callbacks — they exist already; they just aren't surfaced.
- Cancel = abort the SSH attempt, return to Home view, leave row selected but not active.
- **If handshake completes in < 300 ms** (LAN host), skeleton is skipped entirely; terminal paints immediately. The skeleton is only for "noticeable wait" territory.

### 1.4 Failure paths

All failures replace the active step with a red dot and stop the list there. Remaining steps dim. A failure card appears below the step list:

| Failure | Step that fails | Card content | CTA (primary) | CTA (secondary) |
|---------|-----------------|--------------|---------------|-----------------|
| Host unreachable | opening TCP socket | `Host 10.2.4.1:22 is unreachable.` one-line cause from OS, e.g. `timeout after 10 s` | `Retry` | `Edit host` |
| Auth failure (wrong password / key rejected) | authenticating | `Server refused credentials for root@host.` | `Edit credentials` | `Try another key` |
| Key missing / key file unreadable | authenticating | `Key id_ed25519 not found in keychain.` | `Pick a different key` | `Open Keys page` |
| Handshake timeout | SSH handshake | `Handshake took longer than 30 s.` | `Retry` | `Cancel` |
| Host key changed | SSH handshake | Full finger-print comparison card. Mono. Red accent border. | `Accept new key` (requires 2 s hold) | `Cancel` |

No toasts for connection failures. The main pane stays on the failure card until the user acts. Toasts are reserved for side-channel events (save succeeded, clipboard copied, theme switched) — failures that gate the user's primary flow get first-class screen real estate.

### 1.5 Clicking a second host while a session is live

**Decision:** open a new session in a new tab. Do not disconnect the first one.

**v1 simplification** (since multi-session tabs aren't shipped yet — see §3): when the user clicks host B while host A's session is active, show a 3-option modal:

```
prod-web is already connected.
  [ Switch — disconnect prod-web and open staging ]
  [ Open in new window ]                             (not yet available — disabled)
  [ Cancel ]
```

Ship `Switch` working, ship `Open in new window` disabled with a tooltip `Coming in v1.1 — session tabs`. This tells the user the constraint is known, not overlooked.

### 1.6 Escape / disconnect mid-session

- Hovering the connection status dot in the in-session toolbar reveals a `Disconnect` tooltip; the dot becomes a click target.
- Right-clicking the same row in the ListSidebar that is currently active adds a `Disconnect` option at the top of the context menu (replaces `Connect` when already connected).
- Keyboard: `Ctrl/Cmd+D` closes the active session, returns to Home. `Esc` never disconnects (see §1.2).

---

## 2. Saved-connection list interaction model

### 2.1 Click semantics

**Decision: single-click connects immediately. No separate "select then hit Enter" step.**

Rationale: user explicit feedback ("click → auto-connect"); connection list in Termius, Warp, RoyalTS, iTerm profile menus all single-click-connect; the sidebar doubles as launcher, so "open" is the default verb. Selection-for-edit is reached through right-click, not a two-step click pattern.

Consequence: connected row = selected row. There is no "selected but not connected" state in v1. The `_selectedSidebarConn` field currently exists separately in `home_screen.dart:103`; treat it as derived from `_activeConnection`.

### 2.2 Right-click context menu

Order from top to bottom. Keyboard hints shown right-aligned in each item.

```
Connect                  ↵        ← replaced by "Disconnect ⌘D" when active
Connect in new tab       ⌘↵       ← v1.1 (disabled placeholder v1)
──────
Edit…                    E
Duplicate                ⌘⇧D
Copy host                ⌘C
Copy SSH command         ⌘⇧C       ← copies "ssh user@host -p 22" for shell paste
──────
Move to group ▸
Export                             ← v1.1 (disabled)
──────
Delete                   Del       ← danger color, confirm dialog required
```

Keyboard equivalents fire without the menu when a row is focused.

### 2.3 Drag / drop

**Out of scope v1.** When the user begins dragging a row, show a 300 ms ghost but don't accept a drop target. Release snaps back. This is the cheapest "we see you" without implementing reorder. Document: `TODO(phase 2): DnD to reorder / assign group`.

### 2.4 Selection vs active-session states (visual language)

Today both states collapse to "accent left-bar + subtle background." Split them:

| State | Left indicator | Background | Dot | Chevron |
|-------|----------------|------------|-----|---------|
| Idle | none | transparent | neutral or status | hidden |
| Hover | none | `rowHover` | neutral or status | visible |
| **Selected** (focused but not connected — keyboard nav only) | 2 px `accent`, 30% opacity | `rowHover` | unchanged | visible, dim |
| **Active** (connection live) | 2 px `accent`, full opacity, gently pulses at 2 s ease-in-out | `accentSubtle` | **green with 10 px ring pulsing** | visible, accent |
| Connecting | 2 px `warning` | `rowHover` | warning, breathing | `…` in place of chevron |
| Failed last attempt | none | transparent | warning (amber) | visible |

The active-session pulse is the single place pulsing motion is allowed in the UI. It earns its visibility because there's only one at a time.

### 2.5 Multi-select

**Out of scope v1.** Shift-click and Ctrl-click on list rows should behave identically to plain click (connect). Don't introduce a rubber-band selection overlay that can never be used — it just teaches the user the wrong mental model.

---

## 3. Session lifecycle

### 3.1 Session tabs — v1 scope

Shipped scope: **one active session at a time.** The `_activeConnection` field is singular (`home_screen.dart:33`), `_buildTerminalPage()` renders a single terminal. No tab strip above the terminal in v1.

v1.1 plan: tab strip as described in `UI_REDESIGN_SPEC.md §5.5`. Reserve the 36 px slot in `_buildTerminalPage` by wrapping the terminal body in a column now, leave the tab-row height at 0 px. This means v1.1 is a single file-scope change, not a layout restructure.

v1 consequence: clicking a second host while one is active shows the modal in §1.5. This is honest about the constraint and unlocks v1.1 without lying to users now.

### 3.2 Disconnect affordances

Three entry points, in priority order:

1. **In-session toolbar** (top of terminal pane, `home_screen.dart:1853`). Currently shows a "返回" (Back) button. Rename in English-default: replace with a status cluster that is also the disconnect target.
   ```
   [ ● prod-web   root@10.2.4.1:22   SSH   ● up 00:02:14 ]          [Disconnect ⌘D]
   ```
   Keep Chinese "返回" only if the user sets the app language to zh_TW; default English.
2. **Context menu on active row** in ListSidebar — top item becomes `Disconnect` with `⌘D` hint when the row is the active session.
3. **Keyboard: `⌘D / Ctrl+D`** anywhere in the app (not while a modal dialog has focus).

### 3.3 Back vs close — they are different

- **Back** = return to Home view but keep session alive. Hidden behind the empty-state or the Connections list again; the live session is accessible by clicking the same row. Implementation: set a `_homeViewPinned` flag, don't touch `_activeConnection`. Status bar still reads `1 active`.
- **Close** = tear down the SSH client, free the terminal pane, `_activeConnection = null`.

Current code does not distinguish them (line 1867 sets `_activeConnection = null` on the "返回" button). This is wrong — a user who steps back to check their keys and returns expects the session to still be alive.

Proposed v1 resolution, without building full multi-session: add a `Minimize session` affordance (icon on toolbar, `⌘↓` shortcut) that hides the terminal and keeps the process. Returning to `_activeConnection` restores it. The existing "返回" button becomes "Minimize" and the explicit `Disconnect` button becomes the destructive verb.

### 3.4 Closing the last session

When `_activeConnection = null` after disconnect:

- MainPane slides back to Home view (QuickConnectHero + Recent + At-a-glance).
- Toast (top right, 4 s): `Disconnected from prod-web · 3m 42s`.
- StatusBar `active` goes `1 → 0`, back to `textTertiary`.
- ListSidebar row for that host keeps its selection state for 5 seconds (fades), then clears — so the eye can follow.

No confirmation dialog for disconnect. SSH sessions are cheap to reopen. Confirmations here would be noise.

---

## 4. Clarity audit — per region

Terse. One concrete flaw per region, one-line fix.

| Region | Flaw today | Fix |
|--------|-----------|-----|
| **CommandBar** | Brand + wordmark + PERSONAL takes ~180 px on the left but the faux-search input is the real "where am I?" signal; it's visually similar weight. | Lower the wordmark weight to 500, raise the search input's hover border to `borderStrong` by default so it always looks interactive. |
| **CommandBar > search** | `_FauxSearchInput` (`primitives_v2.dart:1014`) uses `LayoutBuilder` inside `Expanded` with a clamp — on narrow windows it can shrink below the 240 px min and overflow `KeyHint`. | Wrap `KeyHint` in `Flexible` + `overflow: fade` and drop the width clamp in favor of a fixed `min(480, available)`. |
| **IconRail** | No text labels; first-time users can't tell `Icons.dns_outlined` from `Icons.vpn_key_outlined` at 14 px. | Tooltips are good; add a "label peek" state — on `⌘` held, all rail tiles expand to 120 px with labels. No click needed. |
| **ListSidebar header** | `CONNECTIONS · 12` + `[+]` button is only 36 px tall, the `+` is 24 × 24 with barely-visible hover. | Give the header a right-aligned eyebrow `FILTER ⌘F` that doubles as a keyboard hint. |
| **ListSidebar > ConnListRow** | Name field truncates aggressively on 280 px sidebar because host slot also wants flex. User's exact complaint "看步道完整名稱." | Two-line row by default (name top, `user@host:port` mono 10.5 below), exactly as the code already renders at `primitives_v2.dart:653`. Verify rendered height is 48, not the spec'd 34 — keep at 48 for name legibility. Add title-tooltip on hover showing full name + host + group. |
| **ListSidebar > ConnListRow overflow** | Long group name + count in `TreeSection` header overflows to the right because count is not given fixed width. | Wrap `title` in `Expanded` (done), ensure `count` text uses `maxLines: 1` and `softWrap: false`. |
| **MainPane > QuickConnectHero** | Hero eats 260 px on a 720 px wide canvas when pane < 880 px; `Save as connection` and `Connect` sit on the same row and clip. | Stack actions vertically below 520 px width. Already have `LayoutBuilder` in the pane — use its `constraints.maxWidth` in the hero. |
| **MainPane > Recent strip** | Cards are 200 × 84 (`primitives_v2.dart:794`), scroll horizontally with no edge fade — user doesn't know there's more. | Fade mask on right edge when overflowed (existing spec §5.2 calls for this — not implemented yet). |
| **MainPane > At-a-glance** | Three numbers with labels; the numbers are big but there's no unit / subtitle / delta. Reads as decoration. | Replace third card "SSH keys" with "last used" — `prod-web · 3m ago` — data-forward, tells the user something they didn't know. |
| **StatusBar** | `dot` is green always (`primitives_v2.dart:1213`). Never varies. | Wire it to DB health: green (responsive), warning (> 500 ms last op), danger (unreachable). Signal earns its place. |
| **QuickConnectHero > Advanced** | "Advanced" row shows `password / sshkey / agent` but doesn't remember last choice. | Persist to `SharedPreferences` per host type. Remembered state is a core feel of a tech tool. |
| **SSHKey sub-page** | Row uses `AppCard` with 32 × 32 tinted tile + name + fingerprint + pill kind derived from key type. Looks "designery" (accent-subtle tile) where the rest of the app went data-forward. | Flatten: row at 44 px, no tile, mono fingerprint takes main slot, key-type pill on right, default key marked with a star glyph inline. Borrow `ConnListRow` anatomy directly. |
| **AI settings page** | Hardcoded green `Color(0xFF1C3A2A)` + `Colors.green.withOpacity(0.3)` (`home_screen.dart:2220`) for the saved-state card. Not themed, doesn't respect dark/light, clashes with accent purple. | Replace with `StatusPill(kind: success)` + `AppCard` neutral surface. No raw hex anywhere in a sub-page. |
| **AI settings > copy toast** | Saved config shows inline for 10 s then removes itself (line 2251). That's a toast in disguise, styled differently. | Use `showAppToast` like the rest of the app. One toast system. |
| **GitHub settings** | Dialog-heavy; the page shows credentials list inline but edit requires a Fluent dialog. | Dialogs are fine; align dialog background to `surfaceElevated` and drop Fluent's default chrome padding. |
| **Theme settings** | Theme switcher exists both here and in CommandBar and in StatusBar — three entry points for the same toggle. | Keep all three; light themselves consistently. Not a flaw — a redundancy pattern consistent with good UX. |
| **Terminal toolbar** | "返回" is the only Chinese string in redesigned chrome; default app language is English now. | Switch to `i18n`-sourced string; rename affordance to `Minimize` (see §3.3). Keep `zh_TW` translation intact for Chinese users. |
| **Terminal pane > floating FABs** | Git/AI FABs sit at `right: 16, center`. On a short terminal window they clip off the top and bottom. | Anchor to bottom-right stack with 16 px gap, not vertical-center. |
| **Terminal pane > AI input** | AI input at 500 × 54 (`home_screen.dart:2038`), fixed width. On windows < 800 px it clips the terminal. | Max 480 px, shrink responsively; never exceed 60% of pane width. |

---

## 5. "Tech-feeling" guidelines — for the UI Designer

Translate 科技感 into constraints. Each is testable: "does X satisfy this rule?" answerable by eye.

### 5.1 Typography

- **Mono is for data.** Hostnames, ports, IDs, fingerprints, timestamps, sizes, counts, elapsed times, version numbers, shortcut keys. If it could appear in a log line, it's mono.
- **Sans (Inter) is for chrome.** Labels, headings, button text, body copy, helper text.
- **Caps + letter-spacing 1.4 px** is reserved for eyebrows only (`QUICK CONNECT`, `RECENT`, `AT A GLANCE`, `KEYS · 4`). Never use caps elsewhere — no caps buttons, no caps tabs, no caps section titles.
- **Weight ladder:** 400 body · 500 name/label · 600 selected/active · 700 brand + eyebrow only. Never 300 or 800. Thin weights read as marketing-site, not tool.
- **Never mix serifs.** Never italics except for legit inline emphasis (and even then, prefer code ticks for commands).
- **Size floor 10 px** in mono, 11 px in sans. Below that = illegible at 1× on a 4K monitor.

### 5.2 Density rules

- **Chrome tight.** Rail 44 px, row 34–48 px, status bar 26 px. No room for air in the shell.
- **Data tight.** List rows, table rows, tree children: 28–48 px. Never > 56 px for a repeating row.
- **Content airy.** Hero card padding 20 px, dialog padding 20–24 px. A card that holds one decision gets breathing room because the decision is the whole point.
- **Never center content in an asymmetric container.** Either stretch to edges with consistent padding, or cap width to 720 px and true-center. Half-centered = amateur.

### 5.3 Motion rules

- **Duration vocabulary:** 120 ms hover, 180 ms section/state change, 240 ms modal mount, 2 s session-active pulse. Everything else is 0.
- **Curves:** one ease — `Cubic(0.2, 0.0, 0.0, 1.0)`. No bounce, no elastic, no overshoot, no anticipation.
- **What moves:** background color, opacity, indicator-bar width, chevron rotation, AnimatedSize. That's it.
- **What doesn't move:** card positions (nothing "slides in"), terminal chrome (never animates on data arrival), icons (except chevron rotate).
- **No parallax.** Ever.
- **One active pulse** max (see §2.4 — the active-session dot). More than one pulse = chaos.

### 5.4 Data-forward patterns

- **Always surface a timestamp.** "Last connected 3m ago," "Created 2024-11-08," "Up 00:02:14." If there is a time the user could care about, show it.
- **Always surface a count.** `CONNECTIONS · 12`, `KEYS · 4`, `3 groups`, `12 results`. Numbers are anchors.
- **Mono IDs.** Fingerprint: `SHA256:abc…xyz` in mono, middle-truncated. Not a rounded badge.
- **Commands as quotes.** Any shell command shown in the UI (AI responses, Git helpers, SSH command preview) goes in a mono block with a copy button at the top-right. Treat commands as first-class content, not body text.
- **Keyboard hints everywhere.** `KeyHint(⌘K)`, `KeyHint(↵)`, `KeyHint(Esc)`. Buttons that have shortcuts show them. Rows that have shortcuts list them on hover.

### 5.5 Noise to ban

- No pill gradients. Pills are solid fills with 1 px border.
- No heavy shadows. Borders carry separation. Max shadow = `shadowSm` on elevated surfaces, never beneath cards on flat pane.
- No drop shadows on list rows or table rows. Ever.
- No mixed radii in the same component. Card radius = `radiusLg`; inside that card, inputs are `radiusMd`; inside inputs, icons are not rounded. One step down per nesting level, consistently.
- No glowy halos around buttons. Focus rings are 3 px accent at 18% opacity, not "neon."
- No emoji in chrome. Emoji in user-generated content (terminal output, AI responses) is fine.
- No background images. No noise textures. No gradient meshes. The background is `surface`. Period.

---

## 6. Terminal in-session UX

### 6.1 Anatomy of the session screen

```
┌─ Shell chrome (CommandBar 48 · Rail 44 · Sidebar 280 · StatusBar 26 ) ────────┐
│                                                                                │
│  SessionToolbar 42 px                                                          │
│  [● prod-web   root@host:22   SSH   ● up 00:02:14]   [⌘⇧P] [⌘K] [⌘D Disc]     │
│  ──────────────────────────────────────────────────────────────────────        │
│                                                                                │
│  Terminal body — black surface, `t.surfaceSunken` in light mode                │
│                                                                                │
│  [Git FAB]  ← right edge, bottom-anchored stack                                │
│  [AI FAB]                                                                      │
│  [SFTP FAB] (v1.1)                                                             │
│                                                                                │
│  (on ⌘⇧P) AI input panel — bottom, 480 × 54                                   │
│  (on Git click) Git panel — right slide-in, 180 wide                           │
└────────────────────────────────────────────────────────────────────────────────┘
```

### 6.2 Panel rules — proactive vs on-demand

| Panel | Default | Trigger to show | Auto-hide |
|-------|---------|-----------------|-----------|
| SessionToolbar | **Always visible** | — | — |
| Git panel | Hidden | Click Git FAB, or `Ctrl+G` | Click outside (ModalBarrier — already implemented) |
| AI input | Hidden | Click AI FAB, or `Ctrl+Shift+P` | `Esc` with AI input focused |
| SFTP panel | Hidden | Click file-tree icon in SessionToolbar (v1.1) | Manual close |

**Principle:** if the user hasn't asked, don't steal their terminal real estate. The one proactive panel is the toolbar, because it replaces the browser-tab "I know what I'm looking at" signal. Everything else is on-demand.

### 6.3 Keyboard shortcuts that must work inside the terminal

These have to intercept *before* the terminal eats the keystroke:

| Shortcut | Action | Notes |
|----------|--------|-------|
| `Ctrl/Cmd+K` | Open Command Palette | highest priority |
| `Ctrl/Cmd+Shift+P` | Toggle AI input | alt name for palette in some apps; here it's AI |
| `Ctrl/Cmd+D` | Disconnect session | confirm if session < 5 s old (fat-finger guard) |
| `Ctrl/Cmd+N` | New connection dialog | not new tab in v1 |
| `Ctrl/Cmd+W` | Close session (= Disconnect + return to Home) | same as `⌘D` in v1 |
| `Ctrl/Cmd+1..5` | Switch rail section (takes you out of session; doesn't kill it) | wired |
| `Ctrl/Cmd+,` | Settings | wired |
| `Ctrl/Cmd+G` | Toggle Git panel | new |
| `Ctrl/Cmd+Shift+C` (Win/Linux) or `Cmd+C` (Mac) | Copy selection | already handled in `_handleTerminalKeyEvent` |
| `Ctrl/Cmd+Shift+V` / `Cmd+V` | Paste | already handled |

### 6.4 How users learn shortcuts without a manual

- **Every affordance that has a shortcut displays it.** Tooltip for every FAB ends with the shortcut in a KeyHint. Toolbar Disconnect button shows `⌘D` right-aligned.
- **Command Palette IS the manual.** Typing `disconnect` in `⌘K` shows the disconnect command with the `⌘D` hint next to it. Typing `ai` shows AI toggle with `⌘⇧P`. First-time users can discover anything by opening `⌘K` and searching.
- **StatusBar center label rotates hints.** When idle (no active session), the center label cycles every 30 s through: `press ⌘K to search`, `press ⌘N to add a connection`, `press ⌘1..5 to switch sections`. Subtle, mono, `textTertiary`. Two-minute onboarding with zero modal.
- **No onboarding modal. No tour. No coachmarks.** Nothing the user has to dismiss on first run except ambient hints they absorb by looking.

---

## 7. SSH keys management journey

### 7.1 The two implementations question

- **Live:** `home_screen.dart:1122` `_buildSSHKeyPage()` — reached via rail item 1. Reads from `DbService().getSSHKeys()`, uses local dialogs for create/edit.
- **Dead:** `lib/screens/ssh_keys_screen.dart` — separate `SSHKeysScreen`, uses `SyncService`, merges remote + local. Not routed from the shell.

**Recommendation:** delete `lib/screens/ssh_keys_screen.dart` as a screen. If the remote-sync behavior in it is useful (it merges `SharedPreferences` with a remote API), **port that merge logic into `DbService.getSSHKeys()`** so the live page gets sync for free. The live page stays as the only entry point.

The alternative (keep `SSHKeysScreen` as a dialog / modal from the live page) is worse — it doubles the code paths and confuses future maintenance.

### 7.2 The flow

```
Keys page (rail item 1)
├── Empty state: CTA "Generate key", hints "Supports RSA · Ed25519 · ECDSA"
├── Populated: list of key rows, top-right primary "Generate key" button
│
├── [Generate key] click → dialog
│     ├── Tab: Generate
│     │     ├── Name (required)
│     │     ├── Type: Ed25519 (default) / RSA-4096 / ECDSA-P256  (Segmented)
│     │     ├── Passphrase (optional)
│     │     └── [Generate]
│     ├── Tab: Import
│     │     ├── Name
│     │     ├── Paste area (mono, monospaced, wraps)
│     │     ├── OR [Select file…] button → file_picker
│     │     └── [Import]
│     └── [Cancel]
│
├── Row right-click →
│     ├── Copy public key      ⌘C
│     ├── Set as default
│     ├── Rename
│     ├── Export (public)      (private disabled — never exportable)
│     ├── ──
│     └── Delete               Del
│
├── Default indicator: ★ glyph flush-left of key name. Exactly one key is default at a time.
└── Click row → edit dialog (rename, passphrase change, toggle default)
```

### 7.3 Where each action lives

- **Sub-page actions:** list, view, delete (with confirm), set-default.
- **Dialog actions:** generate, import, rename, change passphrase.
- **Palette actions:** `⌘K > "generate key"`, `⌘K > "copy public key of id_ed25519"`.
- **Row hover actions:** copy-public-key button (inline, right side, icon-only, appears on hover).

### 7.4 Flatten the row visual (ties to §4 clarity audit)

Current row: `AppCard` + 32 × 32 tile with accent-tinted bg + key icon. Drop the tile. Use `ConnListRow` anatomy directly:

```
★ id_ed25519       SHA256:abc1234…xyz  [ED25519]  [COPY] [⋯]
  imported · 2d                        pill       hover   hover
```

Matches the connections list. Muscle memory wins.

---

## 8. Empty states

Every screen. Empty is never blank. Every empty state has exactly one primary CTA and 2–3 hint lines.

| Screen | Empty trigger | Shape | Primary CTA | Hints |
|--------|---------------|-------|-------------|-------|
| **Home (Connections)** | 0 connections | QuickConnectHero stays; Recent strip hidden; At-a-glance replaced by `GETTING STARTED` card with 3 mono steps | `Connect` (in hero) or `Save first connection` | "Paste a host above and press ↵" · "⌘N to save" · "Import from .ssh/config (v1.1)" |
| **ListSidebar tree** | 0 connections | Single 48 px row: `No hosts yet — ⌘N to add` in dim mono, centered, tappable (opens add dialog) | tapping the row | — |
| **ListSidebar tree** | Filter has 0 matches | Single 36 px row: `No matches for "foo"` in dim sans, `[× clear]` button | Clear filter | — |
| **Keys** | 0 keys | `AppEmptyState` with vpn_key icon, title "No SSH keys yet," message about password-less auth | `Generate key` | "Supports RSA · Ed25519 · ECDSA" · "Stored encrypted at rest" · "Import from disk" |
| **AI settings** | No API key configured | Card with disabled state: "AI is off. Add a provider key to enable the AI panel." | `Add provider key` | "OpenAI-compatible endpoints supported" · "Keys stored encrypted locally" |
| **GitHub** | 0 credentials | `AppEmptyState` with code icon, "Connect a GitHub account to clone and push from any session." | `Add credentials` | "Personal access token required" · "Scopes: repo, workflow" |
| **Theme** | N/A (always populated) | — | — | — |
| **App settings** | N/A (always populated) | — | — | — |
| **Session list** (v1.1, for session tabs) | 0 active | No tab strip rendered (collapsed 0 px) | — | — |
| **Command palette** | Typed query, 0 matches | Single row `No matches — try shorter query` in dim mono, plus `Create new connection "$query"` suggestion if query looks like a host | `Create new connection` | — |

**Common rules for empty states:**
- Icon is muted (textTertiary), not accent. Emptiness is not an emergency.
- Title is short declarative (e.g. "No SSH keys yet"), not apologetic ("You don't have any keys").
- Message is 1–2 sentences explaining why the user might want to bootstrap.
- Primary CTA label is the verb ("Generate key," not "Get started").
- 2–3 hints in a muted dot-separated row.
- No illustrations. No spot art. A developer tool earning trust doesn't need mascots.

---

## 9. Proposed new primitives (behavioural)

Each in one paragraph. No Dart.

### 9.1 `ConnectingPane`

The pre-connect skeleton from §1.3. Props: the target connection map, a stream/callback of `SshEvent` ticks from dartssh2 (`resolving`, `socket`, `handshake`, `auth`, `shell`). Renders a stepped list with dots, mono timestamps per completed step, and a Cancel button. Auto-skipped when the connection completes in < 300 ms. Lives in MainPane; the same height as the terminal it's about to become, so the transition is a crossfade, not a resize.

### 9.2 `SessionToolbar`

Replaces the current 42 px bar in `_buildTerminalPage`. Left: a status cluster (dot + name + mono user@host:port + type pill + uptime mono). Right: icon-only buttons for `⌘⇧P AI`, `⌘K palette`, `⌘D Disconnect`, with an optional `Minimize` button. Flat — `t.surfaceSunken` background, 1 px bottom border, no shadow. Respects a `compact` prop that hides the uptime on narrow panes.

### 9.3 `AmbientHintStrip`

The rotating hints shown in the StatusBar center label when no session is active (§6.4). Cycles through a fixed list of `(mono-rendered keyboard hint, label)` pairs every 30 s, fades 120 ms between. Pauses on hover. The onboarding that isn't onboarding.

### 9.4 `ConflictModal`

Three-choice modal used in §1.5 and other "two things want to happen" cases. Standard anatomy: heading stating the conflict, three buttons vertically stacked (primary, secondary, cancel), and each button can be disabled with a tooltip explaining why. Generic enough to be reused for host-key-change, duplicate-save, etc.

### 9.5 `TimeAgo`

Pure-text primitive. Given a `DateTime`, renders a mono string in the formats `3 s`, `42 s`, `5 m`, `1 h`, `2 h`, `1 d`, `3 d`, `2 w`, `3 mo`. No "ago." Updates on a 30 s tick when mounted. Used in the recent strip, the session toolbar (uptime), the key list ("imported 2d"), and the status bar if we ever want.

---

## 10. String strategy

Default language: English (this is a tool for devs, and devs read English docs). The user's own messages to us were in Chinese but the app's chrome being Chinese is not what they asked for.

**Keep Chinese** (per the user's audience):
- `返回` (Back) — when language preference is `zh_TW`; the shell already has `_language` pref (`home_screen.dart:65`). Wire chrome strings through i18n and let the user decide.
- `PERSONAL` pill stays English universally — it's a brand mark.

**Flag for discussion:**
- The add/edit connection dialog at `home_screen.dart:888+` has Chinese strings `取消`, `儲存連線` — these should be i18n-sourced too. Flagged for the frontend agent.

---

## 11. Non-goals (v1)

These are explicit omissions so nobody builds them hoping they'll ship:

- Multi-session tab strip (v1.1 — §3.1)
- Drag-to-reorder list rows (§2.3)
- Multi-select list (§2.5)
- `Open in new window` (§1.5)
- Import from `.ssh/config` (§4 onboarding hint is disabled)
- Private-key export (never ships — it's a security posture)
- Real network-ping status dots; v1 uses "last attempt" heuristic (spec §13)
- SFTP dual-pane inside the session (v1.1)

---

## 12. Success metrics

A build ships to personal use when:

- Clicking a saved host produces visible progress feedback in < 100 ms (row selection + skeleton pane-swap), and a connected prompt in < 2 s on LAN.
- Every button with a keyboard shortcut advertises the shortcut (tooltip or KeyHint inline).
- Empty states exist on every screen; none are blank.
- `Ctrl+K`, `Ctrl+N`, `Ctrl+D`, `Ctrl+1..5`, `Ctrl+,` all work from anywhere including inside an active terminal, without colliding with terminal keystrokes.
- The SSH keys page matches the Connections list visual rhythm (row-based, not card-with-tile).
- No raw hex color constants in any sub-page (`Color(0xFF1C3A2A)` etc. all gone).
- No Chinese strings remain in the default English chrome; all i18n-sourced.
- No overflow errors in the layout inspector at 1280 × 720, 1440 × 900, 1920 × 1080.

---

**UX Researcher:** Sessioned 2026-04-22.
**Paired with:** `UI_REDESIGN_SPEC.md` (structural) — this doc is the behavioural companion.
**Next deliverables by other agents:**
- UI Designer: §5 tech-feeling guidelines + §4 clarity fixes → revised color/type spec.
- Frontend: §1.3 ConnectingPane wiring + §3.3 Minimize vs Disconnect split + §6.3 keyboard interception list.
