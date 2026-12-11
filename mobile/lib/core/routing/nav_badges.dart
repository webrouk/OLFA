import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/matching/data/matching_repository_impl.dart';
import '../../features/messaging/data/messaging_repository_impl.dart';
import '../../shared/models/models.dart';

/// Badge counts on the bottom navigation, from real data only (0 = no badge).
/// Each count is a `select`, so the bar rebuilds only when a number changes.

/// Member tabs: 0 Explore · 1 the heart (likes + matches) · 2 Map · 3 Chat · 4 Menu.
final memberNavBadgesProvider = Provider.autoDispose<Map<int, int>>((ref) {
  final likes = ref.watch(likesReceivedProvider.select((v) => v.valueOrNull?.count ?? 0));
  final newMatches = ref.watch(matchesProvider.select((v) => v.valueOrNull?.where((m) => m.isNew && m.conversationId == null).length ?? 0));
  final unread = ref.watch(unreadMessagesProvider);
  // the heart covers likes received and new matches
  return {1: likes + newMatches, 3: unread};
});

/// Conversations with unread messages (not the number of messages: one badge per person).
final unreadMessagesProvider = Provider<int>(
  (ref) => ref.watch(conversationIndexProvider.select((v) => v.valueOrNull?.visible.where((c) => c.unread > 0).length ?? 0)),
);
