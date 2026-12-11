import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/location/application/location_refresher.dart';
import '../features/matching/data/matching_repository_impl.dart';
import '../features/messaging/data/messaging_repository_impl.dart';
import '../features/notifications/data/notifications_repository.dart';
import '../features/people_map/data/people_map_repository.dart';
import '../features/profile/application/profile_controllers.dart';
import '../features/subscriptions/application/entitlements_controller.dart';

/// Keeps the open app current without pull-to-refresh (v0.60):
///  - the server's `sync` events ("likes changed", "a match", "the map around you
///    moved" …) refresh only the part of the app they name, at once;
///  - coming back to the app reconnects the chat socket straight away, refreshes
///    badges and lists, and updates the member's approximate area when they moved
///    (only if allowed, see [LocationRefresher]).
/// Messages themselves arrive live on the chat socket (and as push alerts when the
/// app is closed).
class AppLive extends Notifier<DateTime?> with WidgetsBindingObserver {
  StreamSubscription<Set<String>>? _sub;
  DateTime? _pausedAt;

  @override
  DateTime? build() {
    WidgetsBinding.instance.addObserver(this);
    _sub = ref.watch(messagingRepositoryProvider).syncTopics().listen(_apply);
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(this);
      _sub?.cancel();
    });
    Future.microtask(_refreshArea);
    return null;
  }

  void _apply(Set<String> topics) {
    for (final t in topics) {
      switch (t) {
        case 'likes':
          ref.invalidate(likesReceivedProvider);
        case 'matches':
          ref.invalidate(matchesProvider);
          ref.invalidate(likesReceivedProvider);
        case 'notifications':
          ref.invalidate(notificationsProvider);
        case 'plan':
          ref.invalidate(entitlementsProvider);
        case 'profile':
          ref.invalidate(myProfileProvider);
        case 'map':
          // only when the map is open; quietly, the current map stays while the new one loads
          if (ref.exists(peopleMapProvider)) ref.read(peopleMapProvider.notifier).refresh();
        case 'conversations':
          ref.invalidate(conversationIndexProvider);
      }
    }
    state = DateTime.now(); // "updated just now" where a page shows it
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) _pausedAt ??= DateTime.now();
    if (s != AppLifecycleState.resumed) return;
    final away = _pausedAt == null ? Duration.zero : DateTime.now().difference(_pausedAt!);
    _pausedAt = null;
    final repo = ref.read(messagingRepositoryProvider);
    if (repo is ApiMessagingRepository) repo.resume(); // the OS may have closed the socket meanwhile
    if (away > const Duration(seconds: 20)) {
      // what may have changed while the app was in the background
      _apply({'notifications', 'likes', 'matches', 'conversations', 'map'});
    }
    unawaited(_refreshArea());
  }

  Future<void> _refreshArea() async {
    if (!ref.read(locationAutoProvider)) return;
    if (await ref.read(locationRefresherProvider).refresh() && ref.exists(peopleMapProvider)) ref.invalidate(peopleMapProvider);
  }
}

final appLiveProvider = NotifierProvider<AppLive, DateTime?>(AppLive.new);
