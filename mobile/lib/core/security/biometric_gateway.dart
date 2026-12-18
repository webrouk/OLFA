import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

/// What the device offers for quick sign-in.
enum BiometricKind { none, face, fingerprint, other }

/// The only place that talks to the OS biometric prompt (Face ID / Touch ID /
/// Android BiometricPrompt). The face or fingerprint never leaves the device:
/// the OS answers yes or no, and only then is the device secret read.
abstract interface class BiometricGateway {
  Future<BiometricKind> available();

  /// Shows the system prompt; true only on a successful check.
  Future<bool> authenticate(String reason);
}

class LocalAuthBiometricGateway implements BiometricGateway {
  final _auth = LocalAuthentication();

  @override
  Future<BiometricKind> available() async {
    if (kIsWeb) return BiometricKind.none;
    try {
      if (!await _auth.isDeviceSupported() || !await _auth.canCheckBiometrics) return BiometricKind.none;
      final kinds = await _auth.getAvailableBiometrics();
      if (kinds.contains(BiometricType.face)) return BiometricKind.face;
      if (kinds.contains(BiometricType.fingerprint)) return BiometricKind.fingerprint;
      return kinds.isEmpty ? BiometricKind.none : BiometricKind.other;
    } on PlatformException {
      return BiometricKind.none;
    }
  }

  @override
  Future<bool> authenticate(String reason) async {
    try {
      // biometrics only (no device passcode fallback): the passcode is not the member
      return await _auth.authenticate(localizedReason: reason, options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true));
    } on PlatformException catch (e) {
      debugPrint('biometric: ${e.code}');
      return false;
    }
  }
}

final biometricGatewayProvider = Provider<BiometricGateway>((_) => LocalAuthBiometricGateway());
