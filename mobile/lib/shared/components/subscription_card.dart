import 'package:flutter/material.dart';

import '../../core/localization/generated/app_localizations.dart';
import '../../core/theme/olfa_colors.dart';
import '../../core/theme/olfa_spacing.dart';
import '../../core/theme/olfa_typography.dart';
import '../../core/widgets/olfa_widgets.dart';
import '../models/models.dart';
import 'labels.dart';

/// What a member plan gives, best-selling lines first (the same list on plan
/// cards and in the paywall): daily use, then reach, then visibility & privacy.
List<String> memberPlanFeatures(AppLocalizations l, PlanInfo plan) => [
      l.planLikesPerDay(plan.dailyLikes),
      l.planStartersPerDay(plan.dailyMessages),
      if (plan.monthlyCompliments > 0) l.planComplimentsMonth(plan.monthlyCompliments),
      if (plan.dailyUndos > 0) l.planUndos(plan.dailyUndos),
      if (plan.boostIntervalHours > 0) l.planBoostEvery(plan.boostIntervalHours),
      plan.code == PlanCode.free ? l.planBasicFilters : (plan.code == PlanCode.plus ? l.planExtraFilters : l.planAllFilters),
      if (plan.searchOutsideCountry) l.planOtherCountries,
      if (plan.seeWhoLikedYou) l.planSeeLikes,
      if (plan.seeProfileViewers) l.planSeeViewers,
      if (plan.visibleConversations < 0) l.planUnlimitedChats else if (plan.visibleConversations > 0) l.planChatsKept(plan.visibleConversations),
      if (plan.voiceNotesPerConversation < 0) l.planUnlimitedVoice,
      if (plan.incognito) l.planIncognito,
      if (plan.priorityVisibility) l.planPriority,
      if (plan.code != PlanCode.free && !plan.showAds) l.planNoAds,
    ];

class SubscriptionCard extends StatelessWidget {
  const SubscriptionCard({super.key, required this.plan, required this.selected, required this.current, required this.onTap, this.highlight = false, this.professional = false});
  final PlanInfo plan;
  final bool selected;
  final bool current;
  final bool highlight;
  final VoidCallback onTap;

  /// Counselor plans list their own benefits (directory placement, badge, insights).
  final bool professional;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final fg = highlight ? OlfaColors.white : OlfaColors.black;
    final features = professional
        ? <String>[
            // the commission falls as the plan rises (Free 15 % on the free card)
            l.proPlanCommission(plan.commissionPercent ?? 15),
            switch (plan.directoryBoost) { 2 => l.proPlanTopPriority, 1 => l.proPlanPriority, _ => l.proPlanStandardListing },
            if (plan.featuredBadge) l.proPlanFeatured,
            if (plan.profileInsights) l.proPlanInsights,
            if (plan.code == PlanCode.free) l.proPlanCore,
          ]
        : memberPlanFeatures(l, plan);
    return Semantics(
      selected: selected,
      button: true,
      child: PressScale(
        child: Material(
          color: highlight ? OlfaColors.black : OlfaColors.white,
          shape: RoundedRectangleBorder(
            borderRadius: OlfaRadius.all(22),
            side: BorderSide(color: selected ? OlfaColors.primary : (highlight ? OlfaColors.black : OlfaColors.gray), width: selected ? 2.5 : 1.5),
          ),
          child: InkWell(
            borderRadius: OlfaRadius.all(22),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(l.planLabel(plan.code), style: t.h3.copyWith(fontSize: 19, color: fg)),
                      const SizedBox(width: 8),
                      if (highlight) OlfaTag(l.mostPopular, style: OlfaTagStyle.primary),
                      if (current) ...[const SizedBox(width: 6), OlfaTag(l.currentPlan, style: highlight ? OlfaTagStyle.onImage : OlfaTagStyle.accent)],
                      const Spacer(),
                      Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: selected ? (highlight ? OlfaColors.white : OlfaColors.primary) : (highlight ? OlfaColors.white : OlfaColors.textDisabled)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    plan.code == PlanCode.free ? l.planFree : (plan.localizedPrice ?? l.priceFromStore),
                    style: t.caption.copyWith(color: highlight ? OlfaColors.white.withValues(alpha: 0.7) : null),
                  ),
                  const SizedBox(height: 12),
                  for (final f in features)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Icon(Icons.check_rounded, size: 18, color: highlight ? OlfaColors.white : OlfaColors.primary),
                          const SizedBox(width: 8),
                          Expanded(child: Text(f, style: t.bodyMedium.copyWith(color: fg))),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
