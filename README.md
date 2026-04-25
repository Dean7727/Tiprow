<div align="center">
  <img src="assets/logo.png" width="72" alt="Tiprow logo" />
  <h1>Tiprow Personal</h1>
  <p>跨平台的開源 SSH 終端機與 SQL 瀏覽器 — 使用 Flutter 開發,支援 Windows 與 macOS。</p>
  <p>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT" /></a>
    <img src="https://img.shields.io/badge/platform-Windows%20%7C%20macOS-0078d4.svg" alt="Windows | macOS" />
    <img src="https://img.shields.io/badge/Flutter-%3E%3D3.10-54C5F8.svg" alt="Flutter" />
    <img src="https://img.shields.io/badge/version-1.0.2-orange.svg" alt="v1.0.2" />
  </p>
</div>

---

![Tiprow Personal — 首頁](docs/screenshots/dashboard-dark.webp)

---

## 目錄

- [功能特色](#功能特色)
- [介面截圖](#介面截圖)
- [安裝說明](#安裝說明)
- [使用指南](#使用指南)
  - [1. 新增 SSH 連線](#1-新增-ssh-連線)
  - [2. 新增資料庫連線](#2-新增資料庫連線)
  - [3. SSH 終端機](#3-ssh-終端機)
  - [4. SQL 瀏覽器](#4-sql-瀏覽器)
  - [5. SSH 金鑰 — 儲存位置](#5-ssh-金鑰)
  - [6. AI 助手 (Ollama / OpenAI / Claude)](#6-ai-助手)
  - [7. 設定](#7-設定)
- [資料與檔案位置](#資料與檔案位置)
- [從原始碼建置](#從原始碼建置)
- [架構設計](#架構設計)
- [貢獻指南](#貢獻指南)
- [授權條款](#授權條款)

---

## 功能特色

| 功能 | 說明 |
|---|---|
| **SSH 終端機** | 多分頁工作階段 · 密碼驗證 · SSH 金鑰驗證 · 指令安全警告 |
| **SQL 瀏覽器** | 支援 MySQL 與 PostgreSQL · 資料庫樹狀結構 · 查詢編輯器 · 行內儲存格編輯 · 可調整欄位寬度 |
| **SSH 隧道 (Tunneling)** | 透過 SSH 跳板機連接資料庫，具備自動連接埠轉發功能 |
| **AI 助手** | 整合 Ollama (本地) · OpenAI · Anthropic Claude — 內建行內聊天面板 |
| **安全性** | 支援 Windows Hello / Touch ID 生物辨識 · PIN 碼鎖定 · 加密儲存本地憑據 |
| **多國語言** | 英文 · 繁體中文 · 日本語 |

**平台支援：** Windows 10 / 11 與 macOS 12+ (Apple Silicon / Intel)。Web 版本可編譯但未經主動測試。

---

## 介面截圖

| 首頁 (淺色模式) | 首頁 (深色模式) |
|---|---|
| ![Home Light](docs/screenshots/dashboard-white.webp) | ![Home Dark](docs/screenshots/dashboard-dark.webp) |

| SQL 瀏覽器 — 資料庫修改 (可編輯 · 可拉伸欄位) |
|---|
| ![SQL Browser](docs/screenshots/sql-browser.webp) |

| SFTP 瀏覽器 | 主題自訂 |
|---|---|
| ![SFTP](docs/screenshots/SFTP.webp) | ![Theme](docs/screenshots/Theme.webp) |

| 應用程式設定 |
|---|
| ![Settings](docs/screenshots/setting.webp) |

---

## 安裝說明

### Windows

從 [Releases](../../releases) 頁面下載最新的 `.msix` 安裝程式並執行。

> 第一次安裝時 Windows 可能會顯示 SmartScreen 警告 — 請點擊 **詳細資訊 → 仍要執行**。這是因為安裝包尚未通過 EV 證書簽署。

### macOS

從 [Releases](../../releases) 頁面下載最新的 `Tiprow-Personal-macOS-v1.0.2.dmg`,雙擊掛載後將 **Tiprow Personal** 拖曳到 **Applications** 即可。

> macOS 12 (Monterey) 以上,Apple Silicon 與 Intel 都支援。
>
> 第一次開啟時可能出現 "**無法打開,因為它來自未識別的開發者**" — 請到 **系統設定 → 隱私權與安全性**,在底部看到 Tiprow 的提示後點 **仍要打開**;或在 Terminal 跑 `xattr -dr com.apple.quarantine /Applications/Tiprow\ Personal.app` 解除隔離旗標。

---

## 使用指南

### 1. 新增 SSH 連線

1. 點擊首頁頂部工具列的 **＋** 按鈕。
2. 選擇 **SSH** 作為連線類型。
3. 填寫以下欄位：

   | 欄位 | 範例 | 備註 |
   |---|---|---|
   | Name | `我的伺服器` | 顯示名稱 — 任意標籤 |
   | Host | `192.168.1.10` | IP 或主機名稱 |
   | Port | `22` | 預設 SSH 連接埠 |
   | Username | `ubuntu` | SSH 登入使用者 |
   | Auth | Password / Key | 金鑰驗證請參考 [SSH 金鑰](#5-ssh-金鑰) |

4. 點擊 **Save**。連線將出現在清單中。
5. 點擊連線卡片即可啟動終端機工作階段。

---

### 2. 新增資料庫連線

1. 點擊 **＋**，選擇 **MySQL** 或 **PostgreSQL**。
2. 填寫以下欄位：

   | 欄位 | 範例 | 備註 |
   |---|---|---|
   | Name | `正式環境資料庫` | 顯示名稱 |
   | Host | `db.example.com` | 資料庫伺服器 IP / 主機名稱 |
   | Port | `3306` / `5432` | 預設 MySQL / Postgres 連接埠 |
   | Username | `admin` | 資料庫使用者 |
   | Password | `••••` | 本地加密儲存 |
   | Database | `myapp` | 選填 — 留空可查看所有資料庫 |

3. **透過 SSH 跳板機 (隧道) 連接：**
   - 開啟 **via SSH** 切換開關。
   - 從下拉選單中選擇現有的 SSH 連線。
   - 應用程式會先建立 SSH 連線，然後將本地連接埠轉發至資料庫。

   > 這是針對不公開存取的資料庫的推薦設定。資料庫 Host/Port 應填寫 *從 SSH 伺服器角度看到的值* — 例如，如果資料庫與 SSH 伺服器在同一台機器，請使用 `127.0.0.1`。

4. 點擊 **Save**。

---

### 3. SSH 終端機

- 點擊首頁的任一 SSH 連線即可開啟終端機。
- 終端機以全螢幕開啟並帶有分頁列。
- **新分頁：** 點擊分頁列的 **＋** 即可開啟第二個工作階段。
- **關閉分頁：** 點擊分頁上的 **×**，或輸入 `exit`。

**常用快捷鍵：**

| 快捷鍵 | 動作 |
|---|---|
| `Ctrl + C` | 中斷當前程序 |
| `Ctrl + D` | 發送 EOF / 登出 |
| `Ctrl + L` | 清除螢幕 |

**指令安全：** 當輸入包含危險模式（如 `rm -rf /`, `DROP TABLE`, `format`, `shutdown` 等）的指令時，應用程式會發出警告。

---

### 4. SQL 瀏覽器

#### 開啟連線

點擊首頁的 MySQL 或 PostgreSQL 連線。應用程式將建立連線並開啟 SQL 瀏覽器。

如果配置了隧道，您會在載入指示器中看到隧道階段：*"opening ssh tunnel…"* → *"connecting to database…"*。

#### 資料庫樹狀結構 (左側面板)

- 連線後會自動列出資料庫。
- **點擊資料庫列** 以展開並載入其資料表。
- **點擊資料表** 將執行 `SELECT * FROM … LIMIT 100` 並顯示結果。
- 使用 **過濾** 框來搜尋資料庫或資料表名稱。

#### 查詢編輯器

- 在中間面板頂部的編輯區輸入 SQL。
- 按 **Ctrl + Enter** 執行查詢。
- 點擊 **▸ history** 瀏覽並重新執行先前的查詢。

#### 結果網格

- 結果顯示在可捲動的網格中。
- **調整欄寬：** 將游標移至欄位標題右緣直到變為 `↔`，然後向左或向右拖曳。

#### 行內儲存格編輯

1. **雙擊** 結果中的任一儲存格。
2. 儲存格會顯示藍色邊框的文字框。
3. 輸入新值。
4. 按 **Enter** 儲存 — 應用程式將執行 `UPDATE … SET col = value WHERE pk = …`。
5. 按 **Escape** 取消。

> 行內編輯僅在透過左側面板點擊資料表開啟時有效。應用程式使用資料表的主鍵 (Primary Key) 作為 `WHERE` 條件；若無主鍵則匹配所有欄位值。

---

### 5. SSH 金鑰

#### 儲存位置

產生的私鑰會寫入以下兩個位置：

| 平台 | 金鑰檔案 | SQLite 資料庫 |
|---|---|---|
| **Windows** | `%USERPROFILE%\Documents\Tiprow\ssh\<keyname>` | `%APPDATA%\com.techgeniuslabs.tiprow.personal\tiprow_personal.db` |
| **macOS** | `~/.ssh/<keyname>` | `~/Library/Containers/com.techgeniuslabs.tiprow.personal/Data/Library/Application Support/com.techgeniuslabs.tiprow.personal/tiprow_personal.db` (沙盒關閉時為 `~/Library/Application Support/com.techgeniuslabs.tiprow.personal/`) |

敏感欄位（`private_key`, `passphrase`, `password`）使用 `ENC1:` 前綴儲存,透過 XOR 加密保護。**請勿將資料庫檔案複製到其他機器** — 加密值將無法正確解密。

---

### 6. AI 助手

可以從終端機或 SQL 瀏覽器的工具列開啟 AI 面板。

#### 支援的提供商

| 提供商 | 設定方式 | 備註 |
|---|---|---|
| **Ollama** (本地) | 安裝 [Ollama](https://ollama.com)，執行 `ollama serve` | 無需 API Key — 連接至 `http://localhost:11434` |
| **OpenAI** | 在 Settings → AI 輸入 API Key | 支援 GPT-4o, GPT-4 等 |
| **Anthropic Claude** | 在 Settings → AI 輸入 API Key | 支援 Claude 3.5 等 |

#### 設定 Ollama (推薦以保護隱私)

在 **Settings → AI** 中：
- 將 Provider 設為 **Ollama**
- 將 Base URL 設為 `http://localhost:11434` (預設)
- 從下拉選單中選擇模型。

---

### 7. 設定

| 設定項 | 說明 |
|---|---|
| Language | 英文 / 繁體中文 / 日本語 |
| Theme | 深色 / 淺色 / 跟隨系統 (新增 system mode) |
| Biometric lock | 啟動時要求 Windows Hello (Win) / Touch ID (macOS) 驗證 |
| PIN lock | 生物辨識的替代方案 — 數字 PIN 碼 |
| AI Provider | Ollama / OpenAI / Claude — 金鑰與模型選擇 |
| Custom system prompt | 覆蓋預設的 AI 助手性格設定 |

---

## 資料與檔案位置

### Windows

| 項目 | 路徑 |
|---|---|
| 連線、SSH 金鑰、UI 偏好 (主題、語言、字型) | `%APPDATA%\com.techgeniuslabs.tiprow.personal\tiprow_personal.db` |
| SSH 私鑰檔案 | `%USERPROFILE%\Documents\Tiprow\ssh\` |

### macOS

| 項目 | 路徑 |
|---|---|
| 連線、SSH 金鑰、UI 偏好 | `~/Library/Application Support/com.techgeniuslabs.tiprow.personal/tiprow_personal.db` |
| SSH 私鑰檔案 | `~/.ssh/` |

> v1.0.2 起所有應用程式設定 (主題、深淺色、字型、自訂顏色、背景圖、shell 路徑、SFTP 路徑、終端配色) 一律寫入 SQLite — 刪掉資料庫即可整組重置。

---

## 從原始碼建置

### 前置作業

- Flutter SDK ≥ 3.10
- **Windows**: Windows 10 / 11 + Visual Studio 2022 (含 **使用 C++ 的桌面開發** 工作負載)
- **macOS**: macOS 12+ + Xcode 15+ + CocoaPods (`brew install cocoapods`)

### 開發環境執行

```bash
git clone https://github.com/Dean7727/Tiprow.git
cd Tiprow
flutter pub get

# Windows
flutter run -d windows

# macOS
flutter run -d macos
```

### 發行版本建置 (Release)

```bash
# Windows
flutter build windows --release
dart run msix:create

# macOS
flutter build macos --release --no-tree-shake-icons
brew install create-dmg     # 第一次需安裝
create-dmg \
  --volname "Tiprow Personal v1.0.2" \
  --window-size 600 400 --icon-size 100 \
  --icon "tiprow_personal.app" 175 190 \
  --hide-extension "tiprow_personal.app" \
  --app-drop-link 425 190 \
  installer/Tiprow-Personal-macOS-v1.0.2.dmg \
  build/macos/Build/Products/Release/tiprow_personal.app
```

---

## 架構設計

### 資料流

```
HomeScreen ──► DbService (SQLite)
                  └── EncryptionService   XOR 加密憑據 (ENC1: 前綴)

TerminalScreen ──► dartssh2 SSHClient ──► 遠端 PTY
                       └── xterm (本地 fork) — 終端機渲染器

SqlBrowserScreen ──► SqlConnectionService
                          ├── (選填) dartssh2 SSH 隧道
                          │     └── 本地 ServerSocket → 轉發至 DB Host:Port
                          ├── mysql_client    (MySQL 協定)
                          └── postgres        (PostgreSQL 協定)

AI 面板 ──► AIService ──► ApiKeyService
                               ├── Ollama   http://localhost:11434
                               ├── OpenAI   api.openai.com
                               └── Claude   api.anthropic.com
```

### 設計系統 (Design System)

所有 UI 均使用具備型別定義的 `AppTheme` 權杖 (Tokens) — 無硬編碼顏色：

```dart
final t = AppTheme.of(context);

t.surface     t.surfaceSunken   t.border        t.accent
t.textPrimary t.textSecondary   t.textTertiary  t.success
t.warning     t.danger          t.info
```

---

## 授權條款

本專案採用 [MIT 授權](LICENSE)。

- **個人使用**：完全免費。
- **商業用途**：完全免費，允許在商業環境中使用、修改及分發。
- **第三方組件**：本專案使用了開源的 [xterm.dart](packages/xterm/) (MIT License) 作為終端機模擬器。
- **免責聲明**：軟體按「原樣」提供，不負任何擔保責任。
