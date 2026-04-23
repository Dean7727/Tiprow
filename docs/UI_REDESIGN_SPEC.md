# Tiprow Personal — Home Shell Redesign Spec

**Audience:** Flutter engineer implementing the Home shell. Assumes no prior familiarity with the current screen.
**Scope:** Replace the title bar, icon-only left rail, and connection list in `lib/screens/home_screen.dart`. Sub-pages (SSH Keys, AI, GitHub, Theme, Settings) are reached through nav and keep their current content.
**Non-scope:** Do not rewrite terminal rendering, connection dialogs, or sub-page bodies.
**Design direction:** Developer-minimalist. Warp + Fig + Linear + Termius. Dark-first, mono for data, high density, hairline borders, sparingly-used accent. Not Material, not Fluent, not Tailwind dashboard.

All token names below (`t.surface`, `t.accent`, etc.) refer to `AppTheme` in `lib/config/theme.dart`. All primitives mentioned (`AppButton`, `AppTextField`, `KeyHint`, etc.) live in `lib/widgets/ui/app_ui.dart`.

---

## 0. Overview

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ CommandBar                                                         48 px     │
│ [>_ tiprow PERSONAL]   [ 🔍 Search connections, run commands…   ⌘K ]  [☀][─][□][✕] │
├────┬────────────────────────────────┬─────────────────────────────────────────┤
│ R  │ ListSidebar                    │ MainPane                                │
│ a  │ ┌──────────────────────────┐   │                                         │
│ i  │ │ CONNECTIONS · 12    [+ N]│   │   ── Quick connect ──                   │
│ l  │ │ [🔍 Filter hosts…       ]│   │   ┌─────────────────────────────────┐   │
│ 44 │ ├──────────────────────────┤   │   │ [SSH] VNC  RDP                  │   │
│ px │ │ ▾ Recent                 │   │   │ user@host.example.com:22   ↵    │   │
│    │ │   ● prod-web   104.5…:22 │   │   │ ☐ Advanced                      │   │
│    │ │   ● db-bastion 10.2.…:22 │   │   │          [  Connect  ↵ ]        │   │
│    │ ├──────────────────────────┤   │   └─────────────────────────────────┘   │
│    │ │ ▾ All                    │   │                                         │
│    │ │   ● staging                │   │   RECENT                                │
│    │ │   ○ lab-vnc              │   │   ┌────────┐ ┌────────┐ ┌────────┐     │
│    │ │   ○ office-rdp           │   │   │prod-web│ │bastion │ │staging │ …   │
│    │ ├──────────────────────────┤   │   └────────┘ └────────┘ └────────┘     │
│    │ │ ▾ homelab                │   │                                         │
│    │ │   ● pi-4                 │   │   AT A GLANCE                           │
│    │ │   ● nas                  │   │   [ 12 hosts ] [ 0 active ] [ 4 keys ]  │
│    │ └──────────────────────────┘   │                                         │
│    │ ── dean@tiprow ────── ● in sync│                                         │
├────┴────────────────────────────────┴─────────────────────────────────────────┤
│ StatusBar   ● 12 hosts · 0 active · 4 keys    connections · 3 groups    v1.0 │
└──────────────────────────────────────────────────────────────────────────────┘
```

Shell is a 5-region grid:

1. **CommandBar** — top, 48 px, spans full width, draggable
2. **Rail** — left edge, 44 px, spans full height under the bar
3. **ListSidebar** — adjacent to rail, 280 px, fluid-content
4. **MainPane** — fills remaining width
5. **StatusBar** — bottom, 26 px, spans full width

Column structure under the CommandBar is a `Row`:
`Rail (44) | 1 px divider | ListSidebar (280) | 1 px divider | MainPane (expand)`.

No visible window shadow inside the app. Borders carry all separation.

---

## 1. Token / Palette Notes

The existing token set in `AppTheme` is sufficient. Two additions are recommended — add them to `theme.dart` if you adopt the full spec:

| New token | Value (dark) | Value (light) | Purpose |
|-----------|--------------|---------------|---------|
| `sidebarBackground` | `#0F1117` (1 step below `background`) | `#F3F4F6` | Chrome background for Rail + ListSidebar. Today both reuse `background`, which makes the seam with MainPane too subtle. Pushing chrome darker gives MainPane lift. |
| `rowHover` | `rgba(139,111,255,0.08)` | `rgba(91,70,217,0.06)` | Ambient hover tint for list rows. Softer than `accentSubtle`, which is reserved for selection. |

If you skip the additions, the fallback is:
- Rail + ListSidebar background: `t.background`
- MainPane background: `t.surface` (one step lighter — already true today)
- Row hover: `Color.alphaBlend(t.textPrimary.withOpacity(0.04), t.background)`

Keep accent (`#8B6FFF` dark / `#5B46D9` light) strictly for:
- Primary buttons (Connect, Create, Save)
- Selection indicator bars (2 px left rule)
- Focus ring on inputs
- Brand mark `>_`
- PERSONAL pill

All other chrome — borders, icons, dividers, chips — is neutral gray. Status dots are the only other non-gray color, and only when they carry real meaning (success / warning / danger / info).

---

## 2. CommandBar (top, 48 px)

### Anatomy

```
┌─ 14 ─┬─ brand ─┬─ 10 ─┬─ wordmark ─┬─ 6 ─┬─ PERSONAL ─┬── flex ──┬─ search ─┬── flex ──┬─ theme ─┬─ WinCtrls ─┐
│      │  22×22  │      │ "tiprow"   │     │   pill     │          │  480px   │          │         │  132 px    │
```

- **Height:** 48 px (up from 40). Matches main row grid: 48 px bar + 26 px status bar = 74 px chrome, leaves 1706 px of canvas on a 1080p window.
- **Background:** `t.background`
- **Bottom border:** 1 px `t.border`
- **Behavior:** Entire bar is draggable (`windowManager.startDragging()` on `onPanStart`), double-click toggles maximize. Draggable region must exclude the search input and all buttons — wrap those in `AbsorbPointer(absorbing: false)` or hit-test guards so click events reach them.

### Brand cluster (left, 146 px)

Unchanged from today, lift from lines 149–168 of the current `_buildTitleBar`:

- 22 × 22 rounded square, background `t.surfaceElevated`, 1 px border `t.border`, radius `radiusSm`
- Contains `>_` in JetBrains Mono 10 px, weight 700, color `t.accent`
- 8 px gap
- Wordmark "tiprow" — `t.display(size: 13, weight: w700)`, color `t.textPrimary`
- 6 px gap
- `StatusPill(label: 'PERSONAL', kind: StatusKind.accent)`

### Search / command input (center)

This is the defining new element. The old design had a theme chip here; the user's complaint "basically nothing visible" is partially because nothing drew the eye. This does.

- **Width:** clamp(360, 48% of bar width, 560)
- **Height:** 32 px
- **Background:** `t.surface` (one step lighter than the bar)
- **Border:** 1 px `t.border`; on hover → `t.borderStrong`; on focus → 1.4 px `t.accent` + 3 px accent 10% glow ring
- **Radius:** `radiusMd` (7 px)
- **Padding:** 10 px left, 8 px right
- **Content (left to right):**
  - `Icons.search_rounded` at 14 px, color `t.textTertiary`
  - 8 px gap
  - Placeholder: "Search connections, run commands…" — `t.body(size: 13, color: t.textTertiary)`
  - Spacer
  - `KeyHint(keys: '⌘K')` (Windows shows `Ctrl+K` — detect with `Platform.isMacOS`)
- **Interaction:**
  - Click or keyboard shortcut (`Ctrl/Cmd+K`) opens a `CommandPalette` modal (see §9 — out of scope for first pass, but reserve the hook)
  - The field is **not** an in-place text input. It's a button that mimics an input. Use a `MouseRegion(cursor: click)` + `GestureDetector`, not a `TextField`. This prevents accidental focus-trapping inside a draggable region.

### Trailing cluster (right)

- Theme toggle — same `_TitleChip` widget already in use, showing Dark/Light icon + label, but trimmed to icon-only at this size (28 × 28, ghost button feel)
- Window controls — minimize / maximize / close, 44 × 48 each, using the existing `_WinBtn` from `app_ui.dart` (`AppWindowTitleBar`). Close shows `t.danger` background on hover.

### Keyboard shortcuts emitted from this region

| Shortcut | Action |
|----------|--------|
| `Ctrl/Cmd+K` | Open command palette |
| `Ctrl/Cmd+,` | Jump to Settings (nav index 5) |
| `Ctrl/Cmd+N` | New connection dialog (focus ListSidebar first) |
| `Ctrl/Cmd+1..6` | Switch rail section |

---

## 3. Rail (44 px, left edge)

Collapses the sidebar's purpose down to "pick a section." Names live in the ListSidebar header. This is not new — it's just narrower and cleaner.

### Dimensions

- **Width:** 44 px (down from 60)
- **Height:** fills remaining vertical space
- **Background:** `sidebarBackground` (or `t.background` fallback)
- **Right border:** 1 px `t.border`
- **Top padding:** 8 px
- **Bottom padding:** 8 px

### Items (top group)

Five section icons, each 44 × 36 (the tile), icon centered 18 × 18:

| # | Icon | Label (tooltip) | Asset name (existing) |
|---|------|-----------------|----------------------|
| 0 | `Icons.dns_outlined` | Connections | `menu` |
| 1 | `Icons.vpn_key_outlined` | Keys | `sshkey` |
| 2 | `Icons.auto_awesome_outlined` | AI | `ai` |
| 3 | `Icons.code` | Git | `github` |
| 4 | `Icons.palette_outlined` | Theme | `paint` |

Keep using the custom PNG asset loader (`_iconImage` in current code) so brand icons stay consistent. Fallback is the Material icon listed above.

### Settings item (bottom group)

Pinned to the bottom with a `Spacer()` above:

| # | Icon | Label | Asset |
|---|------|-------|-------|
| 5 | `Icons.settings_outlined` | Settings | `settings` |

Add a 1 px top divider (`t.borderSubtle`) with 8 px horizontal inset above it, to separate app nav from chrome settings.

### States

| State | Tile background | Left indicator | Icon color |
|-------|-----------------|----------------|------------|
| Default | transparent | none | `t.textSecondary` |
| Hover | `rowHover` | none | `t.textPrimary` |
| Active | `t.accentSubtle` | 2 px `t.accent`, flush-left, 20 px tall, centered vertically | `t.accent` |
| Active + hover | `t.accentSubtle` (unchanged) | same | `t.accent` |

The indicator bar should animate in when switching sections: slide from 0 → 2 px width and fade opacity 0 → 1 in `motionBase` (180 ms) using `motionEase`. Selection transition is slide, not pop.

### Tooltip

Every tile has a tooltip via `Tooltip(message: label)`, 500 ms delay, shown at 12 px to the right of the tile.

### Keyboard

- `Ctrl/Cmd+1` → Connections
- `Ctrl/Cmd+2` → Keys
- `Ctrl/Cmd+3` → AI
- `Ctrl/Cmd+4` → Git
- `Ctrl/Cmd+5` → Theme
- `Ctrl/Cmd+,` → Settings

---

## 4. ListSidebar (280 px, second column)

This is where the density comes in. When "Connections" is the active section, this column shows the full grouped host tree, searchable. When any other section is active, it shows that section's list (keys, credentials, prompts, etc.) — same shell, different rows. First implementation covers Connections.

### Frame

- **Width:** 280 px fixed (no resize in v1; can add drag handle later)
- **Background:** `sidebarBackground` (or `t.background` fallback)
- **Right border:** 1 px `t.border`
- **Internal layout:** `Column` with three fixed regions (header, filter, user chip) sandwiching a scrollable tree

### 4.1 SidebarHeader (36 px)

- **Padding:** 12 px left, 8 px right, 0 vertical (the 36 px height is the tight target)
- **Row contents:**
  - Eyebrow: `"CONNECTIONS · $count"` in `t.eyebrow()` (mono 10 px, weight 600, letter-spacing 1.4). Count updates with `conns.length`. Use `textTertiary` color.
  - `Spacer()`
  - Tiny "add" button: 24 × 24 tile, ghost style, `Icons.add_rounded` 14 px, on hover `t.surfaceElevated` background. Tooltip "New connection (⌘N)".
- Do **not** include a big "New" button here; the prominent CTA lives in MainPane's QuickConnectHero. This keeps the sidebar chrome quiet.

### 4.2 FilterInput (44 px total incl. padding)

- `AppTextField` customized:
  - `prefixIcon: Icons.search_rounded`
  - `hint: "Filter hosts…"`
  - `mono: false` (Inter — this is chrome, not data)
  - No label
  - Height override: 28 px (tighter than default 34 — override `isDense: true` + reduce `contentPadding` vertical to 6)
- **Margin:** 8 px horizontal, 6 px top, 8 px bottom
- **Live filter:** match against `name` and `host` (case-insensitive). Groups with zero matches collapse automatically when filter is active; show "No matches" in a muted 12 px row if nothing hits.
- **Escape** clears the filter; **Down arrow** moves focus into the first visible row.

### 4.3 Tree (scroll region)

Scrollable `ListView` of `TreeSection` blocks. Scrollbar hidden (consistent with rest of app), use `Scrollbar(thumbVisibility: false)` with thin 2 px thumb appearing on hover.

#### TreeSection header (28 px)

- **Padding:** 12 px left, 10 px right
- Row:
  - `Icons.expand_more_rounded` at 14 px, color `t.textTertiary`, rotates 0° when expanded / -90° when collapsed (120 ms)
  - 4 px gap
  - Group name — `t.label(size: 11, weight: w600, color: t.textSecondary)`, all caps is **not** needed here (eyebrow is for section; this is a group)
  - Spacer
  - Count — `t.mono(size: 10.5, color: t.textTertiary)`
- Hover: background `rowHover`, group name → `t.textPrimary`
- Click: toggles expanded, persist per-group expansion to settings (`group_expanded_$id` boolean)

#### Default groups (always present)

| Order | Name | Content | Source |
|-------|------|---------|--------|
| 1 | Recent | Up to 5 most recently opened (by `updated_at` desc). Hidden when empty. | Derived |
| 2 | All | Everything not assigned to a group (`group_id IS NULL`) | `getConnections(groupId: null)` filtered |
| 3+ | Per group | From `connection_groups`, sorted by `sort_order` | `getGroups()` |

If the user has only zero or one group, skip the "All" wrapper and flatten — fewer than 2 groups shouldn't introduce collapsible chrome. Always show "Recent" when it has ≥ 1 entry.

### 4.4 ConnListRow (34 px) — detailed component spec

Replaces the 200 × 140 card (lines 348–499 in today's `home_screen.dart`). This is the **central visual change** and the component the user will look at most.

**Dimensions:**

- **Height:** 34 px
- **Padding:** 8 px left (+ 16 px left when nested in a group — hang-indent 16 px to visualize hierarchy), 10 px right
- **Internal layout:** Horizontal row with five slots

```
┌──┬──┬──────────────┬──────────────────┬────┬───┐
│• │🖥│ prod-web     │ 104.5.12.8:22    │SSH │ › │  ← on hover only: chip + chevron
└──┴──┴──────────────┴──────────────────┴────┴───┘
 6  14   flex                flex        26   12
```

**Slot 1 — Status dot (6 × 6, centered):**

- `t.success` (bright green) = last connect attempt within 24 h & successful
- `t.textTertiary` (dim gray) = never connected / unknown
- `t.warning` (amber) = last attempt failed
- Optional ring: if a session is currently active for this connection, wrap the dot in a 10 px ring of 30%-opacity matching color — visually pulses at 2 s `ease-in-out`.
- 8 px right margin

**Slot 2 — Type glyph (14 × 14):**

- SSH → `Icons.terminal_outlined`, color `t.textSecondary`
- VNC → `Icons.desktop_windows_outlined`, color `t.textSecondary`
- RDP → `Icons.computer_outlined`, color `t.textSecondary`
- Type color (today: success/info/warning for ssh/vnc/rdp) moves to the chip in slot 5; the glyph itself stays neutral. This is what separates "designery" from "developer tool" — glyph indicates type, chip carries type color.
- 8 px right margin

**Slot 3 — Name (flex, truncate):**

- `t.body(size: 13, weight: w500, color: t.textPrimary)`
- `overflow: TextOverflow.ellipsis`, `maxLines: 1`
- Takes roughly 40 % of available flex

**Slot 4 — Host:port (flex, truncate):**

- `t.mono(size: 11.5, color: t.textSecondary)` — mono is load-bearing here; host strings are data
- Format: `host:port` (omit port if default — 22 for SSH, 5900 for VNC, 3389 for RDP)
- Show username as a dim prefix if present: `user@host:port`, username in `t.textTertiary`
- Takes remaining flex

**Slot 5 — Type chip (hover-only, 26 px wide):**

- `StatusPill(label: 'SSH' | 'VNC' | 'RDP', kind: success | info | warning)` but compact variant: height 18 px, font 9.5 mono weight 700
- Opacity 0 → 1 over 120 ms on row hover

**Slot 6 — Chevron (12 × 12, hover-only):**

- `Icons.chevron_right_rounded`, color `t.textTertiary`
- Opacity 0 → 1 over 120 ms on row hover

**Row states:**

| State | Background | Left indicator | Name color | Chip/chevron |
|-------|-----------|----------------|------------|--------------|
| Default | transparent | none | `t.textPrimary` | hidden |
| Hover | `rowHover` | none | `t.textPrimary` | fade in |
| Selected (active in MainPane) | `t.accentSubtle` | 2 px `t.accent` flush left, 20 px tall | `t.textPrimary` | shown, chip in accent |
| Selected + hover | `t.accentSubtle` slightly boosted | same | `t.textPrimary` | shown |
| Connecting | `rowHover` | 2 px `t.warning` | `t.textPrimary` | chip reads "…" with breathing opacity |

**Right-click context menu:**

- Connect in new tab (reserved — no-op v1)
- Edit… → opens existing `_showAddConnectionDialog(context, db, refresh, existing: c)`
- Duplicate
- Move to group ▸
- Copy host (`user@host:port` to clipboard)
- ───
- Delete (danger)

**Keyboard:**

- `Enter` on focused row → connect (same as click)
- `E` → edit dialog
- `Del` → delete with confirm

### 4.5 User chip (bottom pinned, 44 px)

```
┌──────────────────────────────────────────────┐
│ [●] dean@example.com             ● in sync   │
└──────────────────────────────────────────────┘
```

- **Padding:** 10 px all sides, top border 1 px `t.borderSubtle`
- **Background:** transparent (matches sidebar chrome)
- **Row:**
  - 22 × 22 circle avatar: solid `t.accent` bg, white initial (first char of email). If the user has a custom avatar pref, use it; fall back to initial.
  - 8 px gap
  - Email — `t.body(size: 11.5, color: t.textSecondary)`, truncate with ellipsis (keep TLD visible if possible — middle-truncate)
  - `Spacer()`
  - `StatusPill(label: 'SYNC', kind: success)` when DB is healthy; `kind: danger` when offline. Compact variant as in row chip.
- **Click:** opens a small popover with account email, "Sign out", "Open settings".

---

## 5. MainPane (fills remaining width)

Two content modes:

- **A. Empty / Home view** (`_activeConnection == null`): QuickConnectHero + Recent strip + At-a-glance. This is what replaces today's `AppEmptyState`-in-the-void.
- **B. Session view** (`_activeConnection != null`): existing `_buildTerminalPage()` unchanged. Tab strip (out of scope) noted for future.

### Frame

- **Background:** `t.surface` (one step lighter than sidebar chrome — this layering is the main trick)
- **Left border:** already provided by ListSidebar's right border
- **Padding:** 32 px horizontal, 28 px top, 28 px bottom — generous but not vast
- **Max content width:** 720 px, centered horizontally when pane > 880 px

### 5.1 QuickConnectHero (top, ~260 px)

The single most visible card on first launch. Structure top to bottom:

```
╭─ eyebrow ─────────────────────────────────────────────╮
│ QUICK CONNECT                                         │
│                                                       │
│ ┌──────────┬──────────┬──────────┐                    │
│ │   SSH    │   VNC    │   RDP    │   (Segmented)      │
│ └──────────┴──────────┴──────────┘                    │
│                                                       │
│ ┌─────────────────────────────────────────┬────────┐  │
│ │ user@host.example.com:22                │   ↵    │  │
│ └─────────────────────────────────────────┴────────┘  │
│  ‹ paste user@host:port or just host — we'll parse › │
│                                                       │
│ ▸ Advanced                                            │
│                                                       │
│ [ Connect  ↵ ]   [ Save as connection ]               │
╰───────────────────────────────────────────────────────╯
```

- **Container:** `AppCard(elevated: true)`, padding 20 px
  - Background `t.surfaceElevated`
  - Border 1 px `t.border`
  - Radius `radiusLg` (10 px)
  - `shadowSm` for barely-there lift

- **Eyebrow row:**
  - `"QUICK CONNECT"` in `t.eyebrow()`, color `t.textTertiary`
  - Right side, small ghost button `Icons.history`, tooltip "Last: prod-web · 3m ago" — clicking fills the input with the last connection.

- **Segmented protocol picker:** see §9.1 `Segmented` primitive. Three options `SSH` / `VNC` / `RDP`. Default SSH. Width 240 px, height 30 px.

- **HostInput (see §9.2):** `AppTextField` extended. Mono, size 15 px (larger than default — this field is the hero). Height 42 px. Placeholder changes by protocol:
  - SSH: `user@host.example.com:22`
  - VNC: `host.example.com:5900`
  - RDP: `DOMAIN\user@server.lab.local:3389`
- **Suffix:** `KeyHint(keys: '↵')` inside the field on the right, 8 px from edge. Tooltip "Connect".
- **Helper text (below, 11 px `t.textTertiary`):** smart parser echo. As the user types, live-display the parsed `user / host / port` below in a tiny row of chips. Example while typing `root@1.2.3.4:2222`: three chips "user: root", "host: 1.2.3.4", "port: 2222". This is an expensive-looking touch that communicates the app is intelligent.

- **Advanced toggle:** a tiny chevron row, `"▸ Advanced"` → expands (AnimatedSize, 180 ms) to reveal an auth picker:
  - Segmented: `Password` / `Key` / `Agent`
  - When Key: dropdown showing SSH keys from `getSSHKeys()` + "Use default"
  - When Password: show a password field (type obscured, mono, height 34)
  - When Agent: small explainer "uses local ssh-agent"

- **Action row (16 px above card bottom):**
  - `AppButton.primary(label: 'Connect', shortcut: '↵', size: md, icon: Icons.arrow_forward_rounded)` — expands 50 % width
  - `AppButton(label: 'Save as connection', variant: secondary)` — only enabled when input parses cleanly. On click, opens the existing `_showAddConnectionDialog` with fields prefilled from the parsed values.

**States:**

- **Input invalid:** red border + helper text becomes `t.danger`: "Couldn't parse — expected `user@host:port`".
- **Input valid:** Connect button becomes enabled, primary color.
- **Connecting:** button shows `loading: true`, input becomes read-only, a thin 2 px indeterminate progress bar appears at the bottom of the card.

### 5.2 Recent strip

16 px below the hero.

```
RECENT
┌────────────────┐ ┌────────────────┐ ┌────────────────┐ ┌────────────────┐
│ ● prod-web     │ │ ● bastion      │ │ ● staging      │ │ ○ office-rdp   │
│   104.5.12.8…  │ │   10.0.0.12    │ │   staging.lab… │ │   office.lab…  │
│   SSH · 3 m    │ │   SSH · 18 m   │ │   SSH · 2 h    │ │   RDP · 1 d    │
└────────────────┘ └────────────────┘ └────────────────┘ └────────────────┘
```

- **Header:** `"RECENT"` eyebrow, right side "View all →" text button (jumps focus to ListSidebar)
- **Row:** horizontal, 12 px gap between cards, `SingleChildScrollView(scrollDirection: Axis.horizontal)` with fade mask on right edge if overflowing
- **Card dimensions:** 180 × 84
- **Card background:** `t.surface` (not elevated — lower rank than hero)
- **Card border:** 1 px `t.border`, radius `radiusMd`, padding 12 px
- **Card content:**
  - Row 1: status dot (6 px) + name (`t.body(size: 13, weight: w500)`) — truncate
  - Row 2: host (`t.mono(size: 11, color: t.textSecondary)`) — truncate
  - Row 3: type badge (compact StatusPill) + ` · ` + time-ago (`t.caption()`). Time-ago format: `3 m`, `18 m`, `2 h`, `1 d`, `3 d` — concise, mono caption feel.
- **Hover:** border → `t.borderStrong`, translate y-1 px over 120 ms, a subtle `t.accentSubtle` glow inside via 2 px inner shadow
- **Click:** sets `_activeConnection = c` — same handler as the list row

Source: 5 most recent connections by `updated_at` or, as a proxy, `created_at` desc. Hide the strip entirely (including header) when zero connections exist.

### 5.3 At-a-glance stats strip

16 px below Recent.

```
AT A GLANCE
┌──────────────┐ ┌──────────────┐ ┌──────────────┐
│ 12           │ │ 0            │ │ 4            │
│ total hosts  │ │ active now   │ │ SSH keys     │
└──────────────┘ └──────────────┘ └──────────────┘
```

- Three equal cards, `Expanded` inside a `Row` with 12 px gaps
- Dimensions: height 72 px, 16 px padding
- Card background `t.surface`, border 1 px `t.border`, radius `radiusMd`
- Content:
  - Big number: `t.display(size: 22, weight: w600, color: t.textPrimary)` — no "kloc" affectation, just the digit
  - Label beneath: `t.caption()`, `t.textTertiary`
- **Not interactive** — these are informational. Resist the urge to add icons.

### 5.4 Empty-data Home view (zero connections)

When `conns.isEmpty` today, the user sees an `AppEmptyState` floating in void. New behavior:

- **QuickConnectHero is still shown.** Empty state is *not* a full-pane replacement; the hero IS the empty state.
- **Recent strip hidden**, At-a-glance replaced by a single onboarding card:

```
GETTING STARTED
 1. Paste a host above and press ↵ to connect once.
 2. Or press ⌘N to save your first connection.
 3. Import from .ssh/config                  →
```

- Onboarding card background `t.surfaceSunken` (darker, reads as a terminal tip), hairline border, 16 px padding
- Numbered steps in mono 11 px
- The third row is a ghost button that triggers an import flow (reserved — no-op v1; disable and gray).

### 5.5 Session view (`_activeConnection != null`)

Call the existing `_buildTerminalPage()` with no visual changes in this pass. Future enhancement: a 36 px tab strip above the terminal, where each open session is a tab `[●] prod-web  ✕`, with a final `[+]`. Reserve this slot by wrapping the terminal body in a `Column` now; leave the tab row area at 0 px but ready to extend.

---

## 6. StatusBar (bottom, 26 px)

Always present, always quiet. Confirms the app is alive and gives ambient context.

```
┌─────────────────────────────────────────────────────────────────────────────┐
│ ● 12 hosts · 0 active · 4 keys   |   connections · 3 groups   |  v1.0.0 ↑  │
└─────────────────────────────────────────────────────────────────────────────┘
```

- **Height:** 26 px
- **Background:** `t.background` (darker than surface — reinforces chrome layer)
- **Top border:** 1 px `t.border`
- **Padding:** 12 px left, 12 px right
- **Font:** everything `t.mono(size: 10.5, color: t.textTertiary)` unless noted

### Layout (three regions, Row with three Expanded)

**Left region (fixed left, no expand):**

- 6 px status dot — `t.success` when DB is responsive, `t.warning` if last DB op took > 500 ms, `t.danger` if DB is unreachable
- 6 px gap
- `"$N hosts"` · `"$A active"` · `"$K keys"` — three mono chunks separated by ` · ` in `t.textTertiary`
- When `A > 0`, tint the number green: `"0 active"` all dim, but `"3 active"` has the `3` in `t.success`

**Center region (expanded, centered text):**

- Describes the current nav context: `"connections · 3 groups"` on Connections, `"keys · 4 stored"` on Keys, etc. Maps 1:1 to the rail item.

**Right region (fixed right):**

- `"v1.0.0"` version from `pubspec.yaml` (read via `package_info_plus` if not already wired; otherwise a compile-time constant)
- 6 px gap
- Update arrow `↑` shown only when an update is available (reserved — hide for v1)
- 8 px gap
- Ghost micro theme toggle, 20 × 20, `Icons.dark_mode_outlined` / `Icons.light_mode_outlined` at 12 px. Tooltip "Toggle theme".

### Click targets

Entire status bar is **not** draggable (window dragging lives in the CommandBar). Hovering any `·`-separated chunk shows a tooltip with the full description. Clicking "N hosts" focuses the ListSidebar search. Clicking "A active" (when > 0) jumps to the first active session.

---

## 7. Animation / Motion

All motion honors `AppTheme.motionEase` (`Cubic(0.2, 0.0, 0.0, 1.0)`).

| Element | Property | Duration | Notes |
|---------|----------|----------|-------|
| Rail tile hover | background | `motionFast` 120 ms | crossfade |
| Rail active indicator | width + opacity | `motionBase` 180 ms | slide in |
| List row hover | background, chip/chevron opacity | `motionFast` 120 ms | |
| List row selection | left indicator + bg | `motionBase` 180 ms | slide, not pop |
| TreeSection expand | `AnimatedSize` + chevron rotation | `motionBase` 180 ms | |
| FilterInput focus ring | border width + glow | `motionFast` 120 ms | |
| HostInput focus ring | same | `motionFast` 120 ms | |
| Advanced toggle in hero | `AnimatedSize` | `motionBase` 180 ms | |
| Connect progress bar | indeterminate | — | 1.4 s cycle |
| Status dot active ring | pulse | 2000 ms | `Curves.easeInOut`, 0.3 → 1 → 0.3 opacity |
| Recent card hover | border + transform Y | `motionFast` 120 ms | |
| Page transitions (switching sections) | — | 0 ms | instant swap; this is a dev tool, not a launcher |

**Banned motions:**

- No bounce curves, no elastic, no overshoot.
- No fade-in on cold paint (data should appear instantly; use skeletons if you need loading chrome).
- No scale-up of content on mount. Sliding and fading only.
- No parallax.

---

## 8. What to REUSE from `app_ui.dart`

Wholesale reuse — do not re-implement these:

- **`AppButton`** in all four variants. Primary for Connect/Save. Secondary for "Save as connection". Ghost for row-level icon buttons.
- **`AppTextField`** for the sidebar filter and as the base for `HostInput` (extend, don't duplicate).
- **`AppCard`** for QuickConnectHero, Recent cards, stats cards. Adjust padding per component.
- **`StatusPill`** for PERSONAL badge (already used), the compact row chip, the sync chip. A `compact` constructor would be a worthy addition (see §9.5).
- **`KeyHint`** for ⌘K in CommandBar, ↵ in Connect button, and in context menu hints.
- **`SectionHeader`** only for sub-pages. Home MainPane uses eyebrow-only labels because the hero itself is the headline — a big "Quick connect" display heading would fight with it.
- **`AppEmptyState`** — keep it for Keys / Git pages when they're empty. Don't use in the Connections home — we replaced that pattern with the hero-as-empty-state.
- **`AppDialog`** for context menus that escalate to modals (delete confirm, move-to-group).
- **`AppSwitch`** for the Advanced toggle… actually prefer a chevron row for this (clearer: reveals content, not toggles a boolean).
- **`AppListRow`** is for the Settings page patterns. Do **not** reuse for `ConnListRow` — ConnListRow has different anatomy (status dot, mono host, hover chip) and needs its own widget.

---

## 9. NEW reusable primitives to add

All new widgets live in `lib/widgets/ui/app_ui.dart` alongside existing ones, unless a directory split is desired.

### 9.1 `Segmented`

Pill-style segmented control. 1 row, 2–4 options.

- **Props:** `List<String> options`, `int selectedIndex`, `ValueChanged<int> onChange`, `double? width`, `AppButtonSize size = md`
- **Visuals:**
  - Outer container: `t.surfaceSunken` background, 1 px `t.border`, radius `radiusMd`, padding 2 px
  - Each segment: flexed equally, height matches size token (sm: 26 / md: 30 / lg: 36), padding 10 px horizontal
  - Selected segment: background `t.surface`, 1 px `t.border` (elevated look), `t.textPrimary`, weight 600
  - Unselected: transparent, `t.textSecondary`, weight 500
  - Transition: selected pill slides between positions with 180 ms `motionBase`. Implement via `AnimatedAlign` + `AnimatedPositioned` using a `Stack`, or an `AnimatedContainer` with measured widths.
- **Keyboard:** arrow left/right to cycle selection when focused.

### 9.2 `HostInput`

Wrap `AppTextField` with a connection-string parser and preview chips.

- **Props:** `TextEditingController`, `ConnectionType type`, `ValueChanged<ParsedHost?> onParsed`, `VoidCallback onSubmit`
- **Parser behavior:** accepts `user@host:port`, `user@host`, `host:port`, `host`. Returns a `ParsedHost(user, host, port)` with port defaulting by protocol (ssh 22, vnc 5900, rdp 3389) and user nullable. `null` return = unparseable.
- **Chip row below (12 px tall):** three `Chip(label, value)` pairs in mono 10.5 px. Missing pieces show in `t.textTertiary` with the default value in parens (e.g., `port: 22 (default)`).
- **Visuals:** mono, 15 px font, height 42 px, prefix icon changes by type (terminal / desktop_windows / computer), suffix `KeyHint('↵')` 8 px inset.
- **Enter key** calls `onSubmit` only when parse is valid.
- Error state: if user types `\t` or garbage, red border + helper "Couldn't parse — expected user@host:port".

### 9.3 `TreeSection`

Collapsible group for the ListSidebar.

- **Props:** `String title`, `int? count`, `bool expanded`, `ValueChanged<bool> onToggle`, `List<Widget> children`, `double childIndent = 16`
- **Header:** 28 px tall, chevron that rotates on toggle, title, count
- **Body:** `AnimatedSize(duration: motionBase)` wrapping a `Column` of children. Children get left padding equal to `childIndent` via a local `Padding`, so rows don't need to know about nesting.

### 9.4 `ConnListRow`

The dense row defined in §4.4. Takes the full `Map<String, dynamic>` row from `getConnections()`.

- **Props:** `Map<String, dynamic> conn`, `bool selected`, `VoidCallback onTap`, `ValueChanged<String>? onContextAction`, `StatusKind? overrideStatus`, `bool isActiveSession`
- Internally uses `MouseRegion` + `GestureDetector` + `AnimatedContainer` — the same pattern as `AppCard`/`AppButton`. No InkWell (we don't want Material ripple in this design).
- Exposes the right-click menu through `onContextAction` — caller wires up the concrete actions.

### 9.5 `StatusPill.compact` (named constructor addition)

Existing `StatusPill` is 20 px tall. Add a compact form for row chips:

- 16 px tall, horizontal padding 5 px, font 9.5 mono weight 700, no dot (pure text pill)
- Border retained
- Signature: `const StatusPill.compact({required String label, StatusKind kind, IconData? icon})`

### 9.6 `CommandBar` (top bar widget)

Not reusable outside Home, but should be its own `Widget` in `home_screen.dart` or a new `lib/widgets/shell/command_bar.dart` file to keep `home_screen.dart` from growing. Contract:

- **Props:** `VoidCallback onSearchOpen`, `VoidCallback onThemeToggle`, `bool isDark`
- Owns the brand cluster, the search faux-input button, the theme chip, and wraps Windows controls. Drag-handling applied to the outer container excluding child buttons.

### 9.7 `StatusBar` (bottom bar widget)

Same scoping guidance — put in `lib/widgets/shell/status_bar.dart`.

- **Props:** `int hostCount`, `int activeCount`, `int keyCount`, `int groupCount`, `String navContextLabel`, `String version`, `VoidCallback onThemeToggle`

### 9.8 `RecentCard`

180 × 84 card for the Recent strip. Two-row layout, type badge + time-ago footer. Thin wrapper over `AppCard(elevated: false)` with pre-set content.

### 9.9 `AvatarChip`

22 × 22 circle for the sidebar user chip. `AvatarChip(email: '…')` renders initial on accent background, or a real avatar if a URL is supplied. Kept tiny on purpose.

---

## 10. Information density checklist

Because the user's core complaint was "basically nothing visible," quantify what a first-launch screen now shows (assume 1440 × 900 window, zero connections):

- CommandBar: brand + wordmark + PERSONAL + search placeholder + ⌘K hint + theme chip + 3 window buttons = 9 distinct chrome cues
- Rail: 6 icons = 6 cues
- ListSidebar header: eyebrow "CONNECTIONS · 0" + add button = 2 cues, + filter input = 3
- ListSidebar tree: empty, shows a single 48 px "no connections yet — ⌘N to create" hint in dim mono
- MainPane: QuickConnectHero fully populated (eyebrow + segmented + host input + parser chips + advanced + Connect + Save) = ~12 cues, + onboarding card = 3 more
- StatusBar: 3 left chunks + center label + version = 5 cues

Total: **~40 distinct visual cues on a first-launch empty screen**, vs. today's ~6 (title bar essentials + rail icons + lone empty card). That is the density of a developer tool.

With 12 connections (populated): add roughly 12 list rows + 5 recent cards + 3 stats = ~20 more cues, putting the screen at ~60 cues before any panel is interacted with.

---

## 11. Implementation order (suggested)

1. **Token additions** (optional): `sidebarBackground`, `rowHover` into `theme.dart`.
2. **Shell skeleton**: replace `build` in `HomeScreen` to assemble CommandBar + Row(Rail + ListSidebar + MainPane) + StatusBar. Keep existing `_buildPage` dispatch intact.
3. **CommandBar** widget as described in §2. Existing `_buildTitleBar` becomes dead code — delete once verified.
4. **Rail** 44 px, replacing `_buildSidebar`. Strip labels; keep tooltips. Animate the left indicator.
5. **StatusBar** — quick to implement, immediate payoff; the bar proves the screen is "alive."
6. **ListSidebar shell**: frame + SidebarHeader + FilterInput + scrollable empty tree + user chip. Groups can be hardcoded initially (Recent + All).
7. **ConnListRow** primitive (§9.4). Swap into the tree once built. At this point the old `_connCard` + `_ConnHoverCard` (lines 348–499, plus the class below) can be deleted.
8. **TreeSection** primitive + wire up real groups from `getGroups()`.
9. **Filter behavior** — live filter on name/host, with group auto-collapse when empty.
10. **MainPane Home view**: QuickConnectHero first (shell + eyebrow + Segmented + HostInput + Connect). Then parser chips. Then Advanced expand. Then Recent strip. Then At-a-glance.
11. **Empty state flavor**: onboarding card swap when `conns.isEmpty`.
12. **Session view delegation**: ensure `_activeConnection != null` still routes into `_buildTerminalPage()` inside the MainPane only (the shell chrome stays visible around it).
13. **Context menus and keyboard shortcuts** last — they won't affect visual review.

Each step leaves the app in a usable state; no big-bang rewrite.

---

## 12. Acceptance checks (design QA)

Reviewer runs through these on the implemented build before it's accepted.

- [ ] Screen has four clearly separated regions: top bar, left rail, list column, main pane, bottom bar. Borders visible in both light and dark mode.
- [ ] First-launch empty screen fills the canvas. No floating-in-void card. The QuickConnectHero occupies the top-center of MainPane.
- [ ] With connections populated, the list shows one row per connection, each 34 px tall, with a status dot, name, and mono host string visible without hovering.
- [ ] Hovering a row reveals a type chip and a chevron, with a 120 ms fade. Selection sticks when clicked and shows the 2 px accent bar on the left.
- [ ] The sidebar filter narrows the list in real time. Escape clears. Matches are case-insensitive across name and host.
- [ ] The command bar search looks like an input but opens a modal on click / ⌘K. Placeholder reads "Search connections, run commands…".
- [ ] Window is draggable by the command bar (excluding buttons and the search). Double-click the bar toggles maximize.
- [ ] The status bar is always present and shows non-zero counts matching real data. The middle label changes with the active section.
- [ ] All data strings (host, port, username, timestamps, counts) render in JetBrains Mono. Chrome / labels / headings render in Inter.
- [ ] Accent `#8B6FFF` appears only on: brand glyph, PERSONAL pill, Connect primary button, focus rings, selection indicator, rail active indicator. Everything else is neutral gray or semantic (success/warning/danger/info status dots only).
- [ ] No bouncing / elastic / overshoot animations anywhere.
- [ ] Keyboard: ⌘K, ⌘N, ⌘1..5, ⌘, all fire their intended actions. Enter on a focused row connects. Escape in the filter clears.
- [ ] Light mode is not an afterthought — all five regions remain legible, borders still carry hierarchy (test by switching and re-running the acceptance checks).

---

## 13. What stays out of scope (explicit)

These are intentionally deferred so the first delivery ships:

- Multi-session tab strip above the terminal
- Full command palette implementation (button is wired; palette modal arrives in a follow-up)
- Drag-to-resize the ListSidebar
- Keyboard-navigable list (arrow up/down, enter, delete)
- Drag-and-drop between groups
- Group create/rename/delete UI
- Import from `.ssh/config`
- Update checker / `v1.0.0 ↑` indicator
- Animated presence indicators backed by real network pings; v1 uses the "last attempt" heuristic only

Each of these slots into the spec above without structural change. Mark them `// TODO(phase 2):` at the site where they plug in.

---

## 14. Files touched by this redesign

- `lib/config/theme.dart` — add `sidebarBackground`, `rowHover` tokens (optional but recommended)
- `lib/widgets/ui/app_ui.dart` — add `Segmented`, `HostInput`, `TreeSection`, `ConnListRow`, `RecentCard`, `AvatarChip`; extend `StatusPill.compact`
- `lib/widgets/shell/command_bar.dart` — **new** (or inline at top of home_screen.dart)
- `lib/widgets/shell/status_bar.dart` — **new**
- `lib/widgets/shell/list_sidebar.dart` — **new** (houses SidebarHeader, FilterInput, tree)
- `lib/widgets/shell/quick_connect_hero.dart` — **new**
- `lib/screens/home_screen.dart` — trimmed; replaces `_buildTitleBar`, `_buildSidebar`, `_buildConnectionsPage`, deletes `_connCard`, `_ConnHoverCard`, `_pageHeader`, `_emptyState`, `_iconBtn`, leaves all other sub-page builders untouched

Estimated net: `home_screen.dart` drops from ~3200 lines to ~2200 lines; gains offset by the new widget files, net project LOC roughly flat with much cleaner separation.

---

## 15. Summary for the reader

The shell stops being a thin title bar + icon rail + empty pane, and becomes a recognizable developer-tool chrome: a command-aware top bar, a narrow rail for sections, a dense searchable list of hosts always in view, a main pane where the empty state is replaced by an actionable quick-connect hero, and a living status bar at the bottom. Rows replace squares. Mono carries all data. Accent is rare and meaningful. Motion is quiet. This is the structural redesign — not a recolor.
