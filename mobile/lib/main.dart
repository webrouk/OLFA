import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app/app.dart';
import 'core/network/api_client.dart' show useApi;
import 'core/network/error_reporter.dart';
import 'core/security/screen_protection.dart';

void main() {
  // Release builds must talk to the real backend — never ship demo data.
  if (kReleaseMode && !useApi) {
    throw StateError('API_BASE_URL is required for release builds: --dart-define=API_BASE_URL=https://api.example.com');
  }
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  // Members' photos must not be captured (screenshots / recordings).
  unawaited(ScreenProtection.enable());
  // errors seen in the app go to the server's monitoring (kind, message, screen, version — nothing typed)
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    ErrorReporter.instance.report('error', details.exception, screen: details.library);
    previous?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    ErrorReporter.instance.report('crash', error);
    return false; // still reported to the platform as usual
  };
  unawaited(PackageInfo.fromPlatform().then((p) => ErrorReporter.instance.appVersion = p.version, onError: (_) {}));
  runApp(const ProviderScope(child: OlfaApp()));
}
