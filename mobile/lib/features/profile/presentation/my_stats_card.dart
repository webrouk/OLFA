import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../boosts/data/boosts_repository_impl.dart';
import '../../boosts/presentation/boost_sheet.dart';
import '../../discovery/data/discovery_repository_impl.dart';
import '../../matching/data/matching_repository_impl.dart';
import '../../subscriptions/application/entitlements_controller.dart';

/// "My activity": what is left today and how the profile is doing, in one
/// calm grid — likes and conversation starters left today, compliments left
/// this month, boosts held (or the one running), profile views in 24 h, likes
/// received and matches. Each tile opens the place it is about.
class MyStatsCard extends ConsumerWidget {
  const MyStatsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final ent = ref.watch(entitlementsProvider).valueOrNull;
    final boost = ref.watch(boostStatusProvider).valueOrNull;
    final views = ref.watch(profileViewersProvider).valueOrNull;
    final likes = ref.watch(likesReceivedProvider).valueOrNull;
    final matches = ref.watch(matchesProvider).valueOrNull;
    // one number: what is left (never "7/10")
    String of(int? left) => left == null ? '—' : '$left';

    final tiles = <_Stat>[
      _Stat(Icons.favorite_rounded, of(ent?.likesLeft), l.statLikesLeft, () => context.go(Routes.discover)),
      _Stat(Icons.chat_bubble_outline_rounded, of(ent?.messagesLeft), l.statStartersLeft, () => context.go(Routes.matches)),
      _Stat(Icons.auto_awesome_rounded, of(ent?.complimentsLeft), l.statComplimentsLeft, () => context.go(Routes.discover)),
      _Stat(Icons.bolt_rounded, boost == null ? '—' : (boost.isActive ? l.statBoostLive : of(boost.available)), l.statBoosts, () => showBoostSheet(context), lit: boost?.isActive ?? false),
      _Stat(Icons.visibility_outlined, views == null ? '—' : '${views.count}', l.statViews24h, () => context.go(Routes.likes)),
      _Stat(Icons.favorite_border_rounded, likes == null ? '—' : '${likes.count}', l.statLikesReceived, () => context.go(Routes.likes)),
      _Stat(Icons.people_alt_outlined, matches == null ? '—' : '${matches.length}', l.statMatches, () => context.go(Routes.matches)),
      if (boost != null) _Stat(Icons.trending_up_rounded, '${boost.shown24h}', l.statShown24h, () => showBoostSheet(context)),
    ];

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      decoration: BoxDecoration(color: OlfaColors.white, borderRadius: OlfaRadius.all(OlfaRadius.card), border: Border.all(color: OlfaColors.gray)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.insights_rounded, size: 20, color: OlfaColors.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(l.statTitle, style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700))),
          Text(l.statResets, style: t.caption),
        ]),
        if (ent?.welcomeUntil != null) ...[
          const SizedBox(height: 6),
          Row(children: [
            const Icon(Icons.card_giftcard_rounded, size: 16, color: OlfaColors.primary),
            const SizedBox(width: 6),
            Expanded(child: Text(l.welcomeUntil(DateFormat.MMMd(Localizations.localeOf(context).languageCode).format(ent!.welcomeUntil!)), style: t.caption.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w600))),
          ]),
        ],
        const SizedBox(height: 10),
        LayoutBuilder(builder: (context, c) {
          // 4 per row on phones, wraps on narrow screens / large text
          final cols = c.maxWidth >= 340 ? 4 : 3;
          final w = (c.maxWidth - (cols - 1) * 8) / cols;
          return Wrap(spacing: 8, runSpacing: 8, children: [for (final s in tiles) SizedBox(width: w, child: _StatTile(s))]);
        }),
      ]),
    );
  }
}

class _Stat {
  const _Stat(this.icon, this.value, this.label, this.onTap, {this.lit = false});
  final IconData icon;
  final String value;
  final String label;
  final VoidCallback onTap;
  final bool lit;
}

class _StatTile extends StatelessWidget {
  const _StatTile(this.s);
  final _Stat s;
  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Semantics(
      button: true,
      label: '${s.label}: ${s.value}',
      excludeSemantics: true,
      child: Material(
        color: s.lit ? OlfaColors.primary : OlfaColors.gray,
        borderRadius: OlfaRadius.all(14),
        child: InkWell(
          borderRadius: OlfaRadius.all(14),
          onTap: s.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            child: Column(children: [
              Icon(s.icon, size: 18, color: s.lit ? OlfaColors.white : OlfaColors.primary),
              const SizedBox(height: 4),
              Text(s.value, textDirection: TextDirection.ltr, style: t.bodyLarge.copyWith(fontWeight: FontWeight.w800, fontFamily: 'Montserrat', color: s.lit ? OlfaColors.white : null)),
              Text(s.label, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: t.caption.copyWith(height: 1.2, color: s.lit ? OlfaColors.white : null)),
            ]),
          ),
        ),
      ),
    );
  }
}
