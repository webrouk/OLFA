import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/bidi_text.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/verification_ticks.dart';
import '../../../shared/models/models.dart';
import '../../location/data/map_config.dart';
import '../../settings/data/settings_repository.dart';
import '../data/people_map_repository.dart';

/// Grey map tiles: the map follows the app's black-and-white identity.
const _greyscale = ColorFilter.matrix(<double>[
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 1, 0,
]);

/// The Map tab (in place of consultations): a full-screen map of members near
/// me who chose to appear on it — each as a point in an approximate ~2 km area,
/// never their real spot — and, along the bottom, everyone nearest who shows at
/// least a rounded distance. My own visibility (hidden · nearby only · on the
/// map) is one tap away at the top, and in Privacy.
class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});
  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> with SingleTickerProviderStateMixin {
  static const _minZoom = 8.0;
  static const _maxZoom = 14.0; // never closer than an approximate area deserves

  final _map = MapController();
  final _cards = PageController(viewportFraction: 0.82);
  late final _fly = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  String? _selected;
  bool _mapReady = false;
  bool _refreshing = false;

  @override
  void dispose() {
    _fly.dispose();
    _cards.dispose();
    super.dispose();
  }

  /// v0.63: the camera glides to a point instead of jumping (instant when the
  /// system asks for reduced motion).
  void _flyTo(LatLng to, double zoom) {
    if (!_mapReady) return;
    final z = zoom.clamp(_minZoom, _maxZoom).toDouble();
    if (MediaQuery.disableAnimationsOf(context)) {
      _map.move(to, z);
      return;
    }
    final from = _map.camera.center;
    final fromZ = _map.camera.zoom;
    final lat = Tween(begin: from.latitude, end: to.latitude);
    final lng = Tween(begin: from.longitude, end: to.longitude);
    final zt = Tween(begin: fromZ, end: z);
    final curve = CurvedAnimation(parent: _fly, curve: Curves.easeInOutCubic);
    void tick() => _map.move(LatLng(lat.evaluate(curve), lng.evaluate(curve)), zt.evaluate(curve));
    _fly
      ..stop()
      ..reset();
    _fly.addListener(tick);
    _fly.forward().whenCompleteOrCancel(() => _fly.removeListener(tick));
  }

  void _zoom(double by) {
    if (!_mapReady) return;
    HapticFeedback.selectionClick();
    _flyTo(_map.camera.center, _map.camera.zoom + by);
  }

  void _select(PeopleMap m, String id, {bool fromCard = false}) {
    // a second tap on the chosen point opens that member
    if (!fromCard && _selected == id) {
      final p = m.nearby.where((p) => p.id == id).firstOrNull;
      if (p != null) context.push(Routes.profile(p.id), extra: p);
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _selected = id);
    final pin = m.pins.where((p) => p.id == id).firstOrNull;
    if (pin != null && _mapReady) _flyTo(LatLng(pin.lat, pin.lng), _map.camera.zoom < 12 ? 12 : _map.camera.zoom);
    if (!fromCard) {
      final i = m.nearby.indexWhere((p) => p.id == id);
      if (i >= 0 && _cards.hasClients) _cards.animateToPage(i, duration: motion(context, const Duration(milliseconds: 280)), curve: Curves.easeOutCubic);
    }
  }

  void _recentre(PeopleMap m) {
    if (!_mapReady || m.centreLat == null) return;
    _flyTo(LatLng(m.centreLat!, m.centreLng!), 12);
    setState(() => _selected = null);
  }

  /// Everyone on the map (and me) in view at once.
  void _showAll(PeopleMap m) {
    if (!_mapReady || m.centreLat == null) return;
    final points = [LatLng(m.centreLat!, m.centreLng!), for (final p in m.pins) LatLng(p.lat, p.lng)];
    if (points.length < 2) return _recentre(m);
    _map.fitCamera(CameraFit.coordinates(coordinates: points, padding: const EdgeInsets.fromLTRB(48, 160, 48, 240), minZoom: _minZoom, maxZoom: 13));
    setState(() => _selected = null);
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await ref.refresh(peopleMapProvider.future);
    } catch (_) {
      // the error state of the page explains it
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final value = ref.watch(peopleMapProvider);
    final visibility = ref.watch(privacyProvider).valueOrNull?.mapVisibility ?? value.valueOrNull?.visibility ?? MapVisibility.nearby;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: OlfaColors.gray,
        body: value.when(
          loading: () => const Center(child: CircularProgressIndicator(color: OlfaColors.black, strokeWidth: 2)),
          error: (e, _) => SafeArea(child: ErrorState(error: e, onRetry: () => ref.invalidate(peopleMapProvider))),
          data: (m) => !m.located ? _NotLocated(l: l) : _body(context, l, m, visibility),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, AppLocalizations l, PeopleMap m, MapVisibility visibility) {
    final centre = LatLng(m.centreLat!, m.centreLng!);
    final byId = {for (final p in m.nearby) p.id: p};
    final bottom = OlfaSize.navBarClearance(context);
    return Stack(children: [
      Positioned.fill(
        child: FlutterMap(
          mapController: _map,
          options: MapOptions(
            initialCenter: centre,
            initialZoom: 12,
            minZoom: _minZoom,
            maxZoom: _maxZoom,
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
            onMapReady: () => _mapReady = true,
            onTap: (_, __) => setState(() => _selected = null),
          ),
          children: [
            TileLayer(
              urlTemplate: mapTileUrl,
              userAgentPackageName: mapUserAgentPackage,
              maxZoom: 14,
              // tiles kept on the phone: reopening the map or panning back draws at once, offline too
              tileProvider: _CachedTiles(),
              keepBuffer: 4,
              panBuffer: 1,
              tileBuilder: (context, tile, _) => ColorFiltered(colorFilter: _greyscale, child: tile),
            ),
            // my own area (where others see me when I am on the map)
            if (visibility != MapVisibility.hidden)
              CircleLayer(circles: [
                CircleMarker(
                  point: centre,
                  radius: m.cellKm * 500.0,
                  useRadiusInMeter: true,
                  color: OlfaColors.black.withValues(alpha: 0.08),
                  borderColor: OlfaColors.black,
                  borderStrokeWidth: 1.5,
                ),
              ]),
            MarkerLayer(markers: [
              Marker(point: centre, width: 18, height: 18, child: const _MeDot()),
              for (final pin in m.pins)
                if (byId[pin.id] case final p?)
                  Marker(
                    point: LatLng(pin.lat, pin.lng),
                    width: 52,
                    height: 52,
                    child: RepaintBoundary(child: _PersonPin(profile: p, selected: _selected == p.id, onTap: () => _select(m, p.id))),
                  ),
            ]),
            RichAttributionWidget(
              alignment: AttributionAlignment.bottomLeft,
              attributions: const [TextSourceAttribution(mapAttribution)],
              popupInitialDisplayDuration: Duration.zero,
              showFlutterMapAttribution: false,
            ),
          ],
        ),
      ),
      // top: title, my visibility and how the map works
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _TopBar(m: m, visibility: visibility, onVisibility: () => showMapVisibilitySheet(context, ref)),
              const SizedBox(height: 8),
              Align(alignment: AlignmentDirectional.centerStart, child: _StatusChip(visibility: visibility, cellKm: m.cellKm, onTap: () => showMapVisibilitySheet(context, ref))),
            ]),
          ),
        ),
      ),
      // bottom: my area, and the nearest people (cards follow the map and the other way round)
      Positioned(
        left: 0,
        right: 0,
        bottom: bottom,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // v0.63: map controls — zoom, everyone in view, refresh and my area
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 14, bottom: 10),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: _MapControls(
                l: l,
                refreshing: _refreshing,
                canShowAll: m.pins.isNotEmpty,
                onZoomIn: () => _zoom(1),
                onZoomOut: () => _zoom(-1),
                onShowAll: () => _showAll(m),
                onRefresh: _refresh,
                onMyArea: () => _recentre(m),
              ),
            ),
          ),
          if (m.nearby.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: _EmptyCard(l: l))
          else
            SizedBox(
              height: 96,
              child: PageView.builder(
                controller: _cards,
                padEnds: false,
                itemCount: m.nearby.length,
                onPageChanged: (i) => _select(m, m.nearby[i].id, fromCard: true),
                itemBuilder: (context, i) {
                  final p = m.nearby[i];
                  return Padding(
                    padding: EdgeInsetsDirectional.only(start: i == 0 ? 14 : 6, end: 6),
                    child: _PersonCard(profile: p, onMap: m.onMapIds.contains(p.id), selected: _selected == p.id, onTap: () => context.push(Routes.profile(p.id), extra: p)),
                  );
                },
              ),
            ),
        ]),
      ),
    ]);
  }
}

/// The column of round buttons on the map.
class _MapControls extends StatelessWidget {
  const _MapControls({
    required this.l,
    required this.refreshing,
    required this.canShowAll,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onShowAll,
    required this.onRefresh,
    required this.onMyArea,
  });
  final AppLocalizations l;
  final bool refreshing;
  final bool canShowAll;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onShowAll;
  final VoidCallback onRefresh;
  final VoidCallback onMyArea;

  @override
  Widget build(BuildContext context) {
    Widget zoomBtn(IconData icon, String tip, VoidCallback onTap) => Tooltip(
          message: tip,
          child: InkResponse(onTap: onTap, radius: 22, child: SizedBox(width: 44, height: 40, child: Icon(icon, size: 22, color: OlfaColors.black))),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      // zoom: one pill with + and −
      Material(
        color: OlfaColors.white,
        shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(22), side: const BorderSide(color: OlfaColors.gray)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          zoomBtn(Icons.add_rounded, l.mapZoomIn, onZoomIn),
          const SizedBox(width: 28, child: Divider(height: 1)),
          zoomBtn(Icons.remove_rounded, l.mapZoomOut, onZoomOut),
        ]),
      ),
      const SizedBox(height: 8),
      if (canShowAll) ...[
        OlfaIconButton(icon: Icons.fit_screen_outlined, tooltip: l.mapShowAll, style: OlfaIconStyle.elevated, circle: true, onPressed: onShowAll),
        const SizedBox(height: 8),
      ],
      refreshing
          ? const SizedBox.square(dimension: 44, child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2, color: OlfaColors.black)))
          : OlfaIconButton(icon: Icons.refresh_rounded, tooltip: l.mapRefresh, style: OlfaIconStyle.elevated, circle: true, onPressed: onRefresh),
      const SizedBox(height: 8),
      OlfaIconButton(icon: Icons.my_location_rounded, tooltip: l.mapMyArea, style: OlfaIconStyle.elevated, circle: true, onPressed: onMyArea),
    ]);
  }
}

/// Hidden · nearby only · on the map — the same sheet from the map and from Privacy.
Future<void> showMapVisibilitySheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    builder: (sheet) => Consumer(builder: (context, ref, _) {
      final l = AppLocalizations.of(context);
      final t = context.type;
      final s = ref.watch(privacyProvider).valueOrNull ?? const PrivacySettings();
      final cellKm = ref.watch(peopleMapProvider).valueOrNull?.cellKm ?? 2;
      Future<void> pick(MapVisibility v) async {
        if (v == s.mapVisibility) return;
        HapticFeedback.selectionClick();
        final err = await ref.read(privacyProvider.notifier).change(s.copyWith(mapVisibility: v));
        ref.invalidate(peopleMapProvider);
        if (err != null && context.mounted) showToast(context, failureMessage(context, err));
      }

      Widget option(MapVisibility v, IconData icon, String title, String body) {
        final on = s.mapVisibility == v;
        return Semantics(
          selected: on,
          button: true,
          child: InkWell(
            borderRadius: OlfaRadius.all(OlfaRadius.card),
            onTap: () => pick(v),
            child: AnimatedContainer(
              duration: motion(context, const Duration(milliseconds: 180)),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: OlfaRadius.all(OlfaRadius.card),
                border: Border.all(color: on ? OlfaColors.black : OlfaColors.gray, width: on ? 2 : 1),
              ),
              child: Row(children: [
                Icon(icon, color: OlfaColors.black),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: t.h3),
                    const SizedBox(height: 2),
                    Text(body, style: t.bodySmall.copyWith(color: OlfaColors.textMuted)),
                  ]),
                ),
                const SizedBox(width: 8),
                Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: on ? OlfaColors.black : OlfaColors.textDisabled),
              ]),
            ),
          ),
        );
      }

      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(l.mapVisibilityTitle, style: t.h2),
          const SizedBox(height: 14),
          option(MapVisibility.map, Icons.place_outlined, l.mapVisMap, l.mapVisMapBody(cellKm)),
          const SizedBox(height: 10),
          option(MapVisibility.nearby, Icons.near_me_outlined, l.mapVisNearby, l.mapVisNearbyBody),
          const SizedBox(height: 10),
          option(MapVisibility.hidden, Icons.visibility_off_outlined, l.mapVisHidden, l.mapVisHiddenBody),
          const SizedBox(height: 14),
          Row(children: [
            const Icon(Icons.lock_outline_rounded, size: 16, color: OlfaColors.black),
            const SizedBox(width: 8),
            Expanded(child: Text(l.mapApproxNote, style: t.caption)),
          ]),
        ]),
      );
    }),
  );
}

String mapVisibilityLabel(AppLocalizations l, MapVisibility v) => switch (v) {
      MapVisibility.hidden => l.mapVisHidden,
      MapVisibility.nearby => l.mapVisNearby,
      MapVisibility.map => l.mapVisMap,
    };

class _TopBar extends StatelessWidget {
  const _TopBar({required this.m, required this.visibility, required this.onVisibility});
  final PeopleMap m;
  final MapVisibility visibility;
  final VoidCallback onVisibility;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    return Material(
      color: OlfaColors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(22), side: const BorderSide(color: OlfaColors.gray)),
      shadowColor: Colors.transparent,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(l.mapTitle, style: t.h3.copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
              Text(l.mapWithin(m.radiusKm), style: t.caption),
            ]),
          ),
          Semantics(
            button: true,
            label: '${l.mapVisibilityAction}: ${mapVisibilityLabel(l, visibility)}',
            excludeSemantics: true,
            child: InkWell(
              onTap: onVisibility,
              borderRadius: OlfaRadius.all(20),
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(color: OlfaColors.black, borderRadius: OlfaRadius.all(20)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(
                    switch (visibility) { MapVisibility.hidden => Icons.visibility_off_outlined, MapVisibility.nearby => Icons.near_me_outlined, MapVisibility.map => Icons.place_outlined },
                    size: 18,
                    color: OlfaColors.white,
                  ),
                  const SizedBox(width: 6),
                  Text(mapVisibilityLabel(l, visibility), style: t.bodySmall.copyWith(color: OlfaColors.white, fontWeight: FontWeight.w600)),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.visibility, required this.cellKm, required this.onTap});
  final MapVisibility visibility;
  final int cellKm;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = switch (visibility) { MapVisibility.hidden => l.mapHiddenBanner, MapVisibility.nearby => l.mapNearbyBanner, MapVisibility.map => l.mapOnMapBanner };
    return InkWell(
      onTap: onTap,
      borderRadius: OlfaRadius.all(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(color: OlfaColors.white.withValues(alpha: 0.94), borderRadius: OlfaRadius.all(16), border: Border.all(color: OlfaColors.gray)),
        child: Text(text, style: context.type.caption.copyWith(color: OlfaColors.black)),
      ),
    );
  }
}

/// Me: a small black dot with a white ring in the middle of my own area.
class _MeDot extends StatelessWidget {
  const _MeDot();
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: OlfaColors.black,
          shape: BoxShape.circle,
          border: Border.all(color: OlfaColors.white, width: 3),
          boxShadow: [BoxShadow(color: OlfaColors.black.withValues(alpha: 0.25), blurRadius: 6)],
        ),
      );
}

class _PersonPin extends StatelessWidget {
  const _PersonPin({required this.profile, required this.selected, required this.onTap});
  final UserProfile profile;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${profile.name}, ${profile.age}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedScale(
          scale: selected ? 1.15 : 1,
          duration: motion(context, const Duration(milliseconds: 160)),
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: OlfaColors.white,
              border: Border.all(color: selected ? OlfaColors.black : OlfaColors.white, width: 3),
              boxShadow: [BoxShadow(color: OlfaColors.black.withValues(alpha: 0.28), blurRadius: 8, offset: const Offset(0, 2))],
            ),
            child: OlfaAvatar(url: profile.mainPhoto?.thumbUrl, size: 46, showActivity: false),
          ),
        ),
      ),
    );
  }
}

class _PersonCard extends StatelessWidget {
  const _PersonCard({required this.profile, required this.onMap, required this.selected, required this.onTap});
  final UserProfile profile;
  final bool onMap;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final p = profile;
    return Material(
      color: OlfaColors.white,
      shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(22), side: BorderSide(color: selected ? OlfaColors.black : OlfaColors.gray, width: selected ? 1.5 : 1)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            OlfaAvatar(url: p.mainPhoto?.thumbUrl, size: 64, online: p.online, activity: p.activity),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Row(children: [
                  Flexible(child: Text(nameAge(context, p.name, p.age), style: t.h3, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 6),
                  VerificationMark(profile: p, size: 16),
                ]),
                const SizedBox(height: 4),
                Row(children: [
                  if (p.distanceKm != null) ...[
                    const Icon(Icons.near_me_outlined, size: 14, color: OlfaColors.black),
                    const SizedBox(width: 4),
                    Text(l.kmAway(p.distanceKm!), style: t.caption.copyWith(color: OlfaColors.black, fontWeight: FontWeight.w600)),
                  ],
                  if (onMap) ...[
                    const SizedBox(width: 8),
                    OlfaTag(l.mapOnMapTag, icon: Icons.place_outlined),
                  ],
                ]),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded, color: OlfaColors.black),
          ]),
        ),
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.l});
  final AppLocalizations l;

  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: OlfaColors.white, borderRadius: OlfaRadius.all(22), border: Border.all(color: OlfaColors.gray)),
      child: Row(children: [
        const Icon(Icons.travel_explore_rounded, color: OlfaColors.black),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(l.mapEmptyTitle, style: t.h3),
            Text(l.mapEmptyBody, style: t.bodySmall.copyWith(color: OlfaColors.textMuted)),
          ]),
        ),
      ]),
    );
  }
}

/// No location yet: the map needs the approximate one (the same step as in sign-up).
class _NotLocated extends StatelessWidget {
  const _NotLocated({required this.l});
  final AppLocalizations l;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: OlfaSize.navBarClearance(context)),
          child: EmptyState(
            icon: Icons.map_outlined,
            title: l.mapLocationTitle,
            body: l.mapLocationBody,
            action: PrimaryButton(label: l.mapLocationAction, icon: Icons.my_location_rounded, expand: false, onPressed: () => context.push(Routes.location)),
          ),
        ),
      );
}


/// Map tiles from the phone's image cache (disk), fetched once per area.
class _CachedTiles extends TileProvider {
  _CachedTiles();
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      CachedNetworkImageProvider(getTileUrl(coordinates, options), headers: {'User-Agent': options.userAgentPackageName});
}
