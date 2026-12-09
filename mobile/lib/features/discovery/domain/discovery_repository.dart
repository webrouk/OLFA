import '../../../shared/models/models.dart';

abstract interface class DiscoveryRepository {
  /// Server applies mutual preferences, block lists, account status and
  /// entitlement checks; the client only sends the requested filters.
  Future<List<UserProfile>> suggestions(DiscoverFilters filters);

  /// Returns a match when the like is mutual.
  /// [compliment] travels with the like (monthly quota) and is shown first.
  Future<MatchItem?> like(String userId, {String? compliment});
  Future<void> pass(String userId);
  Future<void> undo(String userId);

  /// My last 30 likes and passes, newest first.
  Future<List<SwipeRecord>> recentSwipes();

  /// The last 30 members who opened my profile (identities with Premium only).
  Future<ProfileViewers> viewers();

  /// Today's picks (prepared on the server once per local day; free).
  Future<DailyPicks> dailyPicks();
  Future<void> pickSeen(String userId);
}
