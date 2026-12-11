import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_errors.dart';
import '../../../shared/models/models.dart';
import '../../../shared/services/api_mappers.dart';
import '../../../shared/services/demo_backend.dart';

/// The Map tab: people near me (approximate points and the Nearby list).
/// My own visibility is a privacy setting (see privacyProvider).
abstract interface class PeopleMapRepository {
  Future<PeopleMap> load();
}

class ApiPeopleMapRepository implements PeopleMapRepository {
  ApiPeopleMapRepository(this._api);
  final ApiClient _api;

  @override
  Future<PeopleMap> load() => guard(() async {
        final r = await _api.dio.get<Map<String, dynamic>>('/map/people');
        return ApiMappers.peopleMap(r.data!);
      });
}

class DemoPeopleMapRepository implements PeopleMapRepository {
  DemoPeopleMapRepository(this._b);
  final DemoBackend _b;

  @override
  Future<PeopleMap> load() => _b.peopleMap();
}

final peopleMapRepositoryProvider = Provider<PeopleMapRepository>(
  (ref) => useApi ? ApiPeopleMapRepository(ref.watch(apiClientProvider)) : DemoPeopleMapRepository(ref.watch(demoBackendProvider)),
);

/// The open map: loaded once, then kept current — every `refreshSeconds` while it
/// is on screen and at once when the server says the map around me moved (see
/// AppLive). A refresh that brings nothing new (same `version`) changes nothing
/// on screen, so pins and cards never flicker.
class PeopleMapController extends AutoDisposeAsyncNotifier<PeopleMap> {
  Timer? _tick;

  @override
  Future<PeopleMap> build() async {
    ref.onDispose(() => _tick?.cancel());
    final m = await ref.watch(peopleMapRepositoryProvider).load();
    _schedule(m.refreshSeconds);
    return m;
  }

  void _schedule(int seconds) {
    _tick?.cancel();
    _tick = Timer.periodic(Duration(seconds: seconds), (_) => refresh());
  }

  /// Quiet refresh: the current map stays while the new one loads.
  Future<void> refresh() async {
    try {
      final next = await ref.read(peopleMapRepositoryProvider).load();
      final cur = state.valueOrNull;
      if (cur != null && cur.version.isNotEmpty && cur.version == next.version && cur.visibility == next.visibility) return;
      state = AsyncData(next);
    } catch (_) {
      // offline for a moment: keep what is shown, the next tick tries again
    }
  }
}

final peopleMapProvider = AsyncNotifierProvider.autoDispose<PeopleMapController, PeopleMap>(PeopleMapController.new);
