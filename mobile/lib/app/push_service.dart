import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/network/api_client.dart';
import '../core/routing/app_router.dart';
import '../core/routing/routes.dart';
import '../features/messaging/data/messaging_repository_impl.dart';

/// Called by the OS when a push arrives while the app is closed or in the
/// background. The alert itself is shown by the OS from the push's
/// `notification` part (title / text set by the server, the Meetedia sounds),
/// so nothing has to run here — the app just has to be allowed to start.
@pragma('vm:entry-point')
Future<void> meetediaBackgroundPush(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
}

/// Push notifications (v0.60): alerts arrive within seconds even when the app is
/// closed — messages, matches, likes and account notices.
///
///  - The server sends high-priority FCM / APNs alerts (grouped per chat) to every
///    signed-in device; this registers the device's token after sign-in and
///    whenever the OS rotates it (PUT /v1/auth/push-token).
///  - While the app is open, a message from the chat on screen is not shown as an
///    alert (it is already there); anything else appears as a local notification.
///  - Tapping an alert opens the chat (or the notifications page).
///
/// Needs the Firebase project files (google-services.json, GoogleService-Info.plist)
/// in the native projects; without them this stays off and the app works as before.
class PushService {
  PushService(this._ref);
  final Ref _ref;
  final _local = FlutterLocalNotificationsPlugin();
  bool _ready = false, _starting = false;
  StreamSubscription<String>? _tokenSub;

  static const _channels = [
    AndroidNotificationChannel('olfa_messages', 'Messages', importance: Importance.high, sound: RawResourceAndroidNotificationSound('olfa_message')),
    AndroidNotificationChannel('olfa_matches', 'Matches & likes', importance: Importance.high, sound: RawResourceAndroidNotificationSound('olfa_match')),
    AndroidNotificationChannel('olfa_general', 'Account & updates', importance: Importance.defaultImportance, sound: RawResourceAndroidNotificationSound('olfa_notification')),
  ];

  /// After sign-in (asks the OS for permission once; iOS shows its own prompt).
  Future<void> start() async {
    if (_ready || _starting || !useApi || kIsWeb) return;
    _starting = true;
    try {
      await Firebase.initializeApp();
    } catch (_) {
      _starting = false;
      return; // no Firebase configuration in this build: alerts stay off
    }
    _ready = true;
    FirebaseMessaging.onBackgroundMessage(meetediaBackgroundPush);
    final fm = FirebaseMessaging.instance;
    await fm.requestPermission(alert: true, badge: true, sound: true);
    // iOS: while the app is open, alerts come through onMessage below (so the open chat can be skipped)
    await fm.setForegroundNotificationPresentationOptions(alert: false, badge: true, sound: false);

    final android = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    for (final c in _channels) {
      await android?.createNotificationChannel(c);
    }
    await _local.initialize(
      const InitializationSettings(android: AndroidInitializationSettings('@drawable/ic_notification'), iOS: DarwinInitializationSettings()),
      onDidReceiveNotificationResponse: (r) => _open(r.payload),
    );

    final token = await fm.getToken();
    if (token != null) await _register(token);
    _tokenSub = fm.onTokenRefresh.listen(_register);

    FirebaseMessaging.onMessage.listen(_foreground);
    FirebaseMessaging.onMessageOpenedApp.listen((m) => _open(m.data['conversationId'] as String?));
    final initial = await fm.getInitialMessage(); // the app was started by tapping an alert
    if (initial != null) _open(initial.data['conversationId'] as String?);
  }

  Future<void> _register(String token) async {
    try {
      await _ref.read(apiClientProvider).dio.put<void>('/auth/push-token', data: {'fcmToken': token});
    } catch (_) {
      // retried at the next start / token refresh
    }
  }

  /// The app is open: skip the alert for the chat on screen, show the rest.
  Future<void> _foreground(RemoteMessage m) async {
    final conv = m.data['conversationId'] as String?;
    if (conv != null && _ref.read(openConversationProvider) == conv) return;
    final n = m.notification;
    if (n == null) return;
    final channel = (m.data['type'] as String? ?? '').contains('message') || (m.data['type'] as String? ?? '').contains('photo') || (m.data['type'] as String? ?? '').contains('voice') || (m.data['type'] as String? ?? '').contains('file')
        ? _channels[0]
        : (m.data['type'] as String? ?? '').contains('match') || (m.data['type'] as String? ?? '').contains('like') || (m.data['type'] as String? ?? '').contains('compliment')
            ? _channels[1]
            : _channels[2];
    await _local.show(
      conv?.hashCode ?? m.hashCode,
      n.title,
      n.body,
      NotificationDetails(
        android: AndroidNotificationDetails(channel.id, channel.name, importance: channel.importance, priority: Priority.high, sound: channel.sound, tag: conv),
        iOS: DarwinNotificationDetails(threadIdentifier: conv),
      ),
      payload: conv,
    );
  }

  void _open(String? conversationId) {
    final router = _ref.read(routerProvider);
    router.push(conversationId != null && conversationId.isNotEmpty ? Routes.chatWith(conversationId) : Routes.notifications);
  }

  Future<void> stop() async {
    await _tokenSub?.cancel();
    if (_ready) {
      try {
        await FirebaseMessaging.instance.deleteToken(); // signed out: this phone stops receiving alerts
      } catch (_) {}
    }
  }
}

final pushServiceProvider = Provider<PushService>((ref) => PushService(ref));
