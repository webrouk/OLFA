import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/models/models.dart';
import '../../profile/application/profile_controllers.dart';

/// While a new account waits for the team's review it can open Explore and
/// look around, but every action (like, pass, compliment, open a profile,
/// filters) slides this sheet up: where the verification stands, step by step,
/// and the one thing to do next if anything is needed.
Future<void> showVerificationStatusSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const _VerificationStatusSheet(),
    );

class _VerificationStatusSheet extends ConsumerWidget {
  const _VerificationStatusSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final info = ref.watch(verificationProvider).valueOrNull;
    final rejected = info?.status == VerificationStatus.rejected || info?.selfieStatus == 'REJECTED';
    final needsSelfie = info?.needsSelfie ?? false;
    // steps: profile sent · selfie sent · team review · visible to members
    final selfieDone = info != null && !needsSelfie;
    final steps = [
      (Icons.person_outline_rounded, l.vsStepProfile, true),
      (Icons.face_retouching_natural_rounded, l.vsStepSelfie, selfieDone),
      (Icons.admin_panel_settings_outlined, l.vsStepReview, info?.status == VerificationStatus.approved),
      (Icons.visibility_outlined, l.vsStepVisible, info?.status == VerificationStatus.approved),
    ];
    final current = steps.indexWhere((s) => !s.$3);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: OlfaColors.primaryTint(), shape: BoxShape.circle),
            child: Icon(rejected ? Icons.error_outline_rounded : Icons.hourglass_top_rounded, size: 36, color: OlfaColors.primary),
          ),
        ),
        const SizedBox(height: 14),
        Text(rejected ? l.vsRejectedTitle : (needsSelfie ? l.vsSelfieTitle : l.vsPendingTitle), style: t.h2, textAlign: TextAlign.center),
        const SizedBox(height: 6),
        Text(rejected ? l.vsRejectedBody : (needsSelfie ? l.vsSelfieBody : l.vsPendingBody), style: t.bodyMedium.copyWith(color: OlfaColors.textMuted), textAlign: TextAlign.center),
        const SizedBox(height: 18),
        // the timeline
        for (final (i, (icon, label, done)) in steps.indexed)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Column(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: done ? OlfaColors.primary : (i == current ? OlfaColors.primaryTint() : OlfaColors.gray),
                  shape: BoxShape.circle,
                ),
                child: Icon(done ? Icons.check_rounded : icon, size: 18, color: done ? OlfaColors.white : (i == current ? OlfaColors.primary : OlfaColors.textMuted)),
              ),
              if (i < steps.length - 1) Container(width: 2, height: 18, color: done ? OlfaColors.primary : OlfaColors.gray),
            ]),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Text(label, style: t.bodyMedium.copyWith(fontWeight: i == current ? FontWeight.w700 : FontWeight.w400, color: done || i == current ? null : OlfaColors.textMuted)),
              ),
            ),
            if (i == current && !rejected) Padding(padding: const EdgeInsets.only(top: 9), child: Text(l.vsNow, style: t.caption.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w700))),
          ]),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: OlfaColors.gray, borderRadius: OlfaRadius.all(14)),
          child: Row(children: [
            const Icon(Icons.explore_outlined, size: 18, color: OlfaColors.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(l.vsBrowseNote, style: t.caption)),
          ]),
        ),
        const SizedBox(height: 16),
        if (rejected || needsSelfie)
          PrimaryButton(
            label: needsSelfie ? l.vsTakeSelfie : l.vsFix,
            icon: needsSelfie ? Icons.photo_camera_front_rounded : Icons.edit_outlined,
            onPressed: () {
              Navigator.of(context).pop();
              context.push(needsSelfie ? Routes.selfieRetake : Routes.verification);
            },
          )
        else
          PrimaryButton(label: l.vsGotIt, onPressed: () => Navigator.of(context).pop()),
        if (!rejected && !needsSelfie)
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              context.push(Routes.verification);
            },
            child: Text(l.vsDetails),
          ),
      ]),
    );
  }
}
