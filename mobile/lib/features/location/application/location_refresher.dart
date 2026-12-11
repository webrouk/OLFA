import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/network/api_client.dart' show useApi;
import '../data/location_service.dart';

/// "Keep my area current" (Settings › Map & location), remembered on the phone.
class LocationAutoController extends Notifier<bool> {
  static const _key = 'olfa.locationAuto';
  static const _store = FlutterSecureStorage();
  @override
  bool build() {
    _store.read(key: _key).then((v) {
      if (v != null) state = v == 'true';
    }).catchError((_) {});
    return true;
  }

  void set(bool on) {
    state = on;
    _store.write(key: _key, value: '$on').catchError((_) {});
  }
}

final locationAutoProvider = NotifierProvider<LocationAutoController, bool>(LocationAutoController.new);

/// Keeps the member's approximate area current without asking anything:
///  - only when "keep my area current" is on AND the location permission was
///    already given (it never shows a permission prompt by itself);
///  - when the app opens or comes back, at most every 15 minutes;
///  - a fix accurate to 100 m or better is waited for (up to 10 s, high accuracy),
///    otherwise the best one in that time; fixes worse than 3 km are ignored;
///  - sent only when the rounded position (~1 km grid) changed, so the server and
///    the maps around refresh only after a real move.
/// The point is rounded to ~1 km on the phone before it leaves, as everywhere.
class LocationRefresher {
  LocationRefresher(this._service);
  final LocationService _service;
  static const _store = FlutterSecureStorage();
  static const _lastKey = 'olfa.location.last';
  bool _running = false;

  /// True when a new area was sent. [force]: "Update my location" in Settings.
  Future<bool> refresh({bool force = false}) async {
    if (!useApi || _running) return false;
    _running = true;
    try {
      final perm = await Geolocator.checkPermission();
      if (perm != LocationPermission.always && perm != LocationPermission.whileInUse) return false;
      if (!await Geolocator.isLocationServiceEnabled()) return false;
      final last = await _last();
      if (!force && last != null && DateTime.now().difference(last.at) < const Duration(minutes: 15)) return false;

      Position? best;
      final sub = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 0)).listen((p) {
        if (best == null || p.accuracy < best!.accuracy) best = p;
      }, onError: (Object _) {});
      final until = DateTime.now().add(const Duration(seconds: 10));
      while (DateTime.now().isBefore(until) && (best == null || best!.accuracy > 100)) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      await sub.cancel();
      best ??= await Geolocator.getLastKnownPosition();
      final p = best;
      if (p == null || p.accuracy > 3000) return false;

      final lat = roundCoord(p.latitude), lng = roundCoord(p.longitude);
      if (!force && last != null && last.lat == lat && last.lng == lng) {
        await _remember(lat, lng); // the same ~1 km cell: nothing to send
        return false;
      }
      final d = await _service.describe(lat, lng);
      await _service.save(d.withMocked(p.isMocked));
      await _remember(lat, lng);
      return true;
    } catch (_) {
      return false; // best-effort: the next opening tries again
    } finally {
      _running = false;
    }
  }

  Future<({double lat, double lng, DateTime at})?> _last() async {
    try {
      final v = await _store.read(key: _lastKey);
      if (v == null) return null;
      final j = jsonDecode(v) as Map<String, dynamic>;
      return (lat: (j['lat'] as num).toDouble(), lng: (j['lng'] as num).toDouble(), at: DateTime.parse(j['at'] as String));
    } catch (_) {
      return null;
    }
  }

  Future<void> _remember(double lat, double lng) =>
      _store.write(key: _lastKey, value: jsonEncode({'lat': lat, 'lng': lng, 'at': DateTime.now().toIso8601String()})).catchError((_) {});
}

final locationRefresherProvider = Provider<LocationRefresher>((ref) => LocationRefresher(ref.watch(locationServiceProvider)));
