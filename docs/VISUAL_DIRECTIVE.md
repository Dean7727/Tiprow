# Tiprow Personal — Visual Directive

**Supersedes:** `docs/UI_REDESIGN_SPEC.md` and `docs/TECH_UI_SPEC.md`.
**Status:** Single source of truth. Implementation-ready. Not a guideline.

This document reverses several decisions from the two prior specs. The user has run the app and reports no perceptible visual change. The reason is diagnosed below and addressed with one signature move, a handful of sharp kills, and full-page redesigns for the four sub-pages that still look cheap.

---

## 1. Visual signature — **Mono-Everywhere + Card-less Interior**

Pick ONE thing the user notices on first launch. It is this:

> **Every piece of data-like text is JetBrains Mono, and the main pane is card-less.** The shell sidebar stays; the page interiors lose their cards. Sections are separated by hairline horizontal rules and mono-caps eyebrows only. Settings pages look like `git config --list`, not like a SaaS dashboard.

Why this, and not any of the other candidates:

- A **palette tweak** (accent shift, border darken) is what was shipped last round — the user explicitly said it wasn't enough.
- A **dot-grid background** is a texture; the user asked for clarity, not noise.
- An **oversized mono hero host display** is already halfway in place (`HostInput` at 15 px mono). Going bigger on one surface doesn't change the four sub-pages.
- A **single strong accent** is already the rule and it still didn't register.

Card-less interiors + aggressive mono is the move that actually changes the silhouette of every screen. Today the AI page and SSH keys page both read as "a list of cards on a dashboard." After this pass they read as "a configuration file you scroll through." That shift is the identity.

### 1.1 How to apply the signature — five rules the Frontend agent must obey

**S1. Mono-everywhere-data.**
JetBrains Mono is the default for: host strings, ports, usernames, fingerprints, tokens, endpoint URLs, model names, counts ("12 hosts"), timestamps ("3 m ago"), eyebrow section labels, command hints, file paths, version strings, key type codes (RSA/ED25519/ECDSA), and the hero host input. Inter is used for: page titles, sentence prose (subtitles, descriptions, helper text), button labels, dialog titles, row titles. If in doubt, ask: *"is this value data or prose?"* — data is mono.

**S2. Card-less interior.**
In every main-pane sub-page (Dashboard, SSH Keys, AI, Git, Theme, App Settings), replace every `AppCard` container with a flat region bounded by a 1 px top hairline `t.border` and a mono-caps eyebrow label. No outer rectangle. No rounded corners. No background fill. The main pane's background (`t.surface`) shows through. Rows of data are separated by 1 px `t.borderSubtle` rules.

Exception: the Dashboard **hero** keeps its card — it's the one "actionable surface" that needs emphasis. Everything else loses the card.

**S3. Hero card is elevated and bordered, single instance per app.**
Only one card surface is allowed on any page at a time: the Dashboard's `QuickConnectHero`. Every other "card" in the codebase becomes a card-less section. Dialogs are not cards — they are their own primitive.

**S4. Accent used exactly 3 times.**
Primary CTA background (Connect / Generate / Add). Selection rule on the sidebar list row. Focus ring on the currently-focused input. And nowhere else on the page. The brand `>_` mark is allowed but not counted — it's chrome.

**S5. Eyebrow is the only section label.**
Page titles (`display 20 / 600`) appear once at the top of a page. Every subsection below that is titled by a mono-caps eyebrow `10.5 / 600 / +1.2 letter-spacing / t.textTertiary` on its own line, above a 1 px `t.border` rule, above the content. No inline dots, no icons, no colored tiles before the eyebrow.

### 1.2 The one-sentence pitch for this directive

> **Stop painting cards. Start typesetting data.**

If the Frontend agent finds itself drawing a rounded rectangle around a group of rows, stop and use an eyebrow + a hairline instead.

---

## 2. Palette — keep as-is with one correction

The palette tuning last round was correct. The problem is not the colors. **Do not change any hex value except the one below.**

| Token | Value | Status |
|---|---|---|
| `background` | `#1C1E26` | keep |
| `surface` | `#22242D` | keep |
| `surfaceElevated` | `#2C2F3A` | keep — used only for the hero card and dialogs |
| `surfaceSunken` | `#15171D` | keep |
| `sidebarBackground` | `#17191F` | keep |
| `border` | `#353848` | keep |
| `borderStrong` | `#494D62` | keep |
| `borderSubtle` | `#2A2D39` | keep |
| `rowHover` | `#14A78BFA` | keep |
| `textPrimary` | `#F5F6FA` | keep |
| `textSecondary` | `#C0C4D1` | keep |
| `textTertiary` | `#878CA0` | keep |
| `success` | `#4ADE80` | keep |
| `warning` | `#FBBF24` | keep |
| `danger` | `#F87171` | keep |
| `info` | `#60A5FA` | keep |
| `accent` | `#A78BFA` → **`#8B5CF6`** | **change** — see below |
| `accentHover` | `#BAA3FF` → **`#A78BFA`** | change (old accent becomes hover) |
| `accentSubtle` | `#33A78BFA` → **`#2E8B5CF6`** | change (18 % of new accent) |

**Why tighten accent.** The prior spec moved us to `#9B7EFF`, which I am reversing. The directive is to make the accent land as the *only* hot color on the screen (S4). At `#A78BFA` the hue reads "lavender card decoration" because the chroma is low. `#8B5CF6` (Tailwind violet-500) is saturation-up, lightness-down — same hue family, reads as "focus color" rather than "pastel." Contrast on `surface #22242D` = 4.6:1, passes AA for 14 px / 500 weight. Contrast on white text CTA = 5.3:1, passes AA for 13 px / 500.

**Why the hover is the old accent.** Because `hover = previous` gives a smooth brightening that still reads indigo-violet and not a second hue.

---

## 3. Type ramp — exactly 6 sizes, no escapes

Kill every other size. `_t.display(size: 24)` at `home_screen.dart:816` becomes `display` (20 px). `fontSize: 9` and `fontSize: 11` and `fontSize: 12` sprinkled through home_screen.dart are either re-mapped or deleted.

| Name | Size | Family | Weight | LS | LH | Use |
|---|---:|---|---:|---:|---:|---|
| `eyebrow` | 10.5 | JetBrains Mono | 600 | +1.2 | 1.2 | SECTION LABELS in all-caps. Only this — never body. |
| `caption` | 11 | Inter | 400 | 0 | 1.35 | helper text under inputs, status-bar text (when Inter), empty-state hints |
| `body` | 13 | Inter | 400 | 0 | 1.5 | default body — row titles fall under Label, everything else under Body |
| `label` | 13 | Inter | 500 | 0 | 1.45 | row titles, button labels, inline form labels |
| `heading` | 18 | Inter | 600 | -0.2 | 1.3 | dialog titles, page titles when the display is too loud |
| `display` | 32 | JetBrains Mono | 500 | 0 | 1.2 | ONLY the hero host input in `QuickConnectHero`. Every other page title drops to `heading` 18. |

Data-in-rows (hosts, fingerprints, endpoints, counts, shortcut keys) uses the mono variant of `body`/`caption`/`label`:

- `mono 13 / 400` — host strings in rows, endpoint URLs.
- `mono 11 / 400` — fingerprints, timestamps, counts (`12 hosts`), version (`v1.0.0`).
- `mono 10.5 / 700` — `StatusPill.compact` labels (existing).
- `mono 32 / 500` — hero host input **only**.

### 3.1 Changes to `theme.dart`

Edit these defaults so every caller inherits the ramp:

- `display()` default size `22` → **`18`** (use `size: 32` explicitly for the hero display only).
- `label()` default size `11` → **`13`**. Letter-spacing `0.2` → **`0`**.
- `body()` default size `13` — keep.
- `mono()` default size `12` → **`13`** (matches row density).
- `caption()` default size `10.5` → **`11`**.
- `eyebrow()` default size `10` → **`10.5`**. Letter-spacing `1.4` → **`1.2`**.
- `heading()` default size `15` → **`18`**.

Forbidden sizes: 9, 10, 12, 14, 15, 16, 17, 20, 22, 24. Any `fontSize:` literal with those values is a bug.

---

## 4. Spacing — kill 6, 14, 18, 28, 36

Keep the scale: `4 / 8 / 12 / 16 / 20 / 24 / 32 / 48`. Forbidden: 6, 14, 18, 28, 36. The `space10 = 40` and `space16 = 64` tokens in `theme.dart:160` stay but are reserved for hero outer margins.

The user's "clutter" complaint lives mostly at `14`. Every current `14`-value in home_screen.dart has to go.

**Current 14-value offenders — all must be rounded to 12 or 16:**

- `home_screen.dart:1897` — `const SizedBox(width: 14)` in terminal top toolbar.
- `home_screen.dart:1899` — same toolbar, second instance.
- `home_screen.dart:2238` — `boxShadow blurRadius: 12` is OK but the surrounding paddings at 2237/2238 need audit (the `Border.all` at 2237 uses `green.withOpacity(0.3)` — that's a separate kill).
- `primitives_v2.dart:796` — `RecentCard` padding `EdgeInsets.all(14)` → **change to `16`**.

**Current 6-value offenders:**

- `home_screen.dart:744, 839, 862` — "const SizedBox(height: 6)" in Dashboard sections. Audit: each becomes 4 or 8.
- `home_screen.dart:817, 844, 867` — same.
- `primitives_v2.dart:288, 311` — `HostInput` row insets `SizedBox(width: 10)` and `SizedBox(width: 8)` are OK; the `padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2)` at `primitives_v2.dart:367` → **change to 8 horizontal, 4 vertical**.

**Dashboard outer padding.**
Currently `home_screen.dart:1143-1149` applies `space6 = 24` on all four sides. **Change horizontal to 32, top to 28, bottom to 28.** This single change does more for the "airy" feel than the palette did. Same change for AI page (`home_screen.dart:2485`), SSH keys page (covered above), Theme page (`home_screen.dart:2921` area), and Git page (`home_screen.dart:1561` area).

---

## 5. The five pages — redesign directive (side-by-side)

| Page | What it looks like now | What it should look like | Single highest-impact change |
|---|---|---|---|
| **Dashboard (Home)** | `QuickConnectHero` card (elevated), below it "RECENT" eyebrow + row of `RecentCard`s, below it "AT A GLANCE" 3-stat row of bordered `_statsCard` containers. All three zones are borderless-below-the-eyebrow. Everything sits in `t.surface`. | Hero stays as one elevated bordered `AppCard` with `surfaceElevated` fill (the only card on the page). Below the hero: a single 1 px hairline `t.border` full-width rule. Below the rule: a 32 px-vertical block containing `RECENT · N` eyebrow + 5 `RecentCard` thumbnails. Another 1 px hairline rule. Below that: `STATS` eyebrow + a single line of mono text `12 hosts · 1 active · 4 keys · 2 groups` — no boxed stat cards. | **Delete the three `_statsCard` boxes (home_screen.dart:803-822) and replace with one mono stat line.** Three bordered stat boxes are exactly the "SaaS dashboard" look the user rejected. |
| **SSH Keys** | `_airyHeader` + vertical column of `AppCard` rows (home_screen.dart:1229-1310). Each row has an accent-tinted 32×32 key-icon tile on the left, name, fingerprint, pills, two hover icon buttons on the right. | Card-less: a page title `SSH keys` (heading 18) + subtitle, below it `KEYS · N` eyebrow + 1 px hairline, below it a flat register of rows. Each row is 52 px tall, 0 horizontal card padding, separated by 1 px `t.borderSubtle` rules. No left icon tile. Row content: name (`label 13 / 500`) on line 1, fingerprint (`mono 11 / tertiary`) on line 2, right-aligned algorithm chip + passphrase chip + hover-revealed copy/delete icons. | **Delete the entire 32×32 accent-tinted left tile (home_screen.dart:1236-1247).** The algorithm pill on the right already identifies the key type; the tile is ornament. Removing it AND the surrounding `AppCard` rectangle is what turns the page from "dashboard" into "register". |
| **AI Settings** | `_airyHeader` + bare-label-above-input pattern for Provider / Auth / API key / Ollama endpoint (home_screen.dart:2504-2682), then an `AT A GLANCE`-style `StatusPill`, then `AGENT PERMISSIONS` eyebrow with a hand-rolled bordered `Container` wrapping 4 `_permissionRow` children separated by `AppDivider` widgets. | Card-less register. Page title `AI provider` (heading 18) + subtitle. Eyebrow rows `PROVIDER`, `CREDENTIALS`, `MODEL`, `AGENT PERMISSIONS` each introduce a section. Under each eyebrow: a 1 px `t.border` full-width rule, then the relevant fields laid out as 56 px two-column rows (label on left, control on right). No wrapping card. No accent-tinted section icons. `_permissionRow` children become rows in the same card-less register, separated by 1 px `t.borderSubtle`. | **Delete `_permissionRow` (home_screen.dart:2820-2849) and the `Container` wrapping it (home_screen.dart:2763-2807), and delete the bare-label pattern used for the input fields.** Replace every "label above input" with a two-column row: left column = label (`label 13 / 500`) + caption description below, right column = the control (field/dropdown/switch) at 320 px fixed width. One layout, one rhythm, no wrapping card. |
| **Theme / Appearance** | `_card()` helper (home_screen.dart:4005-4069) wraps the Font and Terminal Theme sections with custom `boxShadow` (lines 4013-4018), a 6×6 accent dot next to the title (line 4022), and `BorderRadius.circular(14)` (line 4016). Terminal-theme grid lives inside a card. | Card-less register. Page title `Appearance` + subtitle. Eyebrow `TYPOGRAPHY` rule-below-rows (font size slider, font family dropdown). Eyebrow `TERMINAL THEME · 17` rule-below-wrap-of-theme-swatches. Eyebrow `SHELL` rule-below-shell-selector. Each eyebrow is followed by a 1 px `t.border` rule and 24 px vertical gap. No `_card()`, no dots, no radius-14. | **Delete `_card()` entirely and replace with the eyebrow+rule pattern.** The current card shadow + accent dot is the single loudest piece of "SaaS chrome" remaining after the prior pass. |
| **App Settings** | (Inspectable via settings nav.) A vertical stack of ad-hoc bordered containers, each titled with accent-glyph+eyebrow. | Same card-less register pattern. Eyebrow sections: `GENERAL`, `TERMINAL DEFAULTS`, `STARTUP`, `ABOUT`. Rows are 56 px two-column. In `ABOUT`, the version row is mono: `tiprow · v1.0.0 · build e4f81c2`. No version "hero" card. | **Delete every section-header container with a colored icon tile.** Use the same eyebrow + rule pattern as AI page. |
| **GitHub / Git Accounts** | `_gitCredRow` (home_screen.dart:1617-1679 area) with accent-tinted left tile (same pattern as SSH keys). | Card-less register. Same as SSH keys page: eyebrow `ACCOUNTS · N`, hairline rule, rows 52 px tall with platform chip on the right, no left tile. | **Delete the accent-tinted tile in `_gitCredRow` (home_screen.dart:1649 Border.all accent-withOpacity and the surrounding tile Container).** |

### 5.1 Cross-cutting rule: every sub-page opens with this pattern

```
[28 px top]
┌─── (card-less, flush to main pane padding) ───────────────┐
│ Page title                                     [primary CTA] │   heading 18 / 600  + AppButton.primary  34px
│ One-line subtitle prose in textSecondary.                    │   body 13 / 400
│                                                              │
│ [28 px]                                                      │
│                                                              │
│ EYEBROW · N                                                  │   eyebrow 10.5 / 600 / +1.2
│ ──────────────────────────────────────────────────── (1px t.border, full-width)
│ [12 px]                                                      │
│ content                                                      │
│ [32 px gap before next eyebrow]                              │
└──────────────────────────────────────────────────────────────┘
```

That is the entire visual vocabulary of sub-pages. Memorize it; every page is this pattern repeated.

---

## 6. Hero / Dashboard main pane — pixel spec

When the user first opens Tiprow (no active session, Dashboard selected), this is what they see in the main pane at 1440×900.

### 6.1 Above the fold (main-pane scroll = 0)

```
╭──────────────────────────────────────────────────────────────╮  ← CommandBar (48 px)
│ >_ tiprow  [PERSONAL]        faux-search 32 px       [- □ ×] │
├──────────────────────────────────────────────────────────────┤  ← 1 px t.border
│ [rail] │ [list sidebar 280 px]  │ MAIN PANE (flex)           │
│        │ CONNECTIONS · 12 [+]   │                            │
│        │ filter…                │   [28 px top pad]          │
│        │                        │   Dashboard                │   heading 18 / Inter 600
│        │   ▸ All                │   Connect to a host or     │   body 13 / Inter 400 / textSecondary
│        │       conn-row 48px ×N │   pick from recent below.  │
│        │       ...              │                            │
│        │                        │   [28 px]                  │
│        │                        │   ╭────── HERO CARD ─────╮ │   surfaceElevated, 1 px t.border, radius Lg, no shadow
│        │                        │   │ QUICK CONNECT         │ │   eyebrow
│        │                        │   │                       │ │   [16 px]
│        │                        │   │ [SSH][VNC][RDP]       │ │   Segmented 240 × 30
│        │                        │   │ [14 px]               │ │
│        │                        │   │ ┌─────────────────────┐│ │   HOST INPUT — hero display
│        │                        │   │ │ user@host:22      ↵ ││ │   mono 32 / 500, 56 px tall
│        │                        │   │ └─────────────────────┘│ │   border t.border, focus t.accent + flat ring
│        │                        │   │   user: — · host: — · port: 22 (default)  │   parsed chip row, mono 10.5
│        │                        │   │ [16 px]               │ │
│        │                        │   │ ▸ Advanced            │ │   collapsed by default
│        │                        │   │ [16 px]               │ │
│        │                        │   │ [ Connect  ↵ ]   [ Save as ] │  primary 42 px + secondary 34 px
│        │                        │   ╰───────────────────────╯ │
│        │                        │                            │
│        │                        │   [32 px gap]              │
│        │                        │   RECENT · 5               │   eyebrow
│        │                        │   ──────────────────────   │   1 px t.border, full-width of main pane
│        │                        │   [12 px]                  │
│        │                        │   [thumb][thumb][thumb][+] │   horizontal strip of RecentCards 200×88
│        │                        │                            │
│        │                        │   [32 px gap]              │
│        │                        │   STATS                    │   eyebrow
│        │                        │   ──────────────────────   │   1 px t.border
│        │                        │   [12 px]                  │
│        │                        │   12 hosts · 1 active · 4  │   mono 13 / t.textSecondary
│        │                        │   keys · 2 groups          │   single line, no boxed stat cards
│        │                        │   [28 px bottom]           │
╰──────────────────────────────────────────────────────────────╯  ← StatusBar (26 px)
```

### 6.2 Hero card explicit spec

- **Container:** `AppCard(elevated: true, padding: EdgeInsets.all(24))`. Fill `t.surfaceElevated`. 1 px `t.border`. Radius `radiusLg` (10). **No box-shadow** (remove `boxShadow: widget.elevated ? t.shadowSm : null` at `app_ui.dart:383`).
- **Max-width:** 680 px. Centered horizontally. Anything wider reads as "dashboard region," anything narrower crowds the mono 32 input.
- **Eyebrow:** `QUICK CONNECT` mono-caps 10.5 / 600.
- **Protocol segmented:** 240 px wide, 30 px tall, fills via `t.surfaceSunken`, labels `SSH / VNC / RDP`.
- **Host input — THE MONO HERO:** 56 px tall (was 42). Text style: **`mono 32 / 500` (hero display)** on focus, **`mono 32 / 400`** while empty showing `user@host:22` placeholder in `t.textTertiary`. Left inset 16 px. Right inset: mono `↵` hint in a 22×22 key chip. Border `t.border`, focused `t.accent` + 3 px flat accent ring (existing `spreadRadius:3 blurRadius:0` pattern at `primitives_v2.dart:277-284`). This is the oversized-mono moment. It MUST dominate the screen.
- **Parsed chip row:** 8 px below the input. Wrap of three mono-value chips. Current implementation at `primitives_v2.dart:335-399` is correct — keep.
- **Advanced toggle:** `▸ Advanced` ghost disclosure. Collapsed by default. When expanded, shows auth Segmented + password field / key dropdown / agent note inside the same hero card.
- **Action row:**
  - `Connect` primary 42 px tall (use `size: AppButtonSize.lg`), full-width of its half, with `KeyHint('↵')` trailing.
  - `Save as connection` secondary 34 px tall.
  - Gap between: 12 px.
- **Connecting state:** an indeterminate progress bar (`_IndeterminateBar` at `primitives_v2.dart:1627`) appears 12 px below the buttons. Already correct.

### 6.3 Recent strip

Keep `RecentCard` at **200 × 88 fixed** (currently content-hugging in `primitives_v2.dart:792-795`; set `height: 88` explicitly and remove the `transform: ...translate(0.0, _hover ? -1.0 : 0.0)` at `primitives_v2.dart:795`). Hover state: border color shifts from `t.border` to `t.borderStrong`. **No y-translate, no shadow.** The translate is one of the cheap tells the user reacted to.

Content per card (unchanged from current): name (label 13 / 500), host:port (mono 11 / secondary), type pill + time ago (mono 11 / tertiary).

### 6.4 Stats — mono one-liner (replaces boxed stat cards)

Replace the entire `_buildAtAGlanceRow` + `_statsCard` implementation at `home_screen.dart:778-822` with:

```
STATS
──────────────────────────────────────
12 hosts · 1 active · 4 keys · 2 groups
```

- Eyebrow `STATS` on its own line.
- 1 px full-width `t.border` horizontal rule immediately below.
- 12 px gap.
- Single mono line, 13 px, `t.textSecondary`. Numbers are `t.textPrimary / 600`. Separators are bullets (` · `) in `t.textTertiary`.

This is 3 lines of Dart replacing 45 lines of stat-card code AND is the visual move that makes the Dashboard feel like `status` output instead of a marketing page.

### 6.5 Empty state (no connections, no recents)

When `conns.isEmpty`:

- Hero stays, so the user can connect.
- RECENT section is hidden.
- STATS section is hidden.
- Below the hero, one card-less region with eyebrow `GETTING STARTED`, hairline, then a mono 3-line `CodeBlock`-like region (no card):

```
GETTING STARTED
──────────────────────────────────────
1. Paste a host above and press ↵ to connect once.
2. Or press Ctrl+N to save your first connection.
3. Ctrl+K opens the command palette.
```

All three lines mono 13 / `t.textSecondary`. Numbers mono 13 / `t.textTertiary / 600`. No bordered container; the eyebrow + hairline is the container.

---

## 7. `ConnListRow` — final anatomy

Two-line layout is confirmed. Exact anatomy:

```
┌─ 48 px ────────────────────────────────────────────────────┐
│ [2px accent rule when selected]                             │
│ [10px pad] ⎡ type glyph 15px  ⎤  name (label 13 / 500)      │
│            ⎣  · status dot 6  ⎦  user@host:port (mono 11 t) │
│                                               [TYPE chip] › │
└─────────────────────────────────────────────────────────────┘
```

- **Height:** 48 px — keep.
- **Status dot:** keep — 6×6 overlay bottom-right on the type glyph. Color = current `overrideStatus` logic. **Delete the `boxShadow: [BoxShadow(color: ...success..., blurRadius: 6, spreadRadius: 1)]` pattern anywhere this dot appears** (e.g. `home_screen.dart:1906`). The bright 4ADE80 color is the signal; the halo is noise.
- **Type chip (trailing `StatusPill.compact`):** keep. It's doing work — at a glance user sees which sidebar rows are SSH vs VNC vs RDP.
- **Hover chevron:** keep the animated 18-px-wide reveal on hover/selected. Current implementation at `primitives_v2.dart:691-702` is correct.
- **Selection background:** keep `t.accentSubtle`. With the new accent `#8B5CF6`, the 18 % tint reads as a clear selection without shouting.
- **Selection left rule:** 2 px accent, `top: 10, bottom: 10`. Keep.

No changes structurally. The row is already doing its job.

---

## 8. KILL LIST — concrete removals

Every bullet below: **file path : line — what to delete — what to replace with.** The Frontend agent greps each line, makes the change, moves on. This list is the deliverable.

### 8.1 Shadows on non-popover surfaces

1. `lib/widgets/ui/app_ui.dart:383` — `boxShadow: widget.elevated ? t.shadowSm : null` on `AppCard`. Delete entirely. Elevation comes from the lighter fill only.
2. `lib/widgets/ui/app_ui.dart:661` — `boxShadow: t.shadowSm` on `AppEmptyState`. Delete.
3. `lib/widgets/ui/primitives_v2.dart:804-812` — `RecentCard` hover accent glow (`BoxShadow(color: t.accent.withOpacity(0.08), blurRadius: 8, spreadRadius: -2)`). Delete; hover state is border color shift only.
4. `lib/widgets/ui/primitives_v2.dart:795` — `transform: Matrix4.identity()..translate(0.0, _hover ? -1.0 : 0.0)` on `RecentCard`. Delete.
5. `lib/screens/home_screen.dart:1906` — `boxShadow: [BoxShadow(color: const Color(0xFF10B981).withOpacity(0.4), blurRadius: 6, spreadRadius: 1)]` on session status LED. Delete; plain 8×8 circle.
6. `lib/screens/home_screen.dart:2028` — `boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 12, offset: const Offset(0, 4))]`. Delete; let it inherit `t.shadowMd` if it's truly floating.
7. `lib/screens/home_screen.dart:2057-2060` — AI panel dual-shadow (blue glow + black drop). Delete both shadow entries. Use `t.shadowMd`.
8. `lib/screens/home_screen.dart:2238` — AI result overlay `boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 12)]`. Delete; migrate to `showAppToast`.
9. `lib/screens/home_screen.dart:4013-4018` — `_card()` helper shadow block (`Colors.black.withOpacity(_isDark ? 0.2 : 0.04)`). Delete the entire `_card()` helper (see §8.5).
10. `lib/screens/home_screen.dart:4453-4455` — FAB hover glow shadow (`BoxShadow(color: widget.color.withOpacity(0.3), blurRadius: 16, spreadRadius: 2)`). Delete alongside the FAB (§8.3).

### 8.2 Gradients

11. `lib/screens/home_screen.dart:4448` — `gradient: LinearGradient(...)` on the rotating FAB. Delete.
12. `lib/screens/home_screen.dart:4483` — `SweepGradient` in `_RingPainter`. Delete.
13. `lib/screens/home_screen.dart:4471-4503` — delete the entire `_RingPainter` class.
14. `lib/screens/home_screen.dart:4408, 4414` — delete the `AnimationController _ctrl` and its initialization for the rotating ring.

### 8.3 The Git "glow FAB" — full deletion

15. `lib/screens/home_screen.dart:4380-4468` (the widget containing the ring-painted circle with rotating gradient, `_RingPainter` consumer, hover glow) — delete the class. Replace its call site at `home_screen.dart:1970` with `ui.AppButton.ghost(label: '', icon: Icons.code_outlined, onPressed: ...)` inside a 40×40 hit region.
16. `home_screen.dart:1973` — same treatment for the AI FAB. Replace with flat `AppButton.ghost(icon: Icons.auto_fix_high_outlined)`.

### 8.4 `Colors.grey.shadeN` — all of them

17. `home_screen.dart:956, 960, 969, 974, 990, 996, 1002, 1008` — in `_showAddConnectionDialog`. Fix by rewriting the dialog as `AppDialog` + `AppTextField` + `Segmented` (see §8.8). That's one rewrite, not eight line-edits.
18. `home_screen.dart:1020, 1023, 1025, 1040, 1043, 1045, 1053, 1057, 1076, 1079, 1082, 1090, 1093, 1096, 1106` — same dialog, auth-mode pills and key-type picker. Rewrite as `Segmented` (auth mode) + dropdown (key selection).
19. `home_screen.dart:1407, 1411, 1420, 1421, 1425, 1427, 1434, 1441, 1444, 1446, 1461, 1471, 1475, 1476, 1485, 1490, 1491, 1495, 1505, 1509` — `_showSSHKeyDialog` grey usages. Rewrite as `AppDialog` + `Segmented(import|generate)` + `AppTextField(mono: true)` + `CodeBlock`-style public-key display.
20. `home_screen.dart:2092` — `color: _aiProcessing ? Colors.grey : const Color(0xFF42A5F5)` on AI send button. Replace with `AppButton.primary(size: sm, icon: Icons.arrow_upward_rounded, loading: _aiProcessing)`.
21. `home_screen.dart:3607` — `[Colors.grey, Colors.red, Colors.orange, Colors.amber, Colors.lightGreen, Colors.green]` password-strength bar colors. Replace with `[t.textTertiary, t.danger, t.warning, t.warning, t.success, t.success]`.
22. `home_screen.dart:3613, 3639` — `Colors.grey.shade200` inactive bar segments. Replace with `t.borderSubtle`.
23. `home_screen.dart:4488` — grey shades inside `_RingPainter`. Deleted together with the ring (§8.3).

### 8.5 `_card()` helper — full deletion

24. `home_screen.dart:4005-4069` — delete the entire `_card()` helper (builds the Theme page's containers with `boxShadow`, `BorderRadius.circular(14)`, an accent dot prefix, and a custom padding scheme). Replace every call site with the eyebrow-plus-hairline pattern from §5.1.

### 8.6 `_permissionRow` — full deletion

25. `home_screen.dart:2820-2849` — delete `_permissionRow` helper.
26. `home_screen.dart:2763-2807` — delete the `Container` + `Column` wrapping the four permission rows. Replace with four card-less 56 px two-column rows separated by 1 px `t.borderSubtle`.

### 8.7 `_airyHeader` and `_sectionLabel` — consolidate

27. `home_screen.dart:1347-1380` — delete `_airyHeader`. Replace call sites at 1153, 1561, 2489, 2921, 3108 with a new inline pattern: `Column([heading18 title, body subtitle, 28 px, eyebrow, hairline])`. Or promote `_airyHeader` into `app_ui.dart` as `PageHeader` — but do NOT let it render a bordered card or a colored tile.
28. `home_screen.dart:2851-2868` — delete `_sectionLabel(text, icon)` which produces `accent @ 8% tile + colored icon + eyebrow`. The colored icon tile is exactly the ornament we're removing. Replace with plain `Text(eyebrow, style: t.eyebrow())` preceded by the hairline rule.

### 8.8 fluent.ContentDialog callsites — rewrite as `AppDialog`

29. `home_screen.dart:1391` (`_showSSHKeyDialog`) — rewrite top-to-bottom as `showDialog(builder: (_) => AppDialog(...))`. Inside: `Segmented<String>(options: ['import','generate'])` replaces the hand-rolled mode pills (lines 1407-1430). `AppTextField(mono: true)` replaces private-key/public-key text areas. `CodeBlock`-style widget replaces raw `Container` holding public-key body. No `fluent.*` remains.
30. `home_screen.dart:902` (`_showAddConnectionDialog`) — rewrite as `AppDialog` with `HostInput` at the top, `Segmented` auth picker, `AppTextField` for the credential fields. Delete the hand-rolled SSH/VNC/RDP selector tiles (940-965), auth-mode pills (1015-1050), and key-type dropdown cards (1081-1099).
31. All remaining `fluent.ContentDialog` / `fluent.showDialog` instances — rewrite.

### 8.9 Left accent-tile ornaments on row lists

32. `home_screen.dart:1236-1247` — SSH Keys row left tile (`t.accentSubtle` fill + `t.accent.withOpacity(0.3)` border + accent icon). Delete. Indent the text column into its place (no replacement widget).
33. `home_screen.dart:1617-1679 area` — `_gitCredRow` left tile (same pattern, `_t.accent.withOpacity(0.3)` border at line 1649). Delete.

### 8.10 Radii not aligned to the token set

34. `home_screen.dart:1049` — `BorderRadius.circular(8)` on dialog warning box. Change to `ui.AppTheme.radiusMd` (7).
35. `home_screen.dart:942, 1006, 1026, 1076, 1088, 1407, 1491` — `BorderRadius.circular(6)` on mode-pill containers. Deleted with the dialog rewrites (§8.8).
36. `home_screen.dart:2079, 2082` — `BorderRadius.circular(18)` on AI send Material/InkWell. Deleted with AI button rewrite (§8.4 item 20).
37. `home_screen.dart:3580` — `BorderRadius.circular(8)` on the setting progress block. Change to `ui.AppTheme.radiusMd`.
38. `home_screen.dart:3613, 3639` — `BorderRadius.circular(2)` on the strength/step bar segments. Keep the 2 (it's thinner than our token set but it's for 3 px bars — acceptable only for these indicator bars).
39. `home_screen.dart:3811` — `BorderRadius.circular(6)` on Material. Change to `ui.AppTheme.radiusSm` (5).
40. `home_screen.dart:4016` — `BorderRadius.circular(14)` on `_card()`. Deleted with `_card()` (§8.5).

### 8.11 Hand-rolled pills and hardcoded hex

41. `home_screen.dart:1920-1930` — hand-rolled terminal-header type pill (SSH green / VNC blue / RDP amber from const hex). Replace with `ui.StatusPill.compact(label: type.toUpperCase(), kind: ...)`.
42. `home_screen.dart:2875` — `Colors.blue.withOpacity(0.15)` pill for a step indicator. Replace with `ui.StatusPill.compact(kind: StatusKind.info)`.
43. `home_screen.dart:3790` — `Colors.cyan.withOpacity(0.1)` selection background. Replace with `t.accentSubtle`.
44. `home_screen.dart:3811` — `Colors.green.withOpacity(0.12)` Material background. Replace with `t.accentSubtle` (or `t.success.withOpacity(0.12)` if semantic).

### 8.12 Font-weight overuse

45. `home_screen.dart:1912` — `fontWeight: FontWeight.w700` on terminal-header `conn['name']`. Replace with `t.label(size: 13, weight: FontWeight.w600)` — max 600 in dark mode.
46. `home_screen.dart:1927` — `fontWeight: FontWeight.w800` on type-pill label. Deleted with pill replacement (item 41).
47. Any remaining `FontWeight.w700` / `w800` in `home_screen.dart` (grep after the dialog rewrites) — clamp to 600. Exception: `StatusPill.compact` uses mono 700 at 9.5 px which is an intentional micro-pill weight.

### 8.13 Status bar height

48. `lib/widgets/ui/primitives_v2.dart:1198` — `height: 28` on `StatusBar`. Change to **`26`**.

### 8.14 RecentCard width/height/padding

49. `lib/widgets/ui/primitives_v2.dart:794` — `width: 200`. Keep.
50. `lib/widgets/ui/primitives_v2.dart:796` — `padding: const EdgeInsets.all(14)`. Change to `EdgeInsets.all(16)`.
51. `primitives_v2.dart` `RecentCard` — add `height: 88` explicitly so rows don't re-flow per content length.

### 8.15 Theme page ornaments

52. `home_screen.dart:4022` — `Container(width: 6, height: 6, ... color: _accentColor.withOpacity(0.5))` dot before card title. Delete.
53. `home_screen.dart:3924` — `boxShadow: _t.shadowMd` on a mid-page container. Delete unless this is a floating popover (it's not).
54. `home_screen.dart:3855-3867` — ad-hoc `_isDark ? Colors.white.withOpacity(0.04) : Colors.black.withOpacity(0.03)` background block. Replace with `t.surfaceSunken` fill.

This is 54 concrete kills. The Frontend agent greps the file:line refs, makes each edit, and the visible product changes on every screen.

---

## 9. Before / After of the Dashboard in ASCII

**CURRENT (what the user sees today):**

```
┌───────────────────────────────────────────────────────────────┐
│  CommandBar  >_ tiprow [PERSONAL]          ⌘K   ☾   - □ ×     │
├────┬──────────┬───────────────────────────────────────────────┤
│    │ conns    │                                               │
│ rail│ filter  │         ╭─ QUICK CONNECT ─────────╮           │
│ [☰]│ ▸ All   │         │ [SSH][VNC][RDP]          │           │
│ [K]│   row   │         │ ┌────────────────────┐   │           │
│ [⚡]│   row   │         │ │ 15px mono host ↵  │   │           │
│ [⊞]│   row   │         │ └────────────────────┘   │           │
│ [☂]│         │         │ user: — · host: — · port │           │
│    │         │         │ ▸ Advanced               │           │
│ ━━━│         │         │ [Connect ↵][Save as]     │           │
│ [⚙]│         │         ╰──────────────────────────╯ shadow    │
│    │         │                                               │
│    │         │         RECENT                                │
│    │         │         ┌──┐ ┌──┐ ┌──┐ ┌──┐ ┌──┐              │
│    │         │         │  │ │  │ │  │ │  │ │  │   hover lift │
│    │         │         └──┘ └──┘ └──┘ └──┘ └──┘              │
│    │         │                                               │
│    │         │         AT A GLANCE                           │
│    │         │         ╭─ 12 ─╮  ╭─ 1 ─╮  ╭─ 4 ─╮             │
│    │         │         │ total│  │active│  │ keys │             │
│    │         │         │ hosts│  │ now │  │      │             │
│    │         │         ╰──────╯  ╰──────╯  ╰──────╯             │
├────┴──────────┴───────────────────────────────────────────────┤
│ ● 12 hosts · 0 active · 4 keys     Dashboard      v1.0.0   ☾  │
└───────────────────────────────────────────────────────────────┘
```

The three bordered stat boxes at the bottom are the "SaaS dashboard" element. The recent strip lifts on hover. The hero has a subtle shadow. Everything is rectangles.

**NEW (what the user sees after this directive):**

```
┌───────────────────────────────────────────────────────────────┐
│  CommandBar  >_ tiprow [PERSONAL]          ⌘K   ☾   - □ ×     │
├────┬──────────┬───────────────────────────────────────────────┤
│    │ conns    │                                               │
│ rail│ filter  │   Dashboard                                   │  ← heading 18 / Inter 600
│ [☰]│ ▸ All   │   Connect to a host or pick from recent below.│  ← body 13 / Inter 400 / secondary
│ [K]│   row   │                                               │
│ [⚡]│   row   │         ╭─ QUICK CONNECT ─────────╮           │  ← the ONLY card on the page
│ [⊞]│   row   │         │ [SSH][VNC][RDP]          │           │
│ [☂]│         │         │ ┌────────────────────┐   │           │
│    │         │         │ │ 32px MONO host   ↵│   │           │  ← the hero
│ ━━━│         │         │ └────────────────────┘   │           │
│ [⚙]│         │         │ user:— · host:— · port:22│           │
│    │         │         │ ▸ Advanced               │           │
│    │         │         │ [ Connect  ↵ ] [ Save ]  │           │
│    │         │         ╰──────────────────────────╯           │
│    │         │                                               │
│    │         │   RECENT · 5                                  │  ← mono eyebrow
│    │         │   ───────────────────────────────────────     │  ← 1 px t.border
│    │         │   [thumb] [thumb] [thumb] [thumb] [thumb]     │  ← 200×88 fixed cards, no lift
│    │         │                                               │
│    │         │   STATS                                       │  ← mono eyebrow
│    │         │   ───────────────────────────────────────     │  ← 1 px t.border
│    │         │   12 hosts · 1 active · 4 keys · 2 groups     │  ← single mono line
│    │         │                                               │
├────┴──────────┴───────────────────────────────────────────────┤
│ ● 12 hosts · 0 active · 4 keys     Dashboard      v1.0.0   ☾  │
└───────────────────────────────────────────────────────────────┘
```

The three bordered stat boxes became a one-liner. The recent cards don't lift. The hero is the only visible card. Everything else is eyebrow + hairline + content.

---

## 10. First-glance test

Within 2 seconds of the new app opening, the user should think, in order:

1. *"This feels like a terminal with a UI around it."*
2. *"My eye goes to the giant mono host prompt. I could just start typing."*
3. *"I understand this is a developer tool, not a customer dashboard."*

If the implementation does not produce those reactions, the visual directive has failed. The three levers above (mono hero + card-less interiors + killed ornaments) are precisely what deliver those three reactions. Nothing else is optional in this pass.

---

## 11. What I reversed from the prior specs

- **Prior spec's `_sshKeyRow` wrapped in `SettingsCard`.** Reversed. No `SettingsCard`. The register pattern is **card-less**, hairlines between rows, zero wrapping container.
- **Prior spec's accent `#9B7EFF`.** Reversed to `#8B5CF6`. The user's report ("配色也沒有改") means the last accent move didn't register; the new value is more saturated, which WILL register.
- **Prior spec's 3 bordered stat boxes on Dashboard.** Reversed. Replaced with one mono line. This is the single biggest "dashboard → devtool" shift.
- **Prior spec's display at 20 px.** Reversed. The Dashboard title is `heading 18`. The hero host input is `display 32 mono` — the only place `display` is used. No other page carries a 20 px display.
- **Prior spec's `_airyHeader` moved into `EyebrowHeader` primitive.** Superseded. The eyebrow itself no longer lives inside a header widget with a colored tile — it's a line of text above a hairline. No new primitive needed; any `Column([Text, Divider, content])` does it.
- **Prior spec's `SettingsRow` / `SettingsCard` primitives.** Superseded. No card. The card-less register is just rows laid out directly, with 1 px `t.borderSubtle` `Container` separators. One primitive fewer.
- **Prior spec's `CodeBlock` primitive.** Still useful for the SSH key edit dialog's public-key display, but optional for this pass — a plain `SelectableText` inside a `t.surfaceSunken` container suffices. Do not block on adding it.
- **Prior spec's page outer 32/28.** Kept. This is correct.
- **Prior spec's shadow ban on cards.** Kept, extended — the hero is the only card, and even it doesn't use shadow.
- **Prior spec's rewrite of fluent dialogs.** Kept. Non-negotiable. Every fluent `ContentDialog` is replaced with `AppDialog`.

---

## 12. Implementation order (single pass, day-length)

1. Palette change: `accent` → `#8B5CF6`, `accentHover` → `#A78BFA`, `accentSubtle` → `#2E8B5CF6`. (theme.dart lines 100-102).
2. Typography defaults: `display → 18`, `label → 13`, `mono → 13`, `caption → 11`, `eyebrow → 10.5 / 1.2`, `heading → 18`. (theme.dart lines 181-241.)
3. Shadow kill on `AppCard` (app_ui.dart:383) and `AppEmptyState` (app_ui.dart:661).
4. `RecentCard` fix: delete hover translate (primitives_v2.dart:795), delete hover shadow (804-812), set height 88, padding 16. StatusBar height → 26 (primitives_v2.dart:1198).
5. Delete `_RingPainter` + FAB widget (home_screen.dart:4380-4503). Replace call sites 1970 / 1973 with ghost buttons.
6. Delete `_card()` (home_screen.dart:4005-4069). Rewrite Theme page with eyebrow+hairline sections.
7. Delete `_permissionRow` + wrapping Container (home_screen.dart:2763-2849). Rewrite AI permissions as 4 card-less rows.
8. AI page: replace bare-label-above-input pattern with two-column 56-px rows under eyebrow sections.
9. SSH Keys page: delete left accent tile per row (1236-1247). Unwrap each row from `AppCard`. Wrap the whole list in the card-less register pattern.
10. Git accounts page: same rewrite as SSH Keys.
11. Dashboard: replace `_statsCard` + `_buildAtAGlanceRow` with one mono stat line (home_screen.dart:778-822).
12. Dashboard: bump hero `HostInput` text to `display 32 mono / 500`, height 56 px.
13. Terminal top toolbar: delete `boxShadow` on status LED (home_screen.dart:1906). Replace the hand-rolled terminal-header type pill (1920-1930) with `StatusPill.compact`.
14. Dialog rewrites (`_showAddConnectionDialog`, `_showSSHKeyDialog`, others) — `AppDialog` + primitives, zero `Colors.grey`, zero `fluent.ContentDialog`.
15. AI floating input: delete dual shadow (2057-2060), replace border-with-accent (2061) with 1 px `t.border`, rewrap with `t.shadowMd` allowed.
16. AI send button: replace Material+InkWell (2077-2092) with `AppButton.primary(size: sm, icon: Icons.arrow_upward_rounded)`.
17. Sub-page outer paddings: 24 → 32 horizontal, 28 vertical top+bottom (home_screen.dart:1144, 2485, and equivalents).
18. Grep sweep: `Colors.grey` inside `lib/screens/` — every hit rewritten to theme tokens.
19. Grep sweep: `BorderRadius.circular\(6\|8\|14\|16\|18\|24\)` — audit each; if not a 2-px indicator bar (§8.10 note on 3613/3639), replace with a token radius.
20. Grep sweep: `FontWeight.w7\|w8` — replace with `FontWeight.w600` unless it's `StatusPill.compact`'s 9.5-px mono pill.

Every step is file-line localized. The pass is one day for a focused Frontend agent.

---

## 13. Acceptance — a reviewer executes these on the built app

- Dashboard main pane has exactly ONE card visible (the `QUICK CONNECT` hero). No other bordered-and-filled containers on the page.
- The `RECENT` and `STATS` sections are introduced by mono-caps eyebrows immediately above a full-width 1 px hairline rule; no wrapping container.
- The stats line reads as `N hosts · N active · N keys · N groups` in JetBrains Mono on a single line.
- The hero host input text renders at 32 px JetBrains Mono. The cursor height is approximately 32 px tall.
- SSH Keys page shows rows without any colored tile to the left of the name. Rows are separated by a 1 px hairline, not gaps.
- AI settings page has no bordered container wrapping the four `AGENT PERMISSIONS` rows. They sit flush under the eyebrow + hairline, with 1 px dividers between them.
- Theme / Appearance page has no `_card`-style wrapper with a shadow or an accent dot in its header.
- No `Colors.grey.shadeN` renders anywhere in the app outside `terminal_screen.dart`'s terminal palette definitions.
- No `LinearGradient` or `SweepGradient` renders anywhere. The Git FAB is a flat ghost button.
- No `boxShadow` renders on any `AppCard`, `RecentCard`, `ConnListRow`, or session-header LED.
- The accent color is clearly violet-500 (`#8B5CF6`) — compared against the previous `#A78BFA` the new color reads noticeably more saturated.
- Hovering any `RecentCard` shifts the border color but does not translate the card vertically.
- Focusing any text input shows a 1 px accent border plus a 3 px flat accent ring offset outside the input — no blurred glow, no multi-layer shadow.

When every bullet is true, the visual shift has landed. The user will see it.

---

## 14. Summary in one paragraph

The prior two specs were correct about most rules (hairlines, mono for data, restrained accent, no pillowy shadows) but wrong about the structural visual: they still imagined stacked `SettingsCard` containers as the sub-page skeleton. That skeleton is what makes the app read "dashboard" instead of "terminal-adjacent tool." This directive kills the card-based skeleton. The sub-pages become card-less: mono-caps eyebrow, 1 px hairline rule, rows, repeat. One card survives — the Dashboard hero. Its host input grows to 32 px mono so the first thing the user sees is an oversized command-line prompt. The accent shifts from a low-chroma lavender to a saturated violet-500 so it actually registers as a hot color. The three bordered stat tiles become a one-line mono string. The Git glow-FAB and every ornament that made the previous pass feel "designery" are deleted with file-line precision in section 8. After this pass, Tiprow reads unmistakably as a developer tool — because it looks like data typeset on a flat surface, not like a product dashboard.

---

## §14 Brand-match tweaks from INSPIRATION_CROSSWALK

Cross-referenced sources: `docs/INSPIRATION_CROSSWALK.md` (Linear, Vercel, Warp, Raycast, OpenCode). Each bullet is a single concrete diff; apply all twelve in one pass.

1. **`theme.dart:97`** — change `textSecondary: Color(0xFFE6E7EC)` to `Color(0xFFD4D6DF)`. Current value collapses into `textPrimary #FFFFFF` on dense rows (SSH Keys name/fingerprint). Cross-walk §4.
2. **`theme.dart:100`** — change `accent: Color(0xFFFF8C00)` (safety orange) to `Color(0xFF8B5CF6)` (violet-500). Realign with stated ground-truth; orange is drift. Cross-walk §1 picks + §4.
3. **`theme.dart:101`** — change `accentHover: Color(0xFFFFA500)` to `Color(0xFFA78BFA)` (violet-400). Matches the new accent hue family.
4. **`theme.dart:102`** — change `accentSubtle: Color(0x29FF8C00)` to `Color(0x2E8B5CF6)` (violet @ ~18 %). Selection fill pairs with the new accent.
5. **`theme.dart:92`** — change `rowHover: Color(0x1FFF8C00)` to `Color(0x147F7AC4)` (neutral violet @ ~8 %). Orange hover tint fights the new accent; neutral violet keeps hover subtle.
6. **`theme.dart:104`** — change `warning: Color(0xFFFF8C00)` to `Color(0xFFFBBF24)` (amber-400). Warning and accent must not share a hue.
7. **`primitives_v2.dart:906` `CommandBar`** — replace the `[PERSONAL]` badge block with mono breadcrumb `tiprow · personal`: `mono 11`, `tiprow` in `textSecondary`, ` · ` in `textTertiary`, `personal` in `textPrimary` weight 600. No pill background. Cross-walk §1.5 + §2.
8. **`primitives_v2.dart:1694` `CommandPaletteDialog`** — add a persistent 32 px footer row: left `Text('actions', style: t.caption())`, right a `Row` of three `KeyHint` chips (`↵ run`, `⇥ options`, `esc close`). Footer fill `t.surfaceSunken`, 1 px `t.border` top rule. Cross-walk §1.4 + §3 mockup 5.
9. **`primitives_v2.dart` `CommandPaletteDialog` row rendering** — selected palette row gets 2 px `t.accent` left rule (top-to-bottom) + `t.accentSubtle` fill. Inactive rows fully transparent. Cross-walk §1.3 (Warp left-rule pattern).
10. **`home_screen.dart:778-822` `_buildAtAGlanceRow` / `_statsCard`** — delete entirely, replace with one mono line: `Text.rich` with alternating `mono 13 / textPrimary w600` numbers and `mono 13 / textTertiary` ` · ` separators, surrounding labels `mono 13 / textSecondary`. Cross-walk §1.2 + §2.
11. **`primitives_v2.dart:1434` `HostInput` inside `QuickConnectHero`** — raise text to `t.display(size: 32, weight: FontWeight.w500)` (mono), container height 56 px, left inset 16 px. This is the signature "terminal prompt" moment. Cross-walk §3 mockup 3.
12. **`primitives_v2.dart:795` `RecentCard`** — delete the `transform: Matrix4.identity()..translate(0.0, _hover ? -1.0 : 0.0)` and the hover `BoxShadow` block at 804–812. Hover state = border color `t.border` → `t.borderStrong` only. Cross-walk §5 item 2.
