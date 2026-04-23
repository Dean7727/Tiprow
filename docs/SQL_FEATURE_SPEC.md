# Tiprow Personal — SQL over SSH Feature Spec

**Status:** Architecture spec + Phase-1 scaffold. Implementation-ready.
**Supersedes:** VNC / RDP connection types (removed from picker; code kept but unrouted).
**Owner:** Backend Architect.
**Companion files:** `lib/screens/sql_browser_screen.dart`, `lib/services/sql_connection_service.dart`, diffs in `lib/screens/home_screen.dart` + `lib/services/db_service.dart`.

---

## 1. Feature overview — the 30-second pitch

Tiprow Personal already speaks SSH fluently. The next frontier a terminal user keeps reaching for is *"what's in this database?"* — and the typical answer is either (a) ssh in, run `mysql -u …`, paste queries into a black rectangle, or (b) open DataGrip / TablePlus in another window and configure SSH tunnels in a third place. That is three tools for one thought.

This feature collapses all three into a first-class SQL connection type inside Tiprow Personal. The user picks `SQL` in the new-connection dialog, chooses a dialect (**MySQL**, **Postgres**, **SQLite**), optionally attaches an existing SSH connection as a **tunnel**, hits Connect, and lands in a **SQL Browser** pane: a tables tree on the left, a results grid in the main area, and a query editor at the top of the main area. Credentials are stored with the same `ENC1:` XOR encryption the rest of the app uses. The SSH tunnel is opened on session start with `dartssh2`'s `forwardLocal`, torn down on disconnect, and the DB client connects to `localhost:<random-local-port>` — the remote DB never sees direct Internet traffic.

VNC and RDP are removed from the connection-type picker (they were never functional). The screen files stay in the repo, unrouted, so the diff is reversible.

The user's exact request (translated): "Drop VNC/RDP. Add SQL tunneled through SSH. Support SQLite, MySQL, Postgres. After connect, show tables as a grid."

---

## 2. Connection types supported in v1

| Type key | Display | Default port | SSH tunnel? | Phase |
|---|---|---:|---|---|
| `ssh` | SSH | 22 | n/a | existing |
| `sql_mysql` | MySQL | 3306 | optional | 1 |
| `sql_postgres` | Postgres | 5432 | optional | 1 |
| `sql_sqlite` | SQLite | — | n/a | 2 |

The three `sql_*` types share the same icon glyph (`Icons.storage_rounded`) and accent chip color (**cyan `#22D3EE`**) in the sidebar. The dialect is disambiguated by a 2-letter suffix on the StatusPill: `MY`, `PG`, `SQ`.

### 2.1 SQLite — the strategy question

SQLite is a file-format, not a server protocol, so "tunnel it" is tricky. Three real options:

- **(A) Interactive `sqlite3` over SSH exec channel.** Open a `session.execute("sqlite3 -json /path/file.db")` over SSH, pipe SQL in, parse JSON out. Fragile — depends on `sqlite3` being installed on the remote, tricky to stream incremental output, hard to detect end-of-result.
- **(B) SFTP-download the `.db` file locally, open it with `sqflite_common_ffi`, upload on commit.** Robust for read-only browsing. Writes need an upload-on-commit model that conflicts with multi-writer scenarios. But it matches our existing SQLite stack 1-for-1 — we already use `sqflite_common_ffi` for `tiprow_personal.db`.
- **(C) Local-file-only SQLite.** User picks a `.db` file from their machine with `file_picker`. No SSH, no upload/download.

**Decision:** v1 ships **(C) Local-file-only** for the MVP; Phase 2 adds **(B) SFTP download** with a read-only flag. Interactive `sqlite3` (A) is rejected — too many edge cases for a terminal-app secondary feature. The UI wording for Phase 1 says "SQLite (local file)" so the user understands the scope without hunting through docs.

This means in Phase 1 only MySQL and Postgres actually use the SSH tunnel. SQLite is listed in the type picker but opens a `FilePicker` and reads directly. That keeps the Phase-1 surface area honest.

---

## 3. SSH tunneling model

### 3.1 Lifecycle

```
user clicks SQL connection in sidebar
        │
        ▼
SqlBrowserScreen initState()
        │
        ├── if via_ssh:
        │       ├── pick a free local port (bind :0, grab .port, close)
        │       ├── SSHSocket.connect(ssh.host, ssh.port)
        │       ├── SSHClient(socket, username, password/key)  -- reuse identity resolution from terminal_screen
        │       ├── ServerSocket.bind(loopback, localPort).listen((clientSocket) {
        │       │       client.forwardLocal(db.host_remote, db.port_remote)
        │       │           .pipe(clientSocket)
        │       │   })
        │       └── store (sshClient, serverSocket) on state
        │
        ├── open DB client on localhost:localPort (or db.host for non-tunneled)
        ├── runQuery("SHOW TABLES" | "SELECT tablename FROM pg_tables WHERE ...")
        └── render tree
```

### 3.2 Teardown

On `dispose()` — in reverse order:

1. `dbClient.close()`
2. `serverSocket.close()` — drops any in-flight proxied sockets (their listeners clean up via `onDone`)
3. `sshClient.close()` — SSH channel torn down

The tear-down is wrapped in `try { … } catch { /* log only */ }` so a partial failure never blocks the screen from unmounting. Idempotent: calling `disconnect()` twice is safe.

### 3.3 Why `forwardLocal` and not `forwardRemote`

We're acting as the initiator: *"open a connection from my laptop, tunnel it through the SSH server, out to the DB on the SSH server's side."* `forwardLocal` is client-side local forwarding — exactly this. `forwardRemote` reverses it and we never want that for SQL browsing.

### 3.4 Free-port picking

`ServerSocket.bind(InternetAddress.loopbackIPv4, 0)` — port `0` asks the OS for any free ephemeral port. We read `.port` off the result and use that as the tunnel's local port. Stored on `SqlConnectionService._tunnelLocalPort` so the status-bar display can show `tunnel: :52431 → db.internal:3306`.

The user MAY override this in the Advanced section of the connection dialog by supplying a specific port in `extra_config.tunnel_local_port`. This is for users who need a stable local port for external tools. Default is auto (`0`).

### 3.5 Error taxonomy

| Phase | Error class | User-facing surface |
|---|---|---|
| SSH connect | `SocketException`, `TimeoutException`, auth failures | Banner at top of SQL Browser: *"SSH tunnel failed: \<msg\>. Retry"* |
| Tunnel bind | `SocketException` (port in use, permission) | Banner: *"Could not open local port: \<msg\>"* |
| DB connect | `MySQLClientException`, postgres `ServerException`, `SocketException` | Banner: *"Database connection failed: \<msg\>"* |
| Query execute | Any | Inline red row below query editor, result grid unchanged |

All four banners have a **Retry** affordance that re-runs `connect()` from step 0.

---

## 4. Connection schema — DB rows

**Decision:** extend the existing `connections` table. Do NOT create `sql_connections`. Justification:

- A new table doubles the sidebar-query surface and the add/edit/duplicate/delete code path.
- The `connections` table already has `host`, `port`, `username`, `password`, `extra_config TEXT`, and a `type` column whose only current values were `'ssh' | 'vnc' | 'rdp'`. The `extra_config` JSON column is designed exactly for type-specific fields.
- No schema migration needed — the column set is unchanged, only the allowed values of `type` grow.

### 4.1 Type values

`type IN ('ssh', 'sql_mysql', 'sql_postgres', 'sql_sqlite')`. The two legacy values `'vnc'` and `'rdp'` are still permitted at the DB layer (no CHECK constraint), so old user data does not break on upgrade. The UI picker no longer offers them, so no new rows can be created with those values. See §9 for the removal strategy.

### 4.2 Column mapping per type

| Column | `ssh` | `sql_mysql` / `sql_postgres` | `sql_sqlite` |
|---|---|---|---|
| `host` | remote host | DB host (from the SSH server's perspective if tunneled; otherwise reachable directly from client) | blank |
| `port` | 22 | 3306 / 5432 (remote DB port) | 0 |
| `username` | SSH user | DB user | blank |
| `password` | SSH password (encrypted) | DB password (encrypted) | blank |
| `private_key` | SSH key (encrypted) | unused | unused |
| `extra_config` (JSON) | `{auth_mode, ssh_key_id}` | see §4.3 | `{sqlite_path}` |

### 4.3 `extra_config` JSON — SQL types

```json
{
  "database_name": "production",      // initial DB to USE
  "via_ssh": true,                    // false → direct TCP to host:port
  "ssh_conn_id": 42,                  // FK to another connections row of type='ssh'
  "tunnel_local_port": 0,             // 0 = auto; else fixed local port
  "ssl_mode": "require"               // postgres only: disable | require | verifyFull
}
```

- `via_ssh=false` + `ssh_conn_id` ignored → client connects straight to `host:port`.
- `via_ssh=true` + `ssh_conn_id=null` → dialog validation error: "pick the SSH connection to tunnel through".
- `via_ssh=true` + `ssh_conn_id=<id>` → open the referenced SSH connection, forward local to `host:port` *as the SSH server sees it* (so `host=127.0.0.1` and `port=3306` means "the DB running on the SSH server itself").

### 4.4 `db_service.dart` changes

Minimal. No schema migration. Just expose two sugar methods:

```dart
Future<List<Map<String, dynamic>>> getSshConnectionsForTunnel() =>
    getConnections().then((cs) => cs.where((c) => c['type'] == 'ssh').toList());

Future<Map<String, dynamic>?> getConnectionById(int id) async {
  final db = await database;
  final rows = await db.query('connections', where: 'id = ?', whereArgs: [id]);
  if (rows.isEmpty) return null;
  return _decryptSensitive(rows.first, _sensitiveConnFields);
}
```

The second one already *should* exist for other call sites — adding it here pays off immediately.

---

## 5. UI pages

### 5.1 Connections sidebar

SQL connections render as rows in the same sidebar list as SSH, with these row-anatomy tweaks only:

- **Glyph:** `Icons.storage_rounded` instead of `Icons.terminal_rounded`.
- **Status dot color:** cyan `#22D3EE` for inactive, success `#4ADE80` when a live `SqlConnectionService` is attached. Same 6×6 overlay rule.
- **Trailing pill:** `StatusPill.compact(label: 'MY' | 'PG' | 'SQ', kind: StatusKind.info)`. Compact is already mono 9.5 / 700 — matches the SSH row's `SSH` pill rhythm.

Nothing else in `ConnListRow` changes. The row is two-line name + host:port, same as before. `host:port` for a SQL row reads `user@host:3306 → via ssh1` when `via_ssh=true`, so the user sees the tunnel in-line without opening the edit dialog.

### 5.2 Sidebar → main pane routing

`_buildPage(0)` in `home_screen.dart`:

```dart
case 0:
  if (_activeConnection != null) {
    final type = _activeConnection!['type']?.toString() ?? 'ssh';
    if (type.startsWith('sql_')) return _buildSqlBrowserPage();
    return _buildTerminalPage();  // ssh / legacy vnc / legacy rdp
  }
  page = _buildConnectionsPage();
  break;
```

`_buildSqlBrowserPage()` returns a `SqlBrowserScreen` keyed by `_terminalKey` (same key-reset pattern as terminal, so switching between two different SQL hosts forces a clean unmount).

### 5.3 SQL Browser layout

```
┌────────────────────────────────────────────────────────────────────────────┐
│ ← back │ ● connected │ pg-prod · public · (no table)          [MY][disconnect] │  ← 42px breadcrumb bar
├────────────────────────────────────────────────────────────────────────────┤
│ TABLES · 24       │ QUERY                             Ctrl+⏎  [Run]        │
│ ──────────────    │ ─────────────────────────────────────────────────────  │
│ filter…           │   1  SELECT *                                          │
│ ▸ public          │   2    FROM users                                      │  ← 150px editor
│   · users       42│   3    LIMIT 100;                                      │
│   · orders    1.2k│                                                        │
│   · products   87 │                                                        │
│ ▸ auth            ├────────────────────────────────────────────────────────┤
│                   │ RESULTS · 100 rows  · 47 ms                            │  ← eyebrow
│                   │ ─────────────────────────────────────────────────────  │
│                   │ id       │ email              │ name     │ created_at  │  ← sortable headers
│                   │ ─────────┼────────────────────┼──────────┼───────────  │
│                   │ 1        │ alice@x.io         │ Alice    │ 2024-01-02  │
│                   │ 2        │ bob@x.io           │ Bob      │ 2024-01-03  │
│                   │ 3        │ NULL               │ NULL     │ 2024-01-04  │
│                   │ …                                                      │
├───────────────────┼────────────────────────────────────────────────────────┤
│ 280px left        │ rows 1–100 of 1,284 · query 47ms · tunnel :52431 [⇣csv]│  ← 26px status bar
└────────────────────────────────────────────────────────────────────────────┘
```

### 5.4 Layout primitives

- **Outer:** `Column([breadcrumb, Expanded(Row([leftPane, Expanded(centerColumn)])), statusBar])`.
- **Breadcrumb bar:** 42 px, `t.surfaceSunken` fill, 1 px `t.border` bottom. Back button (`AppButton.ghost`), status dot 8 px, mono breadcrumb `name · schema · table`, right-aligned dialect pill + `Disconnect` ghost button.
- **Left pane:** fixed 280 px. Top = `TABLES · N` eyebrow + 1 px hairline rule + filter `AppTextField.mono`. Scrollable tree below. Tree nodes are flat rows with 4-space indent per level; clicking a table runs `SELECT * FROM "<table>" LIMIT 100` into the editor + executes.
- **Center column:** `Column([queryEditor (150px), resultsGrid (Expanded)])`.
- **Query editor:** `TextField` with mono style, no decoration beyond a 1 px `t.borderSubtle` top rule inside its 150 px container. Syntax highlighting is Phase 3 — for Phase 1 we ship plain mono white text (reserved words stay readable because the user is already in monospace). `Ctrl+Enter` binding via `CallbackShortcuts`.
- **Results grid:** a `ListView` of rows inside a `Column` whose first child is a sticky header row. No nested `DataTable` — we build our own grid because `DataTable` doesn't support resizable columns cheaply and our row count can be 100–10k. Single-line cells with `overflow: ellipsis`; hover tooltip shows full value. Row height 32 px.
- **Status bar:** 26 px, mono 11 caption row: `rows M–N of TOTAL · query XYZms · tunnel :PORT` + right-aligned export button (Phase 3; Phase 1 shows disabled `⇣ csv`).

### 5.5 White text — always

Per user mandate, every text rendered in the SQL Browser is `t.textPrimary` (white `#FFFFFF` in dark mode). The only deliberate exceptions are:

- `NULL` placeholder cells → `t.textTertiary` italic mono.
- Column types in tree ("int", "varchar(255)") → `t.textTertiary` mono 10.5.
- Row-count badges in tree (e.g. "42", "1.2k") → `t.textSecondary` mono 11.
- Error banner text stays white on red-tinted surface — matches the rest of the app.

No grey body text. No secondary text in the grid cells themselves.

---

## 6. Table grid view

### 6.1 Fetching

For any table click the flow is:

```dart
final sql = 'SELECT * FROM "$schema"."$table" LIMIT 100 OFFSET 0';
final rows = await svc.runQuery(sql);
setState(() => _resultRows = rows.rows);
```

`runQuery` returns a uniform `QueryResult { List<String> columns; List<List<Object?>> rows; int affected; Duration elapsed; }` regardless of the dialect. MySQL's `ResultSetRow.assoc()` and postgres's `ResultRow` are flattened into this shape inside `SqlConnectionService`.

### 6.2 Pagination

Default page size 100. `LIMIT 100 OFFSET pageIndex*100`. The status bar shows `rows M–N of TOTAL` where `TOTAL` is fetched once via `SELECT count(*) FROM …` on the first page load and cached per-table (invalidated on query editor run). Page navigation: `[◀ N ▶]` chips in the results eyebrow row.

### 6.3 Sorting

Phase 2 — clicking a header re-runs `SELECT * … ORDER BY "<col>" ASC|DESC LIMIT …`. For Phase 1 the header cells render the column name and a "sort icon TODO" placeholder; onTap is a no-op. The chevron slot is reserved so the Phase-2 upgrade doesn't reflow the grid.

### 6.4 Column resize

Phase 2 — a 4 px `GestureDetector` sits on the right edge of each header cell, cursor `SystemMouseCursors.resizeColumn`, drag updates a `Map<String,double> _colWidths`. Phase 1 ships fixed-width columns: `max(120, min(280, columnNameLen * 10))` heuristic.

### 6.5 Per-column filter

Phase 3 — a tiny filter icon on each header opens a popover with operators (`=`, `≠`, `LIKE`, `IS NULL`, `BETWEEN`) and a value field. Appends to a WHERE-clause builder. For Phase 1 the filter icon is absent; free-form `WHERE` lives in the query editor.

### 6.6 Cell rendering rules

- `null` → `NULL` in mono italic `t.textTertiary`. 
- `String` with length > 80 → first 80 chars + `…`. Tooltip on hover shows full value.
- `DateTime` / timestamp → ISO-8601 `YYYY-MM-DD HH:mm:ss`.
- `num` → plain `toString()`, right-aligned.
- `bool` → `true` / `false` in mono.
- `Uint8List` / `List<int>` blob → `⟨<N> bytes⟩` in `t.textTertiary`.

All cells use `t.mono(size: 13)`.

### 6.7 Empty state

No rows: grid area shows mono 13 centered text `-- no rows --` in `t.textTertiary`. No illustration, no card.

---

## 7. Query editor

A stripped-down `TextField` inside a 150 px `Container`:

```dart
TextField(
  controller: _sqlCtrl,
  maxLines: null,
  expands: true,
  style: t.mono(size: 13),
  cursorColor: t.accent,
  decoration: const InputDecoration(border: InputBorder.none, contentPadding: EdgeInsets.all(12)),
)
```

Wrapped in `CallbackShortcuts({SingleActivator(LogicalKeyboardKey.enter, control: true): _runQuery})`.

### 7.1 Run button

Top-right of the editor: `AppButton.primary(size: AppButtonSize.sm, label: 'Run', shortcut: ['⌃','↵'])`. Disabled while a query is in flight.

### 7.2 Query history

Session-local `List<String>` stored on `_SqlBrowserScreenState`. A `▾ history` disclosure below the editor — clicking a past query drops it back into the editor. Persistence across sessions is Phase 3 (would add a `sql_history` table).

### 7.3 Highlighting — explicitly not in v1

Full syntax highlighting needs a tokenizer + per-run TextSpan tree. For Phase 1 the text is all white mono. Phase 3 adds a minimal regex pass that tints `SELECT|FROM|WHERE|JOIN|…` keywords in `t.accent`.

---

## 8. Security

- **Credential encryption.** Same `_encryptSensitive(_sensitiveConnFields)` path as SSH — password is stored as `ENC1:…`, decrypted at read time. No change to `db_service.dart` because `sql_mysql` / `sql_postgres` rows reuse the same `password` column. This is the single strongest argument for not adding a `sql_connections` table: credentials get the existing encryption for free.
- **Tunnel defaults to loopback.** The `ServerSocket.bind(InternetAddress.loopbackIPv4, …)` means other machines on the same LAN cannot hit the tunnel port. Not configurable in v1.
- **SSL mode for Postgres** — defaults to `require`. User can downgrade to `disable` in Advanced. We never silently downgrade.
- **MySQL `secure` flag** — defaults to `false` when tunneled (already-encrypted SSH layer), `true` when direct. Rationale: inside the SSH tunnel we've already got a TLS-equivalent security guarantee; adding a second TLS layer doubles handshake cost for no threat-model win.
- **No query logging to disk.** The history list lives in RAM only. This matches how terminal scroll-back doesn't persist across sessions.
- **No DB write operations are protected by a confirmation.** v1 is read-focused but the query editor will happily run `DROP TABLE`. Phase 3 adds a "destructive-query" confirmation (detects `DROP|TRUNCATE|DELETE\s+FROM` without `WHERE`).

---

## 9. VNC / RDP removal strategy

### 9.1 What's removed

- **Type picker** in `_showAddConnectionDialog` — `['ssh', 'vnc', 'rdp']` becomes `['ssh', 'sql_mysql', 'sql_postgres', 'sql_sqlite']`.
- **Terminal header pill** in `_buildTerminalPageBody` — the `type == 'ssh' ? green : type == 'vnc' ? blue : amber` ternary is replaced with a plain SSH pill; the SQL pill lives in `SqlBrowserScreen`'s own breadcrumb.
- **Routing** — the `_buildPage(0)` switch no longer has special VNC/RDP branches. Existing rows with `type='vnc'|'rdp'` still spawn `TerminalScreen(autoConnect: null)` (the current fallback), which gives the user a local shell — not useful, but not a crash. That's explicitly the degraded-legacy path.

### 9.2 What's kept

- **`lib/screens/vnc_viewer_screen.dart`** and **`lib/screens/rdp_connection_screen.dart`** files remain on disk, still compilable, still imported by `terminal_screen.dart`.
- **No call sites are changed in `terminal_screen.dart`** — that file continues to import both screens. They're dead code paths, but not dead code. Reversing the VNC/RDP decision is a one-line restore to the type picker.

### 9.3 Migration for existing rows

On startup, `DbService` does not rewrite data. If a user upgrades and has a saved VNC connection:

- It shows up in the sidebar with a greyed-out appearance and a `StatusPill.compact(label: 'LEGACY', kind: StatusKind.neutral)`.
- Clicking it opens an `AppDialog`: *"VNC / RDP are no longer supported in this version. Keep this row, delete it, or convert to SSH?"* with three buttons.
- "Convert to SSH" changes the row's `type` to `'ssh'` and updates `port` from 5900/3389 to 22. The user must re-enter credentials because the old ones were for a different protocol.

Phase 1 **does not** implement the migration dialog — that's Phase 2. Phase 1 just greys the row and logs a warning in the console. The "LEGACY" pill is enough signal that something needs attention.

---

## 10. Phased plan

### Phase 1 — this PR

- `sql_mysql` + `sql_postgres` via SSH tunnel, read-only browsing.
- Table tree, basic `SELECT * LIMIT 100` on click.
- Free-form query editor with `Ctrl+Enter`.
- Pagination at the SQL level (LIMIT/OFFSET) but page-nav UI is just the "next 100" button.
- VNC/RDP removed from picker; migration is just a `LEGACY` pill.
- NO: sorting, column-resize, per-column filter, CSV export, SQLite, destructive-query guard.

### Phase 2

- **SQLite**: local-file-only via `sqflite_common_ffi` (no SFTP yet).
- Column sort (click header).
- Column width drag.
- Saved queries per-connection (new `sql_saved_queries` table).
- Migration dialog for VNC/RDP rows.

### Phase 3

- Per-column filter builder.
- Syntax highlighting in editor.
- Destructive-query confirmation.
- SFTP-download SQLite with upload-on-commit.
- CSV/JSON export of results.
- Cross-session query history (`sql_history` table).
- Schema editor (DDL form): CREATE / ALTER / DROP TABLE.

---

## 11. Visual spec — SQL Browser page

### 11.1 Wireframe (1440 × 900, main pane is 1160 × 810 after rail+sidebar)

```
main pane (1160 wide)
╭──────────────────────────────────────────────────────────────────╮  ← 42 px
│ ←  ● pg-prod  ·  public  ·  —                   [PG] · Disconnect │
├──────────────────────────────────────────────────────────────────┤
│ TABLES · 24           │ QUERY                        [ ⌃↵  Run ] │  ← 28 px eyebrow row
│ ─────────────────     │ ─────────────────────────────────────    │  ← 1 px t.border
│ [ filter… ]           │                                          │
│                       │ SELECT *                                 │  ← 150 px editor
│ ▸ public              │   FROM users                             │
│   · users          42 │   LIMIT 100;                             │
│   · orders       1.2k │                                          │
│   · products       87 │                                          │
│ ▸ auth                ├──────────────────────────────────────────┤
│ ▸ audit               │ RESULTS · 100 rows · 47 ms       ◀ 1 ▶   │  ← 28 px eyebrow row
│                       │ ─────────────────────────────────────    │  ← 1 px t.border
│                       │ id   │ email       │ name │ created_at  │  ← 32 px sticky header
│                       │ ─────┼─────────────┼──────┼───────────   │
│                       │ 1    │ alice@x.io  │ Alice│ 2024-01-02  │
│                       │ 2    │ bob@x.io    │ Bob  │ 2024-01-03  │
│                       │ 3    │ NULL        │ NULL │ 2024-01-04  │  ← NULL in italic t.textTertiary
│                       │ …                                        │
│ (280 px fixed)        │                                          │
├───────────────────────┴──────────────────────────────────────────┤  ← 26 px status bar
│ rows 1–100 of 1,284 · query 47 ms · tunnel :52431     [⇣ csv]    │
╰──────────────────────────────────────────────────────────────────╯
```

### 11.2 Design tokens used

| Surface | Token |
|---|---|
| Page background | `t.surface` |
| Breadcrumb bar | `t.surfaceSunken`, 1 px `t.border` bottom |
| Left pane | `t.surface`, 1 px `t.border` right |
| Editor background | `t.surface` |
| Editor bottom rule | 1 px `t.borderSubtle` |
| Grid header bg | `t.surfaceSunken` |
| Grid row hover | `t.rowHover` |
| Grid row selected | `t.accentSubtle` |
| Grid cell border | 1 px `t.borderSubtle` |
| Status bar bg | `t.surfaceSunken`, 1 px `t.border` top |

### 11.3 Typography

| Element | Style |
|---|---|
| Breadcrumb | `t.mono(size: 13)` |
| Eyebrow (`TABLES · N`, `QUERY`, `RESULTS · N rows · Xms`) | `t.eyebrow()` |
| Tree node name | `t.mono(size: 13)` |
| Tree row-count badge | `t.mono(size: 11, color: t.textSecondary)` |
| Editor text | `t.mono(size: 13)` |
| Grid header | `t.mono(size: 11, weight: FontWeight.w600)` |
| Grid cell | `t.mono(size: 13)` |
| Grid NULL cell | `t.mono(size: 13, color: t.textTertiary)` + `FontStyle.italic` |
| Status bar | `t.mono(size: 11, color: t.textSecondary)` |

### 11.4 Accent use (stays within the "3 times" rule)

1. `Run` button background (`AppButton.primary`).
2. Selected row in the table tree — 2 px left rule + `t.accentSubtle` fill.
3. Editor cursor color + focused-border.

The dialect pill in the breadcrumb uses `StatusKind.info` (blue-ish), not accent, to avoid a fourth hit.

### 11.5 Grid hairlines

Row separators: 1 px `t.borderSubtle` full-width `Container`. Column separators: 1 px `t.borderSubtle` on each cell's right edge (except the last). No outer border on the grid — the left pane's right-rule and the status bar's top-rule bound it visually.

---

## 12. File inventory

| File | Action | Purpose |
|---|---|---|
| `docs/SQL_FEATURE_SPEC.md` | NEW | This document. |
| `lib/services/sql_connection_service.dart` | NEW | SSH tunnel + MySQL/Postgres client wrapper. ~290 lines. |
| `lib/screens/sql_browser_screen.dart` | NEW | Main SQL browser view. ~450 lines. |
| `lib/services/db_service.dart` | MOD | Add `getConnectionById` + `getSshConnectionsForTunnel` helpers. |
| `lib/screens/home_screen.dart` | MOD | Replace type picker values; route `type.startsWith('sql_')` to `SqlBrowserScreen`; mark legacy VNC/RDP rows. |

No new package dependencies. `mysql_client: ^0.0.27` and `postgres: ^3.1.1` already exist per `pubspec.yaml`.

---

## 13. User journey — Phase 1

1. User clicks **+** in the sidebar, opens **Add connection**.
2. Type strip now reads `[SSH][MySQL][Postgres][SQLite]`. User picks `MySQL`. Port auto-sets to 3306.
3. User enters `Name = prod-db`, `Host = 10.0.0.12`, `User = app`, `Password = ••••••`, `Database = analytics`.
4. User flips **via SSH** to on. The `SSH Connection` dropdown appears, showing every existing `type='ssh'` row from the DB. User picks `bastion-prod`.
5. User saves. The new row appears in the sidebar with a cyan `●` dot and a `MY` pill.
6. User clicks the row. The main pane swaps from the Dashboard to `SqlBrowserScreen`.
7. A 300 ms "connecting…" banner appears: *"Opening SSH tunnel via bastion-prod · forwarding :0 → 10.0.0.12:3306…"*
8. Banner replaces with the breadcrumb bar `● prod-db · analytics · —`, left-pane fills with the tables tree (`prod-db` schema expanded by default), grid is empty with a `-- no rows --` placeholder.
9. User clicks `users` in the tree. The editor fills with `SELECT * FROM analytics.users LIMIT 100;`, the query auto-runs, and the grid fills with 100 rows in ~50 ms. Status bar shows `rows 1–100 of 12,487 · query 47 ms · tunnel :52431`.
10. User edits the query to `SELECT email FROM users WHERE created_at > '2024-01-01';`, hits `Ctrl+Enter`. Grid refreshes to the filtered result.
11. User clicks `←` back. `SqlConnectionService.dispose()` closes the DB client, the forward server socket, and the SSH client in order. Sidebar's cyan `●` dot returns to its inactive color.

---

## 14. Acceptance checklist

- [ ] Adding a MySQL connection, then clicking it, shows a populated table tree inside 2 s on a healthy LAN.
- [ ] `flutter analyze --no-pub` reports zero errors on the four touched files.
- [ ] VNC / RDP no longer appear in the type picker.
- [ ] Legacy `type='vnc'` rows still render in the sidebar (with `LEGACY` pill) and do not crash when clicked.
- [ ] Disconnecting a SQL session — via `←` back, via closing the row context menu, or via app quit — tears down the tunnel cleanly (verified by `netstat -ano | grep 52431`).
- [ ] SSH tunnel credentials never appear in plaintext at any `print` site.
- [ ] Grid `NULL` cells render italic mono tertiary, not the string `"null"`.
- [ ] All text in the SQL Browser is white (`t.textPrimary`) except the three documented exceptions in §5.5.
- [ ] No new `package:` import beyond what `pubspec.yaml` already declares.

---

## 15. Out of scope (explicit)

- Connection pools — we open one connection per browser screen.
- Multi-statement scripts with `;` splitting — v1 expects one statement per Run.
- Transactions in the editor (`BEGIN` / `COMMIT` spanning multiple Runs) — each Run is autocommitted by the driver.
- Server-side cursors for huge result sets — `LIMIT`/`OFFSET` is good enough up to ~1 M rows at 100/page.
- Schema migrations to rename `type='vnc'` in bulk.
- SSH-key-based tunnels where the key lives on the SQL connection row (always uses the referenced SSH row's credentials).
- Kerberos / Active Directory auth for Postgres.
- MariaDB / MSSQL / Oracle / Redshift — the architecture allows them but none are in v1.
