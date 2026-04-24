import 'dart:convert';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import 'db_service.dart';

/// AI Provider 類型
enum AIProvider {
  anthropic,   // Anthropic Claude
  openai,      // OpenAI GPT
  gemini,      // Google Gemini
  ollama,      // Ollama 本地模型
}

/// 認證方式
enum AuthMethod {
  apiKey,      // 直接輸入 API Key
  setupToken,  // Setup Token (例如 Claude Code 的 OAuth token)
}

/// API Key 管理服務
class ApiKeyService {
  static final ApiKeyService _instance = ApiKeyService._internal();
  factory ApiKeyService() => _instance;
  ApiKeyService._internal();

  static const String _providerKey = 'ai_provider';
  static const String _authMethodKey = 'ai_auth_method';
  static const String _anthropicKeyKey = 'anthropic_api_key';
  static const String _anthropicSetupTokenKey = 'anthropic_setup_token';
  static const String _openaiKeyKey = 'openai_api_key';
  static const String _openaiSetupTokenKey = 'openai_setup_token';
  static const String _geminiKeyKey = 'gemini_api_key';
  static const String _geminiSetupTokenKey = 'gemini_setup_token';
  static const String _ollamaUrlKey = 'ollama_url';
  static const String _ollamaApiKeyKey = 'ollama_api_key';
  static const String _modelKey = 'ai_model_name';

  AIProvider _currentProvider = AIProvider.anthropic;
  AuthMethod _authMethod = AuthMethod.apiKey;

  // API Keys
  String? _anthropicApiKey;
  String? _openaiApiKey;
  String? _geminiApiKey;

  // Setup Tokens
  String? _anthropicSetupToken;
  String? _openaiSetupToken;
  String? _geminiSetupToken;

  // Anthropic Base URL（用於 OpenClaw 等 proxy）
  String _anthropicBaseUrl = '';

  // Ollama
  String _ollamaUrl = 'http://localhost:11434';
  String? _ollamaApiKey;

  String _modelName = 'claude-sonnet-4-20250514';

  // Getters
  AIProvider get currentProvider => _currentProvider;
  AuthMethod get authMethod => _authMethod;
  String? get anthropicApiKey => _anthropicApiKey;
  String? get openaiApiKey => _openaiApiKey;
  String? get geminiApiKey => _geminiApiKey;
  String? get anthropicSetupToken => _anthropicSetupToken;
  String? get openaiSetupToken => _openaiSetupToken;
  String? get geminiSetupToken => _geminiSetupToken;
  String get anthropicBaseUrl => _anthropicBaseUrl;
  String get ollamaUrl => _ollamaUrl;
  String? get ollamaApiKey => _ollamaApiKey;
  bool get isOllamaCloud => _ollamaApiKey != null && _ollamaApiKey!.isNotEmpty;
  String get modelName => _modelName;

  /// 是否已設定認證
  bool get hasApiKey {
    switch (_currentProvider) {
      case AIProvider.anthropic:
        return _authMethod == AuthMethod.setupToken
            ? (_anthropicSetupToken?.isNotEmpty ?? false)
            : (_anthropicApiKey?.isNotEmpty ?? false);
      case AIProvider.openai:
        return _authMethod == AuthMethod.setupToken
            ? (_openaiSetupToken?.isNotEmpty ?? false)
            : (_openaiApiKey?.isNotEmpty ?? false);
      case AIProvider.gemini:
        return _authMethod == AuthMethod.setupToken
            ? (_geminiSetupToken?.isNotEmpty ?? false)
            : (_geminiApiKey?.isNotEmpty ?? false);
      case AIProvider.ollama:
        return true; // Ollama 本地不需要 key，遠端則用 URL 帶 key
    }
  }

  /// 取得當前有效的認證金鑰
  String? get activeApiKey {
    String? key;
    switch (_currentProvider) {
      case AIProvider.anthropic:
        key = _authMethod == AuthMethod.setupToken ? _anthropicSetupToken : _anthropicApiKey;
        break;
      case AIProvider.openai:
        key = _authMethod == AuthMethod.setupToken ? _openaiSetupToken : _openaiApiKey;
        break;
      case AIProvider.gemini:
        key = _authMethod == AuthMethod.setupToken ? _geminiSetupToken : _geminiApiKey;
        break;
      case AIProvider.ollama:
        return null;
    }
    // 清除換行和空白字元（避免 HTTP header 錯誤）
    return key?.replaceAll(RegExp(r'[\r\n\t ]'), '');
  }

  /// 初始化
  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();

    final providerStr = prefs.getString(_providerKey);
    if (providerStr != null) {
      _currentProvider = AIProvider.values.firstWhere(
        (e) => e.name == providerStr,
        orElse: () => AIProvider.anthropic,
      );
    }

    final authMethodStr = prefs.getString(_authMethodKey);
    if (authMethodStr != null) {
      _authMethod = AuthMethod.values.firstWhere(
        (e) => e.name == authMethodStr,
        orElse: () => AuthMethod.apiKey,
      );
    }

    _anthropicApiKey = prefs.getString(_anthropicKeyKey);
    _openaiApiKey = prefs.getString(_openaiKeyKey);
    _geminiApiKey = prefs.getString(_geminiKeyKey);
    _anthropicSetupToken = prefs.getString(_anthropicSetupTokenKey);
    _openaiSetupToken = prefs.getString(_openaiSetupTokenKey);
    _geminiSetupToken = prefs.getString(_geminiSetupTokenKey);
    _anthropicBaseUrl = prefs.getString('anthropic_base_url') ?? '';
    _ollamaUrl = prefs.getString(_ollamaUrlKey) ?? 'http://localhost:11434';
    _ollamaApiKey = prefs.getString(_ollamaApiKeyKey);
    String? modelFromPrefs = prefs.getString(_modelKey);
    // SharedPreferences 沒有時從 DB 補讀
    if (modelFromPrefs == null || providerStr == null) {
      try {
        final dbProvider = await DbService().getSetting('ai_provider');
        final dbModel = await DbService().getSetting('ai_model');
        if (providerStr == null && dbProvider != null) {
          _currentProvider = AIProvider.values.firstWhere(
            (e) => e.name == dbProvider,
            orElse: () => AIProvider.anthropic,
          );
        }
        modelFromPrefs ??= dbModel;
      } catch (_) {}
    }
    _modelName = modelFromPrefs ?? _getDefaultModel();

    // 從環境變數讀取
    _anthropicApiKey ??= Platform.environment['ANTHROPIC_API_KEY'];
    _openaiApiKey ??= Platform.environment['OPENAI_API_KEY'];
    _geminiApiKey ??= Platform.environment['GEMINI_API_KEY'] ??
        Platform.environment['GOOGLE_API_KEY'];

    print('[ApiKeyService] Initialized: provider=${_currentProvider.name}, '
        'auth=${_authMethod.name}, hasKey=$hasApiKey, model=$_modelName');
  }

  Future<void> setProvider(AIProvider provider) async {
    _currentProvider = provider;
    _modelName = _getDefaultModel();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_providerKey, provider.name);
    await prefs.setString(_modelKey, _modelName);
    try {
      await DbService().setSetting('ai_provider', provider.name);
      await DbService().setSetting('ai_model', _modelName);
    } catch (_) {}
  }

  Future<void> setAuthMethod(AuthMethod method) async {
    _authMethod = method;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_authMethodKey, method.name);
  }

  Future<void> setApiKey(AIProvider provider, String key) async {
    final prefs = await SharedPreferences.getInstance();
    switch (provider) {
      case AIProvider.anthropic:
        _anthropicApiKey = key;
        await prefs.setString(_anthropicKeyKey, key);
        break;
      case AIProvider.openai:
        _openaiApiKey = key;
        await prefs.setString(_openaiKeyKey, key);
        break;
      case AIProvider.gemini:
        _geminiApiKey = key;
        await prefs.setString(_geminiKeyKey, key);
        break;
      case AIProvider.ollama:
        break;
    }
  }

  Future<void> setSetupToken(AIProvider provider, String token) async {
    final prefs = await SharedPreferences.getInstance();
    switch (provider) {
      case AIProvider.anthropic:
        _anthropicSetupToken = token;
        await prefs.setString(_anthropicSetupTokenKey, token);
        break;
      case AIProvider.openai:
        _openaiSetupToken = token;
        await prefs.setString(_openaiSetupTokenKey, token);
        break;
      case AIProvider.gemini:
        _geminiSetupToken = token;
        await prefs.setString(_geminiSetupTokenKey, token);
        break;
      case AIProvider.ollama:
        break;
    }
  }

  Future<void> setAnthropicBaseUrl(String url) async {
    _anthropicBaseUrl = url;
    final prefs = await SharedPreferences.getInstance();
    if (url.isEmpty) { await prefs.remove('anthropic_base_url'); } else { await prefs.setString('anthropic_base_url', url); }
  }

  Future<void> setOllamaUrl(String url) async {
    _ollamaUrl = url;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ollamaUrlKey, url);
  }

  Future<void> setOllamaApiKey(String key) async {
    _ollamaApiKey = key.isEmpty ? null : key;
    final prefs = await SharedPreferences.getInstance();
    if (key.isEmpty) {
      await prefs.remove(_ollamaApiKeyKey);
    } else {
      await prefs.setString(_ollamaApiKeyKey, key);
    }
  }

  Future<void> setModelName(String model) async {
    _modelName = model;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_modelKey, model);
    try {
      await DbService().setSetting('ai_model', model);
    } catch (_) {}
  }

  String _getDefaultModel() {
    switch (_currentProvider) {
      case AIProvider.anthropic:
        return 'claude-sonnet-4-20250514';
      case AIProvider.openai:
        return 'gpt-4o';
      case AIProvider.gemini:
        return 'gemini-2.5-flash';
      case AIProvider.ollama:
        return 'llama3.2';
    }
  }

  List<String> getAvailableModels() {
    switch (_currentProvider) {
      case AIProvider.anthropic:
        return [
          'claude-sonnet-4-20250514',
          'claude-opus-4-20250514',
          'claude-haiku-4-20250514',
          'claude-3-5-sonnet-20241022',
          'claude-3-5-haiku-20241022',
        ];
      case AIProvider.openai:
        return [
          'gpt-4o',
          'gpt-4o-mini',
          'gpt-4-turbo',
          'o1',
          'o1-mini',
          'o3-mini',
        ];
      case AIProvider.gemini:
        return [
          'gemini-2.5-flash',
          'gemini-2.5-pro',
          'gemini-2.0-flash',
          'gemini-1.5-pro',
          'gemini-1.5-flash',
        ];
      case AIProvider.ollama:
        return [
          'llama3.2',
          'llama3.1',
          'mistral',
          'codellama',
          'deepseek-coder',
          'phi3',
          'qwen2',
        ];
    }
  }

  /// 從 Claude Code CLI 取得 setup token
  static Future<String?> getClaudeCodeSetupToken() async {
    try {
      final result = await Process.run(
        'claude',
        ['setup-token'],
        runInShell: true,
      ).timeout(const Duration(seconds: 10));

      if (result.exitCode == 0) {
        final token = (result.stdout as String).trim();
        if (token.isNotEmpty && token.startsWith('sk-ant-')) {
          return token;
        }
      }
    } catch (e) {
      print('[ApiKeyService] Error getting Claude Code setup token: $e');
    }
    return null;
  }

  /// 從 Ollama 取得模型列表（本地或 Cloud）
  Future<List<String>> getOllamaModels() async {
    try {
      // Cloud 模式：使用 https://ollama.com/api/tags
      // 本地模式：使用 http://localhost:11434/api/tags
      final baseUrl = isOllamaCloud ? 'https://ollama.com' : _ollamaUrl;
      final uri = Uri.parse('$baseUrl/api/tags');
      final client = HttpClient();
      final request = await client.getUrl(uri);
      // Cloud 模式需要 Bearer Token
      if (isOllamaCloud && _ollamaApiKey != null) {
        request.headers.set('Authorization', 'Bearer $_ollamaApiKey');
      }
      final response = await request.close().timeout(const Duration(seconds: 10));
      final body = await response.transform(utf8.decoder).join();
      final data = jsonDecode(body) as Map<String, dynamic>;
      final models = (data['models'] as List?)?.map((m) => m['name'] as String).toList();
      return models ?? [];
    } catch (e) {
      print('[ApiKeyService] Ollama models error: $e');
      // 如果 API 失敗，返回預設模型列表
      return getAvailableModels();
    }
  }

  static String providerDisplayName(AIProvider provider) {
    switch (provider) {
      case AIProvider.anthropic:
        return 'Anthropic (Claude)';
      case AIProvider.openai:
        return 'OpenAI (GPT)';
      case AIProvider.gemini:
        return 'Google (Gemini)';
      case AIProvider.ollama:
        return 'Ollama (本地)';
    }
  }

  static String authMethodDisplayName(AuthMethod method) {
    switch (method) {
      case AuthMethod.apiKey:
        return 'API Key';
      case AuthMethod.setupToken:
        return 'Setup Token';
    }
  }
}
