import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';

/// Sends errors seen in the app to the server's monitoring (grouped with the
/// server's own errors, in the developer's daily report). Only the kind, a
/// short message, the screen and the version — never what the person typed;
/// phone numbers and e-mails are masked again on the server. At most 10 a
/// session, each distinct message once. Nothing is sent in demo mode.
class ErrorReporter {
  ErrorReporter._();
  static final instance = ErrorReporter._();

  final _seen = <String>{};
  int _sent = 0;
  String appVersion = '';

  void report(String kind, Object error, {String? screen}) {
    if (!useApi || _sent >= 10) return;
    final message = error.toString().split('\n').first.trim();
    if (message.isEmpty || !_seen.add('$kind|$message')) return;
    _sent++;
    unawaited(_post(kind, message.length > 300 ? message.substring(0, 300) : message, screen));
  }

  Future<void> _post(String kind, String message, String? screen) async {
    try {
      await Dio(BaseOptions(baseUrl: '$apiBaseUrl/v1', connectTimeout: const Duration(seconds: 8), receiveTimeout: const Duration(seconds: 8))).post<void>('/telemetry/app-error', data: {
        'kind': kind,
        'message': message,
        if (screen != null) 'screen': screen.length > 60 ? screen.substring(0, 60) : screen,
        'platform': kIsWeb ? 'web' : (Platform.isIOS ? 'ios' : 'android'),
        if (appVersion.isNotEmpty) 'appVersion': appVersion,
      });
    } catch (_) {
      // reporting never bothers the person
    }
  }
}
