import 'package:flutter/material.dart';
import 'my_stats_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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
import '../../subscriptions/application/entitlements_controller.dart';
import '../application/profile_controllers.dart';
import '../../../shared/components/verification_ticks.dart';
import '../../settings/data/settings_repository.dart';
import '../../settings/presentation/privacy_screen.dart' show VisibilityCard;
import '../../matching/data/matching_repository_impl.dart';
import '../../stories/presentation/stories_widgets.dart';
import '../../discovery/data/discovery_repository_impl.dart';

/// 17 — My profile (hub for account & services)
class MyProfileScreen extends ConsumerWidget {
  const MyProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final ent = ref.watch(entitlementsProvider).valueOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.screenMyProfile),
        automaticallyImplyLeading: false,
        actions: [OlfaIconButton(icon: Icons.settings_outlined, tooltip: l.screenSettings, onPressed: () => context.push(Routes.settings)), const SizedBox(width: 8)],
      ),
      body: AsyncView<UserProfile>(
        value: ref.watch(myProfileProvider),
        onRetry: () => ref.invalidate(myProfileProvider),
        data: (me) {
          final paid = ent != null && ent.plan != PlanCode.free;
          return ListView(
            padding: EdgeInsets.fromLTRB(20, 0, 20, OlfaSize.navBarClearance(context)),
            children: [
              // v0.67: a social-style header — photo with the completeness ring on one
              // side, three counts on the other; name, place and bio under them; then
              // two equal buttons (edit · view as others)
              const SizedBox(height: 8),
              Row(children: [
                Semantics(
                  button: me.completeness < 100,
                  label: '${l.profileCompleteness} ${me.completeness}%',
                  child: GestureDetector(
                    onTap: () => _edit(context, ref, me),
                    child: SizedBox(
                      width: 96,
                      height: 96,
                      child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                        SizedBox.expand(
                          child: CircularProgressIndicator(value: me.completeness / 100, strokeWidth: 4, strokeCap: StrokeCap.round, color: OlfaColors.primary, backgroundColor: OlfaColors.gray),
                        ),
                        OlfaAvatar(size: 82, url: me.mainPhoto?.thumbUrl),
                        Positioned(
                          bottom: -8,
                          child: ExcludeSemantics(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(color: OlfaColors.primary, borderRadius: OlfaRadius.all(10), border: Border.all(color: OlfaColors.white, width: 2)),
                              child: Text('${me.completeness}%', textDirection: TextDirection.ltr, style: t.number(11, color: OlfaColors.white)),
                            ),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                const Expanded(child: _HeaderCounts()),
              ]),
              const SizedBox(height: 14),
              Row(children: [
                Flexible(child: Text(nameAge(context, me.name, me.age), style: t.h2.copyWith(fontSize: 21))),
                const SizedBox(width: 6),
                VerificationMark(profile: me, size: 19),
              ]),
              const SizedBox(height: 2),
              Row(children: [
                const Icon(Icons.place_outlined, size: 15, color: OlfaColors.textMuted),
                const SizedBox(width: 4),
                Flexible(child: Text([if (placeLabel(context, me).isNotEmpty) placeLabel(context, me), countryLabel(context, me.countryIso)].join(' · '), style: t.caption)),
              ]),
              if (me.bio.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(me.bio.trim(), maxLines: 3, overflow: TextOverflow.ellipsis, style: t.bodyMedium.copyWith(height: 1.5)),
              ],
              if (me.completeness < 100) ...[
                const SizedBox(height: 8),
                Text(l.completenessTip, style: t.caption),
              ],
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: _HeaderButton(icon: Icons.edit_outlined, label: l.editProfile, filled: true, onTap: () => _edit(context, ref, me))),
                const SizedBox(width: 8),
                Expanded(child: _HeaderButton(icon: Icons.visibility_outlined, label: l.viewAsOthers, onTap: () => context.pushOnce(Routes.profile(me.id), extra: me))),
              ]),
              // v0.68: stories — add a photo or a 15-second video for 24 hours
              const SizedBox(height: 16),
              const MyStoriesRow(),
              const SizedBox(height: 10),
              // My activity: what is left today and how the profile is doing
              const MyStatsCard(),
              const SizedBox(height: 12),
              // Who can see me — mirrors Privacy & security (server-enforced).
              Consumer(builder: (context, ref, _) {
                final priv = ref.watch(privacyProvider).valueOrNull;
                return priv == null ? const SizedBox.shrink() : VisibilityCard(settings: priv, onTap: () => context.push(Routes.privacy));
              }),
              SectionLabel(l.sectionAboutMe),
              TileGroup(children: [
                OlfaListTile(icon: Icons.people_alt_outlined, title: l.prefsTitleShort, onTap: () => context.pushOnce(Routes.partnerPreferences)),
              ]),
              SectionLabel(l.sectionSubscription),
              OlfaCard(
                color: paid ? OlfaColors.black : OlfaColors.white,
                borderColor: paid ? OlfaColors.black : OlfaColors.gray,
                padding: const EdgeInsets.all(16),
                child: Row(children: [
                  Icon(Icons.workspace_premium_outlined, color: paid ? OlfaColors.white : OlfaColors.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l.currentPlan, style: t.caption.copyWith(color: paid ? OlfaColors.white.withValues(alpha: 0.7) : null)),
                      Text(ent == null ? '—' : l.planLabel(ent.plan), style: t.h3.copyWith(color: paid ? OlfaColors.white : null)),
                    ]),
                  ),
                  PrimaryButton(label: paid ? l.manage : l.upgrade, expand: false, inverted: paid, onPressed: () => context.push(Routes.plans)),
                ]),
              ),
              const SizedBox(height: 10),
              TileGroup(children: [
                OlfaListTile(icon: Icons.receipt_long_outlined, title: l.screenPayments, onTap: () => context.push(Routes.payments)),
              ]),
              SectionLabel(l.sectionAccount),
              TileGroup(children: [
                OlfaListTile(icon: Icons.shield_outlined, title: l.screenPrivacy, onTap: () => context.push(Routes.privacy)),
                OlfaListTile(icon: Icons.notifications_none_rounded, title: l.screenNotifications, onTap: () => context.push(Routes.notifications)),
                OlfaListTile(icon: Icons.help_outline_rounded, title: l.screenHelp, onTap: () => context.push(Routes.help)),
                OlfaListTile(icon: Icons.settings_outlined, title: l.screenSettings, onTap: () => context.push(Routes.settings)),
              ]),
            ],
          );
        },
      ),
    );
  }

  void _edit(BuildContext context, WidgetRef ref, UserProfile me) {
    ref.read(profileDraftProvider.notifier).loadForEditing(me);
    context.pushOnce(Routes.editProfile);
  }
}

/// Likes · Matches · Views, side by side like a social profile's counts; each opens its tab of the heart page.
class _HeaderCounts extends ConsumerWidget {
  const _HeaderCounts();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final likes = ref.watch(likesReceivedProvider.select((v) => v.valueOrNull?.count));
    final matches = ref.watch(matchesProvider.select((v) => v.valueOrNull?.length));
    final views = ref.watch(profileViewersProvider.select((v) => v.valueOrNull?.count));
    Widget count(int? n, String label, String route) => Expanded(
          child: Semantics(
            button: true,
            label: '$label ${n ?? 0}',
            excludeSemantics: true,
            child: InkWell(
              borderRadius: OlfaRadius.all(12),
              onTap: () => context.go(route),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(children: [
                  Text(n == null ? '–' : '$n', textDirection: TextDirection.ltr, style: t.number(20)),
                  const SizedBox(height: 2),
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                ]),
              ),
            ),
          ),
        );
    return Row(children: [
      count(likes, l.likedYou, Routes.likes),
      count(matches, l.screenMatches, Routes.matches),
      count(views, l.viewedYou, Routes.viewers),
    ]);
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({required this.icon, required this.label, required this.onTap, this.filled = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) => Material(
        color: filled ? OlfaColors.primary : OlfaColors.gray,
        borderRadius: OlfaRadius.all(12),
        child: InkWell(
          borderRadius: OlfaRadius.all(12),
          onTap: onTap,
          child: SizedBox(
            height: 42,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 17, color: filled ? OlfaColors.white : OlfaColors.black),
              const SizedBox(width: 6),
              Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.bodySmall.copyWith(fontWeight: FontWeight.w700, color: filled ? OlfaColors.white : OlfaColors.black))),
            ]),
          ),
        ),
      );
}
