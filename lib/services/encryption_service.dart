import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';

/// Encryption service for secure data transmission
/// Uses user token to derive a unique encryption key
/// Same algorithm is used on backend for decryption
class EncryptionService {
  static final EncryptionService _instance = EncryptionService._internal();
  factory EncryptionService() => _instance;
  EncryptionService._internal();

  Uint8List? _encryptionKey;
  String? _userId;

  /// Initialize encryption with user credentials
  /// This generates a unique key based on user token
  void initialize(String userId, String token) {
    _userId = userId;
    _encryptionKey = _deriveKey(userId, token);
  }

  /// Clear encryption key on logout
  void clear() {
    _encryptionKey = null;
    _userId = null;
  }

  /// Check if encryption is initialized
  bool get isInitialized => _encryptionKey != null;

  /// Derive encryption key from user credentials
  /// Uses HMAC-SHA256 for key derivation
  Uint8List _deriveKey(String userId, String token) {
    // Salt based on app identifier (constant, embedded in binary)
    const appSalt = 'TiprowSecure2024!@#\$%^&*()_+';

    // Combine user ID, token and salt
    final input = '$userId:$token:$appSalt';

    // Use HMAC-SHA256 to derive a 256-bit key
    final hmac = Hmac(sha256, utf8.encode(appSalt));
    final digest = hmac.convert(utf8.encode(input));

    return Uint8List.fromList(digest.bytes);
  }

  /// Encrypt data for transmission
  /// Returns base64-encoded encrypted data with IV prepended
  String encrypt(String plainText) {
    if (_encryptionKey == null) {
      throw Exception('Encryption not initialized');
    }

    // Generate random IV (16 bytes)
    final iv = _generateIV();

    // XOR-based encryption with key (simple but effective for our use case)
    // For production, consider using pointycastle for AES-GCM
    final plainBytes = utf8.encode(plainText);
    final encrypted = _xorEncrypt(plainBytes, _encryptionKey!, iv);

    // Prepend IV to encrypted data
    final combined = Uint8List(iv.length + encrypted.length);
    combined.setRange(0, iv.length, iv);
    combined.setRange(iv.length, combined.length, encrypted);

    return base64Encode(combined);
  }

  /// Decrypt data received from server
  String decrypt(String encryptedBase64) {
    if (_encryptionKey == null) {
      throw Exception('Encryption not initialized');
    }

    final combined = base64Decode(encryptedBase64);

    // Extract IV (first 16 bytes)
    final iv = Uint8List.sublistView(combined, 0, 16);
    final encrypted = Uint8List.sublistView(combined, 16);

    // Decrypt
    final decrypted = _xorEncrypt(encrypted, _encryptionKey!, iv);

    return utf8.decode(decrypted);
  }

  /// XOR-based encryption/decryption
  /// Uses key expansion with IV for better security
  Uint8List _xorEncrypt(Uint8List data, Uint8List key, Uint8List iv) {
    final result = Uint8List(data.length);
    final expandedKey = _expandKey(key, iv, data.length);

    for (int i = 0; i < data.length; i++) {
      result[i] = data[i] ^ expandedKey[i];
    }

    return result;
  }

  /// Expand key to match data length using HMAC-based key expansion
  Uint8List _expandKey(Uint8List key, Uint8List iv, int length) {
    final expanded = <int>[];
    var counter = 0;

    while (expanded.length < length) {
      // Create block using HMAC(key, iv || counter)
      final hmac = Hmac(sha256, key);
      final input = Uint8List(iv.length + 4);
      input.setRange(0, iv.length, iv);
      input.buffer.asByteData().setInt32(iv.length, counter, Endian.big);

      final digest = hmac.convert(input);
      expanded.addAll(digest.bytes);
      counter++;
    }

    return Uint8List.fromList(expanded.sublist(0, length));
  }

  /// Generate random 16-byte IV
  Uint8List _generateIV() {
    final random = Random.secure();
    return Uint8List.fromList(
      List.generate(16, (_) => random.nextInt(256)),
    );
  }

  /// Create encrypted payload for API requests
  Map<String, dynamic> encryptPayload(Map<String, dynamic> data) {
    final jsonData = jsonEncode(data);
    return {
      'encrypted': encrypt(jsonData),
      'user_id': _userId,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };
  }

  /// Decrypt payload from API response
  Map<String, dynamic> decryptPayload(Map<String, dynamic> response) {
    if (response.containsKey('encrypted')) {
      final decrypted = decrypt(response['encrypted'] as String);
      return jsonDecode(decrypted) as Map<String, dynamic>;
    }
    return response;
  }

  /// Hash sensitive data (one-way, for verification)
  String hashData(String data) {
    final bytes = utf8.encode(data);
    final digest = sha256.convert(bytes);
    return digest.toString();
  }
}
