import '../../../shared/models/models.dart';

class OtpChallenge {
  const OtpChallenge({required this.id, required this.expiresIn, required this.resendAfter});
  final String id;
  final Duration expiresIn;
  final Duration resendAfter;
}

class AuthResult {
  const AuthResult({required this.isNewUser, required this.accountStatus, required this.profileComplete, this.accountType});
  final bool isNewUser;
  final String accountStatus; // PENDING_VERIFICATION | ACTIVE | REJECTED | …
  final bool profileComplete;

  /// Null until chosen during sign-up.
  final AccountType? accountType;
}

abstract interface class AuthRepository {
  /// POST /v1/auth/otp/request
  Future<OtpChallenge> requestOtp({required Country country, required String nationalNumber});

  /// POST /v1/auth/otp/verify — stores the session tokens on success.
  Future<AuthResult> verifyOtp(OtpChallenge challenge, String code);

  Future<void> logout();

  /// The signed-in member's own number (E.164) and its country (GET /v1/me).
  Future<({String e164, String iso})?> myPhone();

  /// POST /v1/auth/phone/change — a code goes to the NEW number; the account
  /// keeps the old number until the code is confirmed.
  Future<OtpChallenge> requestPhoneChange({required Country country, required String nationalNumber});

  /// POST /v1/auth/phone/confirm — the new number becomes the account's; other
  /// devices are signed out. Returns the new number (E.164).
  Future<String> confirmPhoneChange(OtpChallenge challenge, String code);

  /// Turns Face ID / fingerprint sign-in on for this device (signed in) and
  /// keeps the device secret in secure storage.
  Future<void> enableBiometric();

  /// Turns it off on this device (server + local secret).
  Future<void> disableBiometric();

  /// Signs in with the stored device secret (after the OS check). Throws
  /// [UnauthorizedFailure] when the server no longer accepts it — the secret
  /// is then removed and the SMS code is needed.
  Future<AuthResult> biometricLogin();

  /// Whether this device holds a biometric sign-in secret.
  Future<bool> isBiometricEnabled();
}
