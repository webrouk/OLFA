import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_auth/smart_auth.dart';

import '../network/api_client.dart';

/// Reads the sign-in code from the incoming SMS so it fills itself in.
///
/// - Android: SMS User Consent API — the system shows the message and asks once
///   ("Allow Meetedia to read this message?"); no SMS permission is requested.
/// - iOS: the keyboard offers the code from Messages (the field has
///   `AutofillHints.oneTimeCode`); there is nothing to listen to here.
/// - Demo build: the demo code is filled in after a moment, like a real SMS.
abstract interface class SmsCodeGateway {
  /// Completes with the 6-digit code, or null (timeout, declined, unsupported).
  Future<String?> listen();
  Future<void> cancel();
}

class _AndroidSmsCodeGateway implements SmsCodeGateway {
  final _auth = SmartAuth();
  final _six = RegExp(r'(?<!\d)\d{6}(?!\d)');

  @override
  Future<String?> listen() async {
    try {
      final r = await _auth.getSmsCode(useUserConsentApi: true);
      if (!r.succeed) return null;
      final code = r.code ?? _six.firstMatch(r.sms ?? '')?.group(0);
      return code != null && code.length == 6 ? code : null;
    } catch (e) {
      debugPrint('sms autofill: $e');
      return null;
    }
  }

  @override
  Future<void> cancel() async {
    try {
      await _auth.removeSmsListener();
    } catch (_) {}
  }
}

class _NoSmsCodeGateway implements SmsCodeGateway {
  @override
  Future<String?> listen() async => null;
  @override
  Future<void> cancel() async {}
}

class _DemoSmsCodeGateway implements SmsCodeGateway {
  bool _cancelled = false;
  @override
  Future<String?> listen() async {
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    return _cancelled ? null : '246810';
  }

  @override
  Future<void> cancel() async => _cancelled = true;
}

final smsCodeGatewayProvider = Provider.autoDispose<SmsCodeGateway>((ref) {
  final SmsCodeGateway g = !useApi
      ? _DemoSmsCodeGateway()
      : (!kIsWeb && Platform.isAndroid ? _AndroidSmsCodeGateway() : _NoSmsCodeGateway());
  ref.onDispose(g.cancel);
  return g;
});
