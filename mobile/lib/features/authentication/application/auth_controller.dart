import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/failure.dart';
import '../../../core/security/biometric_gateway.dart';
import '../../../shared/models/models.dart';
import '../../../shared/reference/phone_plan.dart';
import '../data/auth_repository_impl.dart';
import '../domain/auth_repository.dart';
import '../../account/account_type.dart';

class AuthState {
  const AuthState({
    this.country = const Country('AE', '+971', '🇦🇪', 'الإمارات العربية المتحدة', 'United Arab Emirates', 'AE', 'Émirats arabes unis'),
    this.nationalNumber = '',
    this.busy = false,
    this.failure,
    this.resendAt,
    this.attemptsLeft = 5,
    this.challenge,
    this.result,
    this.signIn = false,
  });

  final Country country;
  final String nationalNumber;
  final bool busy;
  final Failure? failure;
  final DateTime? resendAt;
  final int attemptsLeft;
  final OtpChallenge? challenge;
  final AuthResult? result;

  /// Sign in (existing account) or sign up (new account). Same SMS code either
  /// way; it only changes the wording and where a new number goes afterwards.
  final bool signIn;

  String get e164 => checkPhone(country.iso, country.dial, nationalNumber).e164 ?? '${country.dial}${nationalNumber.replaceAll(RegExp(r'\D'), '')}';

  /// Masked for display: +971 50 *** **67
  String get masked {
    final d = checkPhone(country.iso, country.dial, nationalNumber).national ?? nationalNumber.replaceAll(RegExp(r'\D'), '');
    if (d.length < 4) return '${country.dial} $d';
    return '${country.dial} ${d.substring(0, 2)} *** **${d.substring(d.length - 2)}';
  }

  AuthState copyWith({Country? country, String? nationalNumber, bool? busy, Failure? Function()? failure, DateTime? resendAt, int? attemptsLeft, OtpChallenge? challenge, AuthResult? result, bool? signIn}) => AuthState(
        country: country ?? this.country,
        nationalNumber: nationalNumber ?? this.nationalNumber,
        busy: busy ?? this.busy,
        failure: failure != null ? failure() : this.failure,
        resendAt: resendAt ?? this.resendAt,
        attemptsLeft: attemptsLeft ?? this.attemptsLeft,
        challenge: challenge ?? this.challenge,
        result: result ?? this.result,
        signIn: signIn ?? this.signIn,
      );
}

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() => const AuthState();

  void setIntent({required bool signIn}) {
    if (state.signIn != signIn) state = state.copyWith(signIn: signIn, failure: () => null);
  }

  void setCountry(Country c) => state = state.copyWith(country: c, failure: () => null);
  void setNumber(String n) => state = state.copyWith(nationalNumber: n, failure: () => null);

  /// Same plan and same rules as the server: right length and a mobile prefix
  /// for the chosen country, with that country's own calling code.
  PhoneCheck get phoneCheck => checkPhone(state.country.iso, state.country.dial, state.nationalNumber);
  bool get phoneValid => phoneCheck.ok;

  /// Returns true on success. Guards against double submission.
  Future<bool> requestOtp() async {
    if (state.busy) return false;
    final now = DateTime.now();
    if (state.resendAt != null && now.isBefore(state.resendAt!)) return false;
    state = state.copyWith(busy: true, failure: () => null);
    try {
      final c = await ref.read(authRepositoryProvider).requestOtp(country: state.country, nationalNumber: state.nationalNumber);
      state = state.copyWith(busy: false, challenge: c, resendAt: DateTime.now().add(c.resendAfter), attemptsLeft: 5);
      return true;
    } on OtpRateLimitedFailure catch (f) {
      state = state.copyWith(busy: false, failure: () => f, resendAt: DateTime.now().add(f.retryAfter));
      return false;
    } on Failure catch (f) {
      state = state.copyWith(busy: false, failure: () => f);
      return false;
    }
  }

  /// Face ID / fingerprint: the OS check first, then the device secret.
  /// Returns false when cancelled or refused (the failure says why).
  Future<bool> signInWithBiometrics(String reason) async {
    if (state.busy) return false;
    if (!await ref.read(biometricGatewayProvider).authenticate(reason)) return false;
    state = state.copyWith(busy: true, failure: () => null);
    try {
      final r = await ref.read(authRepositoryProvider).biometricLogin();
      ref.read(accountTypeProvider.notifier).set(r.accountType ?? (r.profileComplete ? AccountType.member : null));
      state = state.copyWith(busy: false, result: r);
      return true;
    } on Failure catch (f) {
      ref.invalidate(biometricStatusProvider);
      state = state.copyWith(busy: false, failure: () => f);
      return false;
    }
  }

  Future<bool> verify(String code) async {
    final c = state.challenge;
    if (state.busy || code.length != 6 || c == null) return false;
    state = state.copyWith(busy: true, failure: () => null);
    try {
      final r = await ref.read(authRepositoryProvider).verifyOtp(c, code);
      ref.read(accountTypeProvider.notifier).set(r.accountType ?? (r.profileComplete ? AccountType.member : null));
      state = state.copyWith(busy: false, result: r);
      return true;
    } on InvalidOtpFailure catch (f) {
      state = state.copyWith(busy: false, failure: () => f, attemptsLeft: f.attemptsLeft);
      return false;
    } on Failure catch (f) {
      state = state.copyWith(busy: false, failure: () => f);
      return false;
    }
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);

/// What this device offers (Face ID / fingerprint) and whether quick sign-in is on.
final biometricStatusProvider = FutureProvider.autoDispose<({BiometricKind kind, bool enabled})>((ref) async {
  final kind = await ref.watch(biometricGatewayProvider).available();
  final enabled = kind != BiometricKind.none && await ref.watch(authRepositoryProvider).isBiometricEnabled();
  return (kind: kind, enabled: enabled);
});
