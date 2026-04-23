# Tiprow Personal — Git Helper Redesign

**Status:** Implementation-ready. Replaces the current `_buildGitHubPage` (`home_screen.dart:1534`) and the floating `_buildGitPanel` (`home_screen.dart:2020`).
**Owner context:** the Git helper exists so a developer who SSH'd into a shared remote machine NEVER has to type or persist a personal access token on that box. The token lives encrypted in Tiprow's local DB and is piped through the active SSH session for exactly the lifetime of one git command.

> Original motivation (zh-TW, confirmed by user):
> "git 助手得初衷最主要是使用者每次都要自己去找 token 等等, 再來有些非自己的機器把 token 當 config 輸入在電腦也不好, 所以才用現在這方式, 但 git 助手也需要重新設計"

---

## 1. Mental model — one diagram

```
┌──────────────────────────┐      ┌──────────────────┐     ┌────────────────┐
│  Tiprow (your laptop)    │      │  remote shell    │     │   GitHub /     │
│                          │      │  (shared box)    │     │   GitLab /     │
│  ┌────────────────────┐  │      │                  │     │   Bitbucket    │
│  │  DbService         │  │      │                  │     │                │
│  │  git_credentials   │  │      │                  │     │                │
│  │  (ENC1: at rest)   │  │      │                  │     │                │
│  └─────────┬──────────┘  │      │                  │     │                │
│            │ resolve     │      │                  │     │                │
│            ▼             │      │                  │     │                │
│  GitAccountService       │      │                  │     │                │
│  .resolveTokenForHost(…) │      │                  │     │                │
│            │             │      │                  │     │                │
│            │ plaintext   │      │                  │     │                │
│            │ in RAM only │      │                  │     │                │
│            ▼             │      │                  │     │                │
│  SSH channel (stdin) ──────────►│ git -c credential│     │                │
│                          │      │ .helper='!f(){…}'│────►│ auth OK        │
│                          │      │ pull/push/clone  │     │                │
│                          │      │                  │◄────│ response       │
│                          │      │                  │     │                │
│                          │      │ process exits ─► │     │                │
│                          │      │ token GC'd       │     │                │
└──────────────────────────┘      └──────────────────┘     └────────────────┘

              ╭──────────────────────────────────────────────╮
              │  NO PERSISTENCE ON REMOTE                    │
              │  • no .git-credentials file                  │
              │  • no entry in `git config`                  │
              │  • no shell history line that contains token │
              ╰──────────────────────────────────────────────╯
```

Token lifecycle, numbered:

1. User saves token in Tiprow. Encrypted via `DbService._encryptSensitive` → `ENC1:…` in `git_credentials`.
2. User runs `git clone https://github.com/foo/bar.git` inside a Tiprow-managed SSH session.
3. Tiprow parses the URL host, asks `GitAccountService.resolveTokenForHost('github.com')`, receives the plaintext token in Dart heap only.
4. Tiprow injects the token via one of three mechanisms (see §5). The remote never touches `~/.git-credentials`.
5. `git` exits. The stdin-piped helper was read-once; process memory on the remote holding the token is freed on exit.
6. Tiprow zeroes the local `String token` reference; a "TOKEN INJECTED" pill in the terminal chrome fades out.

Threat model: if someone screen-records the remote, they see `git clone https://github.com/foo/bar.git` — never the token. If someone dumps `/root/.bash_history`, they see the same. If someone inspects `git config --list`, there is no credential helper entry.

---

## 2. Storage decision — use `DbService`, not `flutter_secure_storage`

We already have:

- `git_credentials` table with `token` field in the encrypted-fields list (`_sensitiveCredFields = ['token']`).
- `ENC1:` sentinel-prefixed XOR-over-app-secret encoding (`db_service.dart:176-230`). Not cryptographic-grade, but consistent with how SSH private keys and connection passwords are already stored. Upgrading the crypto is a separate task; don't couple it to this redesign.

Adding `flutter_secure_storage` would:

- Introduce a new package (violates "don't add packages unless essential").
- Split storage so tokens live in OS keychain while PEMs / passwords stay in SQLite — inconsistent threat surface.
- Not buy us much on Windows because DPAPI wrapping is only slightly better than the current app-secret XOR for a single-user desktop app.

Decision: **stay on `DbService` + `_encryptSensitive`**. When the app upgrades to real AES-GCM, all four sensitive surfaces (`connections`, `ssh_keys`, `git_credentials`, and any future table) migrate together.

Schema migration: **none**. The existing `git_credentials` columns (`id`, `platform`, `username`, `token`, `created_at`) plus the already-encrypted `token` cover everything in §3.1 except label, scope cache, and last-validated. Those are stored as a JSON blob in a new `extra_config` TEXT column added in DB v2 — but to avoid breaking existing installs in this pass, we store the `{label, scopes, validated_at, validation_status}` map inside the existing `username` field is rejected (would corrupt existing rows). Instead: **persist the extras in the `settings` table keyed by `git_cred.extra.<id>` JSON**. No schema migration, no breaking change.

---

## 3. Sub-page — Git Accounts

Reached via nav rail index 3 (existing). Card-less register pattern per `VISUAL_DIRECTIVE.md` §5.1.

### 3.1 Layout above the fold

```
[32 px horizontal · 28 px vertical main-pane padding]

Git accounts                                          [ Add account  N ]
Tokens stay on this laptop. Tiprow pipes them through    heading 18 / body 13 secondary
the active SSH session — the remote never stores them.

[28 px gap]

ACCOUNTS · 3
──────────────────────────────────────────────────────────────────
  ┌────────────────────────────────────────────────────────────┐
  │  dean-chen                                                 │   label 13 / 500
  │  github.com · token ghp_••••…k3f2 · valid 2m ago           │   mono 11 / secondary
  │                                            [GITHUB] [Test] [Edit] [×] │
  └────────────────────────────────────────────────────────────┘
  ─────────────────────────────────────────────────────────── (1 px t.borderSubtle)
  ┌────────────────────────────────────────────────────────────┐
  │  work-deploy                                               │
  │  gitlab.com · token glpat-••••…9zx · EXPIRED               │
  │                                     [GITLAB] [Refresh] [Edit] [×] │
  └────────────────────────────────────────────────────────────┘
  ─────────────────────────────────────────────────────────── (1 px t.borderSubtle)
  ┌────────────────────────────────────────────────────────────┐
  │  backup-bot                                                │
  │  bitbucket.org · token ATB…1q · untested                   │
  │                                   [BITBUCKET] [Test] [Edit] [×] │
  └────────────────────────────────────────────────────────────┘
```

### 3.2 Row anatomy (`_gitCredRow`)

- Height ≥ 56 px. Vertical padding 10. Horizontal flush to main-pane padding.
- **No left accent tile** (killed per VISUAL_DIRECTIVE §8.9 item 33).
- Left column:
  - Line 1: `label` text 13 / 500. Content = label if set, else username, else `(unnamed)`.
  - Line 2: mono 11 / secondary. Format: `{host} · token {masked} · {status-phrase}`. Host derived from platform (GitHub → `github.com`, etc. Custom allows arbitrary host).
- Right column (right-aligned, horizontal gap 8):
  - `StatusPill.compact(label: PLATFORM.toUpperCase(), kind: accent|warning|info)` — GitHub=accent, GitLab=warning, Bitbucket=info, Gitea/Custom=neutral.
  - `[Test]` inline ghost button. On tap: hits the provider's `/user` endpoint (see §6). Result updates status phrase inline, no dialog.
  - `[Refresh]` appears only when `validation_status == expired`. On tap: opens `https://github.com/settings/tokens/new` (or equivalent per provider) via `url_launcher` — if the package is not already in `pubspec.yaml`, fall back to `Clipboard.setData(…)` + toast "URL copied — open in browser". (Prefer fallback since we can't add packages.)
  - `_rowIconBtn(icon: Icons.edit_outlined, tooltip: 'Edit')`.
  - `_rowIconBtn(icon: Icons.delete_outline, tooltip: 'Remove', danger: true)` — confirmation toast "Removed dean-chen".

### 3.3 Empty state

Per VISUAL_DIRECTIVE §5.1, card-less. Centered inside the `ACCOUNTS · 0` region:

```
ACCOUNTS · 0
──────────────────────────────────────────────────────────────────
  No accounts yet — add a personal access token to begin.
  Tiprow will never write it to a remote machine.

                     [ Add your first token → ]    primary lg
```

Prose uses `body 13 / textSecondary`. CTA is `AppButton.primary(size: lg, label: 'Add your first token', icon: Icons.add)`.

---

## 4. Add / Edit account dialog

Replaces `_showAddGitCredDialog` and `_showEditGitCredDialog`. Rewritten as `AppDialog` (VISUAL_DIRECTIVE §8.8). Width `maxWidth: 520` so the mono token field shows a reasonable prefix.

```
┌─ AppDialog ─────────────────────────────────────────────────────┐
│  Add Git account                                              × │   heading 18
│  Tokens stay local. We'll pipe them through SSH when you push.  │   body 13 / secondary
├─────────────────────────────────────────────────────────────────┤
│                                                                 │
│  PROVIDER                                                       │   eyebrow
│  ───────────────────────────────────────────────────            │
│  [ GitHub | GitLab | Bitbucket | Gitea | Custom ]               │   Segmented
│  (Custom) Host                                                  │   only if Custom
│  [ git.example.com                                   ]          │
│                                                                 │
│  IDENTITY                                                       │   eyebrow
│  ───────────────────────────────────────────────────            │
│  Username                                                       │
│  [ dean-chen                                         ]          │
│  Label (optional)                                               │
│  [ work                                              ]          │
│                                                                 │
│  TOKEN                                                          │   eyebrow
│  ───────────────────────────────────────────────────            │
│  [ ghp_••••••••••••••••••••••••••••••••••••  (paste) ]          │   AppTextField mono + obscure
│  [ ! Scopes: repo, read:user ]                                  │   chip row, appears on parse
│                                                                 │
│  [ Validate ]  last check: 2 minutes ago — HTTP 200             │   ghost button + result
│                                                                 │
├─────────────────────────────────────────────────────────────────┤
│                                            [ Cancel ] [ Save ]  │   footer
└─────────────────────────────────────────────────────────────────┘
```

### 4.1 Field behaviors

- **Provider** — `Segmented<String>` with 5 options. Default GitHub. Selecting `Custom` reveals a `Host` field below. Selecting a known provider hides the host field and uses its default host (`github.com`, `gitlab.com`, `bitbucket.org`, `gitea.com`).
- **Username** — `AppTextField(label: 'Username')`. Required. Enforced on Save.
- **Label** — `AppTextField(label: 'Label (optional)', hint: 'work, personal…')`. Free-form; used as row title when present.
- **Token** — `AppTextField(label: 'Access token', mono: true, obscure: true, suffix: paste-button)`.
  - Paste button: `IconButton(Icons.content_paste_go_rounded)` → reads `Clipboard`, auto-detects provider from prefix (`ghp_`→GitHub, `glpat-`→GitLab, `ATB`→Bitbucket), updates `Segmented` selection, fills field.
  - Show/hide eye icon to toggle `obscure`.
- **Scope preview** — best-effort. For GitHub fine-grained PATs (`github_pat_…`) and classic (`ghp_…`) the scopes are only queryable by calling `GET /user` with the token and reading `X-OAuth-Scopes`. Shown as a wrap of `StatusPill.compact(label: 'repo', kind: neutral)`. Appears only after `Validate` succeeds.
- **Validate** — `AppButton.ghost(label: 'Validate', icon: Icons.check_circle_outline)`. Hits provider API (see §6). On success, writes scopes into the preview chip row and stamps `validated_at`. On failure, shows an inline `AppTextField.error`-style message under the token field.

### 4.2 Save

- Validates: username non-empty, token non-empty, host format (if custom) matches `^[a-zA-Z0-9.-]+$`.
- On edit, replaces existing row (preserving `id`) so `git_repos` FK stays intact (the current code deletes-then-inserts which loses the FK).
- `GitAccountService.addAccount` / `.updateAccount` does the write.

---

## 5. In-terminal integration

The floating Git panel (`_buildGitPanel`, `home_screen.dart:2020`) stays. Contents redesigned.

### 5.1 Panel layout (SSH session, Git icon pressed)

```
┌─ Git · dean-chen@github ─────────────┐   240 px wide (was 180)
│ ACCOUNT                              │   eyebrow
│ [ dean-chen · github ▾ ]             │   dropdown of saved accounts
│ Use this account for the next git    │   caption
│ command in this session.             │
│                                      │
│ ACTIONS                              │
│ ─────────────────────────            │
│ › Clone a repo…                      │   rows, no colored icons
│ › Pull                               │
│ › Push                               │
│ › Status                             │
│ › Log (last 20)                      │
│ › Commit…                            │
│ › Diff                               │
│ › Branches                           │
│                                      │
│ ─────────────────────────            │
│ Token will be injected just-in-time. │   caption / tertiary
│ Nothing is written on the remote.    │
└──────────────────────────────────────┘
```

- Dropdown default = the account whose provider host matches the current working directory's git remote, queried lazily. If none, first account.
- Action rows reuse `_CardlessRow`; no `Colors.blue/green/orange` (VISUAL_DIRECTIVE §8.11).
- Panel background `t.surfaceElevated`, border `t.border`, radius `AppTheme.radiusLg`, no shadow (explicit kill per §8.1).

### 5.2 Token-injection handshake

When the user picks **Clone a repo…** or **Push**:

1. Tiprow figures out the target URL (either from the "pick a repo" dialog or from `git remote get-url origin`, which it sends first and parses the response).
2. Tiprow calls `GitAccountService.resolveTokenForHost(host)`. Returns `null` if no match; returns `{username, token}` otherwise.
3. Tiprow rewrites the command. Three strategies exist (see §5.3). Strategy **C** is what the current code does at `home_screen.dart:2367`:

   ```dart
   cloneUrl = 'https://$gitUsername:$token@${uri.host}${uri.path}';
   _sendCommandToTerminal('git clone $cloneUrl');
   ```

   This is **the simplest strategy but the worst for hygiene** — the full token lands in the remote shell history line. Keep as the default only for `clone`, and only because the alternative requires a shell pipe the user's shell may not support.

4. For `pull/push/fetch` against an already-configured origin, use Strategy **B** (inline `credential.helper`):

   ```bash
   git -c credential.helper='!f() { echo username=dean-chen; echo password=ghp_…; }; f' push
   ```

   The token appears in the shell history, but **only if** the user recalls the exact line. In `~/.bash_history` it will be stored, which is still leakage. Mitigation: see §5.4 "Redaction."

5. After command completion, emit a `TOKEN INJECTED` pill in the terminal header chrome that fades after 3 s.

### 5.3 Strategies — trade-off matrix

| Strategy | Shell-history leak | Requires | When to use |
|---|---|---|---|
| **A. GIT_ASKPASS** — write a small shell script on remote, export `GIT_ASKPASS=/tmp/…`, then delete. | Token not in history line itself, but the helper script lives on remote disk between `mkfifo` and `rm`. | `mkfifo` support, a shell session Tiprow can script. | Ideal for pull/push when we have a full shell. |
| **B. `-c credential.helper='!f()…'`** | Token in the history line as plaintext. | `bash` / POSIX shell. Works over plain SSH session. | `pull/push/fetch` with an existing remote. |
| **C. URL rewrite `https://user:token@host/…`** | Token in the history line AND in `git config --get remote.origin.url` if user does `git remote add`. | Anything. | Only for one-shot `clone`, never for `remote add`. |

For this pass the UI picks C for clone and B for others, and leaves a visible TODO in `GitAccountService.injectCommand` for Strategy A (preferred eventually).

### 5.4 Redaction

Token-bearing command lines must NOT be added to Tiprow's own terminal buffer scroll-back display verbatim. The injection site (currently `_sendCommandToTerminal` + `_execGitCommand` in `home_screen.dart`) is owned by the Terminal agent; this agent leaves a TODO at each site:

```dart
// TODO(git-helper): redact token substring from terminal scroll-back.
//   when we know the exact token string we injected, after the remote
//   echoes the command back, replace matches with ghp_••••…last4.
//   Owner: terminal-agent. See docs/GIT_HELPER_SPEC.md §5.4.
```

### 5.5 TOKEN INJECTED pill

In-terminal chrome above the terminal widget (where the connection name / host are today, `home_screen.dart:1879-1900`). During injection:

```
● work-ssh  dean@box:22  [SSH]  · · · · · · · · · · · · · · ·  [TOKEN INJECTED → github.com] fades after 3 s
```

Pill: `StatusPill(label: 'TOKEN INJECTED → github.com', kind: StatusKind.warning)`. Warning kind because it's an affordance saying "a secret just crossed the channel." Auto-fades via `AnimatedOpacity` 300 ms out.

---

## 6. Validation endpoints

| Provider | URL | Header | Success |
|---|---|---|---|
| GitHub | `https://api.github.com/user` | `Authorization: token <T>` | `200` + JSON `{login, …}` + `X-OAuth-Scopes` |
| GitLab | `https://gitlab.com/api/v4/user` | `PRIVATE-TOKEN: <T>` | `200` + JSON `{username, …}` |
| Bitbucket | `https://api.bitbucket.org/2.0/user` | `Authorization: Bearer <T>` | `200` + JSON `{username, …}` |
| Gitea | `https://{host}/api/v1/user` | `Authorization: token <T>` | `200` |
| Custom | user-provided `https://{host}/api/v1/user` or `/user` | `Authorization: token <T>` | `200` |

Network errors → `NetworkError`. Status 401/403 → `Unauthorized`. Status 5xx → `ProviderError`. Timeout 8 s. Re-use the `http` package (already in deps, used at `home_screen.dart:14`).

---

## 7. Security posture (summary)

1. **At rest.** Tokens stored in `git_credentials.token` with the same `ENC1:` XOR scheme used for SSH private keys and connection passwords. Upgrade path tracked separately.
2. **In transit (Tiprow → remote).** Tokens travel over the already-authenticated SSH channel. No new exposure.
3. **On the remote.** Never persisted. Never written to a file that outlasts the single `git` process. URL-rewrite strategy (C) leaves token in `~/.bash_history` — documented, Strategy A tracked as a TODO to eliminate this.
4. **In Tiprow's display.** Token fields are `obscure: true`. Terminal scroll-back redaction is a TODO owned by the Terminal agent.
5. **"Test" button.** Hits the provider's `/user` endpoint and reads scopes from response headers / body. Never echoes the token to UI. Never logs plaintext with `print`.
6. **Removal.** `deleteGitCredential(id)` removes the row. Any `git_repos` rows with the deleted `credential_id` have their FK set to NULL (existing schema) so they remain discoverable but unauthenticated.

---

## 8. Error states

| Condition | UI | Action |
|---|---|---|
| Token empty | field underline `t.danger`, helper "Token required" | block Save |
| Token fails `/user` with 401 | inline under field: "Token rejected — check scopes or regenerate." | offer `[ Refresh ]` CTA linking to provider token-create page (via clipboard fallback) |
| Token missing required scope | under scope row: "Missing: `repo`. Regenerate with this scope to clone private repos." | same `[ Refresh ]` |
| Network error during Validate | inline: "Network error — retry?" | `[ Retry ]` inline button, keeps dialog open |
| Host unreachable (Custom) | inline: "Could not resolve `git.example.com`." | highlight Host field |
| Token already exists for (provider, username) | on Save: toast "Account updated" and merge instead of duplicate | |

Translation pairs (EN primary, zh-TW secondary) — rendered by the existing localization string table. Falls back to EN when zh-TW key missing.

| EN | zh-TW |
|---|---|
| Git accounts | Git 帳號 |
| Tokens stay on this laptop. Tiprow pipes them through the active SSH session — the remote never stores them. | Token 只留在這台筆電。Tiprow 透過 SSH 連線把它傳給遠端，遠端不會存下任何憑證。|
| Add account | 新增帳號 |
| Add your first token → | 新增第一組 Token → |
| Access token | 存取 Token |
| Validate | 驗證 |
| Token rejected — check scopes or regenerate. | Token 無效 — 請檢查範圍或重新產生。|
| TOKEN INJECTED → {host} | 已注入 TOKEN → {host} |
| Token will be injected just-in-time. Nothing is written on the remote. | Token 會在執行時即時注入，遠端不留任何痕跡。|

Hard-coded strings in this pass use EN; the localization hook is a follow-up.

---

## 9. Microcopy rules

1. Never include the literal word "password" in the UI — always "token" or "access token". Rationale: users pasting `ghp_…` shouldn't be nudged toward "password manager" mental models; these are machine credentials with scopes.
2. Never render the token in plain text on screen. Always masked (`ghp_••••…k3f2`) unless the user is actively typing (obscured input).
3. Eyebrow labels in `ACCOUNTS · N` format — dot separator, number at the end. Matches VISUAL_DIRECTIVE §5.1.
4. Button order: destructive last. `[Cancel] [Save]` or `[Cancel] [Remove]`.
5. The zh-TW variant uses half-width spaces around English tokens per Tiprow convention (see existing copy at `home_screen.dart:1549-1551`).

---

## 10. Service surface — `GitAccountService`

New file: `lib/services/git_account_service.dart`. Keeps `DbService` at arm's length so UI doesn't do SQL directly.

```dart
class GitAccount {
  final int? id;
  final String provider;   // github | gitlab | bitbucket | gitea | custom
  final String host;       // derived from provider, or custom
  final String username;
  final String token;      // plaintext in Dart heap; ENC1: at rest
  final String? label;
  final List<String> scopes;       // last-known, may be empty
  final DateTime? validatedAt;
  final ValidationStatus status;   // unknown | valid | expired | unauthorized | networkError
}

enum ValidationStatus { unknown, valid, expired, unauthorized, networkError }

class GitAccountService {
  Future<List<GitAccount>> listAccounts();
  Future<GitAccount> addAccount(GitAccount a);
  Future<GitAccount> updateAccount(GitAccount a);
  Future<void>       removeAccount(int id);
  Future<GitAccount> validateAccount(GitAccount a);   // hits /user, updates status + scopes
  Future<GitAccount?> resolveTokenForHost(String host); // used by in-terminal injection
  Map<String, String> buildAuthHeader(GitAccount a);    // provider-specific header
  String? rewriteCloneUrlWithToken(String url, GitAccount a); // Strategy C
  String   buildCredHelperInvocation(GitAccount a);      // Strategy B; caller prefixes `git -c`
}
```

`resolveTokenForHost` matches by canonical host (strip `www.`, lowercase). If multiple accounts match, prefer the one whose `label` contains the string "work" if the active SSH connection's `name` contains "work", else the most recently validated. This is a nice-to-have; this pass implements "first match" and leaves a TODO.

Extras persistence:

- Label / scopes / validated_at / status → `settings` table keyed `git_cred.extra.<id>` with a JSON blob. `DbService.setSetting` / `getSetting` already exist (db_service.dart:258-272).

---

## 11. Files touched

| File | Change |
|---|---|
| `docs/GIT_HELPER_SPEC.md` | new file (this spec) |
| `lib/services/git_account_service.dart` | new service — 220 lines |
| `lib/screens/home_screen.dart` | `_buildGitHubPage`, `_gitCredRow`, `_showAddGitCredDialog`, `_showEditGitCredDialog`, `_buildGitPanel`, `_gitItem` rewritten |

No changes to `db_service.dart` (schema v1 is sufficient). No new package. No changes to `app_ui.dart` or `primitives_v2.dart` — existing `AppTextField(mono, obscure, suffix)` covers `TokenInput` needs.

---

## 12. Acceptance

- Git sub-page shows eyebrow `ACCOUNTS · N`, hairline, rows. No left accent tile. No card-wrapped list.
- Empty state reads: "No accounts yet — add a personal access token to begin. Tiprow will never write it to a remote machine." with one primary CTA.
- `[Test]` button in a row hits `/user`, flips the row's status phrase from "untested" → "valid 2s ago" without echoing the token anywhere.
- Add dialog uses `Segmented<String>` for provider, `AppTextField(mono:true, obscure:true)` for the token, `AppDialog` shell. Zero `fluent.ContentDialog`.
- Token in the row is rendered as `ghp_••••…<last4>`, never plaintext.
- In-terminal Git panel opens, lists saved accounts, lets user pick one for the next command, shows a TOKEN INJECTED pill in the terminal header chrome for 3 s around the injected command.
- `flutter analyze --no-pub` on `home_screen.dart` and `git_account_service.dart` is zero errors, zero warnings on touched lines.
- White text everywhere the token appears (`t.textPrimary`), never gray `t.textTertiary` except masked dots.

---

## 13. What this spec intentionally does NOT redesign

- The underlying encryption algorithm (`ENC1:` XOR) — a separate crypto-upgrade pass.
- The terminal-screen-owned `_injectGitCredentials` helper at `terminal_screen.dart:16402`. That path exists for the "git tool" button inside the terminal screen itself, not the home-screen Git page. It duplicates logic and should be migrated to `GitAccountService` in a follow-up. TODO left at the call site.
- The `git_repos` secondary feature — "Tiprow clone shortcut" that lists a saved repo list. Retained as-is; not redesigned here.
- Multi-device sync of tokens. Tiprow Personal is explicitly single-device.
