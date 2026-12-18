import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_errors.dart';
import '../../../shared/models/models.dart';
import '../../../shared/services/api_mappers.dart';
import '../../../shared/services/demo_backend.dart';
import '../domain/boosts_repository.dart';

final boostsRepositoryProvider = Provider<BoostsRepository>(
  (ref) => useApi ? ApiBoostsRepository(ref.watch(apiClientProvider)) : DemoBoostsRepository(ref.watch(demoBackendProvider)),
);

/// The member's boost state; refreshed after using one and while a boost runs.
final boostStatusProvider = FutureProvider.autoDispose<BoostStatus>((ref) => ref.watch(boostsRepositoryProvider).status());

class ApiBoostsRepository implements BoostsRepository {
  ApiBoostsRepository(this._api);
  final ApiClient _api;

  @override
  Future<BoostStatus> status() => guard(() async => parseBoostStatus((await _api.dio.get<Map<String, dynamic>>('/boosts')).data!), quota: 'boosts');

  @override
  Future<BoostStatus> start() => guard(() async => parseBoostStatus((await _api.dio.post<Map<String, dynamic>>('/boosts')).data!), quota: 'boosts');
}

class DemoBoostsRepository implements BoostsRepository {
  DemoBoostsRepository(this._b);
  final DemoBackend _b;
  @override
  Future<BoostStatus> status() => _b.boostStatus();
  @override
  Future<BoostStatus> start() => _b.startBoost();
}

BoostStatus parseBoostStatus(Map<String, dynamic> j) {
  DateTime? d(Object? v) => v is String ? DateTime.parse(v) : null;
  int n(Object? v) => v is num ? v.toInt() : 0;
  BoostWindow? w(Object? v) => v is Map<String, dynamic> ? BoostWindow(startsAt: d(v['startsAt'])!, endsAt: d(v['endsAt'])!, shown: n(v['shown']), likes: n(v['likes'])) : null;
  final exposure = j['exposure'] is Map<String, dynamic> ? j['exposure'] as Map<String, dynamic> : const <String, dynamic>{};
  return BoostStatus(
    plan: fromApiEnum(PlanCode.values, j['plan'], PlanCode.free),
    intervalHours: n(j['intervalHours']),
    expiryHours: n(j['expiryHours']),
    durationMinutes: n(j['durationMinutes']),
    maxHeld: n(j['maxHeld']),
    credits: [for (final c in (j['credits'] as List? ?? const [])) DateTime.parse((c as Map)['expiresAt'] as String)],
    nextGrantAt: d(j['nextGrantAt']),
    active: w(j['active']),
    last: w(j['last']),
    shown24h: n(exposure['shown24h']),
    dailyShare: n(exposure['dailyShare']),
  );
}
