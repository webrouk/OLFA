import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Keeps conversations out of screenshots and screen recordings.
///
/// Android: FLAG_SECURE on the window while a chat is open — screenshots and
/// recordings come out black, and the app preview in "recent apps" is blank.
/// iOS does not let an app block screenshots: the chat is hidden behind a
/// cover while the screen is being recorded or mirrored, and a screenshot is
/// reported here so the app can remind the person ([screenshots]).
/// The native side lives in platform_assets/android|ios (ScreenGuard), on the
/// "olfa/screen_guard" channel; without it every call is a harmless no-op.
abstract interface class ScreenGuard {
  Future<void> protect(bool on);

  /// Fires when the person takes a screenshot while protection is on (iOS).
  Stream<void> get screenshots;

  /// True while the screen is recorded or mirrored (iOS) — the chat is covered.
  ValueListenable<bool> get captured;
}

class MethodChannelScreenGuard implements ScreenGuard {
  MethodChannelScreenGuard() {
    _ch.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'screenshotTaken':
          _shots.add(null);
        case 'captureChanged':
          _captured.value = call.arguments == true;
      }
    });
  }
  static const _ch = MethodChannel('olfa/screen_guard');
  final _shots = StreamController<void>.broadcast();
  final _captured = ValueNotifier<bool>(false);
  int _holders = 0;

  @override
  Future<void> protect(bool on) async {
    // nested chats (chat → profile → chat) keep protection until the last one closes
    _holders = (_holders + (on ? 1 : -1)).clamp(0, 1 << 20).toInt();
    try {
      await _ch.invokeMethod<void>('secure', _holders > 0);
    } on MissingPluginException {
      // not wired on this platform build (web, tests): nothing to do
    } on PlatformException catch (e) {
      debugPrint('screen guard: ${e.message}');
    }
  }

  @override
  Stream<void> get screenshots => _shots.stream;

  @override
  ValueListenable<bool> get captured => _captured;
}

final screenGuardProvider = Provider<ScreenGuard>((ref) => MethodChannelScreenGuard());
