<div align="center">
  <img src="assets/logo.png" width="80" alt="Tiprow Personal logo" />
  <h1>Tiprow Personal</h1>
  <p>專為 Windows 打造的開源 SSH 終端機 · SQL 瀏覽器 · AI 助手 — 使用 Flutter 開發</p>
  <p>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT License" /></a>
    <img src="https://img.shields.io/badge/platform-Windows%2010%20%2F%2011-0078d4.svg" alt="Windows" />
    <img src="https://img.shields.io/badge/Flutter-%3E%3D3.10-54C5F8.svg" alt="Flutter ≥ 3.10" />
    <img src="https://img.shields.io/badge/version-1.0.0-success.svg" alt="v1.0.0" />
  </p>
</div>

---

![Tiprow Personal — 首頁深色模式](https://raw.githubusercontent.com/Dean7727/Image_place/main/dashboard-dark.webp)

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
  - [5. SSH 金鑰管理](#5-ssh-金鑰管理)
  - [6. AI 助手](#6-ai-助手)
  - [7. 設定](#7-設定)
- [資料與檔案位置](#資料與檔案位置)
- [從原始碼建置](#從原始碼建置)
- [架構設計](#架構設計)
- [第三方套件致謝](#第三方套件致謝)
- [貢獻指南](#貢獻指南)
- [授權條款](#授權條款)

---

## 功能特色

| 功能 | 說明 |
|---|---|
| **SSH 終端機** | 多分頁工作階段 · 密碼 / SSH 金鑰驗證 · 危險指令警告 · 本地 PTY 支援 |
| **SQL 瀏覽器** | MySQL · PostgreSQL · SQLite — 資料庫樹狀結構 · 查詢編輯器 · 行內儲存格編輯 · 可拉伸欄位 |
| **SSH 隧道** | 透過 SSH 跳板機連接資料庫，自動本地連接埠轉發 |
| **SFTP 檔案管理** | 側邊面板瀏覽遠端目錄 · 上傳 / 下載檔案 |
| **AI 助手** | 整合 Ollama (本地) · OpenAI · Anthropic Claude — 行內聊天面板 |
| **Git 整合** | 在終端機工作階段中透過 Git 工具列注入憑證執行操作 |
| **SSH 金鑰管理** | 產生 / 匯入 / 匯出金鑰 · 公鑰複製 · 加密本地儲存 |
| **安全性** | Windows Hello 生物辨識 · PIN 碼鎖定 · `ENC1:` XOR 加密憑據 |
| **主題系統** | 20+ 內建終端機主題 (Catppuccin · Dracula · Tokyo Night…) · 深色 / 淺色 UI |
| **多國語言** | 繁體中文 · English · 日本語 |

**平台：** Windows 10 / 11 (x64)。Web 版可編譯但未主動測試。

---

## 介面截圖

| 首頁 — 淺色模式 | 首頁 — 深色模式 |
|---|---|
| ![Home Light](https://raw.githubusercontent.com/Dean7727/Image_place/main/dashboard-white.webp) | ![Home Dark](https://raw.githubusercontent.com/Dean7727/Image_place/main/dashboard-dark.webp) |

| SQL 瀏覽器 — 資料庫行內編輯 · 可拉伸欄位 |
|---|
| ![SQL Browser](https://raw.githubusercontent.com/Dean7727/Image_place/main/db.webp) |

| 主題自訂 | 應用程式設定 |
|---|---|
| ![Theme](https://raw.githubusercontent.com/Dean7727/Image_place/main/Theme.webp) | ![Settings](https://raw.githubusercontent.com/Dean7727/Image_place/main/setting.webp) |

---

## 安裝說明

從 [Releases](../../releases) 頁面下載最新的 `.exe` 安裝程式並執行。

> **Windows SmartScreen 警告：** 第一次安裝時可能出現 — 點擊「詳細資訊」→「仍要執行」。這是因為安裝包尚未通過 EV 證書簽署。

---

## 使用指南

### 1. 新增 SSH 連線

1. 點擊首頁右上角的 **新增連線** 按鈕（或按 `Ctrl+N`）。
2. 選擇 **SSH** 作為連線類型。
3. 填寫以下欄位：

   | 欄位 | 範例 | 備註 |
   |---|---|---|
   | Name | `我的伺服器` | 顯示名稱，任意填寫 |
   | Host | `192.168.1.10` | IP 位址或主機名稱 |
   | Port | `22` | 預設 SSH 連接埠 |
   | Username | `ubuntu` | SSH 登入使用者 |
   | Auth | Password / SSH Key | 金鑰驗證見 [SSH 金鑰管理](#5-ssh-金鑰管理) |

4. 點擊 **Save**。連線卡片出現在清單後，點擊即可開啟終端機。

---

### 2. 新增資料庫連線

1. 點擊 **新增連線**，選擇 **MySQL** 或 **PostgreSQL**。
2. 填寫連線資訊：

   | 欄位 | 範例 | 備註 |
   |---|---|---|
   | Name | `正式環境 DB` | 顯示名稱 |
   | Host | `db.example.com` | 資料庫伺服器位址 |
   | Port | `3306` / `5432` | MySQL / PostgreSQL 預設埠 |
   | Username | `admin` | 資料庫使用者 |
   | Password | `••••` | 本地加密儲存 |
   | Database | `myapp` | 選填，留空可查看所有資料庫 |

3. **透過 SSH 隧道連接（推薦）：**
   - 開啟 **via SSH** 切換。
   - 選擇已存在的 SSH 連線作為跳板機。
   - Host / Port 填寫「從 SSH 伺服器角度看到的值」，例如同機器時填 `127.0.0.1`。

4. 點擊 **Save**，連線卡片出現後點擊即可開啟 SQL 瀏覽器。

---

### 3. SSH 終端機

- 點擊任一 SSH 連線卡片開啟終端機。
- 支援多分頁（點擊分頁列 **＋** 新增）。

**常用快捷鍵：**

| 快捷鍵 | 動作 |
|---|---|
| `Ctrl+C` | 中斷目前程序 |
| `Ctrl+D` | 發送 EOF / 登出 |
| `Ctrl+L` | 清除螢幕 |

**危險指令警告：** 輸入含有 `rm -rf /`、`DROP TABLE`、`format`、`shutdown` 等模式時，會跳出確認對話框。

---

### 4. SQL 瀏覽器

#### 資料庫樹狀結構（左側面板）

- 點擊資料庫名稱展開並載入資料表。
- 點擊資料表自動執行 `SELECT * FROM … LIMIT 100` 並顯示結果。
- 使用過濾框搜尋資料庫或資料表名稱。

#### 查詢編輯器

- 在面板頂部輸入 SQL，按 `Ctrl+Enter` 執行。
- 點擊 **▸ history** 瀏覽並重新執行先前的查詢。

#### 行內儲存格編輯

1. **雙擊** 結果格中的任一儲存格。
2. 儲存格顯示藍色邊框文字框。
3. 輸入新值，按 **Enter** 儲存（自動執行 `UPDATE … SET col = val WHERE pk = …`）。
4. 按 **Escape** 取消。

#### 調整欄位寬度

將游標移至欄位標題右緣（出現 `↔`），左右拖曳即可調整欄寬。

---

### 5. SSH 金鑰管理

#### 產生新金鑰

1. 前往側邊欄 **Keys** 頁面。
2. 點擊 **Generate key**，填寫名稱與選填 Passphrase。
3. 金鑰同時寫入磁碟與加密資料庫。

#### 匯入金鑰

點擊 **Import**，選擇 PEM 格式的私鑰檔案（`.pem`、`id_rsa`…）。

#### 匯出金鑰

在金鑰列表中點擊金鑰右側的 **匯出** 圖示，選擇目標資料夾，即可匯出私鑰與 `.pub` 公鑰檔。

#### 儲存位置

| 位置 | 路徑 |
|---|---|
| 私鑰檔案 | `%USERPROFILE%\Documents\Tiprow\ssh\<name>` |
| 公鑰檔案 | `%USERPROFILE%\Documents\Tiprow\ssh\<name>.pub` |
| 加密備份 | `%APPDATA%\com.techgeniuslabs.tiprow.personal\tiprow_personal.db` |

> 敏感欄位（`private_key`、`passphrase`、`password`）以 `ENC1:` 前綴 + XOR 加密儲存。**請勿複製資料庫檔案至其他機器**，加密值將無法正確解密。

---

### 6. AI 助手

從終端機或 SQL 瀏覽器工具列的 **AI** 按鈕開啟行內聊天面板。

#### 支援提供商

| 提供商 | 設定方式 |
|---|---|
| **Ollama**（本地，隱私優先） | 安裝 [Ollama](https://ollama.com)，執行 `ollama serve`，無需 API Key |
| **OpenAI** | Settings → AI → 輸入 API Key，選擇 GPT-4o / GPT-4 等模型 |
| **Anthropic Claude** | Settings → AI → 輸入 API Key，選擇 Claude 3.5 / Claude 4 等模型 |

> 推薦使用 **Ollama** 以確保所有對話都在本機處理，不傳送至外部伺服器。

---

### 7. 設定

| 設定項 | 說明 |
|---|---|
| Language | 繁體中文 / English / 日本語 |
| Theme | 深色 / 淺色 UI 切換 |
| Terminal theme | 20+ 終端機配色方案 |
| Terminal font | 字體 · 字體大小預覽選擇 |
| Biometric lock | 啟動時要求 Windows Hello 驗證 |
| PIN lock | 數字 PIN 碼鎖定（可在安全設定中啟用） |
| AI Provider | Ollama / OpenAI / Claude — 金鑰與模型選擇 |
| Custom system prompt | 自訂 AI 助手人格與行為 |
| SFTP local path | 下載檔案的預設本地目標路徑 |

---

## 資料與檔案位置

| 項目 | 路徑 |
|---|---|
| 連線 · SSH 金鑰資料庫 | `%APPDATA%\com.techgeniuslabs.tiprow.personal\tiprow_personal.db` |
| SSH 私鑰 / 公鑰檔案 | `%USERPROFILE%\Documents\Tiprow\ssh\` |
| 偏好設定（主題、語言、AI 設定） | Windows Registry（透過 `SharedPreferences`） |

---

## 從原始碼建置

### 前置作業

- Flutter SDK ≥ 3.10
- Windows 10 / 11
- Visual Studio 2022（含 **使用 C++ 的桌面開發** 工作負載）

### 開發模式執行

```bash
git clone https://github.com/your-org/tiprow-personal.git
cd tiprow-personal
flutter pub get
flutter run -d windows
```

### 建置 Release 版本

```bash
flutter build windows --release
```

### 建置安裝程式（InnoSetup）

安裝 [Inno Setup 6](https://jrsoftware.org/isinfo.php) 後執行：

```bash
"C:\Program Files (x86)\Inno Setup 6\ISCC.exe" installer\tiprow_setup.iss
```

輸出：`build\installer\Tiprow-Windows-v1.0.0-Setup.exe`

---

## 架構設計

### 模組架構

```
lib/
├── main.dart                   # 應用程式入口 · StringsScope · TiprowApp
├── config/
│   ├── theme.dart              # AppTheme Design Token 系統
│   └── api_config.dart         # API 端點設定
├── models/
│   └── user.dart               # User model（本地使用者身份）
├── screens/
│   ├── splash_screen.dart      # 啟動畫面 · 安全狀態路由
│   ├── pin_screen.dart         # PIN / Windows Hello 驗證畫面
│   ├── home_screen.dart        # 主畫面 · 側邊欄 · 連線管理 · 設定
│   ├── terminal_screen.dart    # SSH 終端機 · SFTP · Git 工具 · AI 面板
│   └── sql_browser_screen.dart # SQL 瀏覽器 · 查詢編輯器 · 結果網格
├── services/
│   ├── db_service.dart         # SQLite CRUD（sqflite_common_ffi）
│   ├── security_service.dart   # PIN · 生物辨識 · 加密設定
│   ├── encryption_service.dart # ENC1: XOR 加密 / 解密
│   ├── ai_service.dart         # AI 提供商統一介面
│   ├── api_key_service.dart    # API Key 管理（SharedPreferences）
│   ├── git_account_service.dart# GitHub / GitLab Token 管理
│   ├── sql_connection_service.dart # MySQL · PostgreSQL 連線 + SSH 隧道
│   ├── security_service.dart   # 安全鎖定管理
│   └── update_service.dart     # 版本更新檢查
├── widgets/
│   ├── ui/
│   │   ├── app_ui.dart         # AppTheme · AppButton · StatusBar 等 UI 元件
│   │   ├── connection_card.dart# 連線卡片 · 連線清單頁 · SftpPanel
│   │   └── primitives_v2.dart  # 基礎 UI 元件庫
│   └── ai/
│       └── ai_dialog.dart      # AI 聊天面板
└── l10n/
    └── strings.dart            # 多語言字串目錄（en · zh-TW · ja）
```

### 資料流

```
HomeScreen ──► DbService (SQLite / sqflite_common_ffi)
                  └── EncryptionService   ENC1: XOR 加密憑據

TerminalScreen ──► dartssh2 SSHClient ──► 遠端 PTY
                       └── xterm (本地 fork) ── Flutter 終端機渲染器

SqlBrowserScreen ──► SqlConnectionService
                          ├── (選填) dartssh2 SSH Tunnel
                          │     └── 本地 ServerSocket → 轉發至 DB Host:Port
                          ├── mysql_client    （MySQL 協定）
                          └── postgres        （PostgreSQL 協定）

AI 面板 ──► AIService ──► ApiKeyService
                               ├── Ollama   http://localhost:11434
                               ├── OpenAI   api.openai.com
                               └── Claude   api.anthropic.com
```

### Design Token 系統

所有 UI 元件透過 `AppTheme` Token 取得顏色，無硬編碼色值：

```dart
final t = AppTheme.of(context);

// 背景層次
t.background       t.surface          t.surfaceElevated  t.surfaceSunken

// 邊框
t.border           t.borderStrong     t.borderSubtle

// 文字
t.textPrimary      t.textSecondary    t.textTertiary

// 強調色
t.accent           t.accentHover      t.accentMuted

// 語意色
t.success          t.warning          t.danger           t.info
```

深色 / 淺色模式切換時，所有 Token 自動重新解析 — 不需要單獨的暗色樣式。

---

## 第三方套件致謝

本專案使用了以下開源套件：

| 套件 | 用途 | 授權 |
|---|---|---|
| [xterm.dart](packages/xterm/) | 終端機渲染引擎（本地 fork，修正 Flutter 3.32+ viewId 問題） | MIT |
| [dartssh2](https://pub.dev/packages/dartssh2) | SSH 客戶端 · SSH 隧道 · SFTP 協定 | MIT |
| [flutter_pty](https://pub.dev/packages/flutter_pty) | 本地 PTY（偽終端機）支援 | MIT |
| [mysql_client](https://pub.dev/packages/mysql_client) | MySQL 協定客戶端 | MIT |
| [postgres](https://pub.dev/packages/postgres) | PostgreSQL 協定客戶端 | MIT |
| [sqflite_common_ffi](https://pub.dev/packages/sqflite_common_ffi) | SQLite 桌面端資料庫 | MIT |
| [fluent_ui](https://pub.dev/packages/fluent_ui) | Windows Fluent Design 元件（標題列 · 對話框） | MIT |
| [window_manager](https://pub.dev/packages/window_manager) | 自訂視窗標題列與控制按鈕 | MIT |
| [local_auth](https://pub.dev/packages/local_auth) | Windows Hello 生物辨識 / PIN 驗證 | BSD |
| [file_picker](https://pub.dev/packages/file_picker) | 檔案 / 資料夾選擇對話框 | MIT |
| [google_fonts](https://pub.dev/packages/google_fonts) | JetBrains Mono 等終端機字體 | Apache 2.0 |
| [crypto](https://pub.dev/packages/crypto) | SHA-256 雜湊（PIN 驗證） | BSD |
| [pointycastle](https://pub.dev/packages/pointycastle) | RSA 金鑰對產生 | MIT |
| [http](https://pub.dev/packages/http) | AI 提供商 HTTP 請求 | BSD |
| [shared_preferences](https://pub.dev/packages/shared_preferences) | 偏好設定持久化（Registry） | BSD |
| [provider](https://pub.dev/packages/provider) | 狀態管理 | MIT |
| [webview_windows](https://pub.dev/packages/webview_windows) | AI 網路模式 WebView | MIT |
| [archive](https://pub.dev/packages/archive) | 檔案壓縮 / 解壓縮 | MIT |

---

## 貢獻指南

歡迎提交 Pull Request！請先閱讀 [CONTRIBUTING.md](CONTRIBUTING.md)。

主要規範：
- 新功能請先開 Issue 討論。
- 提交訊息使用繁體中文或英文。
- UI 元件必須使用 `AppTheme` Token，不允許硬編碼顏色。
- 新增字串時同時更新 `lib/l10n/strings.dart` 的三個語言版本。

---

## 授權條款

本專案採用 [MIT 授權](LICENSE)。

- **個人使用**：完全免費。
- **商業用途**：完全免費，可自由使用、修改及分發。
- **免責聲明**：軟體按「原樣」提供，不負任何擔保責任。
