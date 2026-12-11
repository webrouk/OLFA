import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A fingerprint of this phone that survives reinstalling the app (Android
/// ANDROID_ID, iOS a Keychain id — see platform_assets/README.md), sent only as
/// SHA-256. The server keeps an HMAC of it to limit how many accounts one
/// device can create. null when the native part isn't there (web, tests).
class DeviceIdentity {
  const DeviceIdentity();
  static const _channel = MethodChannel('olfa/device');

  Future<String?> fingerprint() async {
    if (kIsWeb) return null;
    try {
      final src = await _channel.invokeMethod<String>('fingerprintSource');
      if (src == null || src.isEmpty) return null;
      return sha256.convert(utf8.encode('olfa-device-v1|$src')).toString();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
