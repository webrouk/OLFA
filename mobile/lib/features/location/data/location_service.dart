import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart' as geo;
import 'package:geolocator/geolocator.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_errors.dart';
import '../../../shared/services/demo_backend.dart';

/// Approximate place of the device. Coordinates are rounded to 2 decimals
/// (≈1 km) on the device and again on the server; they are never shown to
/// anyone — other people only see a rounded distance.
class DetectedLocation {
  const DetectedLocation({required this.latitude, required this.longitude, this.countryIso, this.city, this.mocked = false});
  final double latitude;
  final double longitude;
  final String? countryIso;
  final String? city;

  /// The OS reported a mock / simulated position (sent as is; the server refuses it).
  final bool mocked;

  DetectedLocation withMocked(bool m) => DetectedLocation(latitude: latitude, longitude: longitude, countryIso: countryIso, city: city, mocked: m);
}

enum LocationOutcome { granted, denied, deniedForever, serviceOff }

double roundCoord(double v) => (v * 100).roundToDouble() / 100;

abstract interface class LocationService {
  /// Asks for permission (when-in-use) and reads a low-accuracy fix.
  Future<(LocationOutcome, DetectedLocation?)> detect();

  /// Country and city of a point (when the member moves the pin to correct it).
  Future<DetectedLocation> describe(double latitude, double longitude);

  /// Sends the rounded location to the server (PUT /me/location).
  Future<void> save(DetectedLocation loc);
}

class DeviceLocationService implements LocationService {
  DeviceLocationService(this._api);
  final ApiClient _api;

  @override
  Future<(LocationOutcome, DetectedLocation?)> detect() async {
    if (!await Geolocator.isLocationServiceEnabled()) return (LocationOutcome.serviceOff, null);
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied) return (LocationOutcome.denied, null);
    if (perm == LocationPermission.deniedForever) return (LocationOutcome.deniedForever, null);
    // A precise fix first (GPS / Wi-Fi, up to 10 s), then the network's coarse one, then the last
    // known position: the point is rounded to ~1 km below anyway, but starting from the right
    // place puts the member in the right cell (a coarse fix can be several km off).
    Position pos;
    try {
      pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)));
    } catch (_) {
      try {
        pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 8)));
      } catch (_) {
        final last = await Geolocator.getLastKnownPosition();
        if (last == null) rethrow;
        pos = last;
      }
    }
    // the OS says whether the position comes from a mock / simulation app; the server refuses those
    final d = await describe(pos.latitude, pos.longitude);
    return (LocationOutcome.granted, d.withMocked(pos.isMocked));
  }

  @override
  Future<DetectedLocation> describe(double latitude, double longitude) async {
    String? iso, city;
    try {
      final marks = await geo.placemarkFromCoordinates(latitude, longitude);
      if (marks.isNotEmpty) {
        iso = marks.first.isoCountryCode?.toUpperCase();
        city = marks.first.locality ?? marks.first.subAdministrativeArea ?? marks.first.administrativeArea;
      }
    } catch (_) {
      // Reverse geocoding is optional: the server still sorts by distance.
    }
    return DetectedLocation(latitude: roundCoord(latitude), longitude: roundCoord(longitude), countryIso: iso, city: city);
  }

  @override
  Future<void> save(DetectedLocation loc) => guard(() => _api.dio.put<void>('/me/location', data: {
        'latitude': roundCoord(loc.latitude),
        'longitude': roundCoord(loc.longitude),
        if (loc.countryIso != null) 'countryCode': loc.countryIso,
        if (loc.mocked) 'mocked': true,
      }));
}

/// Demo mode: a fixed, clearly-labelled sample place (Dubai). Never used in release builds.
class DemoLocationService implements LocationService {
  DemoLocationService(this._b);
  final DemoBackend _b;
  @override
  Future<(LocationOutcome, DetectedLocation?)> detect() async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    return (LocationOutcome.granted, DetectedLocation(latitude: 25.2, longitude: 55.27, countryIso: 'AE', city: _b.lang == 'ar' ? 'دبي' : 'Dubai'));
  }

  // demo only: the nearest of a few sample cities
  static const _cities = [
    (25.20, 55.27, 'AE', 'دبي', 'Dubai'), (24.45, 54.38, 'AE', 'أبوظبي', 'Abu Dhabi'), (25.35, 55.39, 'AE', 'الشارقة', 'Sharjah'),
    (24.71, 46.68, 'SA', 'الرياض', 'Riyadh'), (21.49, 39.19, 'SA', 'جدة', 'Jeddah'), (25.29, 51.53, 'QA', 'الدوحة', 'Doha'),
    (29.38, 47.99, 'KW', 'الكويت', 'Kuwait City'), (26.23, 50.59, 'BH', 'المنامة', 'Manama'), (23.59, 58.41, 'OM', 'مسقط', 'Muscat'),
    (31.95, 35.93, 'JO', 'عمّان', 'Amman'), (30.04, 31.24, 'EG', 'القاهرة', 'Cairo'),
  ];

  @override
  Future<DetectedLocation> describe(double latitude, double longitude) async {
    final c = _cities.reduce((a, b) => ((a.$1 - latitude) * (a.$1 - latitude) + (a.$2 - longitude) * (a.$2 - longitude)) <= ((b.$1 - latitude) * (b.$1 - latitude) + (b.$2 - longitude) * (b.$2 - longitude)) ? a : b);
    return DetectedLocation(latitude: roundCoord(latitude), longitude: roundCoord(longitude), countryIso: c.$3, city: _b.lang == 'ar' ? c.$4 : c.$5);
  }

  @override
  Future<void> save(DetectedLocation loc) async => _b.locationCountry = loc.countryIso;
}

final locationServiceProvider = Provider<LocationService>(
  (ref) => useApi ? DeviceLocationService(ref.watch(apiClientProvider)) : DemoLocationService(ref.watch(demoBackendProvider)),
);

/// The last location detected in this session (drives the profile prefill).
class DetectedLocationController extends Notifier<DetectedLocation?> {
  @override
  DetectedLocation? build() => null;
  void set(DetectedLocation? loc) => state = loc;
}

final detectedLocationProvider = NotifierProvider<DetectedLocationController, DetectedLocation?>(DetectedLocationController.new);
