import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';

import '../../../core/network/api_client.dart';
import '../../../core/errors/failure.dart';
import '../../../core/network/api_errors.dart';
import '../../../core/security/secure_store.dart';
import '../../../shared/models/models.dart';
import '../../../shared/services/demo_backend.dart';
import '../domain/auth_repository.dart';
import '../../../core/security/device_identity.dart';

class ApiAuthRepository implements AuthRepository {
  ApiAuthRepository(this._api, this._store);
  final ApiClient _api;
  final SecureStore _store;

  @override
  Future<OtpChallenge> requestOtp({required Country country, required String nationalNumber}) => guard(() async {
        final r = await _api.dio.post<Map<String, dynamic>>(
          '/auth/otp/request',
          data: {'dialCode': country.dial, 'nationalNumber': nationalNumber, 'country': country.iso, 'deviceId': await _store.deviceId()},
          options: ApiClient.public(),
        );
        final d = r.data!;
        return OtpChallenge(
          id: d['challengeId'] as String,
          expiresIn: Duration(seconds: (d['expiresInSeconds'] as num).toInt()),
          resendAfter: Duration(seconds: (d['resendAfterSeconds'] as num).toInt()),
        );
      });

  @override
  Future<AuthResult> verifyOtp(OtpChallenge challenge, String code) => guard(() async {
        final r = await _api.dio.post<Map<String, dynamic>>(
          '/auth/otp/verify',
          data: {
            'challengeId': challenge.id,
            'code': code,
            'deviceId': await _store.deviceId(),
            'deviceFp': await const DeviceIdentity().fingerprint(), // hashed; limits accounts per device
            'platform': kIsWeb ? 'web' : (Platform.isIOS ? 'ios' : 'android'),
            'timezone': await _timezone(), // IANA, e.g. Asia/Dubai — quotas reset at local midnight
          }..removeWhere((_, v) => v == null),
          options: ApiClient.public(),
        );
        final d = r.data!;
        await _store.saveTokens(access: d['accessToken'] as String, refresh: d['refreshToken'] as String);
        return AuthResult(
          isNewUser: d['isNewUser'] as bool,
          accountStatus: d['accountStatus'] as String,
          profileComplete: d['profileComplete'] as bool,
          accountType: AccountType.fromApi(d['accountType'] as String?),
        );
      });

  Future<String?> _timezone() async {
    try {
      return await FlutterTimezone.getLocalTimezone();
    } catch (_) {
      return null; // server falls back to UTC
    }
  }

  @override
  Future<void> logout() async {
    try {
      await _api.dio.post<void>('/auth/logout');
    } finally {
      await _store.clear();
    }
  }

  @override
  Future<({String e164, String iso})?> myPhone() => guard(() async {
        final me = (await _api.dio.get<Map<String, dynamic>>('/me')).data!;
        final p = me['phone'] as String?;
        return p == null ? null : (e164: p, iso: (me['phoneCountry'] as String?) ?? 'ZZ');
      });

  @override
  Future<OtpChallenge> requestPhoneChange({required Country country, required String nationalNumber}) => guard(() async {
        final r = await _api.dio.post<Map<String, dynamic>>(
          '/auth/phone/change',
          data: {'dialCode': country.dial, 'nationalNumber': nationalNumber, 'country': country.iso, 'deviceId': await _store.deviceId()},
        );
        final d = r.data!;
        return OtpChallenge(
          id: d['challengeId'] as String,
          expiresIn: Duration(seconds: (d['expiresInSeconds'] as num).toInt()),
          resendAfter: Duration(seconds: (d['resendAfterSeconds'] as num).toInt()),
        );
      });

  @override
  Future<String> confirmPhoneChange(OtpChallenge challenge, String code) => guard(() async {
        final r = await _api.dio.post<Map<String, dynamic>>(
          '/auth/phone/confirm',
          data: {'challengeId': challenge.id, 'code': code, 'deviceId': await _store.deviceId()},
        );
        return r.data!['phone'] as String;
      });

  @override
  Future<void> enableBiometric() => guard(() async {
        final r = await _api.dio.post<Map<String, dynamic>>('/auth/biometric');
        await _store.writeBiometricSecret(r.data!['secret'] as String);
      });

  @override
  Future<void> disableBiometric() async {
    try {
      await guard(() => _api.dio.delete<void>('/auth/biometric'));
    } finally {
      await _store.clearBiometricSecret();
    }
  }

  @override
  Future<bool> isBiometricEnabled() => _store.hasBiometricSecret();

  @override
  Future<AuthResult> biometricLogin() async {
    final secret = await _store.readBiometricSecret();
    if (secret == null) throw const UnauthorizedFailure();
    try {
      return await guard(() async {
        final r = await _api.dio.post<Map<String, dynamic>>(
          '/auth/biometric/login',
          data: {'deviceId': await _store.deviceId(), 'secret': secret, 'platform': Platform.isIOS ? 'ios' : 'android'},
          options: ApiClient.public(),
        );
        final d = r.data!;
        await _store.saveTokens(access: d['accessToken'] as String, refresh: d['refreshToken'] as String);
        await _store.writeBiometricSecret(d['secret'] as String); // rotated on every use
        return AuthResult(
          isNewUser: false,
          accountStatus: d['accountStatus'] as String,
          profileComplete: d['profileComplete'] as bool,
          accountType: AccountType.fromApi(d['accountType'] as String?),
        );
      });
    } on UnauthorizedFailure {
      await _store.clearBiometricSecret(); // expired, turned off elsewhere, or another device
      rethrow;
    }
  }
}

class DemoAuthRepository implements AuthRepository {
  DemoAuthRepository(this._b);
  final DemoBackend _b;

  @override
  Future<OtpChallenge> requestOtp({required Country country, required String nationalNumber}) async {
    await _b.requestOtp('${country.dial}${nationalNumber.replaceAll(RegExp(r'\D'), '')}');
    return const OtpChallenge(id: 'demo', expiresIn: Duration(minutes: 5), resendAfter: Duration(seconds: 45));
  }

  @override
  Future<AuthResult> verifyOtp(OtpChallenge challenge, String code) async {
    await _b.verifyOtp(code);
    return const AuthResult(isNewUser: true, accountStatus: 'PENDING_VERIFICATION', profileComplete: false);
  }

  @override
  Future<void> logout() async {}

  String _demoPhone = '+971501234567';
  String _demoIso = 'AE';
  String? _pending;

  @override
  Future<({String e164, String iso})?> myPhone() async => (e164: _demoPhone, iso: _demoIso);

  @override
  Future<OtpChallenge> requestPhoneChange({required Country country, required String nationalNumber}) async {
    _pending = '${country.dial}${nationalNumber.replaceAll(RegExp(r'\D'), '').replaceFirst(RegExp(r'^0+'), '')}';
    _demoIso = country.iso;
    await _b.requestOtp(_pending!);
    return const OtpChallenge(id: 'demo-phone', expiresIn: Duration(minutes: 3), resendAfter: Duration(seconds: 45));
  }

  @override
  Future<String> confirmPhoneChange(OtpChallenge challenge, String code) async {
    await _b.verifyOtp(code);
    _demoPhone = _pending ?? _demoPhone;
    return _demoPhone;
  }

  // Demo: the secret lives in memory only, like the rest of the demo account.
  bool _bio = false;

  @override
  Future<void> enableBiometric() async => _bio = true;

  @override
  Future<void> disableBiometric() async => _bio = false;

  @override
  Future<bool> isBiometricEnabled() async => _bio;

  @override
  Future<AuthResult> biometricLogin() async {
    if (!_bio) throw const UnauthorizedFailure();
    return const AuthResult(isNewUser: false, accountStatus: 'ACTIVE', profileComplete: true, accountType: AccountType.member);
  }
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => useApi ? ApiAuthRepository(ref.watch(apiClientProvider), ref.watch(secureStoreProvider)) : DemoAuthRepository(ref.watch(demoBackendProvider)),
);
