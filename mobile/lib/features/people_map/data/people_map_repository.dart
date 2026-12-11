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

final peopleMapProvider = FutureProvider.autoDispose<PeopleMap>((ref) => ref.watch(peopleMapRepositoryProvider).load());
