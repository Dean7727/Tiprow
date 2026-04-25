import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'api_key_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Typed errors — the AI dialog classifies raw HTTP / socket failures into
// these named exceptions so the UI can render bespoke human messages +
// the right CTA. See docs/AI_DIALOG_SPEC.md §5 for the taxonomy.
// ═══════════════════════════════════════════════════════════════════════════

/// Base class for every AI-related failure surfaced to the UI.
///
/// The UI is expected to switch on the concrete subtype; the `message`
/// field holds a short, debuggable reason (never user-facing text).
abstract class AiError implements Exception {
  final String provider;
  final String message;
  final int? statusCode;
  const AiError(this.provider, this.message, {this.statusCode});

  @override
  String toString() => '$runtimeType($provider, $statusCode): $message';
}

/// 401 / 403 — invalid key, expired token, disabled org.
class AiAuthError extends AiError {
  const AiAuthError(super.provider, super.message, {super.statusCode});
}

/// 429 — provider is rate-limiting us.
class AiRateLimitError extends AiError {
  const AiRateLimitError(super.provider, super.message, {super.statusCode});
}

/// 402 / "insufficient_quota" / "billing" — account is out of credits.
class AiQuotaError extends AiError {
  const AiQuotaError(super.provider, super.message, {super.statusCode});
}

/// DNS / socket / TLS — can't even reach the server.
class AiNetworkError extends AiError {
  const AiNetworkError(super.provider, super.message);
}

/// Request took longer than our hard timeout.
class AiTimeoutError extends AiError {
  const AiTimeoutError(super.provider, super.message);
}

/// Any 5xx.
class AiServerError extends AiError {
  const AiServerError(super.provider, super.message, {super.statusCode});
}

/// Catch-all (malformed JSON, parse failure, etc).
class AiUnknownError extends AiError {
  const AiUnknownError(super.provider, super.message, {super.statusCode});
}

/// User hit Stop mid-stream. Not actually an error; thrown so streaming
/// callers can distinguish "user aborted" from "network blew up".
class AiCancelledError extends AiError {
  const AiCancelledError(String provider) : super(provider, 'cancelled');
}

/// Classify a raw exception or (statusCode, body) into an AiError subtype.
AiError classifyAiError({
  required String provider,
  int? statusCode,
  String? body,
  Object? rawError,
}) {
  // Raw exception path (no HTTP response received).
  if (rawError != null) {
    if (rawError is AiError) return rawError;
    if (rawError is TimeoutException) {
      return AiTimeoutError(provider, rawError.message ?? 'timeout');
    }
    if (rawError is SocketException ||
        rawError is HandshakeException ||
        rawError is HttpException) {
      return AiNetworkError(provider, rawError.toString());
    }
    // http.ClientException often means "client was closed mid-flight"
    // which for us means user cancelled.
    if (rawError.runtimeType.toString() == 'ClientException') {
      final msg = rawError.toString().toLowerCase();
      if (msg.contains('closed') || msg.contains('cancelled')) {
        return AiCancelledError(provider);
      }
      return AiNetworkError(provider, rawError.toString());
    }
  }

  // HTTP response path.
  if (statusCode != null) {
    final lowerBody = (body ?? '').toLowerCase();
    if (statusCode == 401 || statusCode == 403) {
      return AiAuthError(provider, body ?? 'unauthorized',
          statusCode: statusCode);
    }
    if (statusCode == 429) {
      return AiRateLimitError(provider, body ?? 'rate limited',
          statusCode: statusCode);
    }
    if (statusCode == 402 ||
        lowerBody.contains('insufficient_quota') ||
        lowerBody.contains('quota') && lowerBody.contains('exceed')) {
      return AiQuotaError(provider, body ?? 'quota exceeded',
          statusCode: statusCode);
    }
    if (statusCode >= 500 && statusCode < 600) {
      return AiServerError(provider, body ?? 'server error',
          statusCode: statusCode);
    }
    return AiUnknownError(provider, body ?? 'http $statusCode',
        statusCode: statusCode);
  }

  return AiUnknownError(provider, rawError?.toString() ?? 'unknown');
}

class AIService {
  final _apiKeyService = ApiKeyService();

  bool _isAvailable = false;
  bool _hasPermission = true;
  String _systemPrompt = '你是一位專業的終端機助手，請使用繁體中文回答問題。\n\n'
      '回答規則：\n'
      '1. 一般問題（解釋概念、分析問題、提供建議）→ 直接用文字回答，不要包在 code block 裡。\n'
      '2. 只有在使用者明確要求執行指令、或問題的解答本身就是一條指令時，才用 ```bash 或 ```sh code block 提供可執行的指令。\n'
      '3. 不要把每個回答都變成指令。先解釋原因和做法，必要時才附上指令。\n'
      '4. 請簡潔扼要。';

  bool _cancelRequested = false;
  http.Client? _httpClient;

  // Singleton
  static final AIService _instance = AIService._internal();
  factory AIService() => _instance;
  AIService._internal();

  String get modelName => _apiKeyService.modelName;
  bool get isAvailable => _isAvailable;
  bool get hasPermission => _hasPermission;
  bool get isAdmin => true;
  String get tier => 'personal';
  String get systemPrompt => _systemPrompt;
  String get licenseType => 'personal';
  bool get licenseValid => true;
  bool get licenseExpired => false;
  String get debugInfo =>
      'provider=${_apiKeyService.currentProvider.name}, '
      'auth=${_apiKeyService.authMethod.name}, '
      'hasKey=${_apiKeyService.hasApiKey}, '
      'model=${_apiKeyService.modelName}';

  // 個人版無限制
  Map<String, int> get dailyLimits => {'input': 999999999, 'output': 999999999};
  Map<String, int> get dailyUsage => {'input': 0, 'output': 0};
  Map<String, int> get remaining => {'input': 999999999, 'output': 999999999};
  int get inputRemaining => 999999999;
  int get outputRemaining => 999999999;
  int get inputLimit => 999999999;
  int get outputLimit => 999999999;
  int get inputUsed => 0;
  int get outputUsed => 0;
  int get totalLimit => 999999999;
  int get totalUsed => 0;
  bool get isOverLimit => false;
  bool get isNearLimit => false;
  double get usedPercentage => 0;

  void setAuthToken(String token) {}

  void cancelRequest() {
    _cancelRequested = true;
    _httpClient?.close();
    _httpClient = null;
    print('[AIService] Request cancelled');
  }

  void resetCancel() {
    _cancelRequested = false;
  }

  bool get isCancelled => _cancelRequested;

  void setCustomPrompt(String prompt) {
    if (prompt.isNotEmpty) {
      _systemPrompt = prompt;
    } else {
      _systemPrompt = '你是一位專業的終端機助手，請使用繁體中文回答問題。\n\n'
          '回答規則：\n'
          '1. 一般問題（解釋概念、分析問題、提供建議）→ 直接用文字回答，不要包在 code block 裡。\n'
          '2. 只有在使用者明確要求執行指令、或問題的解答本身就是一條指令時，才用 ```bash 或 ```sh code block 提供可執行的指令。\n'
          '3. 不要把每個回答都變成指令。先解釋原因和做法，必要時才附上指令。\n'
          '4. 請簡潔扼要。';
    }
  }

  Future<void> initializeLocal() async {
    await _apiKeyService.initialize();
    _isAvailable = _apiKeyService.hasApiKey;
    _hasPermission = true;
    await _loadCustomPromptFromLocal();
    print('[AIService] Local init: available=$_isAvailable, $debugInfo');
  }

  Future<void> initialize() async {
    await initializeLocal();
  }

  Future<void> _loadCustomPromptFromLocal() async {
    final prefs = await SharedPreferences.getInstance();
    final customPrompt = prefs.getString('ai_custom_prompt');
    if (customPrompt != null && customPrompt.isNotEmpty) {
      _systemPrompt = customPrompt;
    }
  }

  Future<bool> checkAvailability() async {
    _isAvailable = _apiKeyService.hasApiKey;
    _hasPermission = true;
    return _isAvailable;
  }

  Future<void> loadSettingsFromBackend() async {}
  Future<bool> saveSettingsToBackend() async => true;

  Future<List<String>> getAvailableModels() async {
    if (_apiKeyService.currentProvider == AIProvider.ollama) {
      final ollamaModels = await _apiKeyService.getOllamaModels();
      if (ollamaModels.isNotEmpty) return ollamaModels;
    }
    return _apiKeyService.getAvailableModels();
  }

  Future<void> setModel(String model) async {
    await _apiKeyService.setModelName(model);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ai_model', model);
  }

  Future<void> setSystemPrompt(String prompt) async {
    _systemPrompt = prompt;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ai_system_prompt', prompt);
    await prefs.setString('ai_custom_prompt', prompt);
  }

  Future<Map<String, dynamic>?> getUsage() async => null;

  /// 主要 AI 呼叫入口
  Future<AICommandResult> parseCommand(String userInput, {String? context}) async {
    if (!_apiKeyService.hasApiKey) {
      return AICommandResult(
        success: false,
        message: '尚未設定 API Key 或 Setup Token，請到設定頁面設定',
      );
    }

    if (_cancelRequested) {
      _cancelRequested = false;
      return AICommandResult(success: false, message: '已取消');
    }

    try {
      final prompt = context != null
          ? '上下文:\n$context\n\n使用者請求: $userInput'
          : userInput;

      final responseText = await _callProvider(prompt);

      if (responseText.startsWith('ASK:')) {
        return AICommandResult(success: true, needsInput: true, message: responseText.substring(4).trim());
      } else if (responseText.startsWith('WARN:')) {
        return AICommandResult(success: true, isWarning: true, message: responseText.substring(5).trim());
      } else {
        final isCmd = _isLikelyCommand(responseText);
        if (isCmd) {
          String command = responseText;
          final m = RegExp(r'```(?:bash|powershell|sh|cmd)?\n?(.*?)\n?```', dotAll: true).firstMatch(responseText);
          if (m != null) command = m.group(1)?.trim() ?? responseText;
          return AICommandResult(success: true, command: command.trim());
        } else {
          return AICommandResult(success: true, message: responseText);
        }
      }
    } catch (e) {
      if (_cancelRequested) {
        _cancelRequested = false;
        return AICommandResult(success: false, message: '已取消');
      }
      return AICommandResult(success: false, message: 'AI 錯誤: $e');
    }
  }

  /// 根據目前 Provider 呼叫對應 API
  Future<String> _callProvider(String prompt) async {
    switch (_apiKeyService.currentProvider) {
      case AIProvider.anthropic:
        return await _callAnthropicApi(prompt);
      case AIProvider.openai:
        return await _callOpenAIApi(prompt);
      case AIProvider.gemini:
        return await _callGeminiApi(prompt);
      case AIProvider.ollama:
        return await _callOllamaApi(prompt);
    }
  }

  /// Anthropic API (支援 API Key 和 Setup Token)
  Future<String> _callAnthropicApi(String prompt) async {
    final key = _apiKeyService.activeApiKey!;
    final hasCustomBaseUrl = _apiKeyService.anthropicBaseUrl.isNotEmpty;

    _httpClient = http.Client();
    try {
      // 如果有自訂 Base URL（proxy），走 OpenAI 相容格式
      if (hasCustomBaseUrl) {
        final proxyUrl = _apiKeyService.anthropicBaseUrl;
        final headers = <String, String>{
          'Content-Type': 'application/json',
        };
        // 如果有 key，加入 Authorization header
        if (key.isNotEmpty) {
          headers['Authorization'] = 'Bearer $key';
        }

        final response = await _httpClient!.post(
          Uri.parse('$proxyUrl/v1/chat/completions'),
          headers: headers,
          body: jsonEncode({
            'model': _apiKeyService.modelName,
            'max_tokens': 4096,
            'messages': [
              {'role': 'system', 'content': _systemPrompt},
              {'role': 'user', 'content': prompt},
            ],
          }),
        ).timeout(const Duration(seconds: 60));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          return data['choices'][0]['message']['content'] ?? '';
        } else {
          throw Exception('Proxy API 錯誤 (${response.statusCode}): ${response.body}');
        }
      }

      // 直連 Anthropic API（API Key 或 Setup Token 都用 x-api-key）
      final headers = <String, String>{
        'Content-Type': 'application/json',
        'anthropic-version': '2023-06-01',
        'x-api-key': key,
      };

      final response = await _httpClient!.post(
        Uri.parse('https://api.anthropic.com/v1/messages'),
        headers: headers,
        body: jsonEncode({
          'model': _apiKeyService.modelName,
          'max_tokens': 4096,
          'system': _systemPrompt,
          'messages': [
            {'role': 'user', 'content': prompt},
          ],
        }),
      ).timeout(const Duration(seconds: 60));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final content = data['content'] as List;
        return content.map((c) => c['text']).join('');
      } else {
        throw Exception('Anthropic API 錯誤 (${response.statusCode}): ${response.body}');
      }
    } finally {
      _httpClient?.close();
      _httpClient = null;
    }
  }

  /// OpenAI API
  Future<String> _callOpenAIApi(String prompt) async {
    final key = _apiKeyService.activeApiKey!;

    _httpClient = http.Client();
    try {
      final response = await _httpClient!.post(
        Uri.parse('https://api.openai.com/v1/chat/completions'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $key',
        },
        body: jsonEncode({
          'model': _apiKeyService.modelName,
          'max_tokens': 4096,
          'messages': [
            {'role': 'system', 'content': _systemPrompt},
            {'role': 'user', 'content': prompt},
          ],
        }),
      ).timeout(const Duration(seconds: 60));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['choices'][0]['message']['content'] ?? '';
      } else {
        throw Exception('OpenAI API 錯誤 (${response.statusCode}): ${response.body}');
      }
    } finally {
      _httpClient?.close();
      _httpClient = null;
    }
  }

  /// Gemini API
  Future<String> _callGeminiApi(String prompt) async {
    final key = _apiKeyService.activeApiKey!;
    final model = _apiKeyService.modelName;

    _httpClient = http.Client();
    try {
      final response = await _httpClient!.post(
        Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$key'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'systemInstruction': {
            'parts': [{'text': _systemPrompt}],
          },
          'contents': [
            {
              'parts': [{'text': prompt}],
            },
          ],
          'generationConfig': {
            'maxOutputTokens': 4096,
          },
        }),
      ).timeout(const Duration(seconds: 60));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final candidates = data['candidates'] as List;
        if (candidates.isNotEmpty) {
          final parts = candidates[0]['content']['parts'] as List;
          return parts.map((p) => p['text']).join('');
        }
        return '';
      } else {
        throw Exception('Gemini API 錯誤 (${response.statusCode}): ${response.body}');
      }
    } finally {
      _httpClient?.close();
      _httpClient = null;
    }
  }

  /// Ollama API (本地或 Cloud)
  Future<String> _callOllamaApi(String prompt) async {
    final isCloud = _apiKeyService.isOllamaCloud;
    final url = isCloud ? 'https://ollama.com' : _apiKeyService.ollamaUrl;
    final model = _apiKeyService.modelName;

    final headers = <String, String>{'Content-Type': 'application/json'};
    if (isCloud && _apiKeyService.ollamaApiKey != null) {
      headers['Authorization'] = 'Bearer ${_apiKeyService.ollamaApiKey}';
    }

    _httpClient = http.Client();
    try {
      final response = await _httpClient!.post(
        Uri.parse('$url/api/chat'),
        headers: headers,
        body: jsonEncode({
          'model': model,
          'messages': [
            {'role': 'system', 'content': _systemPrompt},
            {'role': 'user', 'content': prompt},
          ],
          'stream': false,
        }),
      ).timeout(const Duration(seconds: 120));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['message']?['content'] ?? '';
      } else {
        throw Exception('Ollama API 錯誤 (${response.statusCode}): ${response.body}');
      }
    } finally {
      _httpClient?.close();
      _httpClient = null;
    }
  }

  /// 分析錯誤
  Future<AICommandResult> analyzeError(String errorOutput) async {
    return parseCommand('分析以下錯誤並提供修復建議:\n$errorOutput');
  }

  /// Streaming entry point used by the new AI dialog.
  ///
  /// Emits text deltas as they arrive from the provider. Throws one of the
  /// typed [AiError] subclasses on failure so the UI can switch on type.
  /// Call [cancelRequest] to abort; the stream completes with
  /// [AiCancelledError].
  Stream<String> stream({
    required String userPrompt,
    String? context,
    String? systemOverride,
  }) async* {
    final providerName = _apiKeyService.currentProvider.name;
    if (!_apiKeyService.hasApiKey) {
      throw AiAuthError(providerName, 'no api key configured');
    }

    _cancelRequested = false;
    final fullPrompt = context != null && context.isNotEmpty
        ? '<context>\n$context\n</context>\n\n<user_question>\n$userPrompt\n</user_question>'
        : userPrompt;
    final systemPrompt = systemOverride ?? _systemPrompt;

    try {
      switch (_apiKeyService.currentProvider) {
        case AIProvider.anthropic:
          yield* _streamAnthropic(fullPrompt, systemPrompt);
          break;
        case AIProvider.openai:
          yield* _streamOpenAI(fullPrompt, systemPrompt);
          break;
        case AIProvider.gemini:
          yield* _streamGemini(fullPrompt, systemPrompt);
          break;
        case AIProvider.ollama:
          yield* _streamOllama(fullPrompt, systemPrompt);
          break;
      }
    } on AiError {
      rethrow;
    } catch (e) {
      if (_cancelRequested) {
        _cancelRequested = false;
        throw AiCancelledError(providerName);
      }
      throw classifyAiError(provider: providerName, rawError: e);
    }
  }

  Stream<String> _streamAnthropic(String prompt, String system) async* {
    final key = _apiKeyService.activeApiKey ?? '';
    final hasCustomBaseUrl = _apiKeyService.anthropicBaseUrl.isNotEmpty;

    final Uri uri;
    final Map<String, String> headers;
    final Map<String, dynamic> body;

    if (hasCustomBaseUrl) {
      // Proxy (OpenAI-compatible). Many proxies emit OpenAI-style SSE.
      uri = Uri.parse('${_apiKeyService.anthropicBaseUrl}/v1/chat/completions');
      headers = {
        'Content-Type': 'application/json',
        if (key.isNotEmpty) 'Authorization': 'Bearer $key',
        'Accept': 'text/event-stream',
      };
      body = {
        'model': _apiKeyService.modelName,
        'max_tokens': 4096,
        'stream': true,
        'messages': [
          {'role': 'system', 'content': system},
          {'role': 'user', 'content': prompt},
        ],
      };
      yield* _openAiStyleSse('anthropic', uri, headers, body);
      return;
    }

    uri = Uri.parse('https://api.anthropic.com/v1/messages');
    headers = {
      'Content-Type': 'application/json',
      'anthropic-version': '2023-06-01',
      'x-api-key': key,
      'Accept': 'text/event-stream',
    };
    body = {
      'model': _apiKeyService.modelName,
      'max_tokens': 4096,
      'stream': true,
      'system': system,
      'messages': [
        {'role': 'user', 'content': prompt},
      ],
    };

    _httpClient = http.Client();
    try {
      final req = http.Request('POST', uri);
      req.headers.addAll(headers);
      req.body = jsonEncode(body);
      final resp = await _httpClient!
          .send(req)
          .timeout(const Duration(seconds: 60));
      if (resp.statusCode != 200) {
        final errBody = await resp.stream.bytesToString();
        throw classifyAiError(
          provider: 'anthropic',
          statusCode: resp.statusCode,
          body: errBody,
        );
      }
      await for (final line in _lineStream(resp.stream)) {
        if (_cancelRequested) throw AiCancelledError('anthropic');
        if (!line.startsWith('data: ')) continue;
        final payload = line.substring(6).trim();
        if (payload.isEmpty) continue;
        try {
          final evt = jsonDecode(payload);
          if (evt is Map && evt['type'] == 'content_block_delta') {
            final delta = evt['delta'];
            if (delta is Map && delta['type'] == 'text_delta') {
              final text = delta['text'];
              if (text is String && text.isNotEmpty) yield text;
            }
          }
        } catch (_) {
          // tolerate partial JSON; skip
        }
      }
    } finally {
      _httpClient?.close();
      _httpClient = null;
    }
  }

  Stream<String> _streamOpenAI(String prompt, String system) async* {
    yield* _openAiStyleSse(
      'openai',
      Uri.parse('https://api.openai.com/v1/chat/completions'),
      {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${_apiKeyService.activeApiKey ?? ''}',
        'Accept': 'text/event-stream',
      },
      {
        'model': _apiKeyService.modelName,
        'max_tokens': 4096,
        'stream': true,
        'messages': [
          {'role': 'system', 'content': system},
          {'role': 'user', 'content': prompt},
        ],
      },
    );
  }

  Stream<String> _openAiStyleSse(
    String provider,
    Uri uri,
    Map<String, String> headers,
    Map<String, dynamic> body,
  ) async* {
    _httpClient = http.Client();
    try {
      final req = http.Request('POST', uri);
      req.headers.addAll(headers);
      req.body = jsonEncode(body);
      final resp = await _httpClient!
          .send(req)
          .timeout(const Duration(seconds: 60));
      if (resp.statusCode != 200) {
        final errBody = await resp.stream.bytesToString();
        throw classifyAiError(
          provider: provider,
          statusCode: resp.statusCode,
          body: errBody,
        );
      }
      await for (final line in _lineStream(resp.stream)) {
        if (_cancelRequested) throw AiCancelledError(provider);
        if (!line.startsWith('data: ')) continue;
        final payload = line.substring(6).trim();
        if (payload.isEmpty || payload == '[DONE]') continue;
        try {
          final evt = jsonDecode(payload);
          if (evt is Map && evt['choices'] is List) {
            final choices = evt['choices'] as List;
            if (choices.isNotEmpty) {
              final delta = choices.first['delta'];
              if (delta is Map && delta['content'] is String) {
                final text = delta['content'] as String;
                if (text.isNotEmpty) yield text;
              }
            }
          }
        } catch (_) {
          // skip malformed
        }
      }
    } finally {
      _httpClient?.close();
      _httpClient = null;
    }
  }

  Stream<String> _streamGemini(String prompt, String system) async* {
    final key = _apiKeyService.activeApiKey ?? '';
    final model = _apiKeyService.modelName;
    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$model:streamGenerateContent?alt=sse&key=$key',
    );

    _httpClient = http.Client();
    try {
      final req = http.Request('POST', uri);
      req.headers.addAll({
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
      });
      req.body = jsonEncode({
        'systemInstruction': {
          'parts': [
            {'text': system}
          ],
        },
        'contents': [
          {
            'parts': [
              {'text': prompt}
            ],
          },
        ],
        'generationConfig': {'maxOutputTokens': 4096},
      });
      final resp = await _httpClient!
          .send(req)
          .timeout(const Duration(seconds: 60));
      if (resp.statusCode != 200) {
        final errBody = await resp.stream.bytesToString();
        throw classifyAiError(
          provider: 'gemini',
          statusCode: resp.statusCode,
          body: errBody,
        );
      }
      await for (final line in _lineStream(resp.stream)) {
        if (_cancelRequested) throw AiCancelledError('gemini');
        if (!line.startsWith('data: ')) continue;
        final payload = line.substring(6).trim();
        if (payload.isEmpty) continue;
        try {
          final evt = jsonDecode(payload);
          if (evt is Map && evt['candidates'] is List) {
            final candidates = evt['candidates'] as List;
            if (candidates.isNotEmpty) {
              final parts = candidates.first['content']?['parts'] as List?;
              if (parts != null) {
                for (final p in parts) {
                  if (p is Map && p['text'] is String) {
                    final text = p['text'] as String;
                    if (text.isNotEmpty) yield text;
                  }
                }
              }
            }
          }
        } catch (_) {
          // skip
        }
      }
    } finally {
      _httpClient?.close();
      _httpClient = null;
    }
  }

  Stream<String> _streamOllama(String prompt, String system) async* {
    final isCloud = _apiKeyService.isOllamaCloud;
    final url = isCloud ? 'https://ollama.com' : _apiKeyService.ollamaUrl;
    final uri = Uri.parse('$url/api/chat');
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (isCloud && _apiKeyService.ollamaApiKey != null) {
      headers['Authorization'] = 'Bearer ${_apiKeyService.ollamaApiKey}';
    }

    _httpClient = http.Client();
    try {
      final req = http.Request('POST', uri);
      req.headers.addAll(headers);
      req.body = jsonEncode({
        'model': _apiKeyService.modelName,
        'stream': true,
        'messages': [
          {'role': 'system', 'content': system},
          {'role': 'user', 'content': prompt},
        ],
      });
      final resp = await _httpClient!
          .send(req)
          .timeout(const Duration(seconds: 120));
      if (resp.statusCode != 200) {
        final errBody = await resp.stream.bytesToString();
        throw classifyAiError(
          provider: 'ollama',
          statusCode: resp.statusCode,
          body: errBody,
        );
      }
      await for (final line in _lineStream(resp.stream)) {
        if (_cancelRequested) throw AiCancelledError('ollama');
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        try {
          final evt = jsonDecode(trimmed);
          if (evt is Map && evt['message'] is Map) {
            final text = evt['message']['content'];
            if (text is String && text.isNotEmpty) yield text;
          }
        } catch (_) {
          // skip
        }
      }
    } finally {
      _httpClient?.close();
      _httpClient = null;
    }
  }

  /// Turn a byte stream into newline-separated strings (UTF-8).
  Stream<String> _lineStream(Stream<List<int>> byteStream) {
    return byteStream
        .transform(utf8.decoder)
        .transform(const LineSplitter());
  }

  /// Agent 模式
  Future<AgentResponse> runAgent({
    required String task,
    List<Map<String, dynamic>> history = const [],
    String? context,
  }) async {
    if (!_apiKeyService.hasApiKey) {
      return AgentResponse(success: false, message: '尚未設定 API Key');
    }

    if (_cancelRequested) {
      _cancelRequested = false;
      return AgentResponse(success: false, message: '已取消');
    }

    try {
      final historyText = history.map((h) {
        final role = h['role'] ?? 'user';
        final content = h['content'] ?? '';
        return '$role: $content';
      }).join('\n');

      final prompt = '''你是一個終端機 Agent，可以執行多步驟任務。
根據使用者的任務，回覆一個 JSON 物件：
{
  "tool": "execute" 或 "think" 或 "done",
  "command": "要執行的指令（僅 execute 時）",
  "message": "說明文字",
  "step": "目前步驟描述"
}

歷史對話:
$historyText

上下文: ${context ?? '無'}

任務: $task

請只回覆 JSON，不要加其他文字。''';

      final responseText = await _callProvider(prompt);

      try {
        var jsonStr = responseText.trim();
        if (jsonStr.startsWith('```')) {
          jsonStr = jsonStr.replaceFirst(RegExp(r'^```(?:json)?\n?'), '');
          jsonStr = jsonStr.replaceFirst(RegExp(r'\n?```$'), '');
        }

        final data = jsonDecode(jsonStr) as Map<String, dynamic>;
        return AgentResponse(
          success: true,
          tool: data['tool'] ?? 'think',
          command: data['command'],
          message: data['message'],
          step: data['step'],
        );
      } catch (_) {
        return AgentResponse(success: true, tool: 'think', message: responseText);
      }
    } catch (e) {
      if (_cancelRequested) {
        _cancelRequested = false;
        return AgentResponse(success: false, message: '已取消');
      }
      return AgentResponse(success: false, message: 'Agent 錯誤: $e');
    }
  }

  bool _isLikelyCommand(String output) {
    if (output.trim().isEmpty) return false;

    final codeBlockMatch = RegExp(r'```(?:bash|powershell|sh|cmd)?\n?(.*?)\n?```', dotAll: true).firstMatch(output);
    if (codeBlockMatch != null) {
      final beforeBlock = output.substring(0, codeBlockMatch.start).trim();
      final afterBlock = output.substring(codeBlockMatch.end).trim();
      if (beforeBlock.length > 30 || afterBlock.length > 30) return false;
      return true;
    }

    if (RegExp(r'\*\*.*\*\*|\*\s|^\d+\.\s|-\s').hasMatch(output)) return false;
    if (output.contains('\n\n') || output.split('\n').length > 3) return false;

    final firstLine = output.split('\n').first;
    if (firstLine.length > 200) return false;

    final explanationPatterns = [
      '你說得對', '你可以', '這是因為', '這個錯誤', '建議', '應該', '可以使用',
      'you can', 'this is', 'because', 'the error', 'suggest', 'should', 'try',
      '說明', '解釋', '意思是', '表示', 'explain', 'means', 'indicates',
    ];

    final lowerOutput = output.toLowerCase();
    for (final pattern in explanationPatterns) {
      if (lowerOutput.contains(pattern.toLowerCase())) return false;
    }

    final commandPatterns = [
      RegExp(r'^(ls|dir|cd|pwd|cat|echo|grep|find|rm|cp|mv|mkdir|touch|chmod|chown)\s'),
      RegExp(r'^(git|npm|yarn|pip|python|node|docker|kubectl|curl|wget|ssh|scp)\s'),
      RegExp(r'^(Get-|Set-|New-|Remove-|Select-|Where-|ForEach-)', caseSensitive: false),
      RegExp(r'^[a-zA-Z]:\\'),
      RegExp(r'^\./'),
      RegExp(r'^\$\('),
    ];

    for (final pattern in commandPatterns) {
      if (pattern.hasMatch(output.trim())) return true;
    }

    if (!output.contains('\n') &&
        output.length < 150 &&
        !RegExp(r'[。！？\.!?:]$').hasMatch(output.trim())) {
      return true;
    }

    return false;
  }
}

class AICommandResult {
  final bool success;
  final String? command;
  final String? message;
  final bool needsInput;
  final bool isWarning;
  final int? promptTokens;
  final int? completionTokens;
  final int? totalTokens;

  AICommandResult({
    required this.success,
    this.command,
    this.message,
    this.needsInput = false,
    this.isWarning = false,
    this.promptTokens,
    this.completionTokens,
    this.totalTokens,
  });
}

class AgentResponse {
  final bool success;
  final String tool;
  final String? command;
  final String? message;
  final String? step;
  final int? promptTokens;
  final int? completionTokens;
  final int? totalTokens;

  AgentResponse({
    required this.success,
    this.tool = 'think',
    this.command,
    this.message,
    this.step,
    this.promptTokens,
    this.completionTokens,
    this.totalTokens,
  });
}
