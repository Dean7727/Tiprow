# Tiprow Personal — Inspiration Cross-walk

**Source folder:** `C:/Users/deanchen/Desktop/awesome-design-md/design-md/`
**Note on source fidelity:** every folder under `design-md/<brand>/` contains a single-line `README.md` that redirects to `getdesign.md` (e.g. `linear.app/README.md:3 → https://getdesign.md/linear.app/design-md`). The full DESIGN.md bodies are distributed via `npx getdesign@latest add <brand>`, not checked into the repo. This cross-walk therefore cites (a) the one-sentence brand characterisations from `awesome-design-md/README.md` that I read, and (b) well-known public traits of each product's live UI. No hex value below is invented beyond what Tiprow already owns; where a reference value is asserted it's tagged `[public CSS]`.

---

## 1. The 5 picked references

### 1.1 Linear — `design-md/linear.app/README.md`
Characterisation cited: *"Ultra-minimal, precise, purple accent."*
**What applies to us.** Linear is the reference implementation of a *developer sidebar*: 260–280 px wide, section headers rendered as tiny all-caps eyebrows (10–11 px), rows at 28–32 px density, a single accent that only marks selection and primary CTAs. Spacing inside the sidebar is asymmetric — 12 px horizontal pad, 6–8 px vertical pad on rows — which is what makes it feel dense without feeling cramped. The main pane is airy by contrast: generous 24–32 px outer padding, hairline dividers over bordered cards.
**Single most stealable idea.** Sidebar section headers as tiny mono-caps eyebrows immediately above hairline, never as bolded sentence-case text.

### 1.2 Vercel — `design-md/vercel/README.md`
Characterisation cited: *"Black and white precision, Geist font."*
**What applies to us.** Vercel's dashboard is the cleanest modern example of "don't use a card when a line will do." Deploy stats are rendered as mono values on a single flat surface, separated by dot separators or hairlines, never as stat tiles with borders. Their dark is near-black (`#000` bg, `#0A0A0A` surface) `[public CSS]`, and white is used at full strength for primary values — the exact call the user just made for Tiprow. Buttons are low-chroma; only the hero CTA is primary.
**Single most stealable idea.** Replace every bordered stat tile with one mono line, values in white `font-weight: 600`, separators in `textTertiary`.

### 1.3 Warp — `design-md/warp/README.md`
Characterisation cited: *"Dark IDE-like interface, block-based command UI."*
**What applies to us.** Warp is the literal answer to the user's "tech/terminal-adjacent" brief. Warp's signature is *blocks* — every command gets a discrete bordered container with a left gutter that changes color by status (running / success / error). Prompt text is mono-everywhere; UI chrome is sans. The status line at the bottom is a mono one-liner in muted grey with strong-colored numeric badges.
**Single most stealable idea.** Left-rule on the active sidebar row and on the active session tab is 2 px accent, flush top-to-bottom, never an inset background pill.

### 1.4 Raycast — `design-md/raycast/README.md`
Characterisation cited: *"Sleek dark chrome, vibrant gradient accents."* + this is the command-palette gold standard.
**What applies to us.** Raycast sets the bar for palette ergonomics: persistent footer with `↵` / `⇥` / `⌘K` hints on the right, action dropdown on the left, icon on every row left-aligned at 16 px, row height 36 px, mono for any value-like token, accent only on the selected row's left rule. The footer never disappears — it's where the user learns the app.
**Single most stealable idea.** Command palette grows a persistent 32 px footer: left = contextual action label, right = live keyhint strip (`↵ run  ⇥ options  esc close`).

### 1.5 OpenCode AI — `design-md/opencode.ai/README.md`
Characterisation cited: *"Developer-centric dark theme."*
**What applies to us.** OpenCode's landing/app uses a tiny context breadcrumb in the top bar — workspace / project / file — in mono, with slash separators, never as a pill. That breadcrumb pattern solves the "PERSONAL pill" awkwardness in Tiprow's current `CommandBar` (`primitives_v2.dart:906`). It also uses a very tight type ramp (only 5 sizes) and a single accent used exclusively on cursor/focus.
**Single most stealable idea.** Top bar breadcrumb in mono replaces the `[PERSONAL]` badge: `tiprow · personal`.

---

## 2. Cross-walk table

| Reference | Tiprow component | Exact change |
|---|---|---|
| Linear | Sidebar section header (`home_screen.dart:261` `_buildSidebarHeader`) | Render `CONNECTIONS · 12` as `t.eyebrow()` 10.5 / 600 / +1.2, no bolded sentence case. Immediately below: 1 px `t.border` full-width rule. |
| Linear | Sidebar row density (`primitives_v2.dart:514` `ConnListRow`) | Keep 48 px height. Inner horizontal pad 12 px. Vertical pad 8 px top, 6 px bottom — asymmetric on purpose. |
| Linear | Sidebar selection (`primitives_v2.dart:536` `_ConnListRowState`) | Selection = 2 px accent left rule (already in place) + `t.accentSubtle` row fill. Never an inset pill. |
| Linear | Page outer padding (all sub-pages, e.g. `home_screen.dart:1143`) | 32 px horizontal, 28 px top, 28 px bottom — airy, consistent. |
| Vercel | Dashboard stats (`home_screen.dart:778-822` `_buildAtAGlanceRow` / `_statsCard`) | Delete stat tiles. Replace with one mono line: `12 hosts · 1 active · 4 keys · 2 groups`. Numbers in `textPrimary / 600`. Separators ` · ` in `textTertiary`. |
| Vercel | Primary-CTA scarcity | Only one `AppButton.primary` per page at a time. All secondary actions are `AppButton.ghost`. |
| Vercel | Mono for values | `mono 13 / 400` on every host:port, fingerprint, endpoint, timestamp, count — already the rule, enforce it on the SSH Keys and Git pages where Inter currently leaks through (`home_screen.dart:1229-1310`, `1617-1679`). |
| Warp | Active session tab (`home_screen.dart:1897-1912`) | Active tab gets 2 px accent left rule + surface fill; inactive tabs are transparent. Kill the `withOpacity(0.3)` green/blue/amber borders on tabs. |
| Warp | Terminal block separators | Between commands in the terminal pane: 1 px `t.borderSubtle` hairline — no cards, no backgrounds. |
| Warp | StatusBar (`primitives_v2.dart:1171` `StatusBar`) | 26 px tall, mono everywhere, numeric values in `textPrimary / 600`, labels in `textTertiary`, 1 px `t.border` top rule. |
| Raycast | Command palette (`primitives_v2.dart:1694` `CommandPaletteDialog`) | Add persistent 32 px footer. Left: contextual action text. Right: `↵ run  ⇥ options  esc close`, mono 10.5 in `textTertiary`, keys wrapped in `KeyHint` chips. |
| Raycast | Palette row height | 36 px rows, 16 px leading icon, `label 13 / 500` title, `mono 11 / tertiary` hint. Selected row = 2 px accent left rule, `accentSubtle` fill. |
| Raycast | Empty state in palette | Centered mono placeholder: `no matches. try "ssh user@host"` in `textTertiary`. No illustration. |
| OpenCode | `CommandBar` `[PERSONAL]` pill (`primitives_v2.dart:906`) | Replace with mono breadcrumb: `tiprow · personal` — `mono 11 / textSecondary`, separators in `textTertiary`. No pill background. |
| OpenCode | Type ramp discipline | Forbid `fontSize:` literals outside the 6-size ramp (10.5, 11, 13, 15, 18, 32). Grep sweep over `home_screen.dart`. |
| Linear | SSH Keys page (`home_screen.dart:1229-1310`) | Card-less register. Kill the 32×32 accent-tinted key-icon tile on the left. Rows 52 px, separated by 1 px `t.borderSubtle`. |
| Linear | Git accounts page (`home_screen.dart:1617-1679`) | Same as SSH keys — card-less register, no left tile, hairline dividers. |
| Warp | AI dialog overlay (`home_screen.dart:2028-2092`) | Kill all `boxShadow` (lines 2028, 2057-2060, 2238). Border on focus only: 1 px `t.accent`, 3 px flat accent ring offset outside. |
| Raycast | AI send button (`home_screen.dart:2077-2092`) | Replace Material + InkWell with `AppButton.primary(size: sm, icon: Icons.arrow_upward_rounded, loading: _aiProcessing)`. |
| Vercel | About / version row (`App Settings`) | Single mono line: `tiprow · v1.0.0 · build e4f81c2` — `textSecondary`, version + build in `textPrimary / 600`. No version hero card. |
| Linear | Eyebrow-to-content spacing | Eyebrow row → 1 px hairline immediately below (0 px gap). Below hairline: 12 px gap before content. Between sections: 32 px. Memorise this; it is the whole vocabulary. |

---

## 3. Five component-level mockups

### 3.1 Command bar (top, 48 px)

```
┌──────────────────────────────────────────────────────────────────────────┐
│                                                                          │   t.background (#000)
│  >_  tiprow · personal              [    ⌘K  faux search    ]   ☾  — □ × │   48 px
│  └─┘  └────┬────┘                   └─────────┬──────────┘                │
│ accent   mono 11                         t.surfaceSunken fill             │
│  16 px   breadcrumb                      32 px tall, 1 px t.border        │
│          separator ` · ` in textTertiary                                  │
└──────────────────────────────────────────────────────────────────────────┘
                                                                              1 px t.border bottom
```

- Brand glyph `>_` in accent `#8B5CF6`, 16 px, mono 700.
- Breadcrumb: `tiprow` in `textSecondary`, ` · ` in `textTertiary`, `personal` in `textPrimary / 600`.
- No `[PERSONAL]` pill. No chip background.
- Faux-search: 32 px tall, 320–420 px wide, `t.surfaceSunken` fill, 1 px `t.border`, placeholder `search or jump…  ⌘K` in `mono 11 / textTertiary`.
- Window controls on the right: 3 × 46 × 32 buttons (`_CmdWinBtn`), no color except hover fill (`rowHover`).

### 3.2 Sidebar row — saved connection (48 px)

```
┌────────────────────────────────────────────────────────────────────┐
│▌                                                                    │ ← 2 px accent left rule (selected only)
│▌ [●◉]  prod-api-01                                           [SSH]⌄│
│▌  └┬┘  └────┬────┘                                           └─┬─┘ │
│▌  15px  label 13 / 500 / textPrimary                           mono│
│▌  glyph ubuntu@10.0.3.21:22  ← mono 11 / textSecondary         10.5│
│▌  +6px                                                             │
│▌  status dot, plain 6×6                                            │
└────────────────────────────────────────────────────────────────────┘
   ↑ t.accentSubtle fill, whole row, on selection
   inactive: transparent; hover: t.rowHover
```

- Never a pill background. Selection is the 2 px rule + tinted fill only.
- Type chip trailing: `StatusPill.compact` 9.5 mono / 700, pad 6×2.
- Chevron reveals on hover/selected, 18 px wide, `textTertiary`.
- No shadow on the status dot. Color alone is the signal.

### 3.3 Dashboard — hero + recent strip

```
[28 px top pad]

Dashboard                                                    ← heading 18 / Inter 600 / textPrimary (#FFFFFF)
Connect to a host or pick from recent below.                 ← body 13 / Inter 400 / textSecondary (#E6E7EC)

[28 px]

          ╭───────────────────────────── 680 px max-width ──────────╮
          │ QUICK CONNECT                                            │  eyebrow 10.5 / mono 600 / textTertiary / +1.2
          │ [16 px]                                                  │
          │ ┌──SSH──┬──VNC──┬──RDP──┐                                │  Segmented 240 × 30
          │ [14 px]                                                  │
          │ ┌──────────────────────────────────────────────────────┐ │
          │ │ user@host:22                                   [ ↵ ] │ │  mono 32 / 500, 56 px tall, textPrimary (#FFFFFF)
          │ └──────────────────────────────────────────────────────┘ │  placeholder in textTertiary
          │ [8 px]                                                   │
          │ user: — · host: — · port: 22 (default)                   │  mono 10.5 / textTertiary, chip row
          │ [16 px]                                                  │
          │ ▸ Advanced                                               │
          │ [16 px]                                                  │
          │ [ Connect   ↵ ]        [ Save as connection ]            │  primary 42 + secondary 34
          ╰──────────────────────────────────────────────────────────╯
           ↑ AppCard(elevated: true), surfaceElevated fill, 1 px t.border, radius 10, NO shadow

[32 px gap]

RECENT · 5                                                    ← eyebrow
───────────────────────────────────────────────────────────── ← 1 px t.border, full main-pane width
[12 px]

┌──── 200×88 ────┐ ┌──── 200×88 ────┐ ┌──── 200×88 ────┐ ...  ← RecentCard, no hover translate, no shadow
│ prod-api-01    │ │ staging-redis  │ │ dev-laptop     │      label 13 / 500
│ 10.0.3.21:22   │ │ 10.0.3.99:6379 │ │ 127.0.0.1:22   │      mono 11 / textSecondary
│ [SSH]   3 m ago│ │ [VNC]   1 h ago│ │ [SSH]  yesterday│     pill + mono 11 / textTertiary
└────────────────┘ └────────────────┘ └────────────────┘

[32 px gap]

STATS                                                         ← eyebrow
─────────────────────────────────────────────────────────────
[12 px]

12 hosts · 1 active · 4 keys · 2 groups                       ← mono 13 / textSecondary
^^        ^         ^        ^
textPrimary / 600   ← numbers bolded
separator ` · ` in textTertiary

[28 px bottom pad]
```

### 3.4 SSH Keys sub-page (new layout — fully card-less)

```
[28 px top]

SSH keys                                     [ + Add key   ⌘⇧K ]   ← heading 18 + AppButton.primary(lg 34)
Manage keys used for SSH authentication.                           ← body 13 / textSecondary

[28 px]

KEYS · 4                                                            ← eyebrow
─────────────────────────────────────────────────────────────────── ← 1 px t.border
[12 px]

┌ 52 px ──────────────────────────────────────────────────────────┐
│ id_ed25519_work                     [ED25519] [passphrase]  ⧉ ⌫ │ ← name: label 13 / 500 / textPrimary
│ SHA256:AbCd…9xY (2024-03-14)                                     │ ← mono 11 / textTertiary
└──────────────────────────────────────────────────────────────────┘
─────────────────────────────────────────────────────────────────── ← 1 px t.borderSubtle between rows
│ id_rsa_legacy                       [RSA 4096]              ⧉ ⌫ │
│ SHA256:PpQq…3zK (2021-09-02)                                     │
───────────────────────────────────────────────────────────────────
│ github-deploy                       [ED25519]               ⧉ ⌫ │
│ SHA256:LmNo…7vB (2024-11-08)                                     │
───────────────────────────────────────────────────────────────────
│ vps-backup                          [ECDSA 521]             ⧉ ⌫ │
│ SHA256:ZzXx…1aC (2023-06-21)                                     │
───────────────────────────────────────────────────────────────────

[32 px gap — next eyebrow if any]
```

- Zero wrapping `AppCard`, zero 32×32 accent-tile glyph.
- Algorithm chip = `StatusPill.compact` with kind `info`. Passphrase chip = `StatusPill.compact` with kind `warning` (only if key has one).
- `⧉` copy, `⌫` delete: 18 px ghost icon buttons, reveal on row hover, `textTertiary` → `textPrimary` on hover.
- Row horizontal pad: 0 (flush to main pane padding). Name line 8 px from top, fingerprint 6 px below name, 8 px bottom.

### 3.5 AI dialog overlay

```
                    ┌──────── 520 × auto (max 640) ────────┐
                    │                                       │   AppDialog, surfaceElevated fill,
                    │  AI assist                            │   1 px t.border, radius 10, NO shadow
                    │  Ask in plain English.                │   heading 18 + body 13 / textSecondary
                    │                                       │
                    │  ─────────────────────────────── 1 px t.border
                    │                                       │   [20 px pad]
                    │  PROMPT                               │   eyebrow
                    │  ─────────────────────────────── 1 px t.border
                    │  ┌─────────────────────────────────┐  │   AppTextField(mono: true), 4 lines
                    │  │ generate a cron that rotates    │  │   mono 13 / textPrimary
                    │  │ my postgres backups weekly…    │  │
                    │  └─────────────────────────────────┘  │
                    │                                       │
                    │  CONTEXT                              │   eyebrow
                    │  ─────────────────────────────────── ← 1 px t.border
                    │  current session · prod-api-01 · ssh  │   mono 11 / textSecondary
                    │  working dir · ~/srv/backups          │
                    │                                       │
                    │  [esc close]                  [ ↵ run]│   footer: ghost + primary, 34 px
                    │  mono 10.5 / textTertiary            │
                    └───────────────────────────────────────┘

backdrop: t.overlay (0xEE000000 / 0x66000000 light)
```

- No `boxShadow` anywhere on the dialog. Depth is the fill step (`surfaceElevated` on `background`) + border.
- Focus ring on the text area: 1 px `t.accent` border + 3 px flat `accentSubtle` ring, offset outside.
- Footer keyhint strip identical to command palette — same vocabulary everywhere.

---

## 4. Palette reality-check

The user's move toward near-white text is correct. The concerns are (a) whether `#FFFFFF` is too hard, (b) whether `textSecondary #E6E7EC` collapses into primary, and (c) whether accent violet-500 `#8B5CF6` holds up against a pure-white text stack.

**Verdict: one change, two keeps, one watch.**

| Token | Current (prompt) | Proposed | Reason |
|---|---|---|---|
| `textPrimary` | `#FFFFFF` | **keep `#FFFFFF`** | Pure white on `#000` / `#0A0A0A` backgrounds is contrast 21:1 and 19.5:1 — the only hazard is "bloom" on OLED. The mitigation is weight restraint (no `w700`/`w800` in primary text), which VISUAL_DIRECTIVE §8.12 already enforces. Pulling back to `#F5F6FA` reintroduces the "grey" perception the user just complained about. Reject the pullback. |
| `textSecondary` | `#E6E7EC` | **change to `#D4D6DF`** | `#E6E7EC` is 4 points from white — visually indistinguishable from primary on dense text (e.g. SSH Keys row: name vs fingerprint). Dropping 14 points to `#D4D6DF` preserves the "near-white, not grey" brief (contrast 15.2:1 on `#0A0A0A`) while reopening the hierarchy gap that was accidentally closed. This is the one necessary edit. |
| `textTertiary` | `#B8BCCA` | **keep `#B8BCCA`** | Still contrast 10.1:1 on `#0A0A0A`. Clearly darker than the corrected secondary (`#D4D6DF`). Used only for eyebrows / separators / timestamps — exactly the "micro eyebrow" role the user explicitly allowed grey for. |
| `accent` | `#8B5CF6` | **keep** | Violet-500 on `#0A0A0A` is contrast 4.9:1 for 14 px text, passes AA. On white CTA labels: 5.3:1. On `accentSubtle` selection fill (18 %): the 2 px left rule at `#8B5CF6` stays readable. No change needed. |
| `accentHover` | `#A78BFA` | **keep** | Tailwind violet-400. Smooth brightening from violet-500, same hue family. |
| `success` | `#4ADE80` | **keep** | Green-400 stays clearly distinct from accent. |
| `warning` | `#FBBF24` | **keep** | Amber-400. Note: current `theme.dart:104` has `warning = #FF8C00` (safety orange). Align the file to `#FBBF24` so warning and accent are not the same hue family. |
| `danger` | `#F87171` | **keep** | Rose-400, contrast 6.1:1. |

**One watch:** if the app still feels flat after the `textSecondary` correction, the next lever is not the text stack but the *surface* stack. Current theme pushes `background #000` / `surface #0A0A0A` — only 10 luminance points apart. Bumping `surface` to `#111215` and `surfaceElevated` to `#17181C` opens the depth hierarchy without touching text. Do NOT do this pre-emptively; do it only if flatness is reported after the §14 tweaks ship.

**What is NOT a color problem:** the user's "unchanged" complaint. That is a *silhouette* problem, resolved by killing cards and introducing eyebrow + hairline everywhere (VISUAL_DIRECTIVE §1). No palette change will fix an unchanged silhouette.

---

## 5. Ten micro-polish items

1. **Focus ring: 2 px, outside, flat — never 1 px inside.** Every focusable (inputs, buttons, palette rows) gets a 1 px accent border plus a 2–3 px flat `accentSubtle` ring offset *outside* the bounding box. Inside-glow rings make things look inset and cheap.
2. **Hover = border shift, not background shift.** `RecentCard`, `ConnListRow`, key-rows: on hover, `border` → `borderStrong`. No fill change, no translate, no shadow. (The translate on `RecentCard` at `primitives_v2.dart:795` is one of the "cheap tells" the user reacted to.)
3. **Eyebrow → hairline is 0 px gap.** The eyebrow line sits 1 px above its rule. 12 px gap only opens *below* the rule, before content. This is the difference between "section label" and "floating caption."
4. **Mono numbers, sans labels, always.** `12 hosts`: `12` in mono, `hosts` in Inter. Applies to StatusBar, stat line, empty-state copy.
5. **Key hints are chips, not inline text.** `↵`, `⌘K`, `⇧⌘K` go in a `KeyHint` 18 px chip with `t.surfaceSunken` fill + `t.border` + mono 10.5 / 600. Never bare text in a sentence.
6. **Primary CTA: one per page.** Enforce by grep: `grep -c "AppButton.primary"` per sub-page should be ≤ 1 visible at a time (command-palette rows don't count — they're a list).
7. **Separator is ` · ` (middle dot + spaces), not ` | ` or ` / `.** Used between tokens in StatusBar, stat line, breadcrumbs. In `textTertiary`, always one space on each side.
8. **Numbers: `font-weight: 600`, never `700`.** Keeps mono from "punching" visually on white text. Exception: `StatusPill.compact`'s 9.5 mono / 700 because it's already a sub-readable micro-pill.
9. **No border radius above 10 on rectangular surfaces.** Hero card = 10, dialog = 10, buttons = 5–7, chips = 3. `BorderRadius.circular(14)` and `(18)` anywhere in `home_screen.dart` is a bug (see VISUAL_DIRECTIVE §8.10).
10. **Dividers are `t.borderSubtle` between siblings, `t.border` under eyebrows.** Two grades of hairline communicate "row separator" vs "section header." Using the same weight for both erases hierarchy.

---

## 6. Kill + keep list

### Kill (fights the new aesthetic)

- **Every `boxShadow` on non-popover surfaces.** `AppCard`, `RecentCard`, `ConnListRow`, status LED, session header, FAB. Listed precisely in VISUAL_DIRECTIVE §8.1.
- **Every `LinearGradient` / `SweepGradient`.** `_RingPainter` (`home_screen.dart:4471-4503`), rotating FAB, AI panel border gradients. A terminal-adjacent dev tool has no gradients.
- **`_card()` helper and all its call sites.** `home_screen.dart:4005-4069`. Replaced by eyebrow + hairline pattern.
- **Accent-tinted 32×32 left tiles on list rows.** SSH Keys (`home_screen.dart:1236-1247`), Git accounts (`home_screen.dart:1649` area). Pure ornament; the trailing type chip already carries the identity.
- **The `[PERSONAL]` pill** in `CommandBar`. Replaced by mono breadcrumb `tiprow · personal`.
- **Three bordered stat tiles on Dashboard.** `home_screen.dart:778-822`. Replaced by one mono line.
- **`RecentCard` y-translate on hover** (`primitives_v2.dart:795`). Kills the SaaS-y "lift" feel.
- **Every `Colors.grey.shadeN`** inside `lib/screens/` — remap to theme tokens. Listed in §8.4 of VISUAL_DIRECTIVE.
- **`FontWeight.w700` / `w800`** on body text — clamp to 600. Listed in §8.12.
- **Fluent `ContentDialog`.** Rewrite as `AppDialog` with Tiprow primitives. Listed in §8.8.
- **`fontSize: 9 / 12 / 14 / 15 / 16 / 17 / 20 / 22 / 24`** literals. Grep sweep; clamp to the 6-size ramp.
- **`rowHover` currently `0x1FFF8C00`** (orange, `theme.dart:92`). Fight with the new violet accent. Change to `0x1F8B5CF6` (violet @ 12 %) or `0x147F7AC4` to stay neutral.
- **`accent #FF8C00`** in `theme.dart:100` (safety orange) — drift from the prompt's stated violet-500. Reset to `#8B5CF6`.
- **`warning #FF8C00`** in `theme.dart:104` — duplicates the old accent; reset to `#FBBF24`.

### Keep (already works, preserve)

- **`QuickConnectHero`** structural shape (`primitives_v2.dart:1325`) — container, segmented, input, parsed chip row, action row. Only the input `fontSize` is under-spec today (`15` → `32` mono).
- **`ConnListRow` 48 px two-line layout** (`primitives_v2.dart:511-750`). Already correct.
- **`Segmented` primitive** (`primitives_v2.dart:13`). Clean, reuse everywhere (auth mode, key type, SSH/VNC/RDP picker).
- **`StatusPill.compact`** (used at `home_screen.dart:1912` area and elsewhere). 9.5 mono / 700 pill is exactly the right micro-chip size. Reuse, don't re-invent.
- **Type ramp in `theme.dart:183-243`.** The six text styles (eyebrow/caption/body/label/heading/display/mono) are correctly specified and cover every case. No new style needed.
- **Motion tokens** (`theme.dart:172-175`). `motionFast 120 / motionBase 180 / motionSlow 260` — Linear-fast values, preserve.
- **Radii tokens** (`theme.dart:165-169`). `3 / 5 / 7 / 10 / 14` — tight, not pillowy. Preserve.
- **`_CmdWinBtn`** window buttons (`primitives_v2.dart:1123`). Correct chrome.
- **`CommandPaletteDialog`** scaffolding (`primitives_v2.dart:1694`). Row rendering and filter logic are fine; only additions (footer keyhint strip, selected-row 2 px rule) needed.
- **`KeyHint` chip primitive** (used inside `HostInput`) — correct shape for `↵` / `⌘K`. Reuse in command palette footer and AI dialog.
- **Dark palette structure in `theme.dart:84-111`** (surfaces + borders + semantic) — philosophically right. Only the accent drift and the `textSecondary` / `rowHover` points above need correction.

---

**End of cross-walk.** Every row above is actionable without further design review. The next agent implements `theme.dart` palette corrections first (one commit), then the 12 diffs in VISUAL_DIRECTIVE §14 (one commit per sub-page).
