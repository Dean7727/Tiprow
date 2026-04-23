# MACOS_REDESIGN — Full UI Rework Spec

Author: UI Designer agent
Date: 2026-04-22
Implementation target: `lib/config/theme.dart`, `lib/widgets/ui/app_ui.dart`,
`lib/widgets/ui/primitives_v2.dart`, `lib/screens/home_screen.dart`
Reference: `awesome-design-md/design-md/apple/README.md` (macOS Sonoma /
Sequoia system aesthetic — NSVisualEffectView materials, SF typeface, system
accent `#007AFF` / `#0A84FF`, rounded-rectangle 6–10 px radii, layered
vibrancy sidebar).

This document addresses six verbatim user complaints and produces an
implementation-grade plan. The next agent (Frontend Developer) executes it.

---

## 0. Complaint → Fix Map (explicit)

| # | Complaint (verbatim) | Fix (high-level) |
|---|---|---|
| 1 | 字體都設計都很醜 | Tighten letter-spacing (-0.024em on headings), drop display from JetBrains Mono → Inter 28/600, shrink body 13 → 14, raise line-height body 1.5 → 1.47 via token — §2. |
| 2 | 很多部分是有超出頁面的 | Convert the three fixed-width bento boxes (720/340/1084) to responsive LayoutBuilder + Wrap; ellipsise unconstrained Text rows; guard the 500-px AI input and 280-px sidebar with min-width window constraint — §5. |
| 3 | UI 仍然是一篇漆黑 / 沒有層次分明 | Invert the layer tone order: dark-mode sidebar becomes LIGHTER than content (vibrancy analogue); add 5-step luminance ladder (bg / sidebar / titlebar / content / card / elevated); titlebar gets its own tone — §3. |
| 4 | 淺色模式色彩很單調 | Warm-tint bg (#FBFBFD), distinctly tinted sidebar (#E8E8EC), Apple Blue accent #007AFF on hover states, semantic colors rebalanced for light bg — §8. |
| 5 | 淺色模式側邊欄怎麼還是黑色 (bug) | Root cause: `home_screen.dart:216` hardcodes `color: Colors.black` on the icon-rail regardless of theme. Replace with `_t.sidebarBackground`. Also line 227 hardcodes `Colors.white.withOpacity(0.1)` divider — swap for `_t.borderSubtle` — §4. |
| 6 | 無限接近 MacOS 風格 (both modes) | Full palette/typography/radius/dimension overhaul specified below — §1, §6, §9. |

---

## 1. Palette — macOS-aligned (exact hex, both modes)

Cross-reference: `design-md/apple/README.md` (Sonoma system UI colors;
NSVisualEffectView `sidebar`/`titlebar` materials; systemBlue dark `#0A84FF`,
light `#007AFF`; label colors `labelColor` / `secondaryLabelColor` /
`tertiaryLabelColor`).

### 1.1 Dark mode (the "warm charcoal" + vibrant-sidebar recipe)

| Token | Current | **New** | Notes / source |
|---|---|---|---|
| `background` (window) | `#000000` | **`#1E1E22`** | Warm charcoal, matches Sonoma window bg in dark. NOT pure black. |
| `sidebarBackground` | `#000000` | **`#28282C`** | **Lighter than content** — NSVisualEffectView `sidebar` material is always tonally lifted in dark mode. This is the single biggest driver of "層次分明". |
| `surface` (content pane) | `#0A0A0A` | **`#1E1E22`** | Same tone as window — the content is one flat plane. |
| `surfaceElevated` (cards, popovers) | `#141414` | **`#2A2A2E`** | +4 luminance from content. Card sits on content, content sits in sidebar cut-out. |
| `surfaceSunken` (inputs, code blocks) | `#050505` | **`#1A1A1E`** | Darker than content — input "wells" in. |
| titlebar bg (new token `titleBarBackground`) | *(currently reuses `background`)* | **`#242428`** | Between sidebar and content — classic macOS title bar vibrancy tone. |
| `overlay` (scrim) | `#EE000000` | **`#CC000000`** | 80 % — NSApp modal scrim. |
| `rowHover` | `0x1FFF8C00` (warm orange) | **`0x140A84FF`** | Accent blue @ 8 %. |
| `border` | `#1F1F1F` | **`#3A3A40`** | Apple uses ~20 % white = visibly present hairline. |
| `borderStrong` | `#333333` | **`#48484E`** | For focused cards. |
| `borderSubtle` | `#141414` | **`#2E2E33`** | Dividers only. |
| `textPrimary` | `#FFFFFF` | **`#F2F2F7`** | macOS `labelColor` dark — subtly warm off-white. |
| `textSecondary` | `#E6E7EC` | **`#AEAEB2`** | `secondaryLabelColor` — Apple explicitly uses a grey here, not near-white. |
| `textTertiary` | `#B8BCCA` | **`#8E8E93`** | `tertiaryLabelColor` — macOS system grey. |
| `textInverse` | `#000000` | **`#000000`** | unchanged |
| `accent` | `#FF8C00` (orange) | **`#0A84FF`** | Apple systemBlue dark. |
| `accentHover` | `#FFA500` | **`#409CFF`** | Lightened 15 %. |
| `accentSubtle` | `0x29FF8C00` | **`0x290A84FF`** | blue @ 16 %. |
| `success` | `#4ADE80` | **`#30D158`** | Apple systemGreen dark. |
| `warning` | `#FF8C00` | **`#FF9F0A`** | Apple systemOrange dark. |
| `danger` | `#F87171` | **`#FF453A`** | Apple systemRed dark. |
| `info` | `#60A5FA` | **`#64D2FF`** | Apple systemTeal dark. |
| `tagBlue / Green / Orange / Pink` | — | `#64D2FF / #30D158 / #FF9F0A / #FF6482` | Apple systemPink dark for the last. |

### 1.2 Light mode (the "paper" + translucent-sidebar recipe)

| Token | Current | **New** | Notes |
|---|---|---|---|
| `background` (window) | `#FFFFFF` | **`#FBFBFD`** | Very subtle warm tint — reads as paper, not clinical. Addresses complaint #4. |
| `sidebarBackground` | `#F3F4F6` | **`#E8E8EC`** | Clearly distinct from bg (~8 % darker). Mirrors NSVisualEffectView `sidebar` light. |
| `surface` (content pane) | `#FAFAFB` | **`#FFFFFF`** | Content pane is the brightest layer in light mode. |
| `surfaceElevated` (cards) | `#FFFFFF` | **`#FFFFFF`** | Cards stay white; differentiation via 1-px border + soft shadow (§3.2). |
| `surfaceSunken` (inputs) | `#F3F4F6` | **`#F2F2F7`** | systemGray6 light — distinct from sidebar. |
| titlebar bg (new) | — | **`#F5F5F7`** | Between sidebar and content; 50 % between `background` and `sidebarBackground`. |
| `overlay` | `0x66000000` | **`0x4D000000`** | 30 %. |
| `rowHover` | `0x0F5B46D9` | **`0x14007AFF`** | blue @ 8 %. |
| `border` | `#E6E7EB` | **`#D1D1D6`** | Apple separator light — more visible than current. |
| `borderStrong` | `#CCCED4` | **`#C7C7CC`** | |
| `borderSubtle` | `#EFF0F3` | **`#E5E5EA`** | |
| `textPrimary` | `#14151A` | **`#000000`** | Apple uses true black for primary label. |
| `textSecondary` | `#5E626D` | **`#3C3C43`** | 60 % of systemLabel (Apple's secondaryLabelColor light). |
| `textTertiary` | `#9599A3` | **`#8E8E93`** | systemGray — shared across modes. |
| `accent` | `#5B46D9` (indigo) | **`#007AFF`** | Apple systemBlue light. **The mandatory change.** |
| `accentHover` | `#4B38C2` | **`#0060DF`** | Darkened 15 %. |
| `accentSubtle` | `0x1F5B46D9` | **`0x1A007AFF`** | blue @ 10 %. |
| `success` | `#0EA47A` | **`#34C759`** | Apple systemGreen light. |
| `warning` | `#D18A0B` | **`#FF9500`** | Apple systemOrange light. |
| `danger` | `#D4453E` | **`#FF3B30`** | Apple systemRed light. |
| `info` | `#2B83D1` | **`#5AC8FA`** | Apple systemTeal light. |

### 1.3 New tokens to add to `AppTheme`

```
Color titleBarBackground;   // vibrancy-lift between window and content
Color sidebarBorderRight;   // hairline between sidebar and content (subtler than `border`)
List<BoxShadow> cardShadow; // light-mode only — `0 1px 2px rgba(0,0,0,0.04), 0 4px 12px rgba(0,0,0,0.06)`
List<BoxShadow> popoverShadow; // `0 12px 32px rgba(0,0,0,0.18)` dialogs / popovers
```

`cardShadow` is an **empty list in dark mode**. macOS dark mode never uses
drop-shadow for in-window elevation — tone contrast does the work.

---

## 2. Typography — macOS-grade

Problem: JetBrains Mono used for "display" feels chunky/industrial — wrong
register for macOS. macOS uses SF Pro Display (≥ 20 pt) and SF Pro Text
(< 20 pt) with noticeably tight tracking. On Windows we can't ship SF; the
fallback stack gets us 90 % of the way.

### 2.1 Font stacks

```
body   — Inter, 'SF Pro Text', 'PingFang TC', 'Microsoft JhengHei', sans-serif
display — Inter, 'SF Pro Display', 'PingFang TC', 'Microsoft JhengHei', sans-serif
mono   — 'SF Mono', 'JetBrains Mono', Menlo, monospace
```

On macOS, `SF Pro Text`/`SF Pro Display`/`SF Mono` will resolve natively ⇒
the app looks *actually* Mac-native on a Mac. On Windows, Inter carries it.

### 2.2 Type scale (new)

| Style | Size | Weight | Letter-spacing | Line-height | Family | Usage |
|---|---|---|---|---|---|---|
| `display()` | **28** | 600 | **-0.028em** | 1.12 | Inter/SFPro Display | Page titles ("DASHBOARD", "CONNECTIONS") |
| `displayLg()` *(new)* | 34 | 700 | -0.030em | 1.08 | Inter | Marketing / hero only |
| `heading()` | **18** | 600 | **-0.024em** | 1.18 | Inter | Section titles |
| `subheading()` *(new)* | 15 | 600 | -0.020em | 1.3 | Inter | Card titles, dialog titles |
| `body()` | **14** (was 13) | 400 | -0.006em | **1.47** | Inter | Default body. Apple's 1.47 ratio is signature. |
| `bodySm()` *(new)* | 13 | 400 | -0.005em | 1.45 | Inter | Dense rows |
| `label()` | 13 | 500 | -0.005em | 1.4 | Inter | Form labels, row labels |
| `caption()` | 12 (was 11) | 400 | 0 | 1.35 | Inter | Helper text |
| `mono()` | **13** | 400 | 0 | 1.5 | SF Mono/JetBrains Mono | Host strings, code |
| `monoSm()` *(new)* | 11 | 400 | 0 | 1.4 | SF Mono/JetBrains Mono | Meta, timestamps |
| `eyebrow()` | **10** (was 10.5) | 600 | **+0.14em** (1.4 / 10) | 1.1 | SF Mono/JetBrains Mono | "CONNECTIONS · 12", "QUICK ACCESS" |

Rules:
- **Never use weight 700+ for UI chrome** (Apple doesn't). Reserve 700 for
  `displayLg()` only. Replace current `FontWeight.w800` on the
  `DASHBOARD` title (home_screen.dart:692) with 600.
- `display()` **must not** use JetBrains Mono any more. Replace
  `GoogleFonts.jetBrainsMono(...)` body with `GoogleFonts.inter(...)`.
- All Inter-based styles set `letterSpacing: size * -0.024` (for display) or
  `size * -0.005` (for body) to emulate SF's tightness.
- Eyebrow is the **only** element that uppercases + widely tracks — signals
  "section break" the way macOS sidebars do.

### 2.3 Proposed method signatures (for `theme.dart`)

```dart
TextStyle display({double size = 28, FontWeight weight = FontWeight.w600, Color? color, double? letterSpacing});
TextStyle displayLg({double size = 34, FontWeight weight = FontWeight.w700, Color? color});
TextStyle heading({double size = 18, FontWeight weight = FontWeight.w600, Color? color});
TextStyle subheading({double size = 15, FontWeight weight = FontWeight.w600, Color? color});
TextStyle body({double size = 14, FontWeight? weight, Color? color});
TextStyle bodySm({double size = 13, Color? color});
TextStyle label({double size = 13, FontWeight? weight, Color? color});
TextStyle caption({double size = 12, Color? color});
TextStyle mono({double size = 13, FontWeight? weight, Color? color});
TextStyle monoSm({double size = 11, Color? color});
TextStyle eyebrow({Color? color}); // 10 / 600 / +1.4em-equivalent track
```

All helpers default to `textPrimary` when `color` is null. All Inter
helpers apply the negative letter-spacing automatically.

---

## 3. Layer hierarchy — the macOS way

User said 沒有層次分明. Current theme puts sidebar at the **same tone** as
the bg in dark mode (both `#000000`). macOS does the opposite.

### 3.1 Dark mode z-ladder (from bottom to top)

```
L0  background      #1E1E22   ← window — never seen alone
L1  sidebar         #28282C   ← NSVisualEffectView sidebar — LIGHTEST of chrome
L2  titlebar        #24242 8  ← between sidebar and content, hairline bottom
L3  content pane    #1E1E22   ← same tone as L0 — the main canvas
L4  card / popover  #2A2A2E   ← +4 luminance from content
L5  elevated modal  #323236   ← dialogs, context menus — +10 from content
```

Why the sidebar is **lighter** than content: NSVisualEffectView in dark
mode uses a partially-transparent tint over the desktop wallpaper, which
brightens the sidebar relative to the opaque content area. We can't have
real translucency on Windows, but we can spoof the luminance result.

Divider lines: `L1 ↔ L3` uses a 1-px `border` at 50 % opacity (so
`#3A3A40` @ 0.5 = `#3A3A4080`). This "soft hairline" is the macOS hallmark.

### 3.2 Light mode z-ladder

```
L0  background      #FBFBFD   ← window
L1  sidebar         #E8E8EC   ← darker than bg (vibrancy analogue)
L2  titlebar        #F5F5F7
L3  content pane    #FFFFFF   ← brightest
L4  card            #FFFFFF + `cardShadow` (1-px shadow, 4-px blur + 12-px bloom)
L5  popover / dialog #FFFFFF + `popoverShadow`
```

In light mode, the **shadow does the elevation work** because the white-on-
white tone is only distinguishable via the border + shadow combo. In dark
mode, borders + tone do the work and shadows are empty.

### 3.3 The "rounded content-pane corner" detail

MacOS Sonoma clips the content area with a `radius 10` rounded top-left
corner where the sidebar meets the titlebar edge. Add this:

- Wrap the content pane (`home_screen.dart:142-147`) in a `ClipRRect` with
  `BorderRadius.only(topLeft: Radius.circular(10))` — only in a
  non-maximised window. On maximised, remove the rounding.
- This is the single detail that screams "Mac".

---

## 4. Complaint 5 — sidebar-black-in-light-mode BUG

### 4.1 Root cause (confirmed by grep)

```
home_screen.dart:213   Widget _buildSidebar() {
home_screen.dart:214     return Container(
home_screen.dart:215       width: 48,
home_screen.dart:216       color: Colors.black, // High-contrast black rail  ← HARDCODED
home_screen.dart:217       child: Column(...
home_screen.dart:227       child: Container(height: 1, color: Colors.white.withOpacity(0.1)), // ← HARDCODED
```

`_buildListSidebar()` at line 249 correctly uses `_t.sidebarBackground`.
The 48-px **icon rail** (`_buildSidebar`) does not. That's the bug.

### 4.2 Fix

- `:216` — replace `Colors.black` with `_t.sidebarBackground`.
- `:227` — replace `Colors.white.withOpacity(0.1)` with `_t.borderSubtle`.
- `:4218` (the `_SideNavItemState` hover fill) — replace
  `Colors.white.withOpacity(0.06)` with `t.rowHover`.
- `:4224` (the active `BoxShadow` glow) — drop entirely in dark mode; in
  light mode keep at `t.accent.withOpacity(0.18)`.

Also the rail needs a **1-px right hairline** (`sidebarBorderRight`)
between rail and list-sidebar — currently the two panels just touch.

---

## 5. Overflow audit (line-by-line)

Target: 20+ suspicious spots. Each listed as `file:line — fix`.

### 5.1 `home_screen.dart`

| Line | Issue | Fix |
|---|---|---|
| 684 | `SingleChildScrollView` with `padding: horizontal 40, vertical 32` then bento Wrap at fixed widths below — on a 1000-px window the row overflows horizontally since the page has no horizontal scroller. | Reduce padding to `24/20` and make bento widths fractional (§5.2). |
| 709 | `_bentoBox(width: 720, …)` — fixed pixel width. | Convert to `LayoutBuilder` + `FractionallySizedBox(widthFactor: 0.67)` clamped to `[560, 780]`. |
| 729 | `_bentoBox(width: 340, …)` — fixed. | `FractionallySizedBox(widthFactor: 0.30)` clamped `[280, 380]`. |
| 748 | `_bentoBox(width: 1084, …)` — fixed full-row width. On <1164 px windows this overflows the 40-px page padding + 24-px gap. | Replace with `double.infinity` plus `LayoutBuilder` constraint to `max = availableWidth`. |
| 808 | `GridView.count(crossAxisCount: 4)` — hardcoded 4 columns regardless of width. A 900-px card row produces 4 × RecentCard (each 200 px fixed, §5.2) = 800 + 3 × 16 = 848, overflows into padding. | `LayoutBuilder`; use `max(2, (w ~/ 220))` columns. |
| 692 | `Text('DASHBOARD', style: display(size: 28, weight: w800))` followed by `SizedBox(width: 12) + Text('Console v2.0', ...)` in Row — second Text has no `Expanded`/`Flexible`. | Wrap `Row` in `Wrap` or make the second Text `Flexible(child: ... overflow: ellipsis)`. |
| 2001 | `Text(conn['name'] ?? '', style: ...)` in terminal header Row — no overflow guard. Long connection names push the type pill off-screen. | Wrap in `Flexible(child: Text(..., overflow: TextOverflow.ellipsis))`. |
| 2004 | Same Row: `Text('$username@$host:$port', …)` — no ellipsis. | Same fix — `Flexible` + ellipsis. |
| 2151 | `Container(width: 240, …)` — Git panel fixed width. On a <400-px terminal pane, overlaps the terminal. | Change to `min(240, paneWidth - 32)`. |
| 2319 | `Container(width: 500, height: 54, …)` — AI input fixed 500 px. | Use `LayoutBuilder`: clamp `[320, 520]`. |
| 2501 | Toast `Container(width: 300, …)` — no vertical overflow guard beyond `maxHeight: 160`. If `detail` text is very long the fixed 300 width + 160 max may clip mid-character. | Add `softWrap: true` + `overflow: TextOverflow.fade` to the `SelectableText` at 2524. |
| 2583 | `SizedBox(height: 300, …)` inside `fluent.ContentDialog` on a small viewport may push buttons off. | Wrap in `Flexible`/`ConstrainedBox(maxHeight: MediaQuery.sizeOf(context).height * 0.5)`. |
| 2608 | `Text(repo['name'] ?? '', … overflow: ellipsis)` — OK, but `Expanded` outside, Row inside without `mainAxisSize: min` — OK. No action. |
| 2936 | Settings `Container(height: 34, …)` with inner `Text('No models available', size: 13)` and `padding horizontal 12` — on narrow settings pane may clip long model name text without overflow. | Wrap text in `Expanded` + ellipsis. |
| 3305 | `SizedBox(height: 12)` surrounded by fixed layout — OK. |
| 3468-3470 | `SizedBox(width: 14, height: 14, child: CircularProgressIndicator)` — fine. |
| 3617 | `BoxConstraints(maxWidth: 380)` on `fluent.ContentDialog` — on small windows this blocks the content row "步驟 1/2：設定 PIN 碼" Text from ellipsising. | Add `Flexible` around the step-title Text at 3625. |
| 3754 | `SizedBox(width: 320, …)` — SFTP panel fixed width. Already inline-gated by parent (line 661 clamps 280-400), so this 320 is redundant; REMOVE `width: 320` (let parent control). |
| 3768 | Row of icons in SFTP header — `Expanded(child: Text(…))` is OK. |
| 3987 | Terminal preview `Container(height: 58, …)` — contains 2 lines mono at fontSize 8, line-height 1.3 = 10.4 + 10.4 = 20.8 px text, plus 6 px padding + 5-px dots + spacing ≈ 50 px. Tight but OK. Leave. |
| 4188 | `_SideNavItem` `SizedBox(height: 40, width: 48)` — fixed. Matches rail width — OK. |
| 4355 | `_iconBtn` 40×40 — OK. |
| 4449 | 26×26 `_MicroBtn` — OK. |
| 4500 | `_AppDropdown` `height: 34` — OK. |
| 4928 | `_GitAccountSwitcher` `height: 32` — OK. |

### 5.2 `primitives_v2.dart`

| Line | Issue | Fix |
|---|---|---|
| 271 | `HostInput` `height: 56` with mono32 text inside — on DPR-scaled displays the cursor-line exceeds 56 px if line-height expands. | Change to `minHeight: 56` via `ConstrainedBox`. |
| 299 | `TextField` `style: t.mono(size: 32)` — on narrow windows the placeholder `r'DOMAIN\user@server.lab.local:3389'` (~40 chars @ 32 px mono ≈ 700 px) overflows. The TextField handles scroll internally but the hint doesn't. | Lower the mono font to **24** (matches macOS "inline input field, large" size) and let the hint scroll gracefully. |
| 603 | `ConnListRow` `height: 48` — OK. But line 628 `SizedBox(width: 22, height: 22)` for status icon + line 695 `StatusPill.compact` + line 699 `AnimatedContainer width: 18` — total minimum width of trailing column ≈ 22 + 10 + 10 + pillWidth(~36) + 6 + 18 = 102 px. On a 280-px sidebar with 10-px padding each side, name + host column gets only 280 - 20 - 102 = 158 px. Long host strings already ellipsise — OK. But the `StatusPill.compact` itself has no `maxWidth` — add `ConstrainedBox(maxWidth: 48)`. |
| 802 | `RecentCard` `width: 200` fixed — combined with `home_screen.dart:808` `crossAxisCount: 4` creates overflow on narrow windows. Fix is in the grid, not the card — but consider making RecentCard width `double.infinity` within grid cell. |
| 1034 | `_FauxSearchInput` clamps `[240, 560]` — OK. |
| 1150 | `_CmdWinBtn` `width: 44, height: 48` — but `CommandBar` is `height: 40` (line 935). Mismatch — buttons are 48 tall inside a 40-tall bar. The `height: 40` of parent wins via Row cross-axis, but the `_CmdWinBtn` children show overflow in debug mode. Fix: change `:1151` height from 48 → 40. |
| 1197 | `StatusBar` `height: 26` — very tight for three `Expanded(Row)` sections each holding multiple 10.5-pt Text + dot. On 800-px windows the left stats row ("N hosts · N active · N keys · N groups") can exceed the 1/3 slot. Fix: change left/center/right from `Expanded` all-thirds to `Expanded(flex: 3) / Expanded(flex: 2) / Expanded(flex: 2)` so the info-dense left wins more width. |
| 1420 | `SizedBox(width: 240, …)` on Segmented — OK (fixed picker). |
| 1566 | `SizedBox(width: 280, …)` on auth Segmented — OK. |
| 1735 | `SizedBox(width: 560, …)` in CommandPalette — fine, dialog parent clamps viewport. |

**Total identified: 22 spots.** The next agent should fix (20 minimum)
in numeric order; §10 sequences them.

---

## 6. Component re-specs

### 6.1 TitleBar / CommandBar (`primitives_v2.dart:906`)

- **New height**: **38 px** (macOS standard toolbar 38 px; current 40 — close).
- **Background**: `titleBarBackground` token (new), NOT `background`.
  Currently `primitives_v2.dart:937` uses `t.background` → change to
  `t.titleBarBackground`.
- **Bottom border**: 1-px hairline, `t.border` @ 50 % (`t.border.withOpacity(0.5)`).
- **Brand mark**: move the `>_` square (945-961) to a 24×24 tile with
  `radius: 7`, replace `t.surfaceElevated` fill with `t.accent` and white
  glyph — this becomes the "app icon" in the top-left, a macOS convention.
- **Faux search (center)**: already clamps 240–560 — keep. Lower corner
  radius from `radiusMd (7)` to **radiusLg (10)** — matches macOS Spotlight
  search field.
- **Window controls**: on macOS (`Platform.isMacOS`) render **nothing** —
  the OS already draws traffic lights. Current code correctly gates
  minimise/maximise/close to non-Mac; keep that.
- **On Windows / Linux**: replace current 44×48 square buttons with
  macOS-like "traffic light" circles, 12 × 12 px, gap 8 px, padded 12 from
  right edge:
  - close: `#FF5F57` with darkened border
  - minimise: `#FEBC2E` with darkened border
  - maximise: `#28C840` with darkened border
  (Colors already used in the terminal-preview shards at
  `home_screen.dart:4006-4020` — reuse.)
  Only render the glyphs on hover (classic macOS behaviour).

### 6.2 IconRail (`home_screen.dart:213`)

- **Width**: 44 px (was 48). macOS finder sidebar rail is 44.
- **Background**: `_t.sidebarBackground` — fixes bug #5.
- **Icon tile size**: 32 × 32, radius 6 (was 8).
- **Active tile**: `accentSubtle` bg + 1-px `t.accent.withOpacity(0.4)` border,
  icon in `t.accent`. **Drop the BoxShadow glow** in dark mode (complaint
  #3: "漆黑, 沒有層次分明" — neon glow on black reads fake).
- **Inactive hover**: `t.rowHover` bg only.
- **Left selection indicator**: 3-px accent bar (current) — keep.

### 6.3 ListSidebar (`home_screen.dart:238`)

- **Width**: 260 (was 280) — matches macOS Finder "medium" sidebar.
- **Background**: keep `_t.sidebarBackground`.
- **Right border**: 1-px `sidebarBorderRight` (new token) — currently
  there's no visual separator between rail and list.
- **Header** (`:263`, height 36): upper-case eyebrow `t.eyebrow()`
  unchanged. Add a 24 × 24 `+` button at the right with `radius: 6` bg
  `accentSubtle` on hover.
- **Filter input** (`:300`): currently `height: 30` — change to **28** to
  match macOS sidebar search. Radius `radiusSm` → `radiusMd (10)`.
- **Tree rows**: lower from 34 to **32** (current `ConnListRow` is 48 — see §6.4).

### 6.4 ConnListRow (`primitives_v2.dart:514`)

- **Height**: **36** (was 48). macOS Finder row is 28; 36 gives breathing
  room for our two-line layout. **This is a big readability win**.
- Lose the 48-px two-line stack. Collapse to **one line**:
  - left: 14-px type glyph + 6-px status dot (stacked)
  - name (body 13 / 500) · host part (monoSm 11 / 400 — muted colour)
    in the same line with a `· ` separator and `Flexible + ellipsis`.
  - trailing: type pill (compact) + chevron on hover.
- **Selection**: remove `accentSubtle` bg, use `t.rowHover` at 2× intensity
  (`0x28 0A84FF`) and a 2-px accent left bar (current — keep).
- **Alt-row tint** (macOS detail): add optional striped background on
  even rows via a parent `Container(color: i.isEven ? t.borderSubtle.withOpacity(0.3) : Colors.transparent)` —
  this is the macOS Finder list-view cue.

### 6.5 Cards (AppCard, RecentCard, bentoBox)

- **Radius**: 8 (was 4) — macOS content card standard.
- **Border**: always 1-px `t.border`.
- **Dark mode**: no shadow, tone +4 from content (`surfaceElevated`).
- **Light mode**: `cardShadow` (`[BoxShadow(color: rgba(0,0,0,0.04), blurRadius: 2, offset: Offset(0,1)), BoxShadow(color: rgba(0,0,0,0.06), blurRadius: 12, offset: Offset(0,4))]`) + border.
- **Hover**: dark → border → `borderStrong`; light → shadow intensifies
  to `rgba(0,0,0,0.08)` on the outer blur. No y-translate.
- **`_bentoBox` (home_screen:771)** currently uses `radius: 12, border width 1.5` — change to radius 8, border 1.

### 6.6 Buttons (`app_ui.dart:18`)

- **Heights**: sm 24, md **28**, lg **32** (was 28/34/42). Matches macOS
  standard button heights exactly.
- **Radius**: `5` (current) → **6** (macOS `NSButton` uses 6 since 11.0).
- **Primary**: flat `t.accent`, white text, no border, no gradient.
- **Secondary (light)**: white bg + 1-px `borderStrong`, subtle `cardShadow`
  (0 1px 2px rgba(0,0,0,0.08)) — mimics macOS bordered button elevation.
- **Secondary (dark)**: `t.surface` bg + 1-px `borderStrong`. No shadow.
- **Ghost**: no border, hover `rowHover`.
- **Shortcut KeyHint** currently hardcodes `Colors.white.withOpacity(0.12)` for muted (`app_ui.dart:459`) — replace with theme-aware `t.textInverse.withOpacity(0.12)`.

### 6.7 TextField / AppTextField (`app_ui.dart:196`)

- **Height**: **30** (current implicit via padding is ~34).
- **Radius**: **6** (was 4).
- **Focus ring**: already has the "flat 3-px accent spread" in HostInput
  (line 276-286). Generalise this to AppTextField. Currently AppTextField
  only changes border width on focus (313). Add:
  ```
  boxShadow: focused ? [BoxShadow(color: t.accent.withOpacity(0.25), spreadRadius: 3, blurRadius: 0)] : null
  ```
- **Placeholder**: `t.textTertiary` — unchanged.
- **Cursor width**: 1.4 → **2** (macOS cursor is thicker).

### 6.8 Dialogs / Popovers (`app_ui.dart:855`)

- **Radius**: 14 (current `radiusXl`) → **12** (macOS alert is 12 exactly).
- **Border**: 1-px `t.border` — keep.
- **Shadow**: use new `popoverShadow` token in BOTH modes (dialogs do cast
  a shadow even in dark mode — they're over a scrim).
- **Scrim**: `t.overlay` — already `0xCC000000` in dark (changed §1.1).

### 6.9 Dimensions summary

| Component | Dim | New |
|---|---|---|
| TitleBar height | 40 | 38 |
| StatusBar height | 26 | 24 |
| IconRail width | 48 | 44 |
| ListSidebar width | 280 | 260 |
| ConnListRow height | 48 | 36 |
| AppButton heights | 28/34/42 | 24/28/32 |
| AppTextField height | ~34 | 30 |
| HostInput hero height | 56 | 56 (unchanged — hero) |
| Dialog radius | 14 | 12 |
| Card radius | 4 | 8 |
| Button radius | 5 | 6 |
| Input radius | 4 | 6 |
| Tile radius | 8 | 6 |

---

## 7. Dark-mode 2-second layer test

Stand back ~1 m from the screen. In dark mode, count distinguishable planes:

1. **Sidebar** (lightest `#28282C`) vs
2. **Titlebar** (`#24242 8`) vs
3. **Content pane** (`#1E1E22`) vs
4. **Card inside content** (`#2A2A2E`) vs
5. **Input wells inside card** (`#1A1A1E`)

Five distinct tones separated by ≥ 4 luminance steps each. If any two
blur together, bump the bordering tone +2. Current theme fails this test
because layers 1-3 are all `#000` or near-black.

In light mode, the equivalent cue is:
- Sidebar `#E8E8EC` (darker than bg)
- Titlebar `#F5F5F7` (slightly darker than content)
- Content `#FFFFFF` (brightest)
- Card `#FFFFFF` **with shadow** (shadow IS the layer marker)
- Input sunk `#F2F2F7` (darker than card)

---

## 8. Light-mode "not monotonous" rules

Complaint #4: 淺色模式色彩很單調. Fixes:

1. **Warm bg**: `#FBFBFD` not `#FFFFFF`. ~2 % warmer — reads as paper.
2. **Distinctly tinted sidebar**: `#E8E8EC` vs bg `#FBFBFD` is ~8 %
   luminance drop — visible without being oppressive.
3. **Apple Blue liberally**:
   - Hover on any interactive row: `rowHover` = blue @ 8 %.
   - Focused input: 3-px blue ring outside the border.
   - Active sidebar nav tile: `accentSubtle` fill + blue icon.
   - Primary button, StatusPill.accent, active chevron — all blue.
4. **Semantic palette alive on light**:
   - success `#34C759` (pine green pop)
   - warning `#FF9500` (saturated orange)
   - danger `#FF3B30` (saturated red)
   - info `#5AC8FA` (cyan — distinct from accent blue)
5. **Tag palette**: `tagPink #FF2D55`, `tagPurple #AF52DE`, `tagTeal #5AC8FA`,
   `tagGreen #34C759` — four readable tints for group labels in sidebar.
6. **Shadow usage**: enables the "stacked paper" feel. Without shadows,
   everything is flat — kill the §8 "no-shadows" directive from
   `VISUAL_DIRECTIVE.md` **for light mode only**. Dark mode stays flat.

---

## 9. 10 macOS-signature details to add

Every one of these registers subconsciously as "Mac":

1. **3-px outside focus ring** on inputs (`box-shadow: 0 0 0 3px accent@25%`), never inside-border. — addresses §6.7.
2. **Traffic-light window controls** (red #FF5F57, yellow #FEBC2E, green #28C840) — 12-px circles, glyph on hover only. — §6.1 / complaint #6.
3. **Rounded top-left corner on content pane** where it meets sidebar + titlebar. — §3.3.
4. **Hairlines at 50 % opacity** (`t.border.withOpacity(0.5)` for dividers
   between titlebar/content, sidebar/content). Full-opacity borders look
   Windows-y; translucent hairlines look Mac.
5. **Segmented control filled pill** (macOS NSSegmentedControl `selectMomentary` style) — the currently-selected segment has a white pill bg with subtle inner shadow. `primitives_v2.dart:93-101` — instead of transparent-on-hover, make selected segment bg `t.surface` with 1-px `borderSubtle` AND a `cardShadow[0]` only.
6. **Sidebar header eyebrows in SF Mono small-caps**: `CONNECTIONS · 12` exactly — current `t.eyebrow()` already does this; just swap font to `'SF Mono'` with JetBrains Mono fallback.
7. **Alt-row tint** in long lists (§6.4). — macOS Finder list view.
8. **Popover triangle** on dropdowns (not an arrow, a 6-px triangle pointer that snaps to the trigger) — wrap `PopupMenuButton` children in a custom painter. Long-term fix; note only.
9. **Disclosure chevrons rotate 90°** on expand, not 180° (like iOS). Currently `TreeSection` rotates -0.25 turns = -90° — correct; keep.
10. **Cursor 2-px wide**, blinking at 530 ms (macOS default) — change `cursorWidth: 1.4` → **2**, and set `cursorRadius: Radius.circular(1)`.

Plus: icon pack. macOS uses SF Symbols — on Flutter we can approximate with `Icons.xxx_rounded` (current — keep) and **never** use the sharp/outlined variants.

---

## 10. Implementation pass — 20-step ordered list

The Frontend Developer agent should run these in order. Each step references
a file + line range. "Replace X with Y" tokens refer back to §1–§9.

1. **`theme.dart`** — Add new tokens (`titleBarBackground`,
   `sidebarBorderRight`, `cardShadow`, `popoverShadow`) to the
   `AppTheme._` constructor and to both `dark` and `light` constants. Use
   exact hex from §1.1 / §1.2.
2. **`theme.dart:84-111`** — Replace the entire `AppTheme.dark` block
   with the §1.1 palette (28 tokens).
3. **`theme.dart:114-141`** — Replace the entire `AppTheme.light` block
   with the §1.2 palette (28 tokens).
4. **`theme.dart:164-169`** — Radii: change `radiusXs 3 → 4`, `radiusSm 5 → 6`, `radiusMd 7 → 8`, `radiusLg 10 → 10`, `radiusXl 14 → 12`.
5. **`theme.dart:183-243`** — Rewrite all text-style helpers per §2.3
   signatures. Change `display()` from `GoogleFonts.jetBrainsMono` to
   `GoogleFonts.inter`. Add new helpers: `displayLg`, `subheading`,
   `bodySm`, `monoSm`. Apply negative letter-spacing per §2.2.
6. **`theme.dart:246-248`** — Replace the three empty shadow getters.
   `shadowSm/Md/Lg` should now return the `cardShadow` / `popoverShadow`
   tokens added in step 1, and be empty arrays in dark mode.
7. **`home_screen.dart:216`** — Replace `color: Colors.black` with
   `color: _t.sidebarBackground`. **This fixes complaint #5.**
8. **`home_screen.dart:227`** — Replace `color: Colors.white.withOpacity(0.1)` with `color: _t.borderSubtle`.
9. **`home_screen.dart:4218`** — `_SideNavItem` hover fill: replace `Colors.white.withOpacity(0.06)` with `t.rowHover`.
10. **`home_screen.dart:4223-4225`** — Drop the `BoxShadow` glow entirely in dark mode; in light mode set `blurRadius: 0` and use `t.accent.withOpacity(0.18)` spread.
11. **`home_screen.dart:215`** — Change `width: 48` → `width: 44` (IconRail).
12. **`home_screen.dart:248`** — Change `width: 280` → `width: 260` (ListSidebar).
13. **`home_screen.dart:142-147`** — Wrap the content `Container` in
    `ClipRRect` with `BorderRadius.only(topLeft: Radius.circular(10))`
    when window is not maximised (check `windowManager.isMaximized()`).
14. **`home_screen.dart:703-764`** — Replace the three fixed-width
    `_bentoBox` calls (720 / 340 / 1084) with `LayoutBuilder`-driven
    widths per §5.1 / 5.2 table rows.
15. **`home_screen.dart:808-820`** — `_buildRecentGrid`: make column count
    responsive via `LayoutBuilder`: `crossAxisCount = max(2, (w / 220).floor())`.
16. **`home_screen.dart:692`** — Change the `DASHBOARD` title weight
    from `FontWeight.w800` to `FontWeight.w600` and drop `color: _t.accent`
    (use `textPrimary`; accent is over-used — complaint #3).
17. **`home_screen.dart:1959, 2322, 2505, 3757, 3764, 3846`** — Replace
    all six hardcoded `Color(0xFF...)` picks with theme tokens (
    `_t.surfaceElevated` / `_t.surface` / `_t.success.withOpacity(0.1)` per context).
18. **`home_screen.dart:2001, 2004`** — Wrap both `Text` widgets in
    `Flexible(child: ... overflow: TextOverflow.ellipsis)`. Addresses
    two of the overflow bugs.
19. **`primitives_v2.dart:603`** — `ConnListRow` `height: 48` → `36`.
    Collapse the two-line name/host Column (661-691) into a single-line
    Row: `Text(name, style: body 13/500) + Text(' · ', mono 11 tertiary) + Flexible(Text(host, mono 11 secondary, ellipsis))`.
20. **`primitives_v2.dart:935-937`** — `CommandBar` `height: 40` → `38`
    and bg `t.background` → `t.titleBarBackground`. Also
    **`primitives_v2.dart:1150-1151`** — `_CmdWinBtn` `height: 48` → `38`.

### Post-pass verification (manual, but scripted-able)

- `grep -n "Colors.black\|Colors.white" lib/screens lib/widgets` — should
  return only the two allowed cases: `textInverse` uses and pure-white
  text on accent buttons.
- `grep -n "Color(0xFF" lib/screens/home_screen.dart` — should return
  only the color-scheme preview strings (`:3070-3086` theme names).
- Visual check: toggle light↔dark rapidly. Sidebar must be obviously
  different from bg in **both** modes. 5-layer test (§7) passes in dark.

---

## 11. Deferred / future work (not part of this pass)

- **Real vibrancy**: `window_manager` + `flutter_acrylic` on Windows can
  give actual translucent sidebars. Out of scope for this pass — the tone
  approximation is enough.
- **SF font licensing**: ship `SF Pro` via `google_fonts` or embed once
  licensing is resolved for macOS builds.
- **Popover triangle pointer** (§9 item 8) — custom painter, deferred.
- **Reduce-motion preference**: macOS exposes `accessibilityDisplayShouldReduceMotion`;
  wire that to kill `AnimatedContainer` durations.
- **System accent colour on macOS**: read the user's system accent and
  override `t.accent` at runtime on Mac only — the detail that completes
  the "feels native" illusion.

---

## 12. Acceptance criteria (how we know this pass is done)

1. Light-mode sidebar is visibly lighter than light-mode content pane;
   dark-mode sidebar is visibly lighter than dark-mode content pane.
   **No black panels remain in light mode.**
2. The five-layer dark test (§7) passes.
3. No element overflows in a 1024 × 700 window (min-size baseline).
4. Every heading uses negative letter-spacing and Inter; no heading uses
   JetBrains Mono.
5. `grep Colors.black\|Colors.white` returns nothing that affects a
   theme-colour-setting path (only `textInverse` and on-accent whites).
6. Buttons / inputs / cards match the §6.9 dimension table within ±1 px.
7. Primary accent across the app is `#007AFF` (light) / `#0A84FF` (dark),
   nowhere is orange/violet accent used.

---

*End of spec — ~480 lines.*
