import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 安全服務 - 管理 PIN 碼、備用密碼、生物辨識設定
class SecurityService {
  static final SecurityService _instance = SecurityService._internal();
  factory SecurityService() => _instance;
  SecurityService._internal();

  static const String _pinHashKey = 'security_pin_hash';
  static const String _backupPasswordHashKey = 'security_backup_hash';
  static const String _biometricEnabledKey = 'security_biometric_enabled';
  static const String _securityEnabledKey = 'security_enabled';
  static const String _setupCompletedKey = 'security_setup_completed';
  static const String _appUsernameKey = 'security_app_username';
  static const String _appPasswordHashKey = 'security_app_password_hash';

  /// 是否已完成初始安全設定（包括跳過）
  Future<bool> isSetupCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_setupCompletedKey) ?? false;
  }

  /// 標記安全設定已完成
  Future<void> markSetupCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_setupCompletedKey, true);
  }

  /// 是否啟用了安全鎖定（PIN 碼）
  Future<bool> isSecurityEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_securityEnabledKey) ?? false;
  }

  /// 是否啟用生物辨識
  Future<bool> isBiometricEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_biometricEnabledKey) ?? false;
  }

  /// 設定 PIN 碼
  Future<void> setPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    final hash = _hashValue(pin);
    await prefs.setString(_pinHashKey, hash);
    await prefs.setBool(_securityEnabledKey, true);
  }

  /// 設定備用密碼
  Future<void> setBackupPassword(String password) async {
    final prefs = await SharedPreferences.getInstance();
    final hash = _hashValue(password);
    await prefs.setString(_backupPasswordHashKey, hash);
  }

  /// 是否有設定備用密碼
  Future<bool> hasBackupPassword() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_backupPasswordHashKey) != null;
  }

  /// 啟用/停用生物辨識
  Future<void> setBiometricEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_biometricEnabledKey, enabled);
  }

  /// 驗證 PIN 碼
  Future<bool> verifyPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    final savedHash = prefs.getString(_pinHashKey);
    if (savedHash == null) return false;
    return _hashValue(pin) == savedHash;
  }

  /// 驗證備用密碼
  Future<bool> verifyBackupPassword(String password) async {
    final prefs = await SharedPreferences.getInstance();
    final savedHash = prefs.getString(_backupPasswordHashKey);
    if (savedHash == null) return false;
    return _hashValue(password) == savedHash;
  }

  /// 停用安全鎖定
  Future<void> disableSecurity() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_securityEnabledKey, false);
    await prefs.remove(_pinHashKey);
    await prefs.remove(_backupPasswordHashKey);
    await prefs.setBool(_biometricEnabledKey, false);
  }

  /// 修改 PIN 碼
  Future<bool> changePin(String oldPin, String newPin) async {
    if (await verifyPin(oldPin)) {
      await setPin(newPin);
      return true;
    }
    return false;
  }

  /// 設定應用程式帳號密碼
  Future<void> setAppCredentials(String username, String password) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_appUsernameKey, username.trim());
    await prefs.setString(_appPasswordHashKey, _hashValue(password));
    await prefs.setBool(_securityEnabledKey, true);
  }

  /// 是否已設定帳號密碼
  Future<bool> hasAppCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_appPasswordHashKey) != null;
  }

  /// 取得已設定的使用者名稱（用於顯示）
  Future<String?> getAppUsername() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_appUsernameKey);
  }

  /// 驗證帳號密碼
  Future<bool> verifyAppCredentials(String username, String password) async {
    final prefs = await SharedPreferences.getInstance();
    final savedUsername = prefs.getString(_appUsernameKey);
    final savedHash = prefs.getString(_appPasswordHashKey);
    if (savedUsername == null || savedHash == null) return false;
    return savedUsername.trim() == username.trim() &&
        _hashValue(password) == savedHash;
  }

  /// 清除帳號密碼設定
  Future<void> clearAppCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_appUsernameKey);
    await prefs.remove(_appPasswordHashKey);
  }

  /// Hash 值計算
  String _hashValue(String value) {
    final bytes = utf8.encode('${value}_tiprow_personal_salt_2024');
    return sha256.convert(bytes).toString();
  }
}
