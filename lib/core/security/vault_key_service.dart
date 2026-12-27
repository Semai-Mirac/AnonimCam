import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// AES-256 kasa anahtarını ve yedek uygulama PIN özetini
/// Android Keystore / iOS Keychain (`flutter_secure_storage`) içinde saklar.
class VaultKeyService {
  VaultKeyService({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock_this_device,
              ),
            );

  static const String _masterKeyName = 'anonimcam_vault_aes256_v1';
  static const String _pinHashName = 'anonimcam_vault_pin_hash_v1';
  static const String _pinSaltName = 'anonimcam_vault_pin_salt_v1';

  final FlutterSecureStorage _storage;
  Uint8List? _cachedKey;

  /// 32 baytlık (256-bit) anahtarı Keystore/Keychain'den okur; ilk açılışta üretir.
  Future<Uint8List> getOrCreateMasterKey() async {
    if (_cachedKey != null) return _cachedKey!;

    final existing = await _storage.read(key: _masterKeyName);
    if (existing != null && existing.isNotEmpty) {
      final decoded = base64Decode(existing);
      if (decoded.length == 32) {
        _cachedKey = Uint8List.fromList(decoded);
        return _cachedKey!;
      }
    }

    final rng = Random.secure();
    final fresh = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      fresh[i] = rng.nextInt(256);
    }
    await _storage.write(key: _masterKeyName, value: base64Encode(fresh));
    _cachedKey = fresh;
    return fresh;
  }

  /// Cihazda sistem biyometrik / ekran kilidi yoksa kullanılacak uygulama içi PIN kayıtlı mı?
  Future<bool> hasFallbackPin() async {
    final hash = await _storage.read(key: _pinHashName);
    return hash != null && hash.isNotEmpty;
  }

  /// 4-6 haneli PIN'i PBKDF2-HMAC-SHA256 ile türeterek güvenli depoya yazar.
  Future<void> setFallbackPin(String pin) async {
    final rng = Random.secure();
    final salt = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      salt[i] = rng.nextInt(256);
    }
    final derived = await _derivePin(pin, salt);
    await _storage.write(key: _pinSaltName, value: base64Encode(salt));
    await _storage.write(key: _pinHashName, value: base64Encode(derived));
  }

  /// Girilen PIN'i sabit zamanda doğrular.
  Future<bool> verifyFallbackPin(String pin) async {
    final saltB64 = await _storage.read(key: _pinSaltName);
    final hashB64 = await _storage.read(key: _pinHashName);
    if (saltB64 == null || hashB64 == null) return false;
    final salt = base64Decode(saltB64);
    final expected = base64Decode(hashB64);
    final actual = await _derivePin(pin, salt);
    if (actual.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual[i] ^ expected[i];
    }
    return diff == 0;
  }

  Future<Uint8List> _derivePin(String pin, List<int> salt) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 60000,
      bits: 256,
    );
    final key = await pbkdf2.deriveKeyFromPassword(
      password: pin,
      nonce: salt,
    );
    return Uint8List.fromList(await key.extractBytes());
  }
}
