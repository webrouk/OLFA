import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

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
      plan.code == PlanCode.free ? l.planBasicFilters : l.planAllFilters,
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
  const SubscriptionCard({super.key, required this.plan, required this.selected, required this.current, required this.onTap, this.highlight = false});
  final PlanInfo plan;
  final bool selected;
  final bool current;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final fg = highlight ? OlfaColors.white : OlfaColors.black;
    final features = memberPlanFeatures(l, plan);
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
                      if (highlight) OlfaTag(l.mostPopular, style: OlfaTagStyle.onImage),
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

/// Premium's lengths side by side — 1 month · 3 months · 1 year — with the store's
/// price, the price per month and what a longer length saves. The prices are the
/// store's for this storefront (local currency, taxes included), never hard-coded.
class PremiumLengthPicker extends StatelessWidget {
  const PremiumLengthPicker({super.key, required this.offers, required this.selectedDays, required this.onChanged, this.enabled = true});
  final List<PremiumOffer> offers;
  final int selectedDays;
  final ValueChanged<int> onChanged;
  final bool enabled;

  static String lengthLabel(AppLocalizations l, int days) => days >= 360 ? l.lenYear : (days >= 85 ? l.len3Months : l.lenMonth);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final monthly = offers.where((o) => o.months == 1).firstOrNull;
    return Semantics(
      label: l.lenChoose,
      child: Row(children: [
        for (final o in offers) ...[
          if (o != offers.first) const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              inMutuallyExclusiveGroup: true,
              checked: o.durationDays == selectedDays,
              button: true,
              child: InkWell(
                borderRadius: OlfaRadius.all(16),
                onTap: enabled ? () => onChanged(o.durationDays) : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
                  decoration: BoxDecoration(
                    color: o.durationDays == selectedDays ? OlfaColors.black : OlfaColors.white,
                    borderRadius: OlfaRadius.all(16),
                    border: Border.all(color: o.durationDays == selectedDays ? OlfaColors.black : OlfaColors.gray, width: 1.5),
                  ),
                  child: Column(children: [
                    Text(lengthLabel(l, o.durationDays), style: t.bodySmall.copyWith(fontWeight: FontWeight.w700, color: o.durationDays == selectedDays ? OlfaColors.white : OlfaColors.black)),
                    const SizedBox(height: 4),
                    Text(o.price ?? l.priceFromStore,
                        textAlign: TextAlign.center, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700, color: o.durationDays == selectedDays ? OlfaColors.white : OlfaColors.black)),
                    if (o.months > 1 && o.perMonth != null && o.currencyCode != null) ...[
                      const SizedBox(height: 2),
                      Text(l.lenPerMonth(NumberFormat.simpleCurrency(name: o.currencyCode, locale: Localizations.localeOf(context).toLanguageTag()).format(o.perMonth)),
                          textAlign: TextAlign.center, style: t.caption.copyWith(color: o.durationDays == selectedDays ? OlfaColors.white.withValues(alpha: 0.8) : OlfaColors.textMuted)),
                    ],
                    if (o.savingAgainst(monthly) case final s?) ...[
                      const SizedBox(height: 6),
                      OlfaTag(l.lenSave(s), style: o.durationDays == selectedDays ? OlfaTagStyle.onImage : OlfaTagStyle.accent),
                    ],
                  ]),
                ),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}
