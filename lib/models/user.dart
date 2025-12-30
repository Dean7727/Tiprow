class User {
  final int id;
  final String email;
  final String username;
  final bool isActive;
  final LicenseInfo license;
  final String createdAt;  // 帳號創建日期，用於加密金鑰

  User({
    required this.id,
    required this.email,
    required this.username,
    required this.isActive,
    required this.license,
    required this.createdAt,
  });

  factory User.fromJson(Map<String, dynamic> json) {
    // MySQL 回傳 0/1，需要轉換為 bool
    final isActiveValue = json['is_active'];
    final isActive = isActiveValue is bool
        ? isActiveValue
        : (isActiveValue == 1 || isActiveValue == true);

    return User(
      id: json['id'],
      email: json['email'] ?? '',
      username: json['username'] ?? '',
      isActive: isActive,
      license: LicenseInfo.fromJson(json['license'] ?? {}),
      createdAt: json['created_at'] ?? '2024-01-01',
    );
  }

  // 檢查用戶是否有有效授權
  bool get hasValidLicense => license.isValid;

  // 檢查是否為試用期
  bool get isTrial => license.type == LicenseType.trial;

  // 剩餘天數
  int get remainingDays => license.remainingDays;
}

enum LicenseType { trial, premium, expired, none }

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
      case LicenseType.premium:
        return '專業版';
      case LicenseType.expired:
        return '已過期';
      case LicenseType.none:
        return '未授權';
    }
  }
}
