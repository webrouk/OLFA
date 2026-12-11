import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/models/models.dart';
import '../data/discovery_repository_impl.dart';

/// Today's picks, refreshed when the screen is opened again.
final dailyPicksProvider = FutureProvider.autoDispose<DailyPicks>((ref) => ref.watch(discoveryRepositoryProvider).dailyPicks());

/// "Today's picks": a fixed set chosen for you each day from people who fit
/// your preferences both ways — new faces first, nobody repeated within 30 days.
/// Opening one costs nothing; liking / passing works as in Discover.
class DailyPicksScreen extends ConsumerWidget {
  const DailyPicksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final picks = ref.watch(dailyPicksProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l.dailyPicks)),
      body: picks.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(dailyPicksProvider)),
        data: (d) => RefreshIndicator(
          onRefresh: () async => ref.invalidate(dailyPicksProvider),
          child: CustomScrollView(slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
              sliver: SliverToBoxAdapter(
                child: Row(children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(10)),
                    child: const Icon(Icons.auto_awesome_rounded, size: 19, color: OlfaColors.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l.dailyPicksSub, style: t.bodySmall),
                      const SizedBox(height: 2),
                      Text(l.dailyPicksNext(_hm(l, d.refreshIn)), style: t.caption.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ]),
              ),
            ),
            if (d.items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(icon: Icons.auto_awesome_outlined, title: l.dailyPicksEmptyTitle, body: l.dailyPicksEmptyBody),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 3 / 4.2),
                  itemCount: d.items.length,
                  itemBuilder: (_, i) => _PickTile(profile: d.items[i], seen: d.seen.contains(d.items[i].id)),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  static String _hm(AppLocalizations l, Duration d) => l.hoursMinutes(d.inHours, d.inMinutes % 60);
}

class _PickTile extends ConsumerWidget {
  const _PickTile({required this.profile, required this.seen});
  final UserProfile profile;
  final bool seen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final p = profile;
    return Semantics(
      button: true,
      label: '${p.name}, ${p.age} · ${placeLabel(context, p)}${p.compatibility > 0 ? ' · ${l.compatibility(p.compatibility)}' : ''}${seen ? '' : ' · ${l.pickNew}'}',
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: () {
            ref.read(discoveryRepositoryProvider).pickSeen(p.id).catchError((_) {});
            context.push(Routes.profile(p.id), extra: p);
          },
          child: ClipRRect(
            borderRadius: OlfaRadius.all(18),
            child: Stack(fit: StackFit.expand, children: [
              OlfaImage(url: p.mainPhoto?.cardUrl),
              // the photo scrim (the one allowed gradient)
              const DecoratedBox(
                decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Color(0x00000000), Color(0x991A1A1A)])),
              ),
              if (!seen) PositionedDirectional(top: 10, start: 10, child: OlfaTag(l.pickNew, style: OlfaTagStyle.primary)),
              if (p.mainPhoto?.isVideo ?? false) const PositionedDirectional(top: 10, end: 10, child: Icon(Icons.videocam_rounded, color: OlfaColors.white, size: 18)),
              PositionedDirectional(
                start: 12,
                end: 12,
                bottom: 12,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${p.name}, ${p.age}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyLarge.copyWith(color: OlfaColors.white, fontWeight: FontWeight.w700)),
                  Text(placeLabel(context, p), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption.copyWith(color: OlfaColors.white)),
                  if (p.compatibility > 0) ...[
                    const SizedBox(height: 6),
                    OlfaTag(l.compatibility(p.compatibility), style: OlfaTagStyle.onImage, icon: Icons.people_alt_outlined),
                  ],
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
