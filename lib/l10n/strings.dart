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
  'settings.appearance': {
    'en': 'Appearance',
    'zh-TW': '外觀',
    'ja': '外観',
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
};
