import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Tokens live only in Keychain / Android Keystore — never in prefs or logs.
class SecureStore {
  SecureStore(this._s);
  final FlutterSecureStorage _s;

  static const _access = 'olfa.access';
  static const _refresh = 'olfa.refresh';
  static const _device = 'olfa.device';
  static const _setupDraft = 'olfa.setupDraft';
  static const _returning = 'olfa.returning';
  static const _biometric = 'olfa.biometric';

  Future<String?> readAccessToken() => _s.read(key: _access);
  Future<String?> readRefreshToken() => _s.read(key: _refresh);

  Future<void> saveTokens({required String access, required String refresh}) async {
    await _s.write(key: _access, value: access);
    await _s.write(key: _refresh, value: refresh);
    await _s.write(key: _returning, value: '1');
  }

  /// Whether someone has signed in on this install before (kept after sign-out,
  /// so the app opens on "Sign in" instead of the sign-up intro). No phone number
  /// or account id is kept.
  Future<bool> hasSignedInBefore() async => await _s.read(key: _returning) == '1';

  /// Clears the session (and any unfinished sign-up answers) but keeps the install id.
  Future<void> clear() async {
    await _s.delete(key: _access);
    await _s.delete(key: _refresh);
    await _s.delete(key: _setupDraft);
  }

  /// Device secret for Face ID / fingerprint sign-in (read only after the OS
  /// biometric check; replaced on every use; kept after sign-out so the next
  /// sign-in can use it, removed when turned off or refused by the server).
  Future<String?> readBiometricSecret() => _s.read(key: _biometric);
  Future<void> writeBiometricSecret(String v) => _s.write(key: _biometric, value: v);
  Future<void> clearBiometricSecret() => _s.delete(key: _biometric);
  Future<bool> hasBiometricSecret() async => await _s.read(key: _biometric) != null;

  /// Unfinished sign-up answers (JSON), encrypted like the tokens.
  Future<String?> readSetupDraft() => _s.read(key: _setupDraft);
  Future<void> writeSetupDraft(String json) => _s.write(key: _setupDraft, value: json);
  Future<void> clearSetupDraft() => _s.delete(key: _setupDraft);

  /// Stable per-install id, used for device-bound OTP and sessions.
  Future<String> deviceId() async {
    final existing = await _s.read(key: _device);
    if (existing != null) return existing;
    final r = Random.secure();
    final id = 'd-${List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
    await _s.write(key: _device, value: id);
    return id;
  }
}

final secureStoreProvider = Provider<SecureStore>((_) => SecureStore(const FlutterSecureStorage()));
