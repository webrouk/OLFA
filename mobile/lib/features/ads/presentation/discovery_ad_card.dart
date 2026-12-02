import 'package:flutter/material.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../data/native_ad_gateway.dart';

/// A native ad in Explore that looks like a profile card: same size, corner
/// radius and shadow as [ProfileCard], the ad's media full-bleed, the "Ad"
/// capsule where "Active today" sits, the headline where the name is and the
/// call-to-action under it (laid out by the native factory, see
/// [kProfileCardAdFactoryId]). The action column beside it is Explore's.
///
/// Touches on the ad go only to the ad: the card has no swipe gesture and is
/// never wrapped by the like/pass GestureDetector.
class DiscoveryAdCard extends StatelessWidget {
  const DiscoveryAdCard({super.key, required this.ad, this.actionsInset = 0});
  final LoadedNativeAd ad;

  /// Room left for Explore's action column (the native layout keeps its text clear of it).
  final double actionsInset;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Semantics(
      container: true,
      label: l.adSponsored,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: OlfaColors.gray,
          borderRadius: OlfaRadius.all(OlfaRadius.profileCard),
          boxShadow: [BoxShadow(color: OlfaColors.black.withValues(alpha: 0.10), blurRadius: 24, offset: const Offset(0, 8))],
        ),
        child: ClipRRect(
          borderRadius: OlfaRadius.all(OlfaRadius.profileCard),
          // Own layer: the platform view repaints without repainting Explore.
          child: RepaintBoundary(child: ad.view()),
        ),
      ),
    );
  }
}
