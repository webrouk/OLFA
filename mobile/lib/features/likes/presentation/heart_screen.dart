import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/bidi_text.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/navigation.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/models/models.dart';
import '../../discovery/data/discovery_repository_impl.dart';
import '../../matching/data/matching_repository_impl.dart';
import '../../matching/presentation/matches_screen.dart';
import 'likes_screen.dart';

enum HeartTab { likes, matches, viewers, activity }

/// The heart (round button of the member bar): everything about interest in
/// one place — who liked you, your matches, who viewed your profile (Premium,
/// the last 30) and your own last 30 likes and passes. Tabs keep their scroll position; the dots say where something is new.
class HeartScreen extends ConsumerStatefulWidget {
  const HeartScreen({super.key, this.initial = HeartTab.likes});
  final HeartTab initial;

  @override
  ConsumerState<HeartScreen> createState() => _HeartScreenState();
}

class _HeartScreenState extends ConsumerState<HeartScreen> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: HeartTab.values.length, vsync: this, initialIndex: widget.initial.index);

  @override
  void didUpdateWidget(HeartScreen old) {
    super.didUpdateWidget(old);
    // opened again from a link (e.g. a "new match" notification): show that tab
    if (old.initial != widget.initial) _tabs.animateTo(widget.initial.index);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final likes = ref.watch(likesReceivedProvider.select((v) => v.valueOrNull?.count ?? 0));
    final newMatches = ref.watch(matchesProvider.select((v) => v.valueOrNull?.where((m) => m.isNew && m.conversationId == null).length ?? 0));
    Widget tab(String text, bool dot) => Tab(
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: Text(text, overflow: TextOverflow.ellipsis)),
            if (dot) ...[
              const SizedBox(width: 6),
              const DecoratedBox(decoration: BoxDecoration(color: OlfaColors.primary, shape: BoxShape.circle), child: SizedBox.square(dimension: 7)),
            ],
          ]),
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(l.navLikes),
        automaticallyImplyLeading: false,
        bottom: TabBar(
          controller: _tabs,
          labelColor: OlfaColors.primary,
          unselectedLabelColor: OlfaColors.textMuted,
          indicatorColor: OlfaColors.primary,
          indicatorSize: TabBarIndicatorSize.label,
          // four tabs: scroll rather than squeeze the labels on small phones
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelStyle: context.type.bodyMedium.copyWith(fontWeight: FontWeight.w700),
          unselectedLabelStyle: context.type.bodyMedium,
          tabs: [tab(l.likedYou, likes > 0), tab(l.screenMatches, newMatches > 0), tab(l.viewedYou, false), tab(l.myActivity, false)],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: const [LikesScreen(embedded: true), MatchesScreen(embedded: true), _ViewersTab(), _ActivityTab()],
      ),
    );
  }
}

/// Who opened my profile — the last 30, newest first. Everyone sees how many;
/// the people themselves are a Premium feature. Visits made in incognito are
/// never recorded.
class _ViewersTab extends ConsumerStatefulWidget {
  const _ViewersTab();
  @override
  ConsumerState<_ViewersTab> createState() => _ViewersTabState();
}

class _ViewersTabState extends ConsumerState<_ViewersTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = AppLocalizations.of(context);
    final t = context.type;
    return AsyncView<ProfileViewers>(
      value: ref.watch(profileViewersProvider),
      onRetry: () => ref.invalidate(profileViewersProvider),
      data: (v) {
        if (v.count == 0) {
          return EmptyState(icon: Icons.visibility_outlined, title: l.viewersEmptyTitle, body: l.viewersEmptyBody);
        }
        return RefreshIndicator(
          color: OlfaColors.primary,
          onRefresh: () => ref.refresh(profileViewersProvider.future),
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 12, 20, OlfaSize.navBarClearance(context)),
            children: [
              if (v.locked) ...[
                _ViewersUpsell(count: v.count),
                const SizedBox(height: 16),
                // shapes only: who they are stays hidden until Premium
                for (var i = 0; i < v.count.clamp(0, 6); i++) const _HiddenViewerRow(),
              ] else ...[
                Text(l.viewersNote, style: t.caption),
                const SizedBox(height: 8),
                for (final x in v.items) _ViewerRow(x: x),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ViewersUpsell extends StatelessWidget {
  const _ViewersUpsell({required this.count});
  final int count;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    return OlfaCard(
      color: OlfaColors.black,
      borderColor: OlfaColors.black,
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 48, height: 48, decoration: BoxDecoration(color: OlfaColors.white.withValues(alpha: 0.14), borderRadius: OlfaRadius.all(16)), child: const Icon(Icons.visibility_outlined, color: OlfaColors.white)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.viewersCount(count), style: t.h3.copyWith(color: OlfaColors.white)),
              Text(l.viewersPremiumBody, style: t.caption.copyWith(color: OlfaColors.white.withValues(alpha: 0.75))),
            ]),
          ),
        ]),
        const SizedBox(height: 14),
        PrimaryButton(label: l.viewersUpgrade, onPressed: () => context.push(Routes.plans)),
      ]),
    );
  }
}

class _HiddenViewerRow extends StatelessWidget {
  const _HiddenViewerRow();
  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          Container(width: 52, height: 52, decoration: BoxDecoration(color: OlfaColors.gray, shape: BoxShape.circle), child: const Icon(Icons.lock_outline_rounded, color: OlfaColors.textMuted, size: 20)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(width: 120, height: 12, decoration: BoxDecoration(color: OlfaColors.gray, borderRadius: OlfaRadius.all(6))),
              const SizedBox(height: 8),
              Container(width: 80, height: 10, decoration: BoxDecoration(color: OlfaColors.gray.withValues(alpha: 0.6), borderRadius: OlfaRadius.all(5))),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _ViewerRow extends StatelessWidget {
  const _ViewerRow({required this.x});
  final ProfileVisit x;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final p = x.profile;
    final when = _whenLabel(context, l, x.at);
    return Semantics(
      button: true,
      label: '${nameAge(context, p.name, p.age)}, $when',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: OlfaRadius.all(16),
        onTap: () => context.pushOnce(Routes.profile(p.id), extra: p),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            OlfaAvatar(url: p.mainPhoto?.thumbUrl, size: 52),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p.name}  ${p.age}', style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(p.showLocation ? '${p.city} · $when' : when, style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
            Icon(Directionality.of(context) == TextDirection.rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, color: OlfaColors.textMuted),
          ]),
        ),
      ),
    );
  }
}

String _whenLabel(BuildContext context, AppLocalizations l, DateTime at0) {
  final loc = switch (langOf(context)) { 'ar' => 'ar_AE', 'fr' => 'fr', 'es' => 'es', _ => 'en' };
  final at = at0.toLocal();
  final now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
  if (days <= 0) return DateFormat.jm(loc).format(at);
  if (days == 1) return l.yesterday;
  return DateFormat.MMMd(loc).format(at);
}

enum _ActivityFilter { all, likes, passes }

/// My own last 30 likes and passes (only I see this).
class _ActivityTab extends ConsumerStatefulWidget {
  const _ActivityTab();
  @override
  ConsumerState<_ActivityTab> createState() => _ActivityTabState();
}

class _ActivityTabState extends ConsumerState<_ActivityTab> with AutomaticKeepAliveClientMixin {
  _ActivityFilter _f = _ActivityFilter.all;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = AppLocalizations.of(context);
    final t = context.type;
    return AsyncView<List<SwipeRecord>>(
      value: ref.watch(recentSwipesProvider),
      onRetry: () => ref.invalidate(recentSwipesProvider),
      data: (all) {
        if (all.isEmpty) {
          return EmptyState(icon: Icons.history_rounded, title: l.activityEmptyTitle, body: l.activityEmptyBody, action: PrimaryButton(label: l.navDiscover, expand: false, onPressed: () => context.go(Routes.discover)));
        }
        final items = switch (_f) {
          _ActivityFilter.all => all,
          _ActivityFilter.likes => all.where((x) => x.liked).toList(),
          _ActivityFilter.passes => all.where((x) => !x.liked).toList(),
        };
        return RefreshIndicator(
          color: OlfaColors.primary,
          onRefresh: () => ref.refresh(recentSwipesProvider.future),
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 12, 20, OlfaSize.navBarClearance(context)),
            children: [
              Text(l.activityNote, style: t.caption),
              const SizedBox(height: 10),
              Wrap(spacing: 8, children: [
                for (final f in _ActivityFilter.values)
                  OlfaChoice(
                    small: true,
                    label: switch (f) { _ActivityFilter.all => l.all, _ActivityFilter.likes => l.activityLiked, _ActivityFilter.passes => l.activityPassed },
                    selected: _f == f,
                    onTap: () => setState(() => _f = f),
                  ),
              ]),
              const SizedBox(height: 8),
              if (items.isEmpty)
                Padding(padding: const EdgeInsets.symmetric(vertical: 32), child: Text(l.noResults, textAlign: TextAlign.center, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted)))
              else
                for (final x in items) _ActivityRow(x: x),
            ],
          ),
        );
      },
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.x});
  final SwipeRecord x;

  String _when(BuildContext context, AppLocalizations l) {
    final loc = switch (langOf(context)) { 'ar' => 'ar_AE', 'fr' => 'fr', 'es' => 'es', _ => 'en' };
    final at = x.at.toLocal();
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
    if (days <= 0) return DateFormat.jm(loc).format(at);
    if (days == 1) return l.yesterday;
    return DateFormat.MMMd(loc).format(at);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final p = x.profile;
    final (icon, label, color) = x.matched
        ? (Icons.favorite_rounded, l.activityMatched, OlfaColors.primary)
        : x.liked
            ? (Icons.favorite_border_rounded, l.activityLiked, OlfaColors.primary)
            : (Icons.heart_broken_outlined, l.activityPassed, OlfaColors.textMuted);
    return Semantics(
      button: true,
      label: '${nameAge(context, p.name, p.age)}, $label, ${_when(context, l)}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: OlfaRadius.all(16),
        onTap: () => context.pushOnce(Routes.profile(p.id), extra: p),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            OlfaAvatar(url: p.mainPhoto?.thumbUrl, size: 52),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p.name}  ${p.age}', style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(p.showLocation ? '${p.city} · ${_when(context, l)}' : _when(context, l), style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(color: x.liked ? OlfaColors.primaryTint() : OlfaColors.gray.withValues(alpha: 0.6), borderRadius: OlfaRadius.all(999)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 15, color: color),
                const SizedBox(width: 4),
                Text(label, style: t.caption.copyWith(color: color, fontWeight: FontWeight.w700)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
