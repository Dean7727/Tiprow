<div align="center">
  <img src="assets/logo.png" width="72" alt="Tiprow logo" />
  <h1>Tiprow Personal</h1>
  <p>Open-source SSH terminal client and SQL browser for Windows — built with Flutter.</p>
  <p>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT" /></a>
    <img src="https://img.shields.io/badge/platform-Windows-0078d4.svg" alt="Windows" />
    <img src="https://img.shields.io/badge/Flutter-%3E%3D3.10-54C5F8.svg" alt="Flutter" />
  </p>
</div>

---

![Tiprow Personal — home screen](docs/screenshots/home.png)

---

## Table of Contents

- [Features](#features)
- [Screenshots](#screenshots)
- [Installation](#installation)
- [Usage Guide](#usage-guide)
  - [Adding an SSH Connection](#1-adding-an-ssh-connection)
  - [Adding a Database Connection](#2-adding-a-database-connection)
  - [SSH Terminal](#3-ssh-terminal)
  - [SQL Browser](#4-sql-browser)
  - [SSH Keys — where keys are stored](#5-ssh-keys)
  - [AI Assistant (Ollama / OpenAI / Claude)](#6-ai-assistant)
  - [Settings](#7-settings)
- [Data & File Locations](#data--file-locations)
- [Build from Source](#build-from-source)
- [Architecture](#architecture)
- [Contributing](#contributing)
- [License](#license)

---

## Features

| | |
|---|---|
| SSH Terminal | Multi-tab sessions · password auth · SSH key auth · command safety warnings |
| SQL Browser | MySQL & PostgreSQL · database tree · query editor · inline cell editing · resizable columns |
| SSH Tunneling | Connect to databases through an SSH jump host with automatic port forwarding |
| AI Assistant | Ollama (local) · OpenAI · Anthropic Claude — inline chat panel |
| Security | Windows Hello biometric · PIN lock · encrypted local credential storage |
| Multilingual | English · 繁體中文 · 日本語 |

**Platform:** Windows 10 / 11 (primary). Web build compiles but is not actively tested.

---

## Screenshots

| Home | Terminal |
|---|---|
| ![Home](docs/screenshots/home.png) | ![Terminal](docs/screenshots/terminal.png) |

| SQL — Database Tree | SQL — Query & Results |
|---|---|
| ![SQL tree](docs/screenshots/sql_browser_tree.png) | ![SQL results](docs/screenshots/sql_browser_results.png) |

| SQL — Inline Editing | Add Connection |
|---|---|
| ![Cell editing](docs/screenshots/sql_browser_edit.png) | ![Add connection](docs/screenshots/add_connection.png) |

> **Adding screenshots:** run the app, press `Win + Shift + S` to screenshot each screen, save as PNG into `docs/screenshots/` using the filenames shown above (1280 × 800 recommended).

---

## Installation

Download the latest `.msix` installer from the [Releases](../../releases) page and run it.

> Windows may show a SmartScreen warning on first install — click **More info → Run anyway**. This happens because the package is not yet signed with an EV certificate.

---

## Usage Guide

### 1. Adding an SSH Connection

![Add SSH connection dialog](docs/screenshots/add_connection_ssh.png)

1. Click the **＋** button in the top toolbar on the home screen.
2. Select **SSH** as the connection type.
3. Fill in the fields:

   | Field | Example | Notes |
   |---|---|---|
   | Name | `My Server` | Display name — any label |
   | Host | `192.168.1.10` | IP or hostname |
   | Port | `22` | Default SSH port |
   | Username | `ubuntu` | SSH login user |
   | Auth | Password / Key | See [SSH Keys](#5-ssh-keys) for key auth |

4. Click **Save**. The connection appears in the list.
5. Click the connection to start a terminal session.

---

### 2. Adding a Database Connection

![Add SQL connection dialog](docs/screenshots/add_connection_sql.png)

1. Click **＋**, select **MySQL** or **PostgreSQL**.
2. Fill in the fields:

   | Field | Example | Notes |
   |---|---|---|
   | Name | `Prod DB` | Display name |
   | Host | `db.example.com` | Database server IP / hostname |
   | Port | `3306` / `5432` | Default MySQL / Postgres port |
   | Username | `admin` | Database user |
   | Password | `••••` | Stored encrypted locally |
   | Database | `myapp` | Optional — leave blank to see all databases |

3. **Connecting through an SSH jump host (tunnel):**
   - Enable the **via SSH** toggle.
   - Select an existing SSH connection from the dropdown.
   - The app will open the SSH connection first, then forward a local port to the database.

   > This is the recommended setup for databases that are not publicly accessible. The database host/port should be entered as seen *from the SSH server* — e.g., if the DB is on the same machine as the SSH server, use `127.0.0.1` as the host.

4. Click **Save**.

---

### 3. SSH Terminal

![SSH terminal with multiple tabs](docs/screenshots/terminal.png)

- Click any SSH connection from the home screen to open a terminal.
- The terminal opens full-screen with a tab bar.
- **New tab:** click **＋** in the tab bar to open a second session.
- **Close tab:** click the **×** on a tab, or type `exit`.

**Keyboard shortcuts:**

| Shortcut | Action |
|---|---|
| `Ctrl + C` | Interrupt current process |
| `Ctrl + D` | Send EOF / logout |
| `Ctrl + L` | Clear screen |

**Command safety:** the app warns before running commands that contain patterns like `rm -rf /`, `DROP TABLE`, `format`, `shutdown`, etc.

---

### 4. SQL Browser

#### Opening a connection

Click any MySQL or PostgreSQL connection from the home screen. The app connects and opens the SQL browser.

If a tunnel is configured, you will see the tunnel phase in the loading indicator: *"opening ssh tunnel…"* → *"connecting to database…"*.

#### Database tree (left pane)

![Database tree](docs/screenshots/sql_browser_tree.png)

- Databases are listed automatically on connect.
- **Click a database row** to expand it and load its tables.
- **Click a table** to run `SELECT * FROM … LIMIT 100` and display the results.
- Use the **filter** box (appears when there are more than 3 databases) to search by database or table name.

#### Query editor

- Type SQL in the editor area at the top of the center pane.
- Press **Ctrl + Enter** to run the query.
- Click **▸ history** to browse and re-run previous queries.

#### Results grid

![Query results](docs/screenshots/sql_browser_results.png)

- Results appear in a scrollable grid.
- **Resize a column:** hover over the right edge of a column header until the cursor becomes `↔`, then drag left or right. Minimum 60 px, maximum 800 px.

#### Inline cell editing

![Inline cell edit](docs/screenshots/sql_browser_edit.png)

1. **Double-click** any cell in the results.
2. The cell shows a blue-bordered text field.
3. Type the new value.
4. Press **Enter** to save — the app runs `UPDATE … SET col = value WHERE pk = …`.
5. Press **Escape** to cancel.

> Inline editing only works when a table was opened by clicking it in the left pane. The app uses the table's primary key for the `WHERE` condition; if no primary key exists it falls back to matching all column values.

> Entering an empty string saves `NULL`.

---

### 5. SSH Keys

#### Where keys are stored

Generated private keys are written to two places:

| Location | Path | Contents |
|---|---|---|
| **Key files** | `%USERPROFILE%\Documents\Tiprow\ssh\<keyname>` | PEM private key file on disk |
| **Key files (public)** | `%USERPROFILE%\Documents\Tiprow\ssh\<keyname>.pub` | Public key file on disk |
| **Database** | `%APPDATA%\...\tiprow_personal.db` | Encrypted private key content (backup copy) |

The SQLite database path (full): `C:\Users\<you>\AppData\Roaming\com.techgeniuslabs.tiprow.personal\tiprow_personal.db`

Sensitive fields (`private_key`, `passphrase`, `password`) are stored with an `ENC1:` prefix using XOR encryption tied to the app's install. **Do not copy the database file to another machine** — encrypted values will not decrypt correctly.

#### Generating a new key

![SSH keys screen](docs/screenshots/ssh_keys.png)

1. Open **SSH Keys** from the sidebar.
2. Click **Generate**.
3. Enter a key name (used as the filename), select the algorithm (ed25519 recommended), and optionally set a passphrase.
4. Click **Generate** — the key pair is created using `ssh-keygen` and saved to `Documents\Tiprow\ssh\`.
5. The public key is shown in a dialog — copy it and paste it into your server's `~/.ssh/authorized_keys`.

#### Using a key for SSH auth

1. In the **Add / Edit Connection** dialog for an SSH connection, switch **Auth** to **Key**.
2. Select the key from the dropdown.
3. Save and connect.

---

### 6. AI Assistant

The AI panel can be opened from the toolbar in the terminal or SQL browser.

#### Supported providers

| Provider | Setup | Notes |
|---|---|---|
| **Ollama** (local) | Install [Ollama](https://ollama.com), run `ollama serve` | No API key needed — connects to `http://localhost:11434` |
| **OpenAI** | Enter your API key in Settings → AI | GPT-4o, GPT-4, etc. |
| **Anthropic Claude** | Enter your API key in Settings → AI | Claude 3.5, etc. |

#### Setting up Ollama (recommended for privacy)

```bash
# 1. Install Ollama (Windows)
# Download from https://ollama.com/download

# 2. Pull a model
ollama pull llama3.2

# 3. Ollama runs automatically in the background
```

Then in **Settings → AI**:
- Set Provider to **Ollama**
- Set the base URL to `http://localhost:11434` (default)
- Select the model from the dropdown (populated from Ollama's running model list)

No API key is needed for Ollama.

---

### 7. Settings

| Setting | Description |
|---|---|
| Language | English / 繁體中文 / 日本語 |
| Theme | Dark (default) / Light |
| Biometric lock | Require Windows Hello on launch |
| PIN lock | Alternative to biometric — numeric PIN |
| AI Provider | Ollama / OpenAI / Claude — key and model selection |
| Custom system prompt | Override the default AI assistant personality |

![Settings screen](docs/screenshots/settings.png)

---

## Data & File Locations

| What | Path |
|---|---|
| Connections & SSH keys database | `%APPDATA%\com.techgeniuslabs.tiprow.personal\tiprow_personal.db` |
| SSH private key files | `%USERPROFILE%\Documents\Tiprow\ssh\` |
| App preferences (theme, language, AI config) | Windows Registry via `SharedPreferences` |

To **back up** your connections: copy `tiprow_personal.db`. The file is self-contained — it holds all connections, SSH keys (encrypted), and settings.

To **reset** the app: delete `tiprow_personal.db` and the `Tiprow\ssh\` directory.

---

## Build from Source

### Prerequisites

- Flutter SDK ≥ 3.10
- Windows 10 / 11
- Visual Studio 2022 — **Desktop development with C++** workload

### Run in development

```bash
git clone https://github.com/your-org/tiprow-personal.git
cd tiprow-personal
flutter pub get
flutter run -d windows
```

### Release build

```bash
flutter build windows --release
# Output: build/windows/x64/runner/Release/tiprow_personal.exe
```

### MSIX installer

```bash
dart run msix:create
# Output: build/windows/x64/runner/Release/tiprow_personal.msix
```

---

## Architecture

```
tiprow_personal/
├── lib/
│   ├── main.dart                        # App entry, window setup, theme init
│   ├── config/
│   │   ├── theme.dart                   # AppTheme design tokens
│   │   └── api_config.dart              # API base URLs
│   ├── models/
│   │   └── user.dart                    # Local user model
│   ├── l10n/
│   │   └── strings.dart                 # i18n string keys
│   ├── services/
│   │   ├── db_service.dart              # SQLite — connections, SSH keys, settings
│   │   ├── sql_connection_service.dart  # MySQL/Postgres session + SSH tunnel
│   │   ├── encryption_service.dart      # XOR credential encryption (ENC1: prefix)
│   │   ├── security_service.dart        # Windows Hello / PIN auth
│   │   ├── localization_service.dart    # Runtime i18n (EN/ZH/JA)
│   │   ├── ai_service.dart              # AI API client — Ollama / OpenAI / Claude
│   │   ├── api_key_service.dart         # Provider & key management
│   │   ├── update_service.dart          # App update checker
│   │   ├── git_account_service.dart     # Git credential management
│   │   └── command_safety.dart          # Dangerous command detection
│   ├── screens/
│   │   ├── splash_screen.dart           # Boot + biometric gate
│   │   ├── pin_screen.dart              # PIN entry / setup
│   │   ├── home_screen.dart             # Connection list, add/edit dialogs
│   │   ├── terminal_screen.dart         # SSH terminal (xterm + dartssh2)
│   │   ├── sql_browser_screen.dart      # SQL browser
│   │   ├── ssh_keys_screen.dart         # SSH key manager
│   │   └── settings_screen.dart         # App settings
│   └── widgets/
│       ├── ui/
│       │   ├── primitives_v2.dart       # Design system (AppTheme, AppButton …)
│       │   ├── app_ui.dart              # Barrel re-export
│       │   └── connection_card.dart     # Connection list tile
│       ├── ai/
│       │   ├── ai_dialog.dart           # Floating AI chat panel
│       │   ├── ai_markdown.dart         # Markdown renderer
│       │   └── ai_error.dart            # AI error state
│       └── windows_terminal_wrapper.dart
├── packages/
│   └── xterm/                           # Local fork — fixes Flutter 3.32+ viewId crash
├── docs/
│   └── screenshots/                     # README screenshots
└── windows/                             # Windows runner + MSIX config
```

### Data flow

```
HomeScreen ──► DbService (SQLite)
                  └── EncryptionService   XOR-encrypted passwords (ENC1: prefix)

TerminalScreen ──► dartssh2 SSHClient ──► remote PTY
                       └── xterm (local fork) — terminal renderer

SqlBrowserScreen ──► SqlConnectionService
                          ├── (optional) dartssh2 SSH tunnel
                          │     └── local ServerSocket → forward to DB host:port
                          ├── mysql_client    (MySQL protocol)
                          └── postgres        (PostgreSQL protocol)

AI panel ──► AIService ──► ApiKeyService
                               ├── Ollama   http://localhost:11434
                               ├── OpenAI   api.openai.com
                               └── Claude   api.anthropic.com
```

### Design system

All UI uses typed `AppTheme` tokens — no hardcoded hex colors:

```dart
final t = AppTheme.of(context);

t.surface     t.surfaceSunken   t.border        t.accent
t.textPrimary t.textSecondary   t.textTertiary  t.success
t.warning     t.danger          t.info

t.mono(size: 13)    // monospace — terminal / SQL
t.eyebrow()         // uppercase section label
AppTheme.motionFast // 150 ms transition
```

---

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

---

## License

[MIT](LICENSE) — free for personal and commercial use.
