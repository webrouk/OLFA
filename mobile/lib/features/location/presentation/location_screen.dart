import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:latlong2/latlong.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/navigation.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/models/models.dart';
import '../../profile/application/profile_controllers.dart';
import '../data/location_service.dart';
import '../data/map_config.dart';

/// Setup step — approximate location so Explore shows the nearest people
/// first, then the member's own country. Optional ("Later").
///
/// 1. Why (illustration + three plain promises) → "Allow location".
/// 2. Confirm on a map: the pin stays in the middle, the shaded circle is the
///    ~1 km precision that is actually stored; the member can move the map to
///    correct the place (city/country update as it settles), zoom, or jump
///    back to the device's position. Nothing is saved until "Confirm".
class LocationScreen extends ConsumerStatefulWidget {
  const LocationScreen({super.key});
  @override
  ConsumerState<LocationScreen> createState() => _LocationScreenState();
}

class _LocationScreenState extends ConsumerState<LocationScreen> {
  bool _busy = false;
  bool _saving = false;
  LocationOutcome? _outcome;
  DetectedLocation? _device; // where the device said we are
  DetectedLocation? _place; // where the pin is now (rounded)
  bool _resolving = false;
  final _map = MapController();
  Timer? _settle;
  LatLng? _center;

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  Future<void> _allow() async {
    setState(() => _busy = true);
    try {
      final (outcome, loc) = await ref.read(locationServiceProvider).detect();
      if (!mounted) return;
      setState(() {
        _outcome = outcome;
        _device = loc;
        _place = loc;
        _center = loc == null ? null : LatLng(loc.latitude, loc.longitude);
      });
    } on Failure catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } catch (_) {
      if (mounted) setState(() => _outcome = LocationOutcome.denied);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The map moved: the circle follows at once; the place name once it settles.
  void _moved(MapCamera camera, bool byGesture) {
    setState(() => _center = camera.center);
    if (!byGesture) return;
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 500), () async {
      final c = _center;
      if (c == null || !mounted) return;
      setState(() => _resolving = true);
      final p = await ref.read(locationServiceProvider).describe(c.latitude, c.longitude);
      if (!mounted) return;
      setState(() {
        _place = p;
        _resolving = false;
      });
    });
  }

  void _zoom(double by) {
    final cam = _map.camera;
    _map.move(cam.center, (cam.zoom + by).clamp(4.0, 16.0));
  }

  void _recenter() {
    final d = _device;
    if (d == null) return;
    _map.move(LatLng(d.latitude, d.longitude), 13);
    setState(() => _place = d);
  }

  Future<void> _confirm() async {
    final loc = _place;
    if (loc == null) return;
    setState(() => _saving = true);
    try {
      ref.read(detectedLocationProvider.notifier).set(loc);
      // Prefill residence (and nationality, unless the user changed it) when still the default.
      final draft = ref.read(profileDraftProvider);
      if (loc.countryIso != null && countryOrNull(loc.countryIso) != null) {
        ref.read(profileDraftProvider.notifier).update((d) {
          final x = draft.city.isEmpty && loc.city != null ? d.copyWith(city: loc.city) : d;
          return x.withCountry(loc.countryIso!);
        });
      }
      await ref.read(locationServiceProvider).save(loc);
      if (mounted) _next();
    } on Failure catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _next() => context.pushOnce(Routes.photos);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final pro = ref.watch(profileDraftProvider).accountType?.isProfessional ?? false;
    final header = SetupProgress(step: pro ? 4 : 5, total: pro ? 5 : 6);
    if (_device != null) return _confirmStep(context, l, header);
    final t = context.type;
    return FormPage(
      header: header,
      action: Column(mainAxisSize: MainAxisSize.min, children: [
        PrimaryButton(label: l.locationAllow, icon: Icons.my_location_rounded, loading: _busy, onPressed: _busy ? null : _allow),
        const SizedBox(height: 8),
        SecondaryButton(label: l.later, onPressed: _next),
      ]),
      children: [
        const SizedBox(height: 6),
        // a drawn map: what the next step will look like (no network needed)
        ExcludeSemantics(
          child: ClipRRect(
            borderRadius: OlfaRadius.all(28),
            child: const SizedBox(height: 190, width: double.infinity, child: CustomPaint(painter: _MapSketch())),
          ),
        ),
        const SizedBox(height: 22),
        Text(l.locationTitle, style: t.h1),
        const SizedBox(height: 8),
        Text(l.locationBody, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted)),
        const SizedBox(height: 18),
        _Promise(icon: Icons.near_me_outlined, title: l.locPromiseNearTitle, body: l.locPromiseNearBody),
        _Promise(icon: Icons.blur_circular_rounded, title: l.locPromiseApproxTitle, body: l.locPromiseApproxBody),
        _Promise(icon: Icons.tune_rounded, title: l.locPromiseControlTitle, body: l.locPromiseControlBody),
        if (_outcome == LocationOutcome.deniedForever || _outcome == LocationOutcome.serviceOff)
          InfoBanner(
            text: _outcome == LocationOutcome.serviceOff ? l.locationServiceOff : l.locationDeniedForever,
            trailing: TextButton(
              onPressed: () => _outcome == LocationOutcome.serviceOff ? Geolocator.openLocationSettings() : Geolocator.openAppSettings(),
              child: Text(l.openSettings),
            ),
          ),
        if (_outcome == LocationOutcome.denied) InfoBanner(text: l.locationDenied),
      ],
    );
  }

  Widget _confirmStep(BuildContext context, AppLocalizations l, Widget header) {
    final t = context.type;
    final lang = langOf(context);
    final p = _place!;
    final c = countryOrNull(p.countryIso);
    final center = _center ?? LatLng(p.latitude, p.longitude);
    final moved = _device != null && (p.latitude != _device!.latitude || p.longitude != _device!.longitude);
    return Scaffold(
      appBar: AppBar(title: Text(l.locConfirmTitle)),
      body: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: header),
        Expanded(
          child: Stack(children: [
            Semantics(
              label: l.locMapLabel,
              child: FlutterMap(
                mapController: _map,
                options: MapOptions(
                  initialCenter: LatLng(_device!.latitude, _device!.longitude),
                  initialZoom: 13,
                  minZoom: 4,
                  maxZoom: 16,
                  interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                  onPositionChanged: _moved,
                ),
                children: [
                  TileLayer(urlTemplate: mapTileUrl, userAgentPackageName: mapUserAgentPackage, maxZoom: 16),
                  // the ~1 km precision that is actually stored
                  CircleLayer(circles: [
                    CircleMarker(point: center, radius: 1000, useRadiusInMeter: true, color: OlfaColors.primary.withValues(alpha: 0.14), borderColor: OlfaColors.primary, borderStrokeWidth: 2),
                  ]),
                  const RichAttributionWidget(alignment: AttributionAlignment.bottomLeft, attributions: [TextSourceAttribution(mapAttribution)]),
                ],
              ),
            ),
            // the pin stays in the middle; the map moves under it
            const IgnorePointer(child: Center(child: Padding(padding: EdgeInsets.only(bottom: 40), child: _Pin()))),
            PositionedDirectional(
              end: 14,
              top: 14,
              child: Column(children: [
                _MapButton(icon: Icons.add_rounded, tooltip: l.zoomIn, onTap: () => _zoom(1)),
                const SizedBox(height: 8),
                _MapButton(icon: Icons.remove_rounded, tooltip: l.zoomOut, onTap: () => _zoom(-1)),
                const SizedBox(height: 8),
                _MapButton(icon: Icons.my_location_rounded, tooltip: l.locRecenter, onTap: _recenter),
              ]),
            ),
            PositionedDirectional(
              start: 14,
              top: 14,
              end: 72,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: OlfaColors.white, borderRadius: OlfaRadius.all(12), boxShadow: [BoxShadow(color: OlfaColors.black.withValues(alpha: 0.10), blurRadius: 12)]),
                child: Text(l.locDragHint, style: t.caption.copyWith(color: OlfaColors.black)),
              ),
            ),
          ]),
        ),
        // the place, the promise, and the decision
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(14)),
                  child: const Icon(Icons.place_outlined, color: OlfaColors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(moved ? l.locChosenPlace : l.locationFound, style: t.caption),
                      Text(
                        _resolving ? l.locLooking : [if (p.city != null) p.city!, if (c != null) '${c.flag} ${c.label(lang)}'].join(listSeparator(lang)),
                        style: t.h3,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ]),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                const Icon(Icons.lock_outline_rounded, size: 14, color: OlfaColors.textMuted),
                const SizedBox(width: 6),
                Expanded(child: Text(l.locationPrivacy, style: t.caption)),
              ]),
              const SizedBox(height: 14),
              PrimaryButton(label: l.locConfirm, loading: _saving, onPressed: _resolving || _saving ? null : _confirm),
              const SizedBox(height: 4),
              Center(child: TextButton(onPressed: _next, child: Text(l.later))),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Promise extends StatelessWidget {
  const _Promise({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;
  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(12)),
          child: Icon(icon, size: 20, color: OlfaColors.primary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700)),
            Text(body, style: t.caption),
          ]),
        ),
      ]),
    );
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: OlfaColors.white,
        shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(14)),
        elevation: 3,
        shadowColor: OlfaColors.black.withValues(alpha: 0.25),
        child: IconButton(tooltip: tooltip, icon: Icon(icon, color: OlfaColors.black), onPressed: onTap, constraints: const BoxConstraints.tightFor(width: 46, height: 46)),
      );
}

/// Burgundy map pin.
class _Pin extends StatelessWidget {
  const _Pin();
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: OlfaColors.primary,
            shape: BoxShape.circle,
            border: Border.all(color: OlfaColors.white, width: 3),
            boxShadow: [BoxShadow(color: OlfaColors.black.withValues(alpha: 0.3), blurRadius: 10, offset: const Offset(0, 4))],
          ),
          child: const Icon(Icons.favorite_rounded, size: 18, color: OlfaColors.white),
        ),
        Container(width: 3, height: 12, color: OlfaColors.primary),
      ]);
}

/// A flat map drawing in the brand colours: blocks, streets, water, the
/// precision circle and a pin.
class _MapSketch extends CustomPainter {
  const _MapSketch();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFF4F4F4));
    final water = Path()
      ..moveTo(0, size.height * 0.72)
      ..quadraticBezierTo(size.width * 0.3, size.height * 0.6, size.width * 0.55, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(water, Paint()..color = OlfaColors.gray);
    final road = Paint()
      ..color = OlfaColors.white
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.round;
    for (var i = 1; i < 5; i++) {
      canvas.drawLine(Offset(size.width * i / 5, 0), Offset(size.width * i / 5 - 30, size.height), road);
    }
    for (var j = 1; j < 3; j++) {
      canvas.drawLine(Offset(0, size.height * j / 3), Offset(size.width, size.height * j / 3 + 18), road);
    }
    final c = Offset(size.width * 0.58, size.height * 0.46);
    final r = math.min(size.width, size.height) * 0.3;
    canvas.drawCircle(c, r, Paint()..color = OlfaColors.primary.withValues(alpha: 0.12));
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = OlfaColors.primary,
    );
    canvas.drawCircle(c, 15, Paint()..color = OlfaColors.white);
    canvas.drawCircle(c, 11, Paint()..color = OlfaColors.primary);
  }

  @override
  bool shouldRepaint(covariant _MapSketch oldDelegate) => false;
}
