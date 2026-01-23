import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/api_config.dart';

class AIService {
  String? _authToken;
  bool _isAvailable = false;
  String _modelName = 'llama3.2';
  bool _hasPermission = false;
  bool _isAdmin = false;
  String _tier = 'none';
  String _licenseType = 'none';
  bool _licenseValid = false;
  bool _licenseExpired = false;
  String _systemPrompt = '你是一位專業的終端機助手，請使用繁體中文回答問題。協助使用者處理 shell 指令、SSH 連線和系統管理任務。請簡潔扼要地提供實用的解決方案。';

  // 取消請求標誌
  bool _cancelRequested = false;
  http.Client? _httpClient;

  // Token 限額（從後台同步）
  Map<String, int> _dailyLimits = {'input': 0, 'output': 0};
  Map<String, int> _dailyUsage = {'input': 0, 'output': 0};
  Map<String, int> _remaining = {'input': 0, 'output': 0};

  // Singleton
  static final AIService _instance = AIService._internal();
  factory AIService() => _instance;
  AIService._internal();

  String get modelName => _modelName;
  bool get isAvailable => _isAvailable && _hasPermission;
  bool get hasPermission => _hasPermission;
  bool get isAdmin => _isAdmin;
  String get tier => _tier;
  String get systemPrompt => _systemPrompt;
  String get licenseType => _licenseType;
  bool get licenseValid => _licenseValid;
  bool get licenseExpired => _licenseExpired;
  String get debugInfo => 'license_type=$_licenseType, valid=$_licenseValid, expired=$_licenseExpired, tier=$_tier, has_permission=$_hasPermission, available=$_isAvailable';

  // Token 限額 getters
  Map<String, int> get dailyLimits => _dailyLimits;
  Map<String, int> get dailyUsage => _dailyUsage;
  Map<String, int> get remaining => _remaining;
  int get inputRemaining => _remaining['input'] ?? 0;
  int get outputRemaining => _remaining['output'] ?? 0;
  int get inputLimit => _dailyLimits['input'] ?? 0;
  int get outputLimit => _dailyLimits['output'] ?? 0;
  int get inputUsed => _dailyUsage['input'] ?? 0;
  int get outputUsed => _dailyUsage['output'] ?? 0;
  int get totalLimit => inputLimit + outputLimit;
  int get totalUsed => inputUsed + outputUsed;

  /// 檢查是否已用完
  bool get isOverLimit => inputUsed >= inputLimit || outputUsed >= outputLimit;

  /// 檢查是否接近限制 (80%)
  bool get isNearLimit {
    if (totalLimit == 0) return false;
    return (totalUsed / totalLimit * 100) >= 80;
  }

  /// 已使用百分比
  double get usedPercentage {
    if (totalLimit == 0) return 100;
    return (totalUsed / totalLimit * 100).clamp(0, 100);
  }

  void setAuthToken(String token) {
    _authToken = token;
  }

  /// 取消正在進行的請求
  void cancelRequest() {
    _cancelRequested = true;
    _httpClient?.close();
    _httpClient = null;
    print('[AIService] Request cancelled');
  }

  /// 重置取消標誌
  void resetCancel() {
    _cancelRequested = false;
  }

  /// 是否已請求取消
  bool get isCancelled => _cancelRequested;

  /// 設定自訂系統提示詞
  void setCustomPrompt(String prompt) {
    if (prompt.isNotEmpty) {
      _systemPrompt = prompt;
    } else {
      // 如果是空的，恢復預設
      _systemPrompt = '你是一位專業的終端機助手，請使用繁體中文回答問題。協助使用者處理 shell 指令、SSH 連線和系統管理任務。請簡潔扼要地提供實用的解決方案。';
    }
  }

  Future<void> initialize() async {
    await checkAvailability();
    await loadSettingsFromBackend();
    // 載入本地自訂 Prompt
    await _loadCustomPromptFromLocal();
  }

  Future<void> _loadCustomPromptFromLocal() async {
    final prefs = await SharedPreferences.getInstance();
    final customPrompt = prefs.getString('ai_custom_prompt');
    if (customPrompt != null && customPrompt.isNotEmpty) {
      _systemPrompt = customPrompt;
    }
  }

  Future<bool> checkAvailability() async {
    if (_authToken == null) {
      _isAvailable = false;
      _hasPermission = false;
      print('[AIService] No auth token');
      return false;
    }

    try {
      print('[AIService] Checking availability...');
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/ai/status'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 10));

      print('[AIService] Response: ${response.statusCode}');

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        _isAvailable = data['available'] ?? false;
        _hasPermission = data['has_permission'] ?? false;
        _isAdmin = data['is_admin'] ?? false;
        _tier = data['tier'] ?? 'none';
        _licenseType = data['license_type'] ?? 'none';
        _licenseValid = data['license_valid'] ?? false;
        _licenseExpired = data['license_expired'] ?? false;

        // 調試資訊
        print('[AIService] $debugInfo');

        // 如果後端沒有返回模型，保持當前設定
        if (data['model'] != null) {
          _modelName = data['model'];
        }

        // 解析 Token 限額（從後台同步）
        if (data['daily_limits'] != null) {
          _dailyLimits = {
            'input': data['daily_limits']['input'] ?? 0,
            'output': data['daily_limits']['output'] ?? 0,
          };
          print('[AIService] daily_limits: $_dailyLimits');
        }
        if (data['daily_usage'] != null) {
          _dailyUsage = {
            'input': data['daily_usage']['input'] ?? 0,
            'output': data['daily_usage']['output'] ?? 0,
          };
        }
        if (data['remaining'] != null) {
          _remaining = {
            'input': data['remaining']['input'] ?? 0,
            'output': data['remaining']['output'] ?? 0,
          };
        }

        return _isAvailable && _hasPermission;
      } else {
        print('[AIService] Error: HTTP ${response.statusCode} - ${response.body}');
        _isAvailable = false;
        _hasPermission = false;
      }
    } catch (e) {
      print('[AIService] Exception: $e');
      _isAvailable = false;
      _hasPermission = false;
    }
    return false;
  }

  /// 從後端載入用戶 AI 設定
  Future<void> loadSettingsFromBackend() async {
    if (_authToken == null) return;

    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/ai/settings'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['settings'] != null) {
          final settings = data['settings'];
          _modelName = settings['default_model'] ?? _modelName;
          if (settings['system_prompt'] != null && settings['system_prompt'].isNotEmpty) {
            _systemPrompt = settings['system_prompt'];
          }
          _hasPermission = data['has_permission'] ?? _hasPermission;
          _tier = data['tier'] ?? _tier;

          // 同時保存到本地
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('ai_model', _modelName);
          await prefs.setString('ai_system_prompt', _systemPrompt);
        }
      }
    } catch (e) {
      // 如果後端載入失敗，嘗試從本地載入
      final prefs = await SharedPreferences.getInstance();
      _modelName = prefs.getString('ai_model') ?? _modelName;
      _systemPrompt = prefs.getString('ai_system_prompt') ?? _systemPrompt;
    }
  }

  /// 儲存用戶 AI 設定到後端
  Future<bool> saveSettingsToBackend() async {
    if (_authToken == null) return false;

    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/ai/settings'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({
          'default_model': _modelName,
          'system_prompt': _systemPrompt,
        }),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
    } catch (e) {
      // 忽略錯誤
    }
    return false;
  }

  Future<List<String>> getAvailableModels() async {
    if (_authToken == null) return [_modelName];

    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/ai/models'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return List<String>.from(data['models'] ?? [_modelName]);
      }
    } catch (e) {
      // Ignore
    }
    return [_modelName];
  }

  /// 設定模型並儲存到後端和本地
  Future<void> setModel(String model) async {
    _modelName = model;

    // 儲存到本地
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ai_model', model);

    // 儲存到後端
    await saveSettingsToBackend();
  }

  /// 設定 System Prompt 並儲存到後端和本地
  Future<void> setSystemPrompt(String prompt) async {
    _systemPrompt = prompt;

    // 儲存到本地
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ai_system_prompt', prompt);

    // 儲存到後端
    await saveSettingsToBackend();
  }

  /// 獲取用戶 AI 使用量
  Future<Map<String, dynamic>?> getUsage() async {
    if (_authToken == null) return null;

    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/ai/usage'),
        headers: ApiConfig.authHeaders(_authToken!),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          return data['usage'];
        }
      }
    } catch (e) {
      // Ignore
    }
    return null;
  }

  /// 透過後端 Server 呼叫 AI，解析使用者請求
  Future<AICommandResult> parseCommand(String userInput, {String? context}) async {
    if (_authToken == null) {
      return AICommandResult(
        success: false,
        message: 'Not authenticated',
      );
    }

    if (!_hasPermission) {
      return AICommandResult(
        success: false,
        message: 'You do not have permission to use AI features. Please upgrade your plan.',
      );
    }

    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/ai/command'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({
          'prompt': userInput,
          'context': context,
          'model': _modelName,
        }),
      ).timeout(const Duration(seconds: 60));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        if (data['success'] == true) {
          final output = data['response'] as String? ?? '';

          // 提取 token 使用量
          final usage = data['usage'] as Map<String, dynamic>?;
          final promptTokens = usage?['prompt_tokens'] as int?;
          final completionTokens = usage?['completion_tokens'] as int?;
          final totalTokens = usage?['total_tokens'] as int?;

          if (output.startsWith('ASK:')) {
            return AICommandResult(
              success: true,
              needsInput: true,
              message: output.substring(4).trim(),
              promptTokens: promptTokens,
              completionTokens: completionTokens,
              totalTokens: totalTokens,
            );
          } else if (output.startsWith('WARN:')) {
            return AICommandResult(
              success: true,
              isWarning: true,
              message: output.substring(5).trim(),
              promptTokens: promptTokens,
              completionTokens: completionTokens,
              totalTokens: totalTokens,
            );
          } else {
            // Determine if output is a command or explanation
            final isLikelyCommand = _isLikelyCommand(output);
            if (isLikelyCommand) {
              // Extract command if wrapped in code block
              String command = output;
              final codeBlockMatch = RegExp(r'```(?:bash|powershell|sh|cmd)?\n?(.*?)\n?```', dotAll: true).firstMatch(output);
              if (codeBlockMatch != null) {
                command = codeBlockMatch.group(1)?.trim() ?? output;
              }
              return AICommandResult(
                success: true,
                command: command.trim(),
                promptTokens: promptTokens,
                completionTokens: completionTokens,
                totalTokens: totalTokens,
              );
            } else {
              // It's an explanation, not a command
              return AICommandResult(
                success: true,
                message: output,
                promptTokens: promptTokens,
                completionTokens: completionTokens,
                totalTokens: totalTokens,
              );
            }
          }
        } else {
          return AICommandResult(
            success: false,
            message: data['message'] ?? 'AI request failed',
          );
        }
      } else if (response.statusCode == 403) {
        return AICommandResult(
          success: false,
          message: 'Permission denied. Please upgrade your plan to use AI features.',
        );
      } else {
        return AICommandResult(
          success: false,
          message: 'AI request failed: ${response.statusCode}',
        );
      }
    } catch (e) {
      return AICommandResult(
        success: false,
        message: 'AI error: $e',
      );
    }
  }

  /// 分析錯誤並提供修復建議
  Future<AICommandResult> analyzeError(String errorOutput) async {
    if (_authToken == null || !_hasPermission) {
      return AICommandResult(
        success: false,
        message: 'AI service not available.',
      );
    }

    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/ai/analyze'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({
          'error': errorOutput,
          'model': _modelName,
        }),
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        if (data['success'] == true) {
          return AICommandResult(
            success: true,
            message: data['explanation'],
            command: data['fix_command'],
          );
        }
      }
    } catch (e) {
      return AICommandResult(
        success: false,
        message: 'AI error: $e',
      );
    }

    return AICommandResult(success: false, message: 'Unknown error');
  }

  /// Agent 模式 - 可執行多步驟任務
  Future<AgentResponse> runAgent({
    required String task,
    List<Map<String, dynamic>> history = const [],
    String? context,
  }) async {
    if (_authToken == null) {
      return AgentResponse(
        success: false,
        message: 'Not authenticated',
      );
    }

    if (!_hasPermission) {
      return AgentResponse(
        success: false,
        message: 'No AI permission',
      );
    }

    // 檢查是否已取消
    if (_cancelRequested) {
      _cancelRequested = false;
      return AgentResponse(
        success: false,
        message: '已取消',
      );
    }

    try {
      // 使用可取消的 http client
      _httpClient = http.Client();
      final response = await _httpClient!.post(
        Uri.parse('${ApiConfig.baseUrl}/ai/agent'),
        headers: ApiConfig.authHeaders(_authToken!),
        body: jsonEncode({
          'task': task,
          'history': history,
          'context': context,
          'model': _modelName,
        }),
      ).timeout(const Duration(seconds: 60));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        if (data['success'] == true && data['agent'] != null) {
          final agent = data['agent'] as Map<String, dynamic>;
          final usage = data['usage'] as Map<String, dynamic>?;

          return AgentResponse(
            success: true,
            tool: agent['tool'] ?? 'think',
            command: agent['command'],
            message: agent['message'],
            step: agent['step'],
            promptTokens: usage?['prompt_tokens'],
            completionTokens: usage?['completion_tokens'],
            totalTokens: usage?['total_tokens'],
          );
        } else {
          return AgentResponse(
            success: false,
            message: data['message'] ?? 'Agent request failed',
          );
        }
      } else if (response.statusCode == 403) {
        return AgentResponse(
          success: false,
          message: 'Permission denied',
        );
      } else {
        return AgentResponse(
          success: false,
          message: 'Agent request failed: ${response.statusCode}',
        );
      }
    } catch (e) {
      // 檢查是否是因為取消而導致的錯誤
      if (_cancelRequested) {
        _cancelRequested = false;
        return AgentResponse(
          success: false,
          message: '已取消',
        );
      }
      return AgentResponse(
        success: false,
        message: 'Agent error: $e',
      );
    } finally {
      _httpClient?.close();
      _httpClient = null;
    }
  }

  /// Determines if the AI output is likely a shell command or an explanation
  bool _isLikelyCommand(String output) {
    // Empty or very short text is unlikely to be a command
    if (output.trim().isEmpty) return false;

    // Check if it's wrapped in a code block - extract and check the content
    final codeBlockMatch = RegExp(r'```(?:bash|powershell|sh|cmd)?\n?(.*?)\n?```', dotAll: true).firstMatch(output);
    if (codeBlockMatch != null) {
      // If there's text outside the code block, it's an explanation with a command
      final beforeBlock = output.substring(0, codeBlockMatch.start).trim();
      final afterBlock = output.substring(codeBlockMatch.end).trim();
      // If there's significant text outside the code block, treat as explanation
      if (beforeBlock.length > 30 || afterBlock.length > 30) {
        return false;
      }
      return true;
    }

    // If it has markdown formatting (like **bold** or bullet points), it's explanation
    if (RegExp(r'\*\*.*\*\*|\*\s|^\d+\.\s|-\s').hasMatch(output)) {
      return false;
    }

    // If it contains multiple sentences or paragraphs, it's explanation
    if (output.contains('\n\n') || output.split('\n').length > 3) {
      return false;
    }

    // If it's too long (> 200 chars without newlines), likely explanation
    final firstLine = output.split('\n').first;
    if (firstLine.length > 200) {
      return false;
    }

    // Common explanation patterns (Chinese and English)
    final explanationPatterns = [
      '你說得對', '你可以', '這是因為', '這個錯誤', '建議', '應該', '可以使用',
      'you can', 'this is', 'because', 'the error', 'suggest', 'should', 'try',
      '說明', '解釋', '意思是', '表示', 'explain', 'means', 'indicates',
    ];

    final lowerOutput = output.toLowerCase();
    for (final pattern in explanationPatterns) {
      if (lowerOutput.contains(pattern.toLowerCase())) {
        return false;
      }
    }

    // If it looks like a shell command (starts with common commands)
    final commandPatterns = [
      RegExp(r'^(ls|dir|cd|pwd|cat|echo|grep|find|rm|cp|mv|mkdir|touch|chmod|chown)\s'),
      RegExp(r'^(git|npm|yarn|pip|python|node|docker|kubectl|curl|wget|ssh|scp)\s'),
      RegExp(r'^(Get-|Set-|New-|Remove-|Select-|Where-|ForEach-)', caseSensitive: false),
      RegExp(r'^[a-zA-Z]:\\'),  // Windows path
      RegExp(r'^\./'),          // Relative path execution
      RegExp(r'^\$\('),         // Command substitution
    ];

    for (final pattern in commandPatterns) {
      if (pattern.hasMatch(output.trim())) {
        return true;
      }
    }

    // Single short line without punctuation at end is likely a command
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

/// Agent 回應結果
class AgentResponse {
  final bool success;
  final String tool;  // 'execute', 'think', 'done'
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
