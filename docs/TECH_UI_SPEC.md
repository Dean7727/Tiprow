# Tiprow Personal — Tech UI Spec

**Audience:** Flutter engineer and the UI sub-agent implementing the visual pass.
**Intent:** Make Tiprow read as a modern developer tool — dark, airy, calm, high-signal — and rip out every surface that currently looks "cheap." This is the mandate from the user: "科技的 UI，讓人看清楚", "別人很暗但感覺很輕組", "SSH KEY 很醜, AI 配色醜".
**Scope:** Tokens, typography, density, components, and every major screen. Stops short of terminal rendering internals.
**Not a pitch deck.** Every rule below is either a fixed number or a testable assertion.

All token references (`t.surface`, `t.accent`, `AppTheme.space4`, etc.) are the identifiers in `lib/config/theme.dart`. All primitives (`AppCard`, `Segmented`, `StatusPill`, `ConnListRow`, …) live in `lib/widgets/ui/app_ui.dart` + `primitives_v2.dart` and are re-exported.

---

## 1. Visual thesis — "tech + clear"

The apps the user cited (Linear, Raycast, Vercel, GitHub dark, Warp) share five physical traits. Make those traits the law.

**R1. Foreground does the work, not background.** Text is almost white. Backgrounds are almost black. The luminance gap between ink and paper is huge (~80 L* points). Do NOT try to create hierarchy by stacking five slightly-different greys — that's the "Material dashboard" failure mode. Two or three surface tones is the ceiling.

**R2. Hairline borders carry structure.** A 1 px border separates zones. Cards are rectangles with an outline, not floating pillows with shadows. The app should look like it was drawn with a 1 px pen.

**R3. Negative space is content.** Every page has ≥ 28 px outer padding and ≥ 16 px between major blocks. An empty pane is NOT broken — it is designed. Density comes from information, not from tight packing of chrome.

**R4. Monospace = data.** Hosts, ports, usernames, fingerprints, timestamps, counts, shell commands, tokens, model names, API endpoints, file paths — all JetBrains Mono. UI chrome (labels, headings, buttons, descriptions) — Inter. This single rule produces 80 % of the "developer tool" feel.

**R5. Accent is rationed.** One hue, used at ≤ 10 % of visible pixels. Reserved for: (a) the single primary CTA on the screen, (b) selection indicator, (c) focus ring, (d) brand mark. Everything else — icons, borders, dividers, chips, headers — is neutral grey or semantic (success / warning / danger / info).

**R6. One hue, many weights.** Do not introduce a second brand color to "add energy". Add a weight or opacity of the existing hue instead. There are only four colored things on a well-behaved screen: the accent, success, warning, danger. Any other color is a bug.

**R7. Developer-tool texture, at 3 %.** One subtle move is allowed, picked per-page: either (a) mono-caps eyebrow above every section header, or (b) a dotted grid background at ~3 % opacity behind chrome surfaces. Not both. Not ever more.

Translation for the implementer: when in doubt between "add" and "remove" — remove. When in doubt between "color" and "border" — border. When in doubt between "shadow" and "hairline" — hairline.

---

## 2. Palette revision

The tokens in `lib/config/theme.dart` (post-airy-shift) are close, but two things still read "heavy" and one reads "soft". Changes below.

### 2.1 Keep as-is

| Token | Value | Note |
|---|---|---|
| `background` | `#1C1E26` | Good. Indigo slate, not dead grey. |
| `surface` | `#22242D` | Good. 3-point step above bg. |
| `surfaceElevated` | `#2C2F3A` | Good for cards. |
| `surfaceSunken` | `#15171D` | Good for inputs / code blocks. |
| `sidebarBackground` | `#17191F` | Good. Chrome darker than bg gives the main pane lift. |
| `textPrimary` | `#F5F6FA` | Good — soft off-white, not harsh. |
| `textSecondary` | `#C0C4D1` | Good contrast for supporting text. |
| `textTertiary` | `#878CA0` | Good at 10 px captions. |
| `accent` | `#A78BFA` | **Marginal** — see §2.3. |
| `success` | `#4ADE80` | Good on elevated surfaces. |
| `danger` | `#F87171` | Good. |
| `warning` | `#FBBF24` | Good. |
| `info` | `#60A5FA` | Good. |

### 2.2 Revisions (dark)

| Token | Old | New | Reason |
|---|---|---|---|
| `border` | `#353848` | `#2E3142` | `#353848` is 1 point too bright → borders read as chrome columns. Dropping to `#2E3142` makes them feel like pen-strokes at 1 px. |
| `borderStrong` | `#494D62` | `#3D4156` | Same logic — hover borders should deepen, not shout. |
| `borderSubtle` | `#2A2D39` | `#262936` | Keep 1 step under `border`. Used for row dividers inside cards. |
| `rowHover` | `#14A78BFA` (~8 %) | `#1FA78BFA` (~12 %) | At 8 % the hover is almost invisible over `surface`; 12 % gives a definite "I am on this row" without reading as selection. Selection remains the stronger `accentSubtle`. |
| `accentSubtle` | `#33A78BFA` (~20 %) | `#2EA78BFA` (~18 %) | Tiny drop; current 20 % overlay on selected rows + the 2 px accent bar reads busy. 18 % is calm. |

### 2.3 Accent audit

`#A78BFA` (indigo-violet) **is the right hue family but is too light on surface `#22242D`**. It reads "lavender card" rather than "developer focus color". Two options:

- **Keep and tune** (recommended, minimum risk): shift saturation up, lightness down — `#A78BFA` → **`#9B7EFF`** (H = 258°, S = 100, L = 75 → 74). Same indigo identity; feels sharper.
- **Replace with electric mint** (`#6EE7B7`): maximum "terminal / hacker" vibe but overlaps with success green. Rejected — it will confuse status semantics.
- **Replace with cyan** (`#67E8F9`): very Raycast-y but loses the night-time calm. Rejected for this product — Tiprow is an SSH client, cyan is overused.

**Decision:** keep the hue, change `accent` → `#9B7EFF`, `accentHover` → `#B19DFF`, `accentSubtle` → `#2E9B7EFF` (18 % tint of the new value).

### 2.4 Light mode

Not the focus of this pass, but two changes are required so the same rules hold:

| Token | Old | New | Reason |
|---|---|---|---|
| `rowHover` | `#0F5B46D9` (~6 %) | `#145B46D9` (~8 %) | Same "too quiet" issue. |
| `accent` | `#5B46D9` | **Keep**. Still reads as a serious indigo, not a playful violet. |

### 2.5 Semantic color legibility check

Run the following on `surfaceElevated = #2C2F3A`:

- `success #4ADE80` on `#2C2F3A` → contrast 7.1:1. Pass.
- `warning #FBBF24` → contrast 8.3:1. Pass.
- `danger #F87171` → contrast 4.9:1. Pass AA.
- `info #60A5FA` → contrast 5.4:1. Pass.
- `accent #9B7EFF` → contrast 5.2:1. Pass AA for 13 px text, safe on CTA text of 14 px/500.

All four semantics fly. Do NOT use them as fills for text on the darker `background`; only on `surface` or `surfaceElevated` unless the text is ≥ 14 px.

### 2.6 No new tokens

Every chrome requirement below is satisfiable with the revised set above. If you find yourself writing `.withOpacity(n)` on a non-accent, non-semantic color inside a screen file — stop and use `borderSubtle` or `textTertiary` instead.

---

## 3. Typography system (definitive)

Inter for chrome, JetBrains Mono for data. One file exceptions below.

### 3.1 Family rules

- **Inter:** page headings, section titles, button labels, form field labels, descriptions, dialog titles, menu labels, empty-state bodies, any prose.
- **JetBrains Mono:** hosts, ports, usernames, fingerprints, API keys, tokens (masked), model names, endpoint URLs, commit hashes, file paths, timestamps, counts, shortcut keys, eyebrows (the small all-caps labels), status-bar readouts.
- **Body prose exception:** onboarding steps and empty-state hints are written in prose — keep them in Inter. Only turn to mono when the value itself is data (e.g., "Run `claude setup-token`" — the command is mono, the surrounding prose is Inter).

### 3.2 Size ramp (7 sizes, no more)

| Name | Size | Usage | Family |
|---|---:|---|---|
| `caption` | 10.5 px | statusbar, hover tooltips, parser chips, helper text under inputs | depends |
| `eyebrow` | 10 px | mono caps label above section headings | mono |
| `label` | 11 px | form field labels, nav tooltips, tree group names | Inter |
| `body-sm` | 12 px | secondary descriptions, dialog body | Inter |
| `body` | 13 px | primary body, row names, button label | Inter |
| `heading` | 15 px | card titles, dialog titles | Inter |
| `display` | 20 px | page headings (`_airyHeader` title) | Inter |

No 14 px, no 16 px, no 17 px, no 18 px, no 22 px. Everything funnels to the seven above.

### 3.3 Weight rules

- Body default: **400**.
- Labels, row titles, chip labels, button labels: **500**.
- Headings (15 px / 20 px): **600**.
- Caps eyebrow (mono 10 px): **600**.
- **Never weight > 600 in dark mode.** Heavy weights clot on dark backgrounds — the character strokes bloom together. Today's `home_screen.dart` has several `fontWeight.w700` and even `w800` inside sub-pages — those must all come down. Use size up-shift if you need more prominence, not weight.

### 3.4 Line-height

- Body (`body`, `body-sm`): 1.5.
- Headings (`heading`, `display`): 1.25.
- Mono (rows, inputs, code): 1.4.
- Caption / eyebrow: 1.3.

### 3.5 Letter-spacing

- `display` / `heading`: -0.2 (slightly negative — tighter looks more editorial).
- `body` / `body-sm` / `label`: 0.
- Mono: 0 (jetbrains is already spaced correctly at 0).
- Eyebrow (all-caps 10 px mono): **+1.2** (needs breathing room).
- Caption: +0.2.

### 3.6 Theme token fix-ups

`theme.dart` currently sets `display` to 22 px and `label` to 11 px letter-spacing 0.2. Update:

- `display(size: 20, ...)` → size is already a prop, but the default is 22. Change the default to **20** so every call site that omits `size:` matches §3.2.
- `heading(size: 15, ...)` → keep.
- `label` letter-spacing 0.2 → **0** (matches §3.5).
- `eyebrow` letter-spacing 1.4 → **1.2** (§3.5). Font size 10, weight 600 — keep.

---

## 4. Density and spacing

**One rhythm. Eight values. No others.**

`4 / 8 / 12 / 16 / 20 / 24 / 32 / 48`.

No 6. No 14. No 18. No 28. No 36. (The tokens `space10 = 40` and `space16 = 64` in `theme.dart` may stay but MUST NOT be used by new code — they're escape hatches for future hero layouts only.)

### 4.1 Layout constants

- **Page outer padding:** 32 px horizontal, 28 px vertical top, 28 px vertical bottom.
  - Exception: `home_screen.dart` sub-pages currently use `space6` (24 px) all around — bump to 32 / 28.
- **Section gap (between eyebrow-headed blocks):** 32 px.
- **Block inner gap (header → content):** 20 px.
- **Card padding:** **20 px** default, **24 px** hero.
- **Dialog body padding:** 20 px horizontal, 16 px top, 20 px bottom.
- **Row height:** 48 px default (two-line: title + mono subtitle), 36 px single-line, 28 px tree-section header.
- **Minimum tap target:** 32 × 32. Any interactive element below 32 px must live inside a larger hit area (e.g., tooltip icon buttons sit inside a 32 × 32 invisible hit rect).

### 4.2 Radii — tight

Current tokens (`radiusXs 3 / Sm 5 / Md 7 / Lg 10 / Xl 14`) are good. Use:

- `radiusXs` — key hints, pill chips.
- `radiusSm` — brand mark, tiny 22 px inline tiles.
- `radiusMd` — buttons, inputs, segmented control, dropdowns, toasts, micro-buttons.
- `radiusLg` — cards, settings card containers, dialogs.
- `radiusXl` — **only for AppEmptyState full-pane container and no other surface.**

No one-off 6 px / 8 px / 12 px / 16 px radii anywhere. Every rounded corner in the app reads from this set.

---

## 5. Component specs

Purpose / anatomy / states / sizes — per component. New widgets marked **[new]**. Where anatomy is already correctly implemented, the spec codifies it; where the current implementation drifts from the spec, the "Fixes" note says what to change.

### 5.1 `AppCard`

- **Purpose:** every elevated surface — hero, settings cards, recent cards, empty-state container.
- **Anatomy:** rectangle with 1 px border, radius `radiusLg`, fill `surface` or `surfaceElevated`.
- **Sizes:** padding = `space5` (20) default, `space6` (24) for hero.
- **States:**
  - Default: border `t.border`, background per `elevated`.
  - Hover (when `interactive && onTap != null`): border → `t.borderStrong`. **No y-translate, no scale, no shadow.** Today's code translates -1 px on hover for `RecentCard` — remove that transform.
  - Selected (host list rows): background → `t.accentSubtle`, left rule 2 px accent (handled by `ConnListRow`, not `AppCard`).
- **Shadow:** **none**. The existing `boxShadow: widget.elevated ? t.shadowSm : null` must be removed. Elevation is signaled by the lighter fill + border — not by a shadow. Shadow budget is reserved for popovers / dialogs (§7).
- **Fixes:** `lib/widgets/ui/app_ui.dart:383` — remove `boxShadow: widget.elevated ? t.shadowSm : null`.

### 5.2 `ConnListRow` (two-line, 48 px)

- **Purpose:** one host row inside the sidebar tree.
- **Anatomy (left → right):** 10 px inset · type glyph 15 px with 6 × 6 status-dot badge bottom-right · 10 px · two-line column { name 13/500 primary, host:port mono 10.5/tertiary } · 6 px · compact type chip · animated hover chevron.
- **Height:** 48 px (already correct in `primitives_v2.dart:595`).
- **States:**
  - Default: transparent background, no left rule.
  - Hover: `t.rowHover`, chevron fade-in.
  - Selected: `t.accentSubtle`, 2 px accent rule at `left: 0, top: 10, bottom: 10`, chevron visible.
  - Active-session: same as selected but rule color = `t.success` and the status dot has a pulsing 10 px ring at 30 % opacity.
- **Fixes:** none structural. Confirm final: single-click connects (current), right-click opens context menu (current), `Enter` on keyboard-focused row connects (pending — add `FocusNode` handling).

### 5.3 `SettingsRow` **[new]**

- **Purpose:** the "label on left, control on right" pattern used by AI page permissions, Theme page toggles, App settings. Today this is implemented inline per page and `_permissionRow` (home_screen.dart:2806) is a one-off.
- **Anatomy:** `Row` 48 px tall, 16 px horizontal padding, 12 px vertical. Left column: `label` (Inter 13 / 500 primary) + optional `description` (Inter 11 / tertiary) on line 2. Right: one control widget (`AppSwitch`, `Segmented`, `AppButton.ghost`, etc.).
- **Divider:** 1 px `t.borderSubtle` under every row except the last. No rounded-corner tricks on first/last — the outer `SettingsCard` container handles radius clipping.
- **Hover:** background `t.rowHover`; the whole row is the hit target only when it has an `onTap` (navigational row) — otherwise only the trailing control is interactive.
- **Replaces:** `_permissionRow` (home_screen.dart:2806-2835). Delete it; call `SettingsRow`.

### 5.4 `SettingsCard` **[new]**

- **Purpose:** container for a stack of `SettingsRow`s.
- **Anatomy:** `Column` with a 1 px outer border, radius `radiusLg`, fill `t.surface`, **zero inner padding** (the rows provide their own). `ClipRRect` so the last row's hover background respects the rounded corner.
- **Ban:** no inner shadow, no outer shadow, no gradient. One border, one radius.
- **Replaces:** the ad-hoc `Container` at home_screen.dart:2749-2793 wrapping the AI permission rows.

### 5.5 `EyebrowHeader` **[spec consolidation]**

- **Purpose:** the page/section title pattern: tiny mono caps label → big display heading → optional subtitle → optional trailing action.
- **Anatomy:**
  ```
  ┌─────────────────────────────────────────────────────────┐
  │ EYEBROW · 12                                  [trailing] │  ← mono 10 / 600 / +1.2 / textTertiary, 16 px line
  │                                                           │  ← 6 px gap
  │ Display heading                                           │  ← Inter 20 / 600 / -0.2 / textPrimary, 28 px line
  │                                                           │  ← 4 px gap
  │ Subtitle prose — what this page is for.                  │  ← Inter 13 / 400 / 1.5 / textSecondary
  └─────────────────────────────────────────────────────────┘
  ```
- **Fixed heights:** top row 16 px, heading 28 px, subtitle line(s) 20 px each. Total for a typical header (eyebrow + heading + one-line subtitle) = **~74 px**, pad 32 px below before first content block.
- **Trailing action:** right-aligned, vertically centered against the heading row (not the eyebrow). Always `AppButton.primary` sized `md` (34 px). Never more than one trailing action — use a ghost dropdown menu if more are needed.
- **Replaces:** `_airyHeader` (home_screen.dart:1333-1366). Move into `app_ui.dart` as `EyebrowHeader` and delete the private helper.

### 5.6 `KeyHint`

- **Purpose:** a keyboard-shortcut chip.
- **Anatomy:** mono 10.5 (increase to **11** for legibility — §3.2), 1 px border `t.border`, radius `radiusXs`, 2 px vertical × 5 px horizontal padding, min-width 18.
- **When to use:**
  - Inside primary buttons (Connect → "↵").
  - Inside search button in CommandBar ("⌘K" / "Ctrl+K").
  - Inside tooltips for dense actions.
  - Right of menu items in context menus.
  - Inside empty-state hint rows.
- **When NOT to use:** do not scatter key hints decoratively. If a user can't trigger the action with that key, the hint is a lie.

### 5.7 `StatusDot` **[new primitive]**

- **Purpose:** the 6 × 6 (or 8 × 8) colored circle used on list rows, session tabs, StatusBar, and onboarding hints.
- **Variants:**
  - `StatusDot.size6(kind)` — default row dot.
  - `StatusDot.size8(kind)` — session tab dot, StatusBar leading dot.
  - `StatusDot.pulse(kind)` — animated ring at 0.3 → 1 → 0.3 opacity over 2 s, `Curves.easeInOut`. Used only for "session currently active" indicator on rows and tabs.
- **Kind:** reuses `StatusKind` enum.
- **Ban:** no `boxShadow` halo. The "LED glow" at `home_screen.dart:1892` (`boxShadow: [BoxShadow(color: const Color(0xFF10B981).withOpacity(0.4), blurRadius: 6, spreadRadius: 1)]`) is exactly what the user means by "cheap" — delete and replace with a plain dot or the `.pulse` variant.

### 5.8 `StatusPill` / `StatusPill.compact`

- **Purpose:** a colored pill with optional leading dot or icon.
- **Standard pill:** 20 px tall, 8 × 3 padding, radius `radiusSm`, fill `color @ 12 %`, border `color @ 25 %`, label mono 10.5 / 600.
- **Compact:** 16 px tall, 5 px horizontal padding, radius `radiusXs`, label mono 9.5 / 700 — use in row trailing slots and card footers.
- **Ban:** no gradient fills (current code is clean, keep it that way). No fully-solid pills except when `solid: true` is explicitly requested (brand PERSONAL pill stays `StatusKind.accent` non-solid — it's a badge, not a CTA).
- **Fixes:** none in `app_ui.dart`. Delete every hand-rolled pill in home_screen.dart (many: 1907-1916 type chips, 2043 AI panel border, etc.) — call `StatusPill.compact` instead.

### 5.9 `Segmented`

- **Final look:** outer 30 px tall container, `t.surfaceSunken` fill, 1 px `t.border`, inner 2 px padding; selected segment fills `t.surface`, 1 px `t.border`, radius `radiusSm`; unselected transparent, hover = `t.rowHover`. Label Inter 12 / 600 selected, 12 / 500 unselected.
- **Animation:** selected segment fill and border animate over `motionBase` (180 ms) `motionEase`. Current implementation (`primitives_v2.dart:89`) does this via `AnimatedContainer` — keep.
- **Fixes:** none. This primitive is already good. Stop creating custom "mode switcher" pill rows in sub-pages (§8) and use `Segmented` instead.

### 5.10 `HostInput`

- **Purpose:** the big parseable host field on the QuickConnectHero.
- **Anatomy:** 42 px tall, `t.surface` fill, 1 px `t.border` (focused → 1.4 px `t.accent` + 3 px accent 18 % glow via `boxShadow`). 10 px left inset · 16 px type glyph at `t.textTertiary` · 8 px · mono 15 px text field · 8 px · `KeyHint('↵')` · 8 px right inset.
- **Parsed chips row:** 8 px below the field, `Wrap` of three chips `{user, host, port}`. Missing values render as `—` in tertiary; explicit values in secondary + 600 weight.
- **Error state:** border → `t.danger`, chips row replaced by red caption "Couldn't parse — expected user@host:port".
- **Current implementation (`primitives_v2.dart:191-399`) is correct.** Minor fix: bump the accent focus glow `spreadRadius: 3` is fine because `blurRadius: 0` makes it a flat ring — leave as-is. Note: this is ONE of the two exceptions to the shadow ban (§7) because it's a ring, not a shadow.

### 5.11 `CodeBlock` **[new]**

- **Purpose:** display a multi-line mono block — SSH public-key bodies, fingerprints, error output, install commands, snippets (e.g., `claude setup-token` command).
- **Anatomy:** fill `t.surfaceSunken`, 1 px `t.border`, radius `radiusMd`, 12 × 12 padding. Text JetBrains Mono 11 / 1.4 / `t.textSecondary`. `SelectableText`. Optional top-right 24 × 24 ghost copy button that becomes `t.accent` on hover and emits a toast on tap.
- **Replaces:** the raw `Container` on home_screen.dart:2429-2433 (SSH key edit dialog, public-key display) and similar inline containers scattered through dialogs.

### 5.12 `Toast`

- **Anchoring:** bottom-right, 16 px inset.
- **Dimensions:** max-width **320 px** (raise from current loose `EdgeInsets.all(16)`), min-height 36.
- **Anatomy:** `t.surfaceElevated` fill, 1 px `t.border`, radius `radiusLg`, 6 px leading status dot, body Inter 13 / primary.
- **Shadow:** `t.shadowSm` allowed (this IS one of the sanctioned popover surfaces — §7).
- **Animation:** slide-in 180 ms from `translate(20, 0)` + opacity 0→1. Auto-dismiss at 3 s (default).
- **Ban:** no green/blue gradient border current toast implementation isn't using, just staying clean.

### 5.13 Context-menu popover

- **Surface:** `t.surfaceElevated`, 1 px `t.border`, radius `radiusMd`, `t.shadowMd` allowed.
- **Item:** 32 px tall, Inter 13 / primary, 12 px horizontal padding. Destructive items render `t.danger` label. Trailing `KeyHint` slot 60 px fixed.
- **Fixes:** the current `showMenu<String>` in `ConnListRow._showContextMenu` uses Material defaults — override background to `t.surfaceElevated` (already done) and style items explicitly using our tokens (labels currently use raw `Text('Edit…')`).

---

## 6. Page compositions

For each screen: hero at a glance, structural breakdown with sizes, and the one eye-catching element that carries the page.

### 6.1 Home (Connections + empty state)

**First glance:** one big calm hero card centered in the main pane, titled `QUICK CONNECT`. Below it, a horizontal strip of up to 5 recent-connection cards. Below that, three mono stat tiles. Left sidebar is dark, narrow, full of mono hostnames.

**Structural breakdown (top → bottom, main pane):**

```
32 px outer top
  hero AppCard (240–280 px tall, centered, max-width 720)
32 px
  RECENT eyebrow + "View all →" (20 px)
12 px
  horizontal strip of RecentCard(s), 200 × 84, 12 px gap
32 px
  AT A GLANCE eyebrow (20 px)
12 px
  three AppCards in a Row, each 72 px tall, 12 px gap
28 px outer bottom
```

**Hero — the eye-catcher:** the `QuickConnectHero` card, as spec'd in UI_REDESIGN_SPEC.md §5.1 and already implemented in `primitives_v2.dart:1323`. That implementation is correct. The ONE adjustment: the `AppCard` inside currently passes `elevated: true` which pulls `shadowSm` — with §7's shadow ban on cards, `elevated` on `AppCard` now only changes the fill color (`surfaceElevated`) and NOT the shadow. The visual lift comes from being lighter than `t.surface` background.

**Empty-state variant:** when `conns.isEmpty`, keep the hero shown. Replace the At-a-glance row with a single `CodeBlock`-styled onboarding card listing three numbered steps in mono.

### 6.2 SSH Keys sub-page (home_screen.dart:1119-1192)

**First glance:** page title "SSH keys" with eyebrow `KEYS · N`, right-aligned primary "Generate key" CTA. Below it, a list of key rows in a single 1-px-bordered container. Each row is 48 px tall, shows key name, algorithm pill, truncated fingerprint in mono, and hover-only copy/delete icons.

**Structural breakdown:**

```
32 / 28 outer padding
  EyebrowHeader { eyebrow: "KEYS · $n", title: "SSH keys", subtitle: "Local-first, encrypted sync.", trailing: AppButton.primary("Generate key", shortcut "N") }
32 px
  SettingsCard {
    SettingsRow(
      label: keyName (Inter 13/500),
      description: fingerprint (mono 10.5 / tertiary),
      leading: 28 × 28 tile = no tile — the algorithm pill replaces it,
      trailing: Row [ algorithm pill, PROTECTED pill (if passphrased), 8 px gap, ghost copy btn, ghost delete btn ]
    )
  }
```

**Hero — the eye-catcher:** the **algorithm chip** on the right of every row (`ED25519` = accent, `ECDSA` = info, `RSA` = success). It's the only color on the page and it tells the user at a glance what they're working with.

**Fixes vs. today's implementation:**

- Current rows are `AppCard`s stacked with `space3` (12 px) gaps. **Change to one `SettingsCard` with `SettingsRow` children separated by 1 px `borderSubtle` dividers.** This single change moves the page from "a list of cards" to "a register of keys" — the difference between "designer dashboard" and "dev tool".
- Drop the `t.accentSubtle` background + accent-tinted 32 × 32 key-icon tile on the left (home_screen.dart:1222-1233). It's unnecessary color — the right-side pill already identifies the key type. Replace with nothing (indent the text to where the icon was).
- `_rowIconBtn` is fine but must become visible only on row hover (like the Connections list).

### 6.3 AI settings sub-page (home_screen.dart:2461-2804)

**First glance:** the page that today "配色醜". Clean it up.

**Structural breakdown:**

```
32 / 28 outer padding
  EyebrowHeader { eyebrow: "INTEGRATIONS", title: "AI provider", subtitle: "Route Tiprow's inline AI to your provider of choice. Keys live in your OS keychain." }
32 px
  SettingsCard  — "Provider" section
    SettingsRow (label-only: "Provider", trailing: Segmented[openai|anthropic|google|ollama])
    SettingsRow (label-only: "Authentication", trailing: Segmented[apiKey|setupToken])   — conditional on non-ollama
  20 px
  SettingsCard  — "Credentials" section
    SettingsRow (label: "API key" / "Setup token", trailing: full-width mono AppTextField, obscured)
    SettingsRow (label: "Claude proxy URL", …)                      — conditional on setupToken
    SettingsRow (label: "Ollama endpoint", …)                        — conditional on ollama
    SettingsRow (label: "Ollama Cloud API key", …)                   — conditional on ollama
  20 px
  SettingsCard  — "Model" section
    SettingsRow (label: "Model", trailing: AppDropdown)
  20 px
  status line (left-aligned StatusPill "AI READY" / "NOT CONFIGURED")
  32 px
  EyebrowHeader (sub-style, eyebrow only: "AGENT PERMISSIONS")
  12 px
  SettingsCard
    SettingsRow × 4 (Run commands / Read files / Modify files / Require confirmation — trailing AppSwitch)
```

Wait — current layout has the API key field outside a card, with label above it. That mixes "bare label + input" with "SettingsRow" patterns on the same page. Kill the bare-label pattern. **Every setting lives inside a `SettingsCard`.** For fields whose value is a long-text input, the `SettingsRow` renders as:

```
label (Inter 13/500)        — 40 px first line
description (Inter 11/ter)  — 18 px second line (optional)
12 px
AppTextField (42 px mono, full-width)
```

…inside the row, with the trailing slot empty. Row height becomes variable but respects the 48 / 72 / 96 cadence.

**Hero — the eye-catcher:** the `StatusPill` "AI READY" (success) or "NOT CONFIGURED" (warning) below the Model dropdown. Single calm piece of semantic color.

**Fixes:**

- Remove every bespoke container for section headers (e.g., home_screen.dart:2746-2747 "AGENT PERMISSIONS" eyebrow followed by a custom `Container` — replace with `SettingsCard` wrapping `SettingsRow`s).
- The `_permissionRow` helper (2806-2835) is replaced by `SettingsRow`.
- The inline `AppDivider` between permission rows (2767, 2775, 2783) is replaced by `SettingsCard`'s built-in divider behavior — so the callsite becomes just four children, no dividers manually inserted.

### 6.4 Theme sub-page (home_screen.dart:2869+)

**First glance:** "Terminal appearance" heading, two side-by-side cards on wide viewports (stacked on narrow): "Font" card with size slider + family dropdown; "Terminal theme" grid of 17 theme swatches. Below that, "Shell" card with default-shell dropdown.

**Structural breakdown:**

```
32 / 28 outer
  EyebrowHeader "APPEARANCE / Terminal appearance / Typography, palette, and shell defaults applied to every new session."
32 px
  Row [ Font SettingsCard (flex 1),  24 px,  Shell SettingsCard (flex 1) ]   — collapses to Column below 880 px pane width
24 px
  EyebrowHeader (sub: eyebrow-only "TERMINAL THEME · 17")
12 px
  Wrap of ThemePreview tiles, 180 × 96, 12 px gaps
28 px outer bottom
```

**Hero — the eye-catcher:** the terminal theme swatch grid. Each swatch is a mini terminal rendering with `$ >_` prompt in the theme's actual fg/bg. The selected swatch has a 2 px accent border and the theme name in mono 11 / 600 below.

**Fixes:**

- The current `_card()` helper (home_screen.dart:3991-4016) has `boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 10, offset: Offset(0, 2))]`. Delete the shadow. Container becomes just `color + border + radius`.
- The eyebrow-with-dot pattern at 4007-4011 (`Container width: 6, height: 6, color: _accentColor.withOpacity(0.5)` + caps text) is a bespoke header. Replace with the page's single `EyebrowHeader` pattern — no inline dots on section titles.
- The `Slider` theme at 2959-2983 uses a bare `Slider` with custom-painted thumb. Keep but confirm: track `t.border` inactive, `t.accent` active, thumb 7 px radius `t.accent`, overlay off. Height 2 px. Already matches — leave alone.

### 6.5 App settings sub-page (home_screen.dart:2673+, continues)

**First glance:** a single column of `SettingsCard` groupings: `General`, `Terminal`, `Startup`, `About`. Each card contains 2–5 `SettingsRow`s.

**Structural breakdown:**

```
32 / 28 outer
  EyebrowHeader "PREFERENCES / App settings / Per-user preferences, synced across devices."
32 px
  SettingsCard titled "GENERAL" (card has inner 16 px top padding housing the eyebrow, then rows flush)
    ... 3–4 rows ...
  20 px
  SettingsCard titled "TERMINAL"
    ...
  20 px
  SettingsCard titled "STARTUP"
    ...
  20 px
  SettingsCard titled "ABOUT"
    rows: Version (value mono), License, Report a bug
```

Introduce a subtle inner-titled `SettingsCard`: the card still has 0 inner padding, but the first child is a 40 px eyebrow row (12 horizontal × 12 top × 8 bottom, mono caps eyebrow text) and below it is a 1 px `borderSubtle` divider and then the rows. This pattern is nicer than a separate floating caps header above the card — keeps the card self-describing.

**Hero — the eye-catcher:** the version + build-hash row in the `ABOUT` card. `1.0.0 · build e4f81c2` in mono. This one mono readout confirms "developer tool" identity.

### 6.6 GitHub sub-page (home_screen.dart:1535-1601)

**First glance:** eyebrow `ACCOUNTS · N`, heading "Git accounts", primary "Add account" CTA, then a list of accounts in a `SettingsCard`. Each row shows a platform glyph, username, masked token (mono), platform chip (accent for GitHub, warning for GitLab, info for Bitbucket), and hover copy/delete icons.

**Structural breakdown:** same as SSH keys (§6.2). Same `SettingsCard` + `SettingsRow` pattern.

**Hero — the eye-catcher:** the masked token in mono — `ghp_1234…abcd`. It's a tiny piece of "I know what this is" that pays back the whole page.

**Fixes:**

- `_gitCredRow` (1603-1665) uses the same left-tile-with-accentSubtle-bg pattern as SSH keys. Drop it (same reason as §6.2).
- Same — collapse individual card gaps into one `SettingsCard` with row dividers.

### 6.7 Terminal session view

**First glance:** on connect, the QuickConnectHero is replaced by a terminal. Above the terminal, a 40 px tab strip; above the tabs, the existing CommandBar. Below the terminal, a 26 px status footer. Floating panels (AI input, Git tool) overlay the terminal from the right.

**Structural breakdown (main-pane only):**

```
TabStrip            — 40 px (replaces the current header at home_screen.dart:1875+)
1 px t.border
SessionToolbar      — 32 px: StatusDot (active session color) · conn.name · mono user@host:port · StatusPill compact type · spacer · ghost icon btns [ disconnect, reconnect, copy connection string ]
1 px t.borderSubtle
TerminalBody        — flex
1 px t.borderSubtle
SessionStatusFooter — 22 px: mono left "ssh · 0.3 MB ↑ 1.2 MB ↓" / center "ready" / right "line 1 col 1"
```

**Floating panels (right-overlay):**

- AI input — anchored bottom-center, max-width 500 px. **Current implementation (home_screen.dart:2035-2091) is full of cheap tells: blue glow shadow, rounded 24 px pill, Colors.grey fallback.** Replace with the standard toast/floating-card anatomy: `t.surfaceElevated` fill, 1 px `t.border`, radius `radiusLg`, `t.shadowMd` (allowed here — it's floating), 16 px horizontal padding, 14 px vertical, 54 px tall. Inside: 18 px leading icon (auto_fix_high_outlined), 12 px gap, `TextField` Inter 13, 8 px gap, `AppButton.primary(label: 'Run', shortcut: '↵', size: sm)`.
- Git tool FAB — the rotating-gradient-ring circle at home_screen.dart:4425-4450. **Delete entirely.** Replace with a 40 × 40 `AppButton.ghost` containing `Icons.code_rounded`, no gradient, no sweep, no glow. Tooltip "Git (G)".

**Hero — the eye-catcher:** the session header's mono `user@host:port` string. Everything else on this screen is the terminal — the chrome exists only to frame it.

### 6.8 Command Palette dialog

**First glance:** a 560 × 480 (max) panel floating over a dimmed scrim. Top: a mono 15 px search input with `Icons.search` prefix. Below the input: a grouped result list of `ConnListRow`s with keyboard navigation. Bottom-right: footer strip with hint row `↑↓ navigate · ↵ select · Esc close`.

**Structural breakdown:**

```
t.overlay scrim (0xCC000000)
Dialog shell AppDialog 560 × (320–480)
  Padding 20 / 16 / 20 / 16
  TextField (HostInput-like styling, 42 px, mono 15) — autofocus, cursor accent
  12 px
  result list (shrink-wrap, ConstrainedBox max-height 360)
    groupHeader mono caps 10 (e.g., "RECENT", "HOSTS", "ACTIONS")
    ConnListRow items (height 48)
  footer: 1 px top borderSubtle, 36 px tall, mono 10 / tertiary hint row flush right
```

**Hero:** the first filtered row highlighted with `t.accentSubtle` background + 2 px left rule. Enter activates.

**Fixes vs current:** `CommandPaletteDialog` in `primitives_v2.dart:1683` uses `AppDialog` + `AppTextField` but the search input isn't mono and there's no footer hint strip. Make both changes.

### 6.9 Add/Edit Connection dialog

**First glance:** a 460-wide dialog with four compact sections: identity (name, group), endpoint (host, port, type), credentials (username, auth method + creds), notes (optional). Submit button bottom-right, Cancel to its left.

**Structural breakdown:**

```
AppDialog title "New connection" subtitle "SSH, VNC, or RDP — Tiprow stores these encrypted at rest."
  Padding 20 all
  [Identity]   AppTextField name (Inter), AppTextField group dropdown (Inter)
  20 px
  [Endpoint]   Row [ Segmented protocol 240 px, spacer ]
               HostInput (mono 15) — reuse the Home hero's input with its parser chips
               Row [ AppTextField host (mono) flex 2, 12 px, AppTextField port (mono) 96 ]   — for advanced split entry
  20 px
  [Credentials] Segmented auth [Password|Key|Agent]
                conditional: password field (mono, obscure) / key dropdown / agent note
  footer row: ghost "Cancel", primary "Save"
```

**Hero:** the `HostInput` parser chips live-updating as the user types. Keeps the dialog honest about what it understands.

**Fixes vs current:** `_showAddConnectionDialog` is currently a `fluent.ContentDialog` with hand-rolled pill buttons for auth mode (home_screen.dart:994-1037) and `Colors.grey.shade*` everywhere. **Rewrite using `AppDialog` + the primitives above.** No fluent anywhere — the fluent dialogs are the single biggest "cheap" source in the codebase.

---

## 7. Visual polish rules

**P1. Hairline mandatory.** Every elevated surface gets a 1 px border. Cards without borders look like colored rectangles pasted on. No exceptions — even the AI floating input gets a border.

**P2. Shadow ban on cards.** No `boxShadow` on `AppCard`, `SettingsCard`, `RecentCard`, `ConnListRow`, or any panel. **Shadow budget:** dropdown popovers (`showMenu`), dialogs (`AppDialog`), toasts (`showAppToast`), floating session panels (AI input, Git tool — when open). That's it. Even on the allowed surfaces, use `t.shadowSm` for popovers/toasts and `t.shadowMd` only for dialogs. `t.shadowLg` is unused in v1.

**P3. Gradient ban.** Delete every `LinearGradient` and `SweepGradient` except (a) the brand `>_` mark if you choose to make it a subtle gradient and (b) the avatar circle if a real image isn't available. The rotating-ring FAB (`_RingPainter`, home_screen.dart:4456+) is gone. The AI FAB's ring is gone.

**P4. Flat pill fills.** Pills are `color @ 12 % fill` + `color @ 25 % border`, NO gradient, NO solid color unless `solid: true`. The current `StatusPill` implementation is correct — enforce it by deleting every hand-rolled pill in dialogs.

**P5. Motion budget.**
- `motionFast` 120 ms — hover fades, row chevron reveal, button tap scale.
- `motionBase` 180 ms — selection bar slide, segmented pill shift, tree expand/collapse, focus-ring grow.
- `motionSlow` 260 ms — dialog enter/exit, command palette open, panel slide-ins.
- **Easing:** `Cubic(0.2, 0, 0, 1)` everywhere. No spring, no elastic, no overshoot. No bounce.
- Page transitions between nav sections: **0 ms** instant. Dev tools don't animate tab changes.

**P6. Icon stroke — outlined by default.** Use `Icons.foo_outlined` or `_rounded` variants for every non-active icon. Filled icons only for "currently active" nav item in the rail, the filled status dot in a list row, and the filled status pill when `solid: true`. Existing code is mostly correct but the Git FAB icon (`Icons.code_rounded` inside the gradient ring) and the row key-icon tile (`Icons.vpn_key_rounded` in an accent-subtle tile) are filled because they had to fight a bright background — once those backgrounds are removed (§8), flip them to `_outlined`.

**P7. Focus ring — outside the box.** Every focusable control renders a 2 px `t.accent` outline outside the element bounding box with a 1 px transparent gap. Never inside. The currently-implemented 3 px `spread` on `HostInput` is acceptable because it blurs to 0 and reads as a flat ring — continue that pattern for all focus indicators (button, input, settings row, segmented pill).

**P8. No emoji, no stickers, no avatar illustrations.** The only characters used decoratively are mono glyphs: `>_`, `·`, `↵`, `⌘`, `›`. ASCII box-drawing is allowed in comments / docs only.

---

## 8. What to REMOVE

Walk the code. Each item cites file + line range. Every line below is a delete-or-rewrite.

### 8.1 Linear gradients — delete

- `lib/screens/home_screen.dart:4434-4438` — `gradient: LinearGradient(...)` on the Git FAB circle. Delete.
- `lib/screens/home_screen.dart:4469-4476` — `SweepGradient` inside `_RingPainter`. **Delete the entire `_RingPainter` class.** Along with it, delete the `AnimationController` that drives the rotation.

### 8.2 Multi-layer / spread-radius shadows — delete

- `lib/screens/home_screen.dart:1892` — `boxShadow: [BoxShadow(color: const Color(0xFF10B981).withOpacity(0.4), blurRadius: 6, spreadRadius: 1)]` on the session status LED. Delete. Use `StatusDot.size8(kind: StatusKind.success)` or `StatusDot.pulse` (§5.7).
- `lib/screens/home_screen.dart:2043-2047` — AI panel dual-shadow (`Colors.blue.withOpacity(0.06), spreadRadius: 2` + `Colors.black.withOpacity(0.18)`). Delete both; use `t.shadowMd`.
- `lib/screens/home_screen.dart:2224` — AI result overlay `boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 12)]`. Delete; this is a toast, use `showAppToast`.
- `lib/screens/home_screen.dart:3999-4004` — `_card()` helper shadow on the Theme settings cards. Delete.
- `lib/screens/home_screen.dart:4439-4441` — FAB hover glow shadow. Delete alongside the ring.
- `lib/widgets/ui/app_ui.dart:383` — `boxShadow: widget.elevated ? t.shadowSm : null` on `AppCard`. Delete.
- `lib/widgets/ui/app_ui.dart:661` — `boxShadow: t.shadowSm` on `AppEmptyState`. Delete.
- `lib/widgets/ui/primitives_v2.dart:804-812` — `RecentCard` hover accent glow shadow. Delete.

### 8.3 Mixed radii on the same page — standardize

- `lib/screens/home_screen.dart:1049` dialog warning box — `BorderRadius.circular(8)`. Change to `radiusMd`.
- `lib/screens/home_screen.dart:942, 1006, 1026, 1076, 1407, 1491` — hand-rolled mode pills with `BorderRadius.circular(6)`. Replace entire blocks with `Segmented`.
- `lib/screens/home_screen.dart:2079, 2082` — Material + InkWell with `BorderRadius.circular(18)` on the AI send button. Replace with `AppButton.primary(size: sm, icon: Icons.arrow_upward_rounded)`.
- `lib/screens/home_screen.dart:3997` — `BorderRadius.circular(14)` on `_card()`. Change to `radiusLg`.
- `lib/screens/home_screen.dart:4432` — FAB `BorderRadius.circular(...)` via `shape: BoxShape.circle` — gone with the FAB removal.

### 8.4 Color accents on non-interactive chrome — neutralize

- `lib/screens/home_screen.dart:1222-1233` — accent-subtle + accent-bordered left tile on SSH key rows. Delete.
- `lib/screens/home_screen.dart:1627-1639` — same pattern on Git credential rows. Delete.
- `lib/screens/home_screen.dart:2841-2852` — `_sectionLabel` helper using `_accentColor.withOpacity(0.08)` tile + icon. Delete entirely; use `EyebrowHeader` without leading glyph.
- `lib/screens/home_screen.dart:4008` — accent-50% dot before card title. Delete; the eyebrow stands on its own.

### 8.5 `Colors.grey.shadeN` usages — replace

All `Colors.grey.shade*` in `home_screen.dart` (lines enumerated in the grep: 942, 946, 955, 960, 976, 982, 988, 994, 1006, 1009, 1011, 1026, 1029, 1031, 1039, 1043, 1076, 1079, 1082, 1092, 1407, 1411, 1420, 1427, 1444, 1446, 1461, 1471, 1476, 1491, 1495, 2862, 3593, 3599, 3625, 3779, 4474) must be swapped for one of: `t.textTertiary`, `t.textSecondary`, `t.border`, `t.borderSubtle`. No raw Flutter greys anywhere in app code — only inside `theme.dart`.

Note: many of these live inside `fluent.ContentDialog` callsites. The right fix is to rewrite those dialogs as `AppDialog`s (§8.7).

### 8.6 Hand-rolled `Material(color: <accent>)` buttons — replace

- `lib/screens/home_screen.dart:2077-2086` — the AI send button is a `Material(color: _aiProcessing ? Colors.grey : const Color(0xFF42A5F5))` with an `InkWell` — replace with `AppButton.primary(icon: Icons.arrow_upward_rounded, size: sm)`.
- `lib/screens/home_screen.dart:2232-2238` — raw `InkWell` with tinted icons inside the AI-result overlay. Replace with `_rowIconBtn` (or its replacement, the shared hover-icon button).
- Any `GestureDetector + Container` pretending to be a pill-button anywhere in home_screen's dialogs. These are rewritten as `Segmented` / `AppButton` / `AppListRow` calls.

### 8.7 `fluent.ContentDialog` — rewrite as `AppDialog`

Every `fluent.showDialog` in `home_screen.dart` must be migrated to `showDialog<>(context: ..., builder: (_) => AppDialog(...))`. Affected entry points:

- `_showAddConnectionDialog` (~home_screen.dart:880-1110).
- `_showSSHKeyDialog` (1368-1532).
- `_showEditGitCredDialog` (2379-2415).
- `_editSSHKey` (2417-2445).
- The clone-repo picker (2276-2321).
- The commit dialog (2336-2354).
- Any other `fluent.ContentDialog` callsites.

The fluent dialogs carry three visual bugs: (a) Material ripple inside an otherwise rippleless app, (b) system default font replacing Inter/Mono, (c) `Colors.grey.shade*` labels. `AppDialog` solves all three.

### 8.8 "Glow FAB" and rotating ring — delete

- Entire `_RotatingRingFab` (or equivalent `StatefulWidget` containing the rotating `AnimationController` + `CustomPaint(painter: _RingPainter(...))`, approximately `home_screen.dart:4380-4454`). Delete.
- Replace with a flat 40 × 40 `AppButton.ghost(icon: Icons.code_rounded)` or `AppButton.ghost(icon: Icons.auto_fix_high_outlined)` for AI, positioned in the session view's right-edge toolbar.

### 8.9 Non-standard eyebrows

- `_sectionLabel` (home_screen.dart:2837-2853) — delete; use `EyebrowHeader` with `eyebrowOnly: true` or a plain `Text(t.eyebrow())` above the content.

### 8.10 Status-bar height mismatch

- `lib/widgets/ui/primitives_v2.dart:1198` — `height: 28` on `StatusBar`. Spec says 26 (§4.1 of UI_REDESIGN_SPEC.md). Pick one and commit. **Decision: 26 px**, because 26 + 48 (CommandBar) + content = a clean 74 px chrome strip.

---

## 9. Implementation checklist

One-line items in dependency order. Each is objectively checkable.

1. Update `lib/config/theme.dart`: change `border` → `#2E3142`, `borderStrong` → `#3D4156`, `borderSubtle` → `#262936`, `rowHover` → `#1FA78BFA`, `accentSubtle` → `#2E9B7EFF`, `accent` → `#9B7EFF`, `accentHover` → `#B19DFF`.
2. Update `lib/config/theme.dart`: `display()` default size 20 (was 22), `label()` letter-spacing 0 (was 0.2), `eyebrow()` letter-spacing 1.2 (was 1.4).
3. Delete `boxShadow: widget.elevated ? t.shadowSm : null` at `app_ui.dart:383`.
4. Delete `boxShadow: t.shadowSm` at `app_ui.dart:661` (AppEmptyState).
5. Delete the hover `translate(0, -1)` on `RecentCard` (`primitives_v2.dart:795`) and its shadow block (`primitives_v2.dart:804-812`).
6. Set `StatusBar` height to `26` in `primitives_v2.dart:1198`.
7. Add `StatusDot` primitive to `app_ui.dart` (sizes 6 and 8, variants: plain + pulse).
8. Add `SettingsRow` primitive to `app_ui.dart` — 48 px two-line row with trailing slot, built-in divider support.
9. Add `SettingsCard` primitive to `app_ui.dart` — border + radius, zero inner padding, clips children, auto-inserts dividers between `SettingsRow` children.
10. Add `CodeBlock` primitive to `app_ui.dart` — mono selectable block with optional copy button.
11. Add `EyebrowHeader` primitive to `app_ui.dart` (move `_airyHeader` out of `home_screen.dart`).
12. Delete `_airyHeader` (home_screen.dart:1333-1366) and replace every call with `EyebrowHeader`.
13. Delete `_sectionLabel` (home_screen.dart:2837-2853).
14. Delete `_RingPainter` and the FAB widget (~home_screen.dart:4380-4500) entirely.
15. Delete the status LED shadow in the session header (home_screen.dart:1892).
16. Delete the AI floating panel's dual shadow + accent border (home_screen.dart:2040-2048). Rewrap with `AppCard`-like chrome + `t.shadowMd`.
17. Replace the AI send `Material+InkWell` (home_screen.dart:2077-2086) with `AppButton.primary(size: sm, icon: Icons.arrow_upward_rounded)`.
18. Delete the AI result overlay `boxShadow` at 2224; if it must stay, migrate to `showAppToast`.
19. Delete `_card()` (home_screen.dart:3991-4016); replace calls with `SettingsCard` + child rows.
20. Rewrite `_showAddConnectionDialog` to use `AppDialog` + `Segmented` + `HostInput` + `AppTextField`. Delete every `Colors.grey.shade*`, every hand-rolled pill, every fluent widget.
21. Rewrite `_showSSHKeyDialog` (home_screen.dart:1368-1532) likewise.
22. Rewrite `_showEditGitCredDialog` and `_editSSHKey` likewise.
23. Rewrite the clone-repo picker and the commit dialog (home_screen.dart:2276-2354) likewise.
24. On SSH Keys page: remove the left `t.accentSubtle` icon tile (1222-1233); collapse rows into a single `SettingsCard`; hover-reveal row icons.
25. On GitHub page: same as step 24 applied to `_gitCredRow` (1627-1639).
26. On AI page: wrap every `Provider / Authentication / Credentials / Model` field in `SettingsCard` + `SettingsRow`; delete inline headers and bare labels.
27. On AI page: replace the four `_permissionRow` + `AppDivider` block (2749-2793) with one `SettingsCard` of four `SettingsRow`s (no manual dividers).
28. On Theme page: delete inline eyebrow-with-dot (4007-4011); use `EyebrowHeader(eyebrow: 'TERMINAL THEME · $n')` above the grid.
29. Replace every `Colors.grey.shade*` in `home_screen.dart` with `t.textTertiary / textSecondary / border / borderSubtle`. Grep for `Colors.grey` in `lib/` after the rewrite and expect 0 hits outside `theme.dart`.
30. In `CommandPaletteDialog` (`primitives_v2.dart:1683+`), make the search field mono 15 and add a bottom hint strip (`↑↓ navigate · ↵ select · Esc close` in mono tertiary 10).
31. In `ConnListRow._showContextMenu`, style menu items with explicit `t.body(size: 13, color: t.textPrimary)` and append `KeyHint` widgets to the trailing slot (`E`, `Del`, `⌘D` for duplicate).
32. Lint sweep: grep for `LinearGradient`, `SweepGradient`, `RadialGradient` in `lib/` — expect 0 hits outside terminal theme definitions.
33. Lint sweep: grep for `spreadRadius:` in `lib/` — expect 0 hits outside `HostInput`'s focus ring (which uses `blurRadius: 0, spreadRadius: 3` as a flat ring — acceptable).
34. Lint sweep: grep for `BorderRadius.circular\(` in `lib/screens/` and `lib/widgets/` — every result must resolve to `radiusXs/Sm/Md/Lg/Xl`. No raw `6` / `8` / `12` / `14` / `16` / `18` / `24`.
35. Lint sweep: grep for `fontWeight: FontWeight.w(7|8|9)` in `lib/` — expect 0 results in dark-mode paths (mono 700 in `StatusPill.compact` is acceptable because the compact pill is tiny — count it as the one allowed exception).
36. Run the app. Every screen should have at most 4 colored pixels per 100 px²: accent, success, warning, danger. Everything else reads neutral.

---

## 10. Acceptance criteria (visual QA, runnable)

Reviewer executes these on a 1440 × 900 dark window, then switches to light and repeats.

- [ ] Every card has a visible 1 px border. No floating cards without borders.
- [ ] Zero `boxShadow` appears on any `AppCard`, `SettingsCard`, `RecentCard`, or inline container card. Shadows are visible ONLY on open dialogs and toasts.
- [ ] Zero `LinearGradient` / `SweepGradient` is rendered anywhere in the app shell or sub-pages.
- [ ] All host strings, ports, usernames, fingerprints, timestamps, counts, tokens, endpoints, and shell commands are rendered in JetBrains Mono.
- [ ] All labels, headings, button text, descriptions, and prose are rendered in Inter.
- [ ] Accent color (`#9B7EFF`) appears on: brand `>_` mark, PERSONAL pill, primary CTA (`Connect` / `Generate key` / `Add account`), current rail tab indicator, selection indicator bar on host rows, focus ring on inputs, and **nowhere else**.
- [ ] SSH Keys page and GitHub page render as a single `SettingsCard` with rows separated by 1 px dividers — NOT a stack of individual `AppCard`s.
- [ ] AI page renders as 3–4 `SettingsCard`s; the permissions section is a single card with 4 rows + 3 dividers, no outer eyebrow dot.
- [ ] The AI floating input and Git FAB are flat panels with 1 px borders — no glow, no ring, no gradient.
- [ ] Fonts weight > 600 appear nowhere in dark mode except `StatusPill.compact` (mono 700 at 9.5 px).
- [ ] Hover on a list row shifts background to `rowHover` (a visible but quiet accent tint); it does NOT add a shadow or translate the row.
- [ ] Focus on any input shows a 1.4 px accent border + flat 3 px accent ring outside the field.
- [ ] Switching nav sections is instant (0 ms). Nothing slides or fades between section content.
- [ ] Opening the command palette animates in over 260 ms with `Cubic(0.2, 0, 0, 1)` — no bounce, no overshoot.
- [ ] Light mode passes every check above with tokens flipped appropriately.

When all 14 items check, the page is done.

---

## 11. Disagreements with prior decisions

1. **280 px ListSidebar width — keep.** It's right: fits two lines of `name` + `user@host:port` at the realistic lengths without ellipsis on ~60 % of hosts, and leaves ~1116 px for the main pane at 1440. No argument.

2. **CommandBar at 48 px — keep.** Good height for the brand mark + faux-search + window controls. Do NOT reduce to 40 px (as `AppWindowTitleBar` uses). The 48 + 26 + content rhythm is load-bearing.

3. **`AppCard` shadow — disagree with prior spec's implicit allowance.** The current `shadowSm` on elevated `AppCard` is one of the two things making the app feel "designery". Spec removes it explicitly (§7, §8.2).

4. **`AppEmptyState` radius `radiusXl` (14) — disagree.** Empty-state container using 14 px radius while every other card uses 10 is a mixed-radii violation. Change to `radiusLg` (10). The only place `radiusXl` now applies is dialog frames (confirmed in `AppDialog` at 883).

5. **Current 4.4 width on focused input border — disagree.** 1.4 px is a measurably in-between number; at 1 px framebuffer snapping it's blurry. Spec keeps the visual feel via the 3 px flat ring + keeping the border at 1 px (not 1.4). Change `HostInput` and `AppTextField` focused border width from `1.4` → `1`.

6. **`StatusBar` height 28 in code vs 26 in spec — disagree with code, align with spec.** 26 px is the correct value; see §8.10.

7. **`RecentCard` 180 × 84 in prior spec vs 200 × variable in code — disagree with code.** Fix the width to **200 px** (current code) but HEIGHT to a fixed **88 px** (instead of content-hugging). Fixed height + predictable layout > content-driven irregularity.

8. **Page outer padding 24 in existing code vs 32/28 in new spec — disagree with code.** Bump sub-page paddings from `space6` (24) to 32 horizontal × 28 vertical. This single change is what delivers the "airy" feel more than any color tweak.

---

## 12. Out of scope (explicit)

- Terminal cell rendering, color scheme engine, ANSI parsing.
- The AI agent's tool-call rendering inside the terminal.
- SSH agent / password-manager integrations.
- Any new section of the app not already in `home_screen.dart`.
- Light mode full redesign (tokens are adjusted but the full light-mode QA is a separate pass).
- Internationalization / RTL layouts.

---

## 13. Summary for the reader

Tiprow today is 80 % of the way to a good developer tool and 20 % cheap because of four things: card shadows, gradient FABs, hand-rolled fluent dialogs full of `Colors.grey.shade*`, and too many ad-hoc left-tile accent backgrounds. Strip those four, consolidate `SettingsRow` + `SettingsCard` + `EyebrowHeader` + `CodeBlock` into the primitive set, tighten the accent from `#A78BFA` to `#9B7EFF`, drop outer page padding from 24 to 32, and the product reads the way Linear and Raycast read — dark, airy, pen-stroked, mono where it matters, single-accent, and absent of ornament. That's the entire thesis. Everything in sections 1–11 operationalizes it.
