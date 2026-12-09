import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_errors.dart';
import '../../../shared/models/models.dart';
import '../../../shared/services/api_mappers.dart';
import '../../../shared/services/demo_backend.dart';
import '../domain/discovery_repository.dart';
import '../domain/swipe_use_cases.dart';

/// Server applies mutual preferences, block lists, approval status, quotas and
/// entitlements. The client only sends filters and decisions.
class ApiDiscoveryRepository implements DiscoveryRepository {
  ApiDiscoveryRepository(this._api);
  final ApiClient _api;
  final _cache = <String, UserProfile>{}; // peer data for match dialogs

  @override
  Future<List<UserProfile>> suggestions(DiscoverFilters f) => guard(() async {
        final q = <String, dynamic>{
          'limit': 10,
          'ageMin': f.ageMin,
          'ageMax': f.ageMax,
          // my country (any plan) · chosen countries / language groups (Plus · Premium, checked by the server)
          if (f.scope == DiscoveryScope.myCountry && f.countryIso != null) 'countryCode': f.countryIso,
          if (f.scope == DiscoveryScope.otherCountry && f.countries.isNotEmpty) 'countryCodes': f.countries.join(','),
          if (f.scope == DiscoveryScope.otherCountry && f.countryGroups.isNotEmpty) 'countryGroups': f.countryGroups.join(','),
          if (f.city.isNotEmpty) 'city': f.city,
          if (f.interests.isNotEmpty) 'interests': f.interests.join(','),
          if (f.maritalStatuses.isNotEmpty) 'maritalStatuses': f.maritalStatuses.map(toApiEnum).join(','),
          if (f.educations.isNotEmpty) 'educations': f.educations.map(toApiEnum).join(','),
          if (f.profession.isNotEmpty) 'occupation': f.profession,
          if (f.nationality != null) 'nationality': f.nationality,
          'sort': f.sort.name, // nearest | best
          if (f.minCompatibility != null) 'minCompatibility': f.minCompatibility,
          if (f.height != null) ...{'heightMin': f.height!.$1, 'heightMax': f.height!.$2},
          if (f.weight != null) ...{'weightMin': f.weight!.$1, 'weightMax': f.weight!.$2},
          if (f.religions.isNotEmpty) 'religions': f.religions.join(','),
          if (f.sects.isNotEmpty) 'sects': f.sects.join(','),
          if (f.ethnicities.isNotEmpty) 'ethnicities': f.ethnicities.join(','),
          if (f.regions.isNotEmpty) 'regions': f.regions.join(','),
          if (f.languages.isNotEmpty) 'languages': f.languages.join(','),
          if (f.religiosity.isNotEmpty) 'religiosity': f.religiosity.map((r) => r.api).join(','),
          if (f.occupationCategories.isNotEmpty) 'occupationCategories': f.occupationCategories.join(','),
        };
        final r = await _api.dio.get<Map<String, dynamic>>('/discovery', queryParameters: q);
        final list = (r.data!['items'] as List).map((j) => ApiMappers.profile(Map<String, dynamic>.from(j as Map))).toList();
        for (final p in list) {
          _cache[p.id] = p;
        }
        return list;
      });

  @override
  Future<MatchItem?> like(String userId, {String? compliment}) => guard(() async {
        final r = await _api.dio.post<Map<String, dynamic>>('/likes', data: {'userId': userId, if (compliment != null) 'compliment': compliment});
        if (r.data!['matched'] != true) return null;
        final peer = _cache[userId] ?? await _fetch(userId);
        // the server opens the chat the moment the like is mutual
        return MatchItem(id: r.data!['matchId'] as String, peer: peer, createdAt: DateTime.now(), isNew: true, conversationId: r.data!['conversationId'] as String?);
      }, quota: 'likes');

  Future<UserProfile> _fetch(String id) async {
    final r = await _api.dio.get<Map<String, dynamic>>('/profiles/$id');
    return ApiMappers.profile(r.data!);
  }

  @override
  Future<void> pass(String userId) => guard(() => _api.dio.post<void>('/passes', data: {'userId': userId}));

  @override
  Future<DailyPicks> dailyPicks() => guard(() async {
        final r = await _api.dio.get<Map<String, dynamic>>('/discovery/picks');
        final items = (r.data!['items'] as List).cast<Map<String, dynamic>>();
        final list = [for (final j in items) ApiMappers.profile(j)];
        for (final p in list) {
          _cache[p.id] = p;
        }
        return DailyPicks(
          items: list,
          refreshIn: Duration(minutes: (r.data!['refreshInMinutes'] as num?)?.toInt() ?? 0),
          seen: {for (final j in items) if (j['seen'] == true) j['id'] as String},
        );
      });

  @override
  Future<void> pickSeen(String userId) => guard(() => _api.dio.post<void>('/discovery/picks/$userId/seen'));

  @override
  Future<List<SwipeRecord>> recentSwipes() => guard(() async {
        final r = await _api.dio.get<Map<String, dynamic>>('/swipes/recent');
        return [
          for (final j in (r.data!['items'] as List).cast<Map<String, dynamic>>())
            SwipeRecord(
              liked: j['kind'] == 'LIKE',
              at: DateTime.parse(j['at'] as String),
              matched: j['matched'] == true,
              compliment: j['compliment'] as String?,
              profile: ApiMappers.profile(j['profile'] as Map<String, dynamic>),
            ),
        ];
      });

  @override
  Future<void> undo(String userId) => guard(() => _api.dio.post<void>('/undo', data: {'userId': userId}), quota: 'undos');

  @override
  Future<ProfileViewers> viewers() => guard(() async {
        final r = await _api.dio.get<Map<String, dynamic>>('/profile-views');
        final j = r.data!;
        return ProfileViewers(
          count: (j['count'] as num?)?.toInt() ?? 0,
          locked: j['locked'] == true,
          items: [
            for (final x in (j['items'] as List? ?? const []).cast<Map<String, dynamic>>())
              ProfileVisit(at: DateTime.parse(x['at'] as String), profile: ApiMappers.profile(x['profile'] as Map<String, dynamic>)),
          ],
        );
      });
}

class DemoDiscoveryRepository implements DiscoveryRepository {
  DemoDiscoveryRepository(this._b);
  final DemoBackend _b;

  @override
  Future<List<UserProfile>> suggestions(DiscoverFilters filters) => _b.discover(filters);

  @override
  Future<DailyPicks> dailyPicks() => _b.dailyPicks();

  @override
  Future<void> pickSeen(String userId) async => _b.pickSeen(userId);
  @override
  Future<MatchItem?> like(String userId, {String? compliment}) => _b.like(userId, compliment: compliment);
  @override
  Future<void> pass(String userId) => _b.pass(userId);
  @override
  Future<List<SwipeRecord>> recentSwipes() => _b.recentSwipes();
  @override
  Future<void> undo(String userId) => _b.undo(userId);
  @override
  Future<ProfileViewers> viewers() => _b.profileViewers();
}

final discoveryRepositoryProvider = Provider<DiscoveryRepository>(
  (ref) => useApi ? ApiDiscoveryRepository(ref.watch(apiClientProvider)) : DemoDiscoveryRepository(ref.watch(demoBackendProvider)),
);
final swipeUseCaseProvider = Provider((ref) => SwipeUseCase(ref.watch(discoveryRepositoryProvider)));
final undoUseCaseProvider = Provider((ref) => UndoUseCase(ref.watch(discoveryRepositoryProvider)));

/// My last 30 likes and passes (the heart page's "My activity" tab).
final recentSwipesProvider = FutureProvider.autoDispose<List<SwipeRecord>>((ref) => ref.watch(discoveryRepositoryProvider).recentSwipes());

/// Who opened my profile — the last 30 (the heart page's "Viewed you" tab; Premium).
final profileViewersProvider = FutureProvider.autoDispose<ProfileViewers>((ref) => ref.watch(discoveryRepositoryProvider).viewers());
