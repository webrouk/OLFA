import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/models/models.dart';
import '../application/chat_controller.dart';

/// "1 minute" · "2 minutes" · "5 minutes" · "1 hour" · "1 day" · "1 week".
String disappearLabel(AppLocalizations l, int seconds) => switch (seconds) {
      60 => l.disappear1m,
      120 => l.disappear2m,
      300 => l.disappear5m,
      3600 => l.disappear1h,
      86400 => l.disappear1d,
      604800 => l.disappear1w,
      _ => l.disappearOff,
    };

/// The notice both people see when the timer changes ("disappear:300").
String disappearNotice(AppLocalizations l, String body, {required bool mine, required String peer}) {
  final s = int.tryParse(body.startsWith('disappear:') ? body.substring(10) : '') ?? 0;
  if (s <= 0) return mine ? l.disappearTurnedOffByYou : l.disappearTurnedOffBy(peer);
  return mine ? l.disappearTurnedOnByYou(disappearLabel(l, s)) : l.disappearTurnedOnBy(peer, disappearLabel(l, s));
}

/// The chat's disappearing-message timer: off · 1 min · 2 min · 5 min · 1 h · 1 day · 1 week.
/// Either person can change it; new messages follow it, both see a notice.
Future<void> showDisappearSheet(BuildContext context, WidgetRef ref, String conversationId) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _DisappearSheet(conversationId: conversationId),
    );

class _DisappearSheet extends ConsumerWidget {
  const _DisappearSheet({required this.conversationId});
  final String conversationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final current = ref.watch(chatControllerProvider(conversationId).select((s) => s.valueOrNull?.disappearSeconds ?? 0));

    Future<void> choose(int seconds) async {
      Navigator.of(context).pop();
      if (seconds == current) return;
      final err = await ref.read(chatControllerProvider(conversationId).notifier).setDisappearing(seconds);
      if (err != null && context.mounted) showToast(context, failureMessage(context, err));
    }

    Widget option(int seconds) {
      final on = seconds == current;
      return Semantics(
        inMutuallyExclusiveGroup: true,
        checked: on,
        child: OlfaListTile(
          icon: seconds == 0 ? Icons.timer_off_outlined : Icons.timer_outlined,
          title: seconds == 0 ? l.disappearOff : disappearLabel(l, seconds),
          showChevron: false,
          onTap: () => choose(seconds),
          trailing: Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: OlfaColors.black),
        ),
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l.disappearTitle, style: t.h2),
          const SizedBox(height: 6),
          Text(l.disappearBody, style: t.bodySmall.copyWith(color: OlfaColors.textMuted)),
          const SizedBox(height: 14),
          TileGroup(children: [option(0), for (final s in kDisappearOptions) option(s)]),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.info_outline_rounded, size: 16, color: OlfaColors.textMuted),
            const SizedBox(width: 8),
            Expanded(child: Text(l.disappearNote, style: t.caption)),
          ]),
          const SizedBox(height: OlfaSpace.xs),
        ]),
      ),
    );
  }
}
