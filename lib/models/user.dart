class User {
  final int id;
  final String email;
  final String username;
  final bool isActive;
  final LicenseInfo license;
  final String createdAt;  // 帳號創建日期，用於加密金鑰
  final TokenUsage? tokenUsage;  // 從伺服器取得的 Token 使用量

  User({
    required this.id,
    required this.email,
    required this.username,
    required this.isActive,
    required this.license,
    required this.createdAt,
    this.tokenUsage,
  });

  /// 建立本地用戶（個人版，不需要帳號登入）
  factory User.localUser() {
    return User(
      id: 0,
      email: 'local@tiprow.personal',
      username: 'Personal',
      isActive: true,
      license: LicenseInfo(
        type: LicenseType.premium,
        isValid: true,
        expiresAt: DateTime.now().add(const Duration(days: 36500)), // 100 years
      ),
      createdAt: '2024-01-01',
    );
  }

  factory User.fromJson(Map<String, dynamic> json) {
    // MySQL 回傳 0/1，需要轉換為 bool
    final isActiveValue = json['is_active'];
    final isActive = isActiveValue is bool
        ? isActiveValue
        : (isActiveValue == 1 || isActiveValue == true);

    // 解析 Token 使用量（如果有）
    TokenUsage? tokenUsage;
    if (json['token_usage'] != null) {
      tokenUsage = TokenUsage.fromServerJson(json['token_usage']);
    }

    return User(
      id: json['id'],
      email: json['email'] ?? '',
      username: json['username'] ?? '',
      isActive: isActive,
      license: LicenseInfo.fromJson(json['license'] ?? {}),
      createdAt: json['created_at'] ?? '2024-01-01',
      tokenUsage: tokenUsage,
    );
  }

  // 檢查用戶是否有有效授權
  bool get hasValidLicense => license.isValid;

  // 檢查是否為試用期
  bool get isTrial => license.type == LicenseType.trial;

  // 剩餘天數
  int get remainingDays => license.remainingDays;
}

enum LicenseType { trial, basic, pro, premium, expired, none }

/// Token 用量限制設定
class TokenLimits {
  final int inputLimit;
  final int outputLimit;

  const TokenLimits({required this.inputLimit, required this.outputLimit});

  int get totalLimit => inputLimit + outputLimit;

  /// 從伺服器 Map 建立（用於後台同步）
  factory TokenLimits.fromMap(Map<String, int> map) {
    return TokenLimits(
      inputLimit: map['input'] ?? 0,
      outputLimit: map['output'] ?? 0,
    );
  }

  /// 預設限額（後備用，當後台無法連線時使用）
  static TokenLimits forLicense(LicenseType type) {
    switch (type) {
      case LicenseType.trial:
        return const TokenLimits(inputLimit: 10000, outputLimit: 20000);
      case LicenseType.basic:
        return const TokenLimits(inputLimit: 50000, outputLimit: 100000);
      case LicenseType.pro:
        return const TokenLimits(inputLimit: 200000, outputLimit: 400000);
      case LicenseType.premium:
        return const TokenLimits(inputLimit: 400000, outputLimit: 600000);
      case LicenseType.expired:
      case LicenseType.none:
        return const TokenLimits(inputLimit: 0, outputLimit: 0);
    }
  }

  /// 格式化顯示數字 (中文格式)
  static String formatNumber(int number) {
    if (number >= 10000000) {
      // 千萬以上
      return '${(number / 10000000).toStringAsFixed(0)} 千萬';
    } else if (number >= 1000000) {
      // 百萬
      return '${(number / 10000).toStringAsFixed(0)} 萬';
    } else if (number >= 10000) {
      // 萬
      return '${(number / 10000).toStringAsFixed(0)} 萬';
    } else if (number >= 1000) {
      return '${(number / 1000).toStringAsFixed(0)} 千';
    }
    return number.toString();
  }
}

/// Token 使用量追蹤
class TokenUsage {
  int inputTokensUsed;
  int outputTokensUsed;
  DateTime periodStart;
  DateTime periodEnd;

  TokenUsage({
    this.inputTokensUsed = 0,
    this.outputTokensUsed = 0,
    DateTime? periodStart,
    DateTime? periodEnd,
  }) : periodStart = periodStart ?? _getMonthStart(),
       periodEnd = periodEnd ?? _getMonthEnd();

  static DateTime _getMonthStart() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, 1);
  }

  static DateTime _getMonthEnd() {
    final now = DateTime.now();
    return DateTime(now.year, now.month + 1, 0, 23, 59, 59);
  }

  int get totalTokensUsed => inputTokensUsed + outputTokensUsed;

  /// 檢查是否需要重置（新的月份）
  bool get shouldReset {
    final now = DateTime.now();
    return now.isAfter(periodEnd);
  }

  /// 重置使用量
  void reset() {
    inputTokensUsed = 0;
    outputTokensUsed = 0;
    periodStart = _getMonthStart();
    periodEnd = _getMonthEnd();
  }

  /// 計算剩餘用量百分比
  double remainingPercentage(TokenLimits limits) {
    if (limits.totalLimit == 0) return 0;
    final used = totalTokensUsed;
    final remaining = limits.totalLimit - used;
    return (remaining / limits.totalLimit * 100).clamp(0, 100);
  }

  /// 計算已使用百分比
  double usedPercentage(TokenLimits limits) {
    if (limits.totalLimit == 0) return 100;
    return (totalTokensUsed / limits.totalLimit * 100).clamp(0, 100);
  }

  /// 檢查是否超過限制
  bool isOverLimit(TokenLimits limits) {
    return inputTokensUsed >= limits.inputLimit ||
           outputTokensUsed >= limits.outputLimit;
  }

  /// 檢查是否接近限制 (80%)
  bool isNearLimit(TokenLimits limits) {
    return usedPercentage(limits) >= 80;
  }

  Map<String, dynamic> toJson() => {
    'input_tokens_used': inputTokensUsed,
    'output_tokens_used': outputTokensUsed,
    'period_start': periodStart.toIso8601String(),
    'period_end': periodEnd.toIso8601String(),
  };

  factory TokenUsage.fromJson(Map<String, dynamic> json) {
    return TokenUsage(
      inputTokensUsed: json['input_tokens_used'] ?? 0,
      outputTokensUsed: json['output_tokens_used'] ?? 0,
      periodStart: json['period_start'] != null
          ? DateTime.parse(json['period_start'])
          : null,
      periodEnd: json['period_end'] != null
          ? DateTime.parse(json['period_end'])
          : null,
    );
  }

  /// 從伺服器 API 回應解析
  factory TokenUsage.fromServerJson(Map<String, dynamic> json) {
    // 優先使用 monthly 欄位（本月用量）
    final monthly = json['monthly'];
    if (monthly != null) {
      return TokenUsage(
        inputTokensUsed: monthly['input_used'] ?? 0,
        outputTokensUsed: monthly['output_used'] ?? 0,
        periodStart: monthly['period_start'] != null
            ? DateTime.tryParse(monthly['period_start'])
            : null,
        periodEnd: monthly['period_end'] != null
            ? DateTime.tryParse(monthly['period_end'])
            : null,
      );
    }
    // 向下相容舊格式
    return TokenUsage(
      inputTokensUsed: json['input_tokens_used'] ?? 0,
      outputTokensUsed: json['output_tokens_used'] ?? 0,
      periodStart: json['period_start'] != null
          ? DateTime.tryParse(json['period_start'])
          : null,
      periodEnd: json['period_end'] != null
          ? DateTime.tryParse(json['period_end'])
          : null,
    );
  }
}

class LicenseInfo {
  final LicenseType type;
  final DateTime? expiresAt;
  final bool isValid;

  LicenseInfo({
    required this.type,
    this.expiresAt,
    required this.isValid,
  });

  factory LicenseInfo.fromJson(Map<String, dynamic> json) {
    LicenseType type;
    switch (json['type']) {
      case 'trial':
        type = LicenseType.trial;
        break;
      case 'basic':
        type = LicenseType.basic;
        break;
      case 'pro':
        type = LicenseType.pro;
        break;
      case 'premium':
        type = LicenseType.premium;
        break;
      case 'expired':
        type = LicenseType.expired;
        break;
      default:
        type = LicenseType.none;
    }

    // MySQL 回傳 0/1，需要轉換為 bool
    final isValidValue = json['is_valid'];
    final isValid = isValidValue is bool
        ? isValidValue
        : (isValidValue == 1 || isValidValue == true);

    return LicenseInfo(
      type: type,
      expiresAt: json['expires_at'] != null
          ? DateTime.parse(json['expires_at'])
          : null,
      isValid: isValid,
    );
  }

  /// 獲取此授權的 Token 限制
  TokenLimits get tokenLimits => TokenLimits.forLicense(type);

  // 計算剩餘天數
  int get remainingDays {
    if (expiresAt == null) return 0;
    final now = DateTime.now();
    final difference = expiresAt!.difference(now);
    return difference.inDays > 0 ? difference.inDays : 0;
  }

  String get statusText {
    switch (type) {
      case LicenseType.trial:
        return '試用版 (剩餘 $remainingDays 天)';
      case LicenseType.basic:
        return '基本版';
      case LicenseType.pro:
        return '專業版';
      case LicenseType.premium:
        return '進階版';
      case LicenseType.expired:
        return '已過期';
      case LicenseType.none:
        return '未授權';
    }
  }

  /// 預設 Token 限額文字（後備用，實際限額從 AIService 獲取）
  String get tokenLimitText {
    final limits = tokenLimits;
    if (limits.totalLimit == 0) return '無 AI 用量';
    return '每日 ${TokenLimits.formatNumber(limits.totalLimit)}';
  }
}
