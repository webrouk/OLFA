import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../core/sound/sound_service.dart';
import '../../../shared/models/models.dart';
import '../../settings/data/settings_repository.dart';
import '../application/chat_prefs.dart';
import '../data/messaging_repository_impl.dart';

/// Chat settings, from the gear on the Messages page. Two kinds of switch,
/// kept apart so nobody is misled about who sees what:
///  - "What others see" (online status, read receipts) are the same
///    server-enforced, reciprocal privacy settings as Settings › Privacy;
///  - "On this phone" (Enter to send, text size, previews, sounds) only change
///    this device and are remembered on it.
Future<void> showChatSettings(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _ChatSettingsSheet(),
    );

class _ChatSettingsSheet extends ConsumerWidget {
  const _ChatSettingsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final prefs = ref.watch(chatPrefsProvider);
    final ctl = ref.read(chatPrefsProvider.notifier);
    final privacy = ref.watch(privacyProvider).valueOrNull;
    final sounds = ref.watch(soundsEnabledProvider);

    Future<void> change(PrivacySettings next) async {
      final err = await ref.read(privacyProvider.notifier).change(next);
      ref.invalidate(conversationIndexProvider);
      if (err != null && context.mounted) showToast(context, failureMessage(context, err));
    }

    Widget sw(IconData icon, String title, String? sub, bool value, ValueChanged<bool>? onChanged) => MergeSemantics(
          child: OlfaListTile(icon: icon, title: title, subtitle: sub, showChevron: false, onTap: onChanged == null ? null : () => onChanged(!value), trailing: Switch(value: value, onChanged: onChanged)),
        );

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
              child: Row(children: [
                const Icon(Icons.tune_rounded, color: OlfaColors.primary, size: 22),
                const SizedBox(width: 10),
                Expanded(child: Text(l.chatSettingsTitle, style: t.h3)),
              ]),
            ),
            SectionLabel(l.chatSetOthersSee, top: 10),
            TileGroup(children: [
              sw(Icons.circle_outlined, l.showOnline, l.showOnlineSub, privacy?.showOnline ?? true, privacy == null ? null : (v) => change(privacy.copyWith(showOnline: v))),
              sw(Icons.done_all_rounded, l.readReceipts, l.readReceiptsSub, privacy?.readReceipts ?? true, privacy == null ? null : (v) => change(privacy.copyWith(readReceipts: v))),
            ]),
            SectionLabel(l.chatSetThisPhone, top: 18),
            TileGroup(children: [
              sw(Icons.keyboard_return_rounded, l.chatSetEnterSend, l.chatSetEnterSendSub, prefs.enterToSend, (v) => ctl.update(prefs.copyWith(enterToSend: v))),
              sw(Icons.visibility_outlined, l.chatSetPreviews, l.chatSetPreviewsSub, prefs.showPreviews, (v) => ctl.update(prefs.copyWith(showPreviews: v))),
              sw(Icons.music_note_outlined, l.chatSetSounds, null, sounds, (v) => ref.read(soundsEnabledProvider.notifier).set(v)),
            ]),
            SectionLabel(l.chatSetTextSize, top: 18),
            SegmentedButton<ChatTextSize>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: ChatTextSize.small, label: Text(l.chatSizeSmall)),
                ButtonSegment(value: ChatTextSize.normal, label: Text(l.chatSizeNormal)),
                ButtonSegment(value: ChatTextSize.large, label: Text(l.chatSizeLarge)),
              ],
              selected: {prefs.textSize},
              onSelectionChanged: (s) => ctl.update(prefs.copyWith(textSize: s.first)),
            ),
            const SizedBox(height: 10),
            // a live sample, in the reading direction, at the chosen size
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: OlfaColors.primary, borderRadius: OlfaRadius.all(18)),
                child: Text(l.chatSizeSample, style: t.bodyMedium.copyWith(color: OlfaColors.white, height: 1.45, fontSize: (t.bodyMedium.fontSize ?? 15) * prefs.textSize.scale)),
              ),
            ),
            const SizedBox(height: 14),
            TileGroup(children: [
              OlfaListTile(
                icon: Icons.shield_outlined,
                title: l.chatSetMorePrivacy,
                onTap: () {
                  Navigator.of(context).pop();
                  context.push(Routes.privacy);
                },
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
