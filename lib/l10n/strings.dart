// ═══════════════════════════════════════════════════════════════════════════
// lib/l10n/strings.dart — Tiprow Personal string catalog
//
// Three supported locales:
//   en     — English (fallback)
//   zh-TW  — 繁體中文
//   ja     — 日本語
//
// Usage:
//   l10n(context, 'home.filter.hint')
//   Strings.of(context).t('home.filter.hint')
//
// Locale source of truth is `DbService().getSetting('language')`. The top-level
// widget in main.dart wraps the app in `StringsScope`; when the user picks a
// different language via the settings dropdown, `LocaleController.set(code)`
// writes-through to the DB and notifies `StringsScope`, which rebuilds its
// subtree so every `l10n(context, ...)` call re-resolves.
//
// Missing keys fall back to English; a missing English key falls back to the
// key itself (surfaces loudly during dev so we notice the gap).
// ═══════════════════════════════════════════════════════════════════════════

import 'package:flutter/widgets.dart';
import '../services/db_service.dart';

// ─── Locale codes ──────────────────────────────────────────────────────────

/// The three supported locale codes. Anything else falls back to English.
const kSupportedLocales = <String>['en', 'zh-TW', 'ja'];

/// Canonicalises whatever the DB happens to hold (`zh_TW`, `zh-tw`, `zhTW`…)
/// into one of the three supported codes. Unknown values → 'en'.
String normalizeLocale(String? raw) {
  if (raw == null || raw.isEmpty) return 'en';
  final lower = raw.toLowerCase().replaceAll('_', '-');
  if (lower == 'zh-tw' || lower == 'zhtw' || lower == 'zh') return 'zh-TW';
  if (lower == 'ja' || lower == 'jp' || lower == 'ja-jp') return 'ja';
  return 'en';
}

// ─── LocaleController ──────────────────────────────────────────────────────

/// Singleton that owns the current locale and notifies listeners when it
/// changes. The top-level widget in `main.dart` rebuilds on notification so
/// every `l10n(context, ...)` call re-resolves.
class LocaleController extends ChangeNotifier {
  LocaleController._();
  static final LocaleController instance = LocaleController._();

  String _code = 'en';

  /// The current normalised locale code. Defaults to 'en' until `load()` runs.
  String get code => _code;

  /// Reads the persisted preference from the DB. Call once on app startup
  /// before the first widget build.
  Future<void> load() async {
    final raw = await DbService().getSetting('language');
    _code = normalizeLocale(raw);
  }

  /// Writes through to the DB and notifies listeners so the UI re-renders
  /// in the new language immediately.
  Future<void> set(String raw) async {
    final next = normalizeLocale(raw);
    if (next == _code) return;
    _code = next;
    await DbService().setSetting('language', next);
    notifyListeners();
  }
}

// ─── InheritedWidget scope ─────────────────────────────────────────────────

/// Wrap the app tree in this once (see `main.dart`). Rebuilds its subtree
/// whenever `LocaleController.instance` notifies.
class StringsScope extends StatefulWidget {
  final Widget child;
  const StringsScope({super.key, required this.child});

  @override
  State<StringsScope> createState() => _StringsScopeState();
}

class _StringsScopeState extends State<StringsScope> {
  @override
  void initState() {
    super.initState();
    LocaleController.instance.addListener(_onLocaleChanged);
  }

  @override
  void dispose() {
    LocaleController.instance.removeListener(_onLocaleChanged);
    super.dispose();
  }

  void _onLocaleChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return _LocaleInherited(
      code: LocaleController.instance.code,
      child: widget.child,
    );
  }
}

class _LocaleInherited extends InheritedWidget {
  final String code;
  const _LocaleInherited({required this.code, required super.child});

  @override
  bool updateShouldNotify(_LocaleInherited oldWidget) => code != oldWidget.code;
}

// ─── Public API ────────────────────────────────────────────────────────────

/// Resolves a key against the current locale. Reads `StringsScope` when
/// available so the caller rebuilds on locale change; otherwise falls back
/// to the global controller (useful outside the widget tree).
class Strings {
  final String code;
  const Strings._(this.code);

  static Strings of(BuildContext context) {
    final inherited = context
        .dependOnInheritedWidgetOfExactType<_LocaleInherited>();
    return Strings._(inherited?.code ?? LocaleController.instance.code);
  }

  String t(String key) {
    final bucket = _catalog[key];
    if (bucket == null) return key;
    return bucket[code] ?? bucket['en'] ?? key;
  }
}

/// Shorthand: `l10n(context, 'home.filter.hint')`.
String l10n(BuildContext context, String key) => Strings.of(context).t(key);

// ─── Catalog ───────────────────────────────────────────────────────────────
//
// Ordering is loose-grouped by surface. Keys use `surface.section.name` for
// greppability. When adding a key:
//   1) add all three languages (en always present — it's the fallback)
//   2) keep the dev-terminal tone: short, imperative, no fluff
//   3) never translate identifiers (SSH, RDP, PEM, OpenAI…) or mono values
//
// Known gap: legacy Fluent `ContentDialog` bodies in `home_screen.dart` at
// lines ~997-1170 still contain zh-TW Chinese literals for the Add Connection
// form. Those live inside a deeply-nested Fluent dialog and are marked
// `TODO(i18n)` rather than ripped out here — we don't want to break that
// screen's state machine in a surgical catalog PR.

const Map<String, Map<String, String>> _catalog = {
  // ─── Common actions ───────────────────────────────────────────────────
  'common.cancel': {
    'en': 'Cancel',
    'zh-TW': '取消',
    'ja': 'キャンセル',
  },
  'common.save': {
    'en': 'Save',
    'zh-TW': '儲存',
    'ja': '保存',
  },
  'common.delete': {
    'en': 'Delete',
    'zh-TW': '刪除',
    'ja': '削除',
  },
  'common.add': {
    'en': 'Add',
    'zh-TW': '新增',
    'ja': '追加',
  },
  'common.close': {
    'en': 'Close',
    'zh-TW': '關閉',
    'ja': '閉じる',
  },
  'common.done': {
    'en': 'Done',
    'zh-TW': '完成',
    'ja': '完了',
  },
  'common.continue': {
    'en': 'Continue',
    'zh-TW': '繼續',
    'ja': '続行',
  },
  'common.back': {
    'en': 'Back',
    'zh-TW': '返回',
    'ja': '戻る',
  },
  'common.copy': {
    'en': 'Copy',
    'zh-TW': '複製',
    'ja': 'コピー',
  },
  'common.paste': {
    'en': 'Paste',
    'zh-TW': '貼上',
    'ja': '貼り付け',
  },
  'common.edit': {
    'en': 'Edit',
    'zh-TW': '編輯',
    'ja': '編集',
  },
  'common.remove': {
    'en': 'Remove',
    'zh-TW': '移除',
    'ja': '削除',
  },
  'common.browse': {
    'en': 'Browse…',
    'zh-TW': '瀏覽…',
    'ja': '参照…',
  },
  'common.loading': {
    'en': 'Loading…',
    'zh-TW': '載入中…',
    'ja': '読み込み中…',
  },
  'common.copied': {
    'en': 'Copied',
    'zh-TW': '已複製',
    'ja': 'コピーしました',
  },
  'common.saved': {
    'en': 'Saved',
    'zh-TW': '已儲存',
    'ja': '保存しました',
  },

  // ─── Form fields ──────────────────────────────────────────────────────
  'form.name': {
    'en': 'Name',
    'zh-TW': '名稱',
    'ja': '名前',
  },
  'form.host': {
    'en': 'Host',
    'zh-TW': '主機',
    'ja': 'ホスト',
  },
  'form.port': {
    'en': 'Port',
    'zh-TW': '連接埠',
    'ja': 'ポート',
  },
  'form.username': {
    'en': 'Username',
    'zh-TW': '使用者名稱',
    'ja': 'ユーザー名',
  },
  'form.password': {
    'en': 'Password',
    'zh-TW': '密碼',
    'ja': 'パスワード',
  },
  'form.passphrase': {
    'en': 'Passphrase',
    'zh-TW': '密碼短語',
    'ja': 'パスフレーズ',
  },
  'form.passphrase.hint': {
    'en': 'Encrypts the private key at rest.',
    'zh-TW': '靜態加密私鑰。',
    'ja': '保存された秘密鍵を暗号化します。',
  },
  'form.group': {
    'en': 'Group',
    'zh-TW': '群組',
    'ja': 'グループ',
  },
  'form.group.optional': {
    'en': 'Group (optional)',
    'zh-TW': '群組（選填）',
    'ja': 'グループ（任意）',
  },
  'form.group.none': {
    'en': 'No group',
    'zh-TW': '無群組',
    'ja': 'グループなし',
  },
  'form.auth.method': {
    'en': 'Auth method',
    'zh-TW': '驗證方式',
    'ja': '認証方法',
  },
  'form.auth.password': {
    'en': 'Password',
    'zh-TW': '密碼',
    'ja': 'パスワード',
  },
  'form.auth.sshkey': {
    'en': 'SSH key',
    'zh-TW': 'SSH 金鑰',
    'ja': 'SSH キー',
  },
  'form.error.host_required': {
    'en': 'Host is required',
    'zh-TW': '請輸入主機',
    'ja': 'ホストが必要です',
  },
  'form.error.name_required': {
    'en': 'Name is required',
    'zh-TW': '請輸入名稱',
    'ja': '名前が必要です',
  },

  // ─── Home / sidebar ───────────────────────────────────────────────────
  'home.sidebar.connections': {
    'en': 'CONNECTIONS',
    'zh-TW': '連線',
    'ja': '接続',
  },
  'home.sidebar.new_connection': {
    'en': 'New connection (Ctrl+N)',
    'zh-TW': '新增連線 (Ctrl+N)',
    'ja': '新規接続 (Ctrl+N)',
  },
  'home.filter.hint': {
    'en': 'Filter hosts…',
    'zh-TW': '搜尋主機…',
    'ja': 'ホストを検索…',
  },
  'home.empty.title': {
    'en': 'No connections yet',
    'zh-TW': '尚未有任何連線',
    'ja': '接続がまだありません',
  },
  'home.empty.subtitle': {
    'en': 'Press Ctrl+N to add your first host.',
    'zh-TW': '按 Ctrl+N 新增第一個主機。',
    'ja': 'Ctrl+N で最初のホストを追加します。',
  },

  // ─── Sidebar nav labels ───────────────────────────────────────────────
  'nav.connections': {
    'en': 'Connections',
    'zh-TW': '連線',
    'ja': '接続',
  },
  'nav.sshkeys': {
    'en': 'Keys',
    'zh-TW': '金鑰',
    'ja': '鍵',
  },
  'nav.ai': {
    'en': 'AI',
    'zh-TW': 'AI整合',
    'ja': 'AI統合',
  },
  'nav.git': {
    'en': 'Git Repo',
    'zh-TW': 'Git Repo',
    'ja': 'Git Repo',
  },
  'nav.theme': {
    'en': 'Theme',
    'zh-TW': '主題',
    'ja': 'テーマ',
  },

  // ─── Sidebar tree ─────────────────────────────────────────────────────
  'sidebar.servers': {
    'en': 'Servers',
    'zh-TW': '伺服器',
    'ja': 'サーバー',
  },
  'sidebar.no_connections': {
    'en': 'No connections — Ctrl+N to create',
    'zh-TW': '尚無連線 — Ctrl+N 新增',
    'ja': '接続なし — Ctrl+N で作成',
  },
  'sidebar.no_matches': {
    'en': 'No matches',
    'zh-TW': '無符合結果',
    'ja': '一致なし',
  },

  // ─── Status bar ───────────────────────────────────────────────────────
  'statusbar.connections': {
    'en': 'connections · {n} groups',
    'zh-TW': '連線 · {n} 組',
    'ja': '接続 · {n} グループ',
  },
  'statusbar.keys': {
    'en': 'keys · {n} stored',
    'zh-TW': '金鑰 · {n} 組',
    'ja': 'キー · {n} 個',
  },
  'statusbar.ai': {
    'en': 'ai · settings',
    'zh-TW': 'AI · 設定',
    'ja': 'AI · 設定',
  },
  'statusbar.git': {
    'en': 'git · integration',
    'zh-TW': 'Git · 整合',
    'ja': 'Git · 連携',
  },
  'statusbar.theme': {
    'en': 'theme',
    'zh-TW': '主題',
    'ja': 'テーマ',
  },
  'statusbar.settings': {
    'en': 'settings',
    'zh-TW': '設定',
    'ja': '設定',
  },

  // ─── Dashboard (ConnectionListPage) ──────────────────────────────────
  'dashboard.title': {
    'en': 'Connections',
    'zh-TW': '連線',
    'ja': '接続',
  },
  'dashboard.subtitle.empty': {
    'en': 'No connections yet — add a server to get started',
    'zh-TW': '尚無連線 — 新增一台伺服器開始使用',
    'ja': 'まだ接続がありません — サーバーを追加してください',
  },
  'dashboard.subtitle': {
    'en': '{count} servers · {keys} keys',
    'zh-TW': '{count} 台伺服器 · {keys} 組金鑰',
    'ja': '{count} サーバー · {keys} キー',
  },
  'dashboard.add': {
    'en': 'New connection',
    'zh-TW': '新增連線',
    'ja': '新規接続',
  },
  'dashboard.recent': {
    'en': 'Recent',
    'zh-TW': '最近連線',
    'ja': '最近の接続',
  },
  'dashboard.count': {
    'en': '{n}',
    'zh-TW': '{n} 台',
    'ja': '{n} 台',
  },
  'dashboard.filter.all': {
    'en': 'All',
    'zh-TW': '全部',
    'ja': 'すべて',
  },
  'dashboard.empty.title': {
    'en': 'No connections yet',
    'zh-TW': '尚無連線',
    'ja': 'まだ接続がありません',
  },
  'dashboard.empty.subtitle': {
    'en': 'Click "New connection" to add your first server',
    'zh-TW': '點擊「新增連線」加入第一台伺服器',
    'ja': '「新規接続」をクリックして最初のサーバーを追加',
  },
  'sftp.refresh': {
    'en': 'Refresh',
    'zh-TW': '重新整理',
    'ja': '更新',
  },
  'home.tab': {
    'en': 'Home',
    'zh-TW': '主頁',
    'ja': 'ホーム',
  },

  // ─── Add / edit connection dialog ─────────────────────────────────────
  'conn.dialog.new': {
    'en': 'New connection',
    'zh-TW': '新增連線',
    'ja': '新規接続',
  },
  'conn.dialog.edit': {
    'en': 'Edit connection',
    'zh-TW': '編輯連線',
    'ja': '接続を編集',
  },
  'conn.dialog.save_new': {
    'en': 'Save connection',
    'zh-TW': '儲存連線',
    'ja': '接続を保存',
  },
  'conn.dialog.update': {
    'en': 'Update connection',
    'zh-TW': '更新連線',
    'ja': '接続を更新',
  },
  'conn.name.placeholder': {
    'en': 'e.g. my server',
    'zh-TW': '例：我的伺服器',
    'ja': '例：マイサーバー',
  },
  'conn.host.placeholder': {
    'en': '192.168.1.100',
    'zh-TW': '192.168.1.100',
    'ja': '192.168.1.100',
  },
  'conn.username.placeholder': {
    'en': 'root',
    'zh-TW': 'root',
    'ja': 'root',
  },
  'conn.sshkey.select': {
    'en': 'Select SSH key',
    'zh-TW': '選擇 SSH 金鑰',
    'ja': 'SSH キーを選択',
  },
  'conn.sshkey.none_imported': {
    'en': 'No SSH keys imported. Import one in SSH keys first.',
    'zh-TW': '尚未匯入任何 SSH 金鑰，請先到 SSH 金鑰頁面匯入',
    'ja': 'SSH キーが未インポートです。先に SSH キーページで追加してください。',
  },
  'conn.status.connecting': {
    'en': 'Connecting…',
    'zh-TW': '連線中…',
    'ja': '接続中…',
  },
  'conn.status.connected': {
    'en': 'SSH connected',
    'zh-TW': 'SSH 已連線',
    'ja': 'SSH 接続しました',
  },
  'conn.status.disconnected': {
    'en': 'SSH disconnected',
    'zh-TW': 'SSH 已中斷',
    'ja': 'SSH 切断しました',
  },

  // ─── SSH keys page ────────────────────────────────────────────────────
  'sshkeys.title': {
    'en': 'SSH keys',
    'zh-TW': 'SSH 金鑰',
    'ja': 'SSH キー',
  },
  'sshkeys.subtitle': {
    'en': 'Local-first, end-to-end encrypted sync to your Tiprow account.',
    'zh-TW': '本地優先，端到端加密同步至 Tiprow 帳號。',
    'ja': 'ローカル優先、Tiprow アカウントへエンドツーエンド暗号化で同期。',
  },
  'sshkeys.generate': {
    'en': 'Generate key',
    'zh-TW': '產生金鑰',
    'ja': '鍵を生成',
  },
  'sshkeys.empty': {
    'en': 'No keys yet — generate or import to begin.',
    'zh-TW': '尚未有金鑰——產生或匯入以開始。',
    'ja': '鍵がありません — 生成またはインポートしてください。',
  },
  'sshkeys.count': {
    'en': 'KEYS',
    'zh-TW': '金鑰',
    'ja': 'キー',
  },
  'sshkeys.untitled': {
    'en': 'Untitled key',
    'zh-TW': '未命名金鑰',
    'ja': '無題のキー',
  },
  'sshkeys.copy_public': {
    'en': 'Copy public key',
    'zh-TW': '複製公開金鑰',
    'ja': '公開鍵をコピー',
  },
  'sshkeys.public_copied': {
    'en': 'Public key copied',
    'zh-TW': '公開金鑰已複製',
    'ja': '公開鍵をコピーしました',
  },
  'sshkeys.delete': {
    'en': 'Delete SSH key',
    'zh-TW': '刪除 SSH 金鑰',
    'ja': 'SSH キーを削除',
  },
  'sshkeys.delete.confirm': {
    'en': 'This removes both the key files and any server copy. It cannot be undone.',
    'zh-TW': '這會同時刪除本機檔案與伺服器端的副本，無法還原。',
    'ja': 'ローカルファイルとサーバー上のコピーの両方を削除します。元に戻せません。',
  },
  'sshkeys.generate.title': {
    'en': 'Generate SSH key',
    'zh-TW': '產生 SSH 金鑰',
    'ja': 'SSH キーを生成',
  },
  'sshkeys.generate.subtitle': {
    'en': 'Creates a keypair in your local SSH directory and syncs to your Tiprow account.',
    'zh-TW': '在本機 SSH 目錄建立金鑰對，並同步至 Tiprow 帳號。',
    'ja': 'ローカル SSH ディレクトリに鍵ペアを作成し、Tiprow アカウントに同期します。',
  },
  'sshkeys.created.title': {
    'en': 'Key generated',
    'zh-TW': '金鑰已產生',
    'ja': '鍵を生成しました',
  },
  'sshkeys.created.subtitle': {
    'en': "Copy the public key to your server's ~/.ssh/authorized_keys.",
    'zh-TW': '將公開金鑰複製到伺服器的 ~/.ssh/authorized_keys。',
    'ja': '公開鍵をサーバーの ~/.ssh/authorized_keys にコピーしてください。',
  },
  'sshkeys.pill.protected': {
    'en': 'PROTECTED',
    'zh-TW': '已保護',
    'ja': '保護',
  },
  'sshkeys.export': {
    'en': 'Export key files',
    'zh-TW': '匯出金鑰檔案',
    'ja': '鍵ファイルをエクスポート',
  },
  'sshkeys.export_dialog_title': {
    'en': 'Choose export folder',
    'zh-TW': '選擇匯出資料夾',
    'ja': 'エクスポート先フォルダを選択',
  },
  'sshkeys.export_ok': {
    'en': 'Key exported',
    'zh-TW': '金鑰已匯出',
    'ja': '鍵をエクスポートしました',
  },
  'sshkeys.export_error': {
    'en': 'Export failed',
    'zh-TW': '匯出失敗',
    'ja': 'エクスポート失敗',
  },
  'sshkeys.export_no_private': {
    'en': 'No private key stored for this entry',
    'zh-TW': '此金鑰沒有儲存私鑰',
    'ja': 'このエントリには秘密鍵が保存されていません',
  },

  // ─── Git accounts ─────────────────────────────────────────────────────
  'git.title': {
    'en': 'Git accounts',
    'zh-TW': 'Git 帳號',
    'ja': 'Git アカウント',
  },
  'git.add_account': {
    'en': 'Add account',
    'zh-TW': '新增帳號',
    'ja': 'アカウントを追加',
  },
  'git.add_first': {
    'en': 'Add your first token',
    'zh-TW': '新增第一個 token',
    'ja': '最初のトークンを追加',
  },
  'git.label_optional': {
    'en': 'Label (optional)',
    'zh-TW': '標籤（選填）',
    'ja': 'ラベル（任意）',
  },
  'git.access_token': {
    'en': 'Access token',
    'zh-TW': '存取 token',
    'ja': 'アクセストークン',
  },
  'git.paste_clipboard': {
    'en': 'Paste from clipboard',
    'zh-TW': '從剪貼簿貼上',
    'ja': 'クリップボードから貼り付け',
  },
  'git.validate': {
    'en': 'Validate',
    'zh-TW': '驗證',
    'ja': '検証',
  },
  'git.switch_account': {
    'en': 'Switch account',
    'zh-TW': '切換帳號',
    'ja': 'アカウントを切り替え',
  },

  // ─── AI ───────────────────────────────────────────────────────────────
  'ai.provider.title': {
    'en': 'AI provider',
    'zh-TW': 'AI 供應商',
    'ja': 'AI プロバイダー',
  },
  'ai.model': {
    'en': 'Model',
    'zh-TW': '模型',
    'ja': 'モデル',
  },
  'ai.install_proxy': {
    'en': 'Install proxy',
    'zh-TW': '安裝代理',
    'ja': 'プロキシをインストール',
  },
  'ai.start_proxy': {
    'en': 'Start proxy',
    'zh-TW': '啟動代理',
    'ja': 'プロキシを起動',
  },
  'ai.ollama.endpoint': {
    'en': 'Ollama endpoint',
    'zh-TW': 'Ollama 端點',
    'ja': 'Ollama エンドポイント',
  },
  'ai.ollama.cloud_key': {
    'en': 'Ollama Cloud API key (optional)',
    'zh-TW': 'Ollama Cloud API 金鑰（選填）',
    'ja': 'Ollama Cloud API キー（任意）',
  },
  'ai.ollama.cloud_hint': {
    'en': 'Leave empty for local mode',
    'zh-TW': '留空表示本機模式',
    'ja': '空白でローカルモード',
  },
  'ai.send': {
    'en': 'Send',
    'zh-TW': '送出',
    'ja': '送信',
  },
  'ai.stop': {
    'en': 'Stop',
    'zh-TW': '停止',
    'ja': '停止',
  },
  'ai.context': {
    'en': 'Context',
    'zh-TW': '脈絡',
    'ja': 'コンテキスト',
  },
  'ai.context.none': {
    'en': 'Context · none',
    'zh-TW': '脈絡 · 無',
    'ja': 'コンテキスト · なし',
  },
  'ai.explain': {
    'en': 'Explain',
    'zh-TW': '解釋',
    'ja': '説明',
  },

  // ─── Settings / app ───────────────────────────────────────────────────
  'home.settings': {
    'en': 'Settings',
    'zh-TW': '設定',
    'ja': '設定',
  },
  'settings.appearance': {
    'en': 'Appearance',
    'zh-TW': '外觀',
    'ja': '外観',
  },
  'settings.font_size': {
    'en': 'Font size',
    'zh-TW': '字型大小',
    'ja': 'フォントサイズ',
  },
  'settings.font_family': {
    'en': 'Font family',
    'zh-TW': '字型',
    'ja': 'フォント',
  },
  'settings.default_shell': {
    'en': 'Default shell',
    'zh-TW': '預設殼層',
    'ja': 'デフォルトシェル',
  },
  'settings.app': {
    'en': 'App settings',
    'zh-TW': '應用程式設定',
    'ja': 'アプリ設定',
  },
  'settings.theme.title': {
    'en': 'Appearance',
    'zh-TW': '外觀',
    'ja': '外観',
  },
  'settings.theme.subtitle': {
    'en': 'Typography, palette, and shell defaults applied to every new session.',
    'zh-TW': '字型、色彩配置與預設殼層，套用至每個新工作階段。',
    'ja': 'タイポグラフィ、カラーパレット、シェルのデフォルトを各新規セッションに適用します。',
  },
  'settings.section.typography': {
    'en': 'TYPOGRAPHY',
    'zh-TW': '字型',
    'ja': 'タイポグラフィ',
  },
  'settings.section.terminal_theme': {
    'en': 'TERMINAL THEME',
    'zh-TW': '終端機主題',
    'ja': 'ターミナルテーマ',
  },
  'settings.section.shell': {
    'en': 'SHELL',
    'zh-TW': '殼層',
    'ja': 'シェル',
  },
  'settings.language.section': {
    'en': 'LANGUAGE',
    'zh-TW': '語言',
    'ja': '言語',
  },
  'settings.language.label': {
    'en': 'Interface language',
    'zh-TW': '介面語言',
    'ja': 'インターフェース言語',
  },
  'settings.sftp.section': {
    'en': 'SFTP',
    'zh-TW': 'SFTP',
    'ja': 'SFTP',
  },
  'settings.sftp.local_path': {
    'en': 'Local download path',
    'zh-TW': '本機下載路徑',
    'ja': 'ローカルダウンロードパス',
  },
  'settings.sftp.local_path.helper': {
    'en': 'Where SFTP downloads land on this machine.',
    'zh-TW': '此機器上 SFTP 下載的儲存位置。',
    'ja': 'この端末で SFTP ダウンロードを保存する場所。',
  },
  'settings.update.check_now': {
    'en': 'Check now',
    'zh-TW': '立即檢查',
    'ja': '今すぐ確認',
  },
  'settings.update.install_now': {
    'en': 'Install now',
    'zh-TW': '立即安裝',
    'ja': '今すぐインストール',
  },
  'settings.update.later': {
    'en': 'Later',
    'zh-TW': '稍後',
    'ja': '後で',
  },
  'settings.update.failed': {
    'en': 'Could not check for updates',
    'zh-TW': '無法檢查更新',
    'ja': 'アップデートを確認できません',
  },
  'settings.update.latest': {
    'en': "You're on the latest version",
    'zh-TW': '您已使用最新版本',
    'ja': '最新版を使用しています',
  },

  // ─── Login / auth ─────────────────────────────────────────────────────
  'login.signin': {
    'en': 'Sign in',
    'zh-TW': '登入',
    'ja': 'サインイン',
  },
  'login.subtitle': {
    'en': 'First login auto-creates your account with a 14-day free trial.',
    'zh-TW': '首次登入自動建立帳號並附 14 天免費試用。',
    'ja': '初回サインインでアカウントを自動作成、14 日間無料トライアル付き。',
  },
  'login.google': {
    'en': 'Continue with Google',
    'zh-TW': '使用 Google 繼續',
    'ja': 'Google で続行',
  },
  'login.discord': {
    'en': 'Continue with Discord',
    'zh-TW': '使用 Discord 繼續',
    'ja': 'Discord で続行',
  },
  'login.security_note': {
    'en':
        'Credentials never leave your machine — tokens are brokered over a local loopback port.',
    'zh-TW': '憑證永不離開本機——token 透過本機 loopback 連接埠中介。',
    'ja': '認証情報は端末外に出ません — トークンはローカルループバックポート経由で受け渡されます。',
  },
  'login.other_device.title': {
    'en': 'Active session on another device',
    'zh-TW': '另一裝置仍有工作階段',
    'ja': '別の端末でセッションが有効です',
  },
  'login.other_device.subtitle': {
    'en': 'Continuing here will sign out the other device.',
    'zh-TW': '在此繼續會將另一裝置登出。',
    'ja': 'ここで続行すると、もう一方の端末はサインアウトされます。',
  },
  'login.other_device.continue': {
    'en': 'Sign in here',
    'zh-TW': '在此登入',
    'ja': 'ここでサインイン',
  },

  // ─── PIN screen ───────────────────────────────────────────────────────
  'pin.setup.title': {
    'en': 'Set a PIN',
    'zh-TW': '設定 PIN',
    'ja': 'PIN を設定',
  },
  'pin.setup.subtitle': {
    'en': 'Used to unlock Tiprow on this device',
    'zh-TW': '用於在此裝置解鎖 Tiprow',
    'ja': 'この端末で Tiprow を解除する際に使用',
  },
  'pin.confirm.title': {
    'en': 'Confirm PIN',
    'zh-TW': '確認 PIN',
    'ja': 'PIN を確認',
  },
  'pin.confirm.subtitle': {
    'en': 'Re-enter the same 6 digits',
    'zh-TW': '再次輸入相同的 6 位數字',
    'ja': '同じ 6 桁をもう一度入力',
  },
  'pin.verify.title': {
    'en': 'Enter PIN',
    'zh-TW': '輸入 PIN',
    'ja': 'PIN を入力',
  },
  'pin.verify.subtitle': {
    'en': 'Unlock to continue',
    'zh-TW': '解鎖以繼續',
    'ja': '解除して続行',
  },
  'pin.backup.title': {
    'en': 'Backup password',
    'zh-TW': '備用密碼',
    'ja': 'バックアップパスワード',
  },
  'pin.backup.subtitle': {
    'en': 'Unlock using your backup password',
    'zh-TW': '使用備用密碼解鎖',
    'ja': 'バックアップパスワードで解除',
  },
  'pin.error.mismatch': {
    'en': 'PIN does not match. Try again.',
    'zh-TW': 'PIN 不相符，請再試一次。',
    'ja': 'PIN が一致しません。もう一度お試しください。',
  },
  'pin.error.incorrect': {
    'en': 'Incorrect PIN',
    'zh-TW': 'PIN 錯誤',
    'ja': 'PIN が違います',
  },
  'pin.error.incorrect_backup': {
    'en': 'Incorrect backup password',
    'zh-TW': '備用密碼錯誤',
    'ja': 'バックアップパスワードが違います',
  },
  'pin.saved': {
    'en': 'PIN saved',
    'zh-TW': 'PIN 已儲存',
    'ja': 'PIN を保存しました',
  },
  'pin.biometric.use': {
    'en': 'Use biometrics',
    'zh-TW': '使用生物辨識',
    'ja': '生体認証を使用',
  },
  'pin.biometric.enable': {
    'en': 'Enable biometrics',
    'zh-TW': '啟用生物辨識',
    'ja': '生体認証を有効化',
  },
  'pin.biometric.reason': {
    'en': 'Unlock Tiprow with biometrics',
    'zh-TW': '使用生物辨識解鎖 Tiprow',
    'ja': '生体認証で Tiprow を解除',
  },
  'pin.forgot': {
    'en': 'Forgot PIN?',
    'zh-TW': '忘記 PIN？',
    'ja': 'PIN を忘れましたか？',
  },
  'pin.back_to_pin': {
    'en': 'Back to PIN',
    'zh-TW': '返回 PIN',
    'ja': 'PIN に戻る',
  },
  'pin.skip': {
    'en': 'Skip — no lock screen',
    'zh-TW': '略過——不使用鎖定畫面',
    'ja': 'スキップ — ロック画面なし',
  },

  // ─── Splash ───────────────────────────────────────────────────────────
  'splash.tagline': {
    'en': 'a developer terminal for humans',
    'zh-TW': '為開發者打造的終端機',
    'ja': '開発者のためのターミナル',
  },
  'splash.status.booting': {
    'en': 'booting services',
    'zh-TW': '啟動服務中',
    'ja': 'サービスを起動中',
  },
  'splash.status.loading_identity': {
    'en': 'loading identity',
    'zh-TW': '載入身分中',
    'ja': 'ID を読み込み中',
  },
  'splash.status.ready': {
    'en': 'ready',
    'zh-TW': '就緒',
    'ja': '準備完了',
  },

  // ─── Terminal / session chrome ────────────────────────────────────────
  'terminal.no_connection': {
    'en': 'No connection',
    'zh-TW': '無連線',
    'ja': '接続なし',
  },
  'terminal.requires_ssh': {
    'en': 'Requires SSH connection',
    'zh-TW': '需要 SSH 連線',
    'ja': 'SSH 接続が必要です',
  },
  'terminal.screenshot_saved': {
    'en': 'Screenshot saved',
    'zh-TW': '螢幕截圖已儲存',
    'ja': 'スクリーンショットを保存しました',
  },
  'terminal.clear_scrollback': {
    'en': 'Scrollback cleared',
    'zh-TW': '滾動緩衝區已清除',
    'ja': 'スクロールバッファをクリアしました',
  },

  // ─── Git panel (floating in-terminal panel) ───────────────────────────
  'git.account': {
    'en': 'ACCOUNT',
    'zh-TW': '帳號',
    'ja': 'アカウント',
  },
  'git.no_token_hint': {
    'en': 'Add a token on the Git tab first.',
    'zh-TW': '請先在 Git 分頁新增 Token。',
    'ja': 'Gitタブでトークンを追加してください。',
  },
  'git.account_hint': {
    'en': 'Use this account for the next git command.',
    'zh-TW': '此帳號將用於下一個 Git 指令。',
    'ja': '次のgitコマンドにこのアカウントを使用します。',
  },
  'git.actions': {
    'en': 'ACTIONS',
    'zh-TW': '動作',
    'ja': 'アクション',
  },
  'git.action.clone': {
    'en': 'Clone a repo…',
    'zh-TW': 'Clone 儲存庫…',
    'ja': 'リポジトリをClone…',
  },
  'git.action.pull': {
    'en': 'Pull',
    'zh-TW': 'Pull',
    'ja': 'Pull',
  },
  'git.action.push': {
    'en': 'Push',
    'zh-TW': 'Push',
    'ja': 'Push',
  },
  'git.action.status': {
    'en': 'Status',
    'zh-TW': '狀態',
    'ja': 'ステータス',
  },
  'git.action.log': {
    'en': 'Log (last 20)',
    'zh-TW': '日誌（最新 20 筆）',
    'ja': 'ログ（最新20件）',
  },
  'git.action.commit': {
    'en': 'Commit…',
    'zh-TW': 'Commit…',
    'ja': 'Commit…',
  },
  'git.action.diff': {
    'en': 'Diff',
    'zh-TW': '差異',
    'ja': 'Diff',
  },
  'git.action.branches': {
    'en': 'Branches',
    'zh-TW': '分支',
    'ja': 'ブランチ',
  },
  'git.token_note': {
    'en': 'Token injected just-in-time.\nNothing is written on the remote.',
    'zh-TW': 'Token 即時注入。\n不會寫入遠端。',
    'ja': 'トークンはジャストインタイムで注入。\nリモートには書き込みません。',
  },

  // ─── Git account dialog ───────────────────────────────────────────────
  'git.dialog.add_title': {
    'en': 'Add Git account',
    'zh-TW': '新增 Git 帳號',
    'ja': 'Gitアカウントを追加',
  },
  'git.dialog.edit_title': {
    'en': 'Edit Git account',
    'zh-TW': '編輯 Git 帳號',
    'ja': 'Gitアカウントを編集',
  },
  'git.dialog.subtitle': {
    'en': 'Tokens stay local. Tiprow pipes them through SSH when you run git.',
    'zh-TW': 'Token 儲存於本機。執行 git 時，Tiprow 透過 SSH 傳遞。',
    'ja': 'トークンはローカルに保存。git実行時、TiprowがSSH経由で送信します。',
  },
  'git.dialog.add_account': {
    'en': 'Add account',
    'zh-TW': '新增帳號',
    'ja': 'アカウントを追加',
  },
  'git.dialog.provider': {
    'en': 'PROVIDER',
    'zh-TW': '提供者',
    'ja': 'プロバイダー',
  },
  'git.dialog.identity': {
    'en': 'IDENTITY',
    'zh-TW': '身分',
    'ja': 'アイデンティティ',
  },
  'git.dialog.token': {
    'en': 'TOKEN',
    'zh-TW': 'TOKEN',
    'ja': 'トークン',
  },
  'git.dialog.host': {
    'en': 'Host',
    'zh-TW': '主機',
    'ja': 'ホスト',
  },
  'git.dialog.username': {
    'en': 'Username',
    'zh-TW': '使用者名稱',
    'ja': 'ユーザー名',
  },
  'git.dialog.label_optional': {
    'en': 'Label (optional)',
    'zh-TW': '標籤（選填）',
    'ja': 'ラベル（任意）',
  },
  'git.dialog.access_token': {
    'en': 'Access token',
    'zh-TW': '存取 Token',
    'ja': 'アクセストークン',
  },
  'git.dialog.validate': {
    'en': 'Validate',
    'zh-TW': '驗證',
    'ja': '検証',
  },
  'git.dialog.hide': {
    'en': 'Hide',
    'zh-TW': '隱藏',
    'ja': '非表示',
  },
  'git.dialog.show': {
    'en': 'Show',
    'zh-TW': '顯示',
    'ja': '表示',
  },
  'git.dialog.paste': {
    'en': 'Paste from clipboard',
    'zh-TW': '從剪貼簿貼上',
    'ja': 'クリップボードから貼り付け',
  },

  // ─── AI panel (home screen right panel) ──────────────────────────────
  'ai.no_models': {
    'en': 'No models available',
    'zh-TW': '沒有可用的模型',
    'ja': '使用可能なモデルがありません',
  },
  'ai.font_size': {
    'en': 'Font size',
    'zh-TW': '字型大小',
    'ja': 'フォントサイズ',
  },

  // ─── AI settings page ─────────────────────────────────────────────────
  'ai.settings.title': {
    'en': 'AI provider',
    'zh-TW': 'AI 服務商',
    'ja': 'AI プロバイダー',
  },
  'ai.settings.subtitle': {
    'en': "Choose which AI provider powers Tiprow's inline AI. Keys are stored in your OS keychain.",
    'zh-TW': '選擇 Tiprow AI 功能使用的服務商，API 金鑰儲存在作業系統金鑰圈中。',
    'ja': 'TiprowのインラインAIに使用するプロバイダーを選択してください。キーはOSキーチェーンに保存されます。',
  },
  'ai.section.provider': {
    'en': 'Provider',
    'zh-TW': '服務商',
    'ja': 'プロバイダー',
  },
  'ai.engine.label': {
    'en': 'AI engine',
    'zh-TW': 'AI 引擎',
    'ja': 'AIエンジン',
  },
  'ai.engine.description': {
    'en': 'Choose which AI provider to use.',
    'zh-TW': '選擇 AI 服務商。',
    'ja': '使用するAIプロバイダーを選択します。',
  },
  'ai.section.credentials': {
    'en': 'Credentials',
    'zh-TW': '憑證',
    'ja': '認証情報',
  },
  'ai.auth.label': {
    'en': 'Authentication',
    'zh-TW': '驗證方式',
    'ja': '認証方法',
  },
  'ai.auth.description': {
    'en': 'Choose how you want to authenticate with the provider.',
    'zh-TW': '選擇與服務商的驗證方式。',
    'ja': 'プロバイダーとの認証方法を選択してください。',
  },
  'ai.api_key.label': {
    'en': 'API key',
    'zh-TW': 'API 金鑰',
    'ja': 'APIキー',
  },
  'ai.api_key.description': {
    'en': 'Saved to your OS keychain — never written to disk in plaintext.',
    'zh-TW': '已儲存至作業系統金鑰圈，不會以明文寫入磁碟。',
    'ja': 'OSキーチェーンに保存。平文でディスクに書き込まれることはありません。',
  },
  'ai.setup_token.label': {
    'en': 'Setup token',
    'zh-TW': '設定 Token',
    'ja': 'セットアップトークン',
  },
  'ai.setup_token.description': {
    'en': 'Run `claude setup-token` and paste the result here.',
    'zh-TW': '執行 `claude setup-token` 並將結果貼於此。',
    'ja': '`claude setup-token` を実行して結果をここに貼り付けてください。',
  },
  'ai.proxy_url.label': {
    'en': 'Claude proxy URL',
    'zh-TW': 'Claude Proxy 網址',
    'ja': 'ClaudeプロキシURL',
  },
  'ai.proxy_url.description': {
    'en': 'Setup tokens require a local proxy (claude-max-api-proxy).',
    'zh-TW': '設定 Token 需要本機 Proxy（claude-max-api-proxy）。',
    'ja': 'セットアップトークンにはローカルプロキシ（claude-max-api-proxy）が必要です。',
  },
  'ai.install_proxy.button': {
    'en': 'Install proxy',
    'zh-TW': '安裝 Proxy',
    'ja': 'プロキシをインストール',
  },
  'ai.install_proxy.error': {
    'en': 'Install failed',
    'zh-TW': '安裝失敗',
    'ja': 'インストール失敗',
  },
  'ai.start_proxy.button': {
    'en': 'Start proxy',
    'zh-TW': '啟動 Proxy',
    'ja': 'プロキシを起動',
  },
  'ai.start_proxy.toast': {
    'en': 'Proxy starting',
    'zh-TW': 'Proxy 啟動中',
    'ja': 'プロキシ起動中',
  },
  'ai.start_proxy.error': {
    'en': 'Start failed',
    'zh-TW': '啟動失敗',
    'ja': '起動失敗',
  },
  'ai.ollama.endpoint.helper': {
    'en': 'Local mode needs no API key. For Ollama Cloud, add one below.',
    'zh-TW': '本機模式不需要 API 金鑰。Ollama Cloud 請在下方填入。',
    'ja': 'ローカルモードはAPIキー不要。Ollama Cloudの場合は下に追加してください。',
  },
  'ai.ollama.cloud_key.hint': {
    'en': 'Leave empty for local mode',
    'zh-TW': '本機模式請留空',
    'ja': 'ローカルモードの場合は空欄',
  },
  'ai.section.model': {
    'en': 'Model',
    'zh-TW': '模型',
    'ja': 'モデル',
  },
  'ai.model.label': {
    'en': 'Model',
    'zh-TW': '模型',
    'ja': 'モデル',
  },
  'ai.model.none': {
    'en': 'No models available',
    'zh-TW': '找不到可用模型',
    'ja': '利用可能なモデルがありません',
  },
  'ai.status.ready': {
    'en': 'AI READY',
    'zh-TW': 'AI 已就緒',
    'ja': 'AI 準備完了',
  },
  'ai.status.not_configured': {
    'en': 'NOT CONFIGURED',
    'zh-TW': '尚未設定',
    'ja': '未設定',
  },
  'ai.section.permissions': {
    'en': 'Agent permissions',
    'zh-TW': '助理權限',
    'ja': 'エージェント権限',
  },
  'ai.perm.run_commands': {
    'en': 'Run commands',
    'zh-TW': '執行指令',
    'ja': 'コマンドを実行',
  },
  'ai.perm.run_commands.desc': {
    'en': 'Allow the agent to execute shell commands in your terminal.',
    'zh-TW': '允許 AI 助理在你的終端機執行 Shell 指令。',
    'ja': 'エージェントがターミナルでシェルコマンドを実行することを許可します。',
  },
  'ai.perm.read_files': {
    'en': 'Read files',
    'zh-TW': '讀取檔案',
    'ja': 'ファイルを読む',
  },
  'ai.perm.read_files.desc': {
    'en': 'Allow the agent to read file contents from the current session.',
    'zh-TW': '允許 AI 助理讀取目前連線的檔案內容。',
    'ja': '現在のセッションのファイル内容の読み取りを許可します。',
  },
  'ai.perm.modify_files': {
    'en': 'Modify files',
    'zh-TW': '修改檔案',
    'ja': 'ファイルを変更',
  },
  'ai.perm.modify_files.desc': {
    'en': 'Allow the agent to write changes back to disk.',
    'zh-TW': '允許 AI 助理將變更寫入磁碟。',
    'ja': 'エージェントがディスクに変更を書き込むことを許可します。',
  },
  'ai.perm.require_confirm': {
    'en': 'Require confirmation',
    'zh-TW': '需要確認',
    'ja': '確認を要求',
  },
  'ai.perm.require_confirm.desc': {
    'en': 'Prompt before destructive or high-risk actions (rm, force push, sudo).',
    'zh-TW': '執行高風險操作（rm、force push、sudo）前先詢問確認。',
    'ja': '破壊的または高リスクな操作（rm、force push、sudo）の前に確認を促します。',
  },

  // ─── Git page ──────────────────────────────────────────────────────────
  'git.page.subtitle': {
    'en': 'Tokens stay local. Tiprow pipes them through SSH when you run git. Nothing is stored on the remote.',
    'zh-TW': 'Token 儲存於本機。執行 git 時，Tiprow 透過 SSH 傳遞，遠端不會保留任何憑證。',
    'ja': 'トークンはローカルに保存。git実行時、TiprowがSSH経由で送信します。リモートには保存されません。',
  },
  'git.section.accounts': {
    'en': 'Accounts',
    'zh-TW': '帳號',
    'ja': 'アカウント',
  },
  'git.empty.line1': {
    'en': 'No accounts yet — add a personal access token to begin.',
    'zh-TW': '尚無帳號 — 新增 Personal Access Token 即可開始。',
    'ja': 'アカウントなし — パーソナルアクセストークンを追加して開始してください。',
  },
  'git.empty.line2': {
    'en': 'Tiprow will never write it to a remote machine.',
    'zh-TW': 'Token 只會留在本機，Tiprow 不會寫入任何遠端機器。',
    'ja': 'Tiprowはリモートマシンに書き込みません。',
  },
  'git.account.unnamed': {
    'en': '(unnamed)',
    'zh-TW': '（未命名）',
    'ja': '（未命名）',
  },
  'git.action.test': {
    'en': 'Test',
    'zh-TW': '測試',
    'ja': 'テスト',
  },
  'git.action.refresh': {
    'en': 'Refresh',
    'zh-TW': '重新整理',
    'ja': '更新',
  },
  'git.action.edit': {
    'en': 'Edit',
    'zh-TW': '編輯',
    'ja': '編集',
  },
  'git.action.remove': {
    'en': 'Remove',
    'zh-TW': '移除',
    'ja': '削除',
  },
  'git.toast.removed': {
    'en': 'Removed',
    'zh-TW': '已移除',
    'ja': '削除しました',
  },
  'git.toast.token_ok': {
    'en': 'Token valid',
    'zh-TW': 'Token 有效',
    'ja': 'トークン有効',
  },
  'git.toast.token_status': {
    'en': 'Token status',
    'zh-TW': 'Token 狀態',
    'ja': 'トークン状態',
  },
  'git.status.valid': {
    'en': 'valid',
    'zh-TW': '有效',
    'ja': '有効',
  },
  'git.status.expired': {
    'en': 'EXPIRED',
    'zh-TW': '已過期',
    'ja': '期限切れ',
  },
  'git.status.rejected': {
    'en': 'REJECTED',
    'zh-TW': '已拒絕',
    'ja': '拒否',
  },
  'git.status.network_error': {
    'en': 'network error',
    'zh-TW': '網路錯誤',
    'ja': 'ネットワークエラー',
  },
  'git.status.untested': {
    'en': 'untested',
    'zh-TW': '未驗證',
    'ja': '未検証',
  },
  'git.time.seconds': {
    'en': '{n}s ago',
    'zh-TW': '{n} 秒前',
    'ja': '{n}秒前',
  },
  'git.time.minutes': {
    'en': '{n}m ago',
    'zh-TW': '{n} 分鐘前',
    'ja': '{n}分前',
  },
  'git.time.hours': {
    'en': '{n}h ago',
    'zh-TW': '{n} 小時前',
    'ja': '{n}時間前',
  },
  'git.time.days': {
    'en': '{n}d ago',
    'zh-TW': '{n} 天前',
    'ja': '{n}日前',
  },
  'git.error.username_required': {
    'en': 'Username required',
    'zh-TW': '請填入使用者名稱',
    'ja': 'ユーザー名が必要です',
  },
  'git.error.host_required': {
    'en': 'Host required for custom providers',
    'zh-TW': '自訂服務商需要填入主機名稱',
    'ja': 'カスタムプロバイダーにはホストが必要です',
  },

  // ─── App settings page ────────────────────────────────────────────────
  'app.settings.title': {
    'en': 'App settings',
    'zh-TW': '應用程式設定',
    'ja': 'アプリ設定',
  },
  'app.settings.subtitle': {
    'en': 'Language, security, and update preferences.',
    'zh-TW': '語言、安全性及更新偏好設定。',
    'ja': '言語、セキュリティ、アップデートの設定。',
  },
  'settings.section.security': {
    'en': 'Security',
    'zh-TW': '安全性',
    'ja': 'セキュリティ',
  },
  'settings.pin.label': {
    'en': 'PIN lock',
    'zh-TW': 'PIN 鎖定',
    'ja': 'PINロック',
  },
  'settings.pin.description': {
    'en': 'Require a 6-digit PIN every time Tiprow launches.',
    'zh-TW': '每次啟動 Tiprow 時都要求輸入 6 位數 PIN 碼。',
    'ja': 'Tiprow起動時に6桁のPINを要求します。',
  },
  'settings.pin.verify_title': {
    'en': 'Verify PIN',
    'zh-TW': '驗證 PIN 碼',
    'ja': 'PIN確認',
  },
  'settings.pin.verify_prompt': {
    'en': 'Enter your current PIN to disable lock',
    'zh-TW': '輸入目前的 PIN 碼以關閉鎖定',
    'ja': 'ロックを無効にするため現在のPINを入力してください',
  },
  'settings.pin.disable': {
    'en': 'Disable',
    'zh-TW': '關閉',
    'ja': '無効にする',
  },
  'settings.winhello.label': {
    'en': 'Windows Hello',
    'zh-TW': 'Windows Hello',
    'ja': 'Windows Hello',
  },
  'settings.winhello.label.mac': {
    'en': 'Touch ID',
    'zh-TW': 'Touch ID',
    'ja': 'Touch ID',
  },
  'settings.winhello.description': {
    'en': 'Unlock with fingerprint, face, or PIN via Windows Hello.',
    'zh-TW': '使用 Windows Hello 指紋、臉部或 PIN 解鎖。',
    'ja': 'Windows Helloで指紋、顔認証、またはPINでロック解除します。',
  },
  'settings.winhello.description.mac': {
    'en': 'Unlock with Touch ID fingerprint.',
    'zh-TW': '使用 Touch ID 指紋解鎖。',
    'ja': 'Touch IDの指紋でロック解除します。',
  },
  'settings.winhello.not_configured': {
    'en': 'Please configure Windows Hello in system settings first.',
    'zh-TW': '請先在系統設定中設定 Windows Hello。',
    'ja': 'まずシステム設定でWindows Helloを設定してください。',
  },
  'settings.winhello.not_configured.mac': {
    'en': 'Please configure Touch ID in System Settings first.',
    'zh-TW': '請先在系統設定中設定 Touch ID。',
    'ja': 'まずシステム設定でTouch IDを設定してください。',
  },
  'settings.sftp.path.label': {
    'en': 'Local download path',
    'zh-TW': '本機下載路徑',
    'ja': 'ローカルダウンロードパス',
  },
  'settings.sftp.path.description': {
    'en': 'Where SFTP downloads are saved on this machine.',
    'zh-TW': '此機器上 SFTP 下載的儲存位置。',
    'ja': 'このマシンにSFTPダウンロードを保存する場所。',
  },
  'settings.sftp.browse': {
    'en': 'Browse',
    'zh-TW': '瀏覽',
    'ja': '参照',
  },
  'settings.sftp.pick_folder': {
    'en': 'Pick SFTP download folder',
    'zh-TW': '選擇 SFTP 下載資料夾',
    'ja': 'SFTPダウンロードフォルダーを選択',
  },
  'settings.db.label': {
    'en': 'SQLite database',
    'zh-TW': 'SQLite 資料庫',
    'ja': 'SQLiteデータベース',
  },
  'settings.db.description': {
    'en': 'The database file that stores all connections, keys, and settings.',
    'zh-TW': '本機儲存所有連線、金鑰、設定的資料庫檔案。',
    'ja': 'すべての接続、キー、設定を保存するデータベースファイル。',
  },
  'settings.db.loading': {
    'en': 'Loading…',
    'zh-TW': '載入中…',
    'ja': '読み込み中…',
  },
  'settings.db.copy_path': {
    'en': 'Copy path',
    'zh-TW': '複製路徑',
    'ja': 'パスをコピー',
  },
  'settings.db.open_folder': {
    'en': 'Open folder',
    'zh-TW': '開啟資料夾',
    'ja': 'フォルダーを開く',
  },
  'settings.section.updates': {
    'en': 'Updates',
    'zh-TW': '更新',
    'ja': 'アップデート',
  },
  'settings.updates.label': {
    'en': 'Check for updates',
    'zh-TW': '檢查更新',
    'ja': 'アップデートを確認',
  },
  'settings.updates.description': {
    'en': 'Pulls release metadata from the Tiprow update server.',
    'zh-TW': '從 Tiprow 更新伺服器取得版本資訊。',
    'ja': 'TiprowアップデートサーバーからリリースメタデータをCHECKします。',
  },
  'settings.updates.up_to_date': {
    'en': 'Up to date',
    'zh-TW': '已是最新版本',
    'ja': '最新版です',
  },
  'settings.updates.check_now': {
    'en': 'Check now',
    'zh-TW': '立即檢查',
    'ja': '今すぐ確認',
  },
  'settings.updates.latest': {
    'en': "You're on the latest version",
    'zh-TW': '已是最新版本',
    'ja': '最新バージョンを使用中です',
  },
  'settings.updates.check_failed': {
    'en': 'Update check failed',
    'zh-TW': '檢查更新失敗',
    'ja': 'アップデート確認に失敗しました',
  },
  'settings.theme.label': {
    'en': 'Theme mode',
    'zh-TW': '主題模式',
    'ja': 'テーマモード',
  },
  'settings.theme.description': {
    'en': 'Switch between light and dark mode.',
    'zh-TW': '切換深淺模式。',
    'ja': 'ライト/ダークモードを切り替えます。',
  },
  'settings.language.description': {
    'en': 'Switch the interface language.',
    'zh-TW': '切換 Tiprow 介面語言。',
    'ja': 'Tiprowのインターフェース言語を切り替えます。',
  },

  // ─── Add/Edit connection dialog ───────────────────────────────────────
  'conn.dialog.add_title': {
    'en': 'Add connection',
    'zh-TW': '新增連線',
    'ja': '接続を追加',
  },
  'conn.dialog.edit_title': {
    'en': 'Edit connection',
    'zh-TW': '編輯連線',
    'ja': '接続を編集',
  },
  'conn.dialog.subtitle': {
    'en': 'Credentials are encrypted and stay on this device.',
    'zh-TW': '憑證經過加密並儲存於本機。',
    'ja': '認証情報は暗号化されてこのデバイスに保存されます。',
  },
  'conn.dialog.section.type': {
    'en': 'Type',
    'zh-TW': '類型',
    'ja': 'タイプ',
  },
  'conn.dialog.section.connection': {
    'en': 'Connection',
    'zh-TW': '連線',
    'ja': '接続',
  },
  'conn.dialog.section.auth': {
    'en': 'Auth',
    'zh-TW': '驗證',
    'ja': '認証',
  },
  'conn.dialog.section.credentials': {
    'en': 'Credentials',
    'zh-TW': '憑證',
    'ja': '認証情報',
  },
  'conn.dialog.section.tunnel': {
    'en': 'Tunnel',
    'zh-TW': '通道',
    'ja': 'トンネル',
  },
  'conn.dialog.name.label': {
    'en': 'Name',
    'zh-TW': '名稱',
    'ja': '名前',
  },
  'conn.dialog.name.hint': {
    'en': 'My server',
    'zh-TW': '我的伺服器',
    'ja': 'マイサーバー',
  },
  'conn.dialog.group.label': {
    'en': 'Group (optional)',
    'zh-TW': '群組（選填）',
    'ja': 'グループ（任意）',
  },
  'conn.dialog.group.none': {
    'en': 'No group',
    'zh-TW': '無群組',
    'ja': 'グループなし',
  },
  'conn.dialog.auth.password': {
    'en': 'Password',
    'zh-TW': '密碼',
    'ja': 'パスワード',
  },
  'conn.dialog.auth.ssh_key': {
    'en': 'SSH Key',
    'zh-TW': 'SSH 金鑰',
    'ja': 'SSHキー',
  },
  'conn.dialog.no_ssh_keys': {
    'en': 'No SSH keys — go to SSH Keys to import or generate one.',
    'zh-TW': '尚無 SSH 金鑰 — 請前往金鑰頁面匯入或產生。',
    'ja': 'SSHキーがありません — SSH Keysページでインポートまたは生成してください。',
  },
  'conn.dialog.no_ssh_connections': {
    'en': 'No SSH connections — add an SSH connection first.',
    'zh-TW': '尚無 SSH 連線 — 請先新增 SSH 連線。',
    'ja': 'SSH接続がありません — まずSSH接続を追加してください。',
  },
  'conn.dialog.ssh_connection': {
    'en': 'SSH connection',
    'zh-TW': 'SSH 連線',
    'ja': 'SSH接続',
  },
  'conn.dialog.select_ssh': {
    'en': 'Select SSH connection',
    'zh-TW': '選擇 SSH 連線',
    'ja': 'SSH接続を選択',
  },
  'conn.dialog.database.label': {
    'en': 'Database (optional)',
    'zh-TW': '資料庫（選填）',
    'ja': 'データベース（任意）',
  },

  // ─── SSH key dialog ───────────────────────────────────────────────────
  'sshkey.dialog.edit_title': {
    'en': 'Edit SSH key',
    'zh-TW': '編輯 SSH 金鑰',
    'ja': 'SSHキーを編集',
  },
  'sshkey.dialog.edit_subtitle': {
    'en': 'Update name or passphrase.',
    'zh-TW': '更新名稱或通行密碼。',
    'ja': '名前またはパスフレーズを更新します。',
  },
  'sshkey.dialog.import_title': {
    'en': 'Import SSH key',
    'zh-TW': '匯入 SSH 金鑰',
    'ja': 'SSHキーをインポート',
  },
  'sshkey.dialog.import_subtitle': {
    'en': 'Paste a PEM private key or pick a file.',
    'zh-TW': '貼上 PEM 私鑰或選取檔案。',
    'ja': 'PEMプライベートキーを貼り付けるかファイルを選択します。',
  },
  'sshkey.dialog.gen_title': {
    'en': 'Generate SSH key',
    'zh-TW': '產生 SSH 金鑰',
    'ja': 'SSHキーを生成',
  },
  'sshkey.dialog.gen_subtitle': {
    'en': 'A new key pair is created with ssh-keygen.',
    'zh-TW': '使用 ssh-keygen 產生新的金鑰對。',
    'ja': 'ssh-keygenで新しいキーペアを作成します。',
  },
  'sshkey.dialog.import_button': {
    'en': 'Import',
    'zh-TW': '匯入',
    'ja': 'インポート',
  },
  'sshkey.dialog.generate_button': {
    'en': 'Generate',
    'zh-TW': '產生',
    'ja': '生成',
  },
  'sshkey.dialog.section.mode': {
    'en': 'Mode',
    'zh-TW': '模式',
    'ja': 'モード',
  },
  'sshkey.dialog.section.identity': {
    'en': 'Identity',
    'zh-TW': '身分',
    'ja': 'アイデンティティ',
  },
  'sshkey.dialog.key_name': {
    'en': 'Key name',
    'zh-TW': '金鑰名稱',
    'ja': 'キー名',
  },
  'sshkey.dialog.section.public_key': {
    'en': 'Public key',
    'zh-TW': '公鑰',
    'ja': '公開鍵',
  },
  'sshkey.dialog.section.key_material': {
    'en': 'Key material',
    'zh-TW': '金鑰內容',
    'ja': 'キーマテリアル',
  },
  'sshkey.dialog.section.algorithm': {
    'en': 'Algorithm',
    'zh-TW': '演算法',
    'ja': 'アルゴリズム',
  },
  'sshkey.export': {
    'en': 'Export',
    'zh-TW': '匯出',
    'ja': 'エクスポート',
  },

  // ─── Terminal / back button ───────────────────────────────────────────
  'terminal.back': {
    'en': 'Back',
    'zh-TW': '返回',
    'ja': '戻る',
  },
};
