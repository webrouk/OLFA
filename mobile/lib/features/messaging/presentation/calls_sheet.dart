import 'package:flutter/material.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';

/// Calls (v0.65): the chat shows a call button so the place for voice and video
/// calls is there, but nothing is placed or connected — no calling code, no
/// server endpoints. The button only opens this sheet saying calls are not
/// available in the member's region yet.
Future<void> showCallsSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => const _CallsSheet(),
    );

class _CallsSheet extends StatelessWidget {
  const _CallsSheet();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    Widget row(IconData icon, String label) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(borderRadius: OlfaRadius.all(14), border: Border.all(color: OlfaColors.gray)),
          child: Row(children: [
            Icon(icon, size: 22, color: OlfaColors.textMuted),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: OlfaColors.textMuted))),
            OlfaTag(l.callsUnavailableTag, icon: Icons.lock_outline_rounded),
          ]),
        );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(20)),
            child: const Icon(Icons.call_outlined, size: 30, color: OlfaColors.primary),
          ),
        ),
        const SizedBox(height: 16),
        Text(l.callsTitle, textAlign: TextAlign.center, style: t.h2),
        const SizedBox(height: 8),
        Text(l.callsBody, textAlign: TextAlign.center, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted, height: 1.5)),
        const SizedBox(height: 20),
        row(Icons.call_outlined, l.callsVoice),
        const SizedBox(height: 8),
        row(Icons.videocam_outlined, l.callsVideo),
        const SizedBox(height: 20),
        PrimaryButton(label: l.callsOk, onPressed: () => Navigator.of(context).pop()),
      ]),
    );
  }
}
