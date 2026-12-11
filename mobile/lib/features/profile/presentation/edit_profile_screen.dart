import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../application/profile_controllers.dart';
import '../data/profile_repository_impl.dart';
import '../domain/profile_draft.dart';
import 'profile_sections.dart';
import 'setup_screens.dart' show PhotoGrid, profileErrors, profileErrorText;

/// Saves the draft; a changed name or photos send the profile back to review.
Future<bool> _saveDraft(BuildContext context, WidgetRef ref, ProfileDraft original) async {
  final l = AppLocalizations.of(context);
  final d = ref.read(profileDraftProvider);
  final reReview = d.name.trim() != original.name.trim() || d.photoSlots.toString() != original.photoSlots.toString();
  if (reReview) {
    final ok = await showConfirmation(context, title: l.reReviewTitle, body: l.reReviewBody, confirmLabel: l.save, icon: Icons.hourglass_top_rounded);
    if (!ok) return false;
  }
  try {
    await ref.read(profileRepositoryProvider).updateProfile(d);
    ref.invalidate(myProfileProvider);
    if (context.mounted) showToast(context, l.saved);
    return true;
  } catch (e) {
    if (context.mounted) showToast(context, failureMessage(context, e));
    return false;
  }
}

/// 21 — Edit profile: photos, overall completion, and the six sections with
/// their progress. Each section opens on its own page and saves on its own.
class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});
  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  late ProfileDraft _original = ref.read(profileDraftProvider);
  bool _busy = false;

  bool get _photosChanged => ref.read(profileDraftProvider).photoSlots.toString() != _original.photoSlots.toString();

  Future<void> _savePhotos() async {
    final l = AppLocalizations.of(context);
    if (ref.read(profileDraftProvider).photoCount < ProfileDraft.minPhotos) return showToast(context, l.errorMinPhotos);
    setState(() => _busy = true);
    final ok = await _saveDraft(context, ref, _original);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _original = ref.read(profileDraftProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final d = ref.watch(profileDraftProvider);
    final ctrl = ref.read(profileDraftProvider.notifier);
    final pct = draftCompletion(d);
    final missing = [for (final s in ProfileSection.values) if (s.progress(d).$1 < s.progress(d).$2) s];

    return FormPage(
      title: l.editProfile,
      action: _photosChanged ? PrimaryButton(label: l.savePhotos, loading: _busy, onPressed: _savePhotos) : null,
      children: [
        // completion
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: OlfaColors.white, borderRadius: OlfaRadius.all(20), border: Border.all(color: OlfaColors.gray)),
          child: Row(children: [
            SizedBox(
              width: 58,
              height: 58,
              child: Stack(alignment: Alignment.center, children: [
                CircularProgressIndicator(value: pct / 100, strokeWidth: 6, color: OlfaColors.primary, backgroundColor: OlfaColors.gray),
                Text('$pct%', textDirection: TextDirection.ltr, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700)),
              ]),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(pct >= 100 ? l.profileCompleteTitle : l.profileStrengthTitle, style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(missing.isEmpty ? l.profileCompleteBody : l.profileStrengthBody(missing.first.title(l)), style: t.caption),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 20),
        Semantics(header: true, child: Text(l.photos, style: t.h3)),
        const SizedBox(height: 4),
        Text(l.reReviewNote, style: t.caption),
        const SizedBox(height: 12),
        PhotoGrid(slots: d.photoSlots, videos: d.videoSlots, onToggle: ctrl.togglePhoto, onAddVideo: ctrl.addVideo),
        const SizedBox(height: 24),
        Semantics(header: true, child: Text(l.profileSections, style: t.h3)),
        const SizedBox(height: 10),
        for (final s in ProfileSection.values) _SectionTile(section: s, draft: d),
      ],
    );
  }
}

class _SectionTile extends StatelessWidget {
  const _SectionTile({required this.section, required this.draft});
  final ProfileSection section;
  final ProfileDraft draft;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final (done, total) = section.progress(draft);
    final full = done == total;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: OlfaColors.white,
        shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(18), side: const BorderSide(color: OlfaColors.gray)),
        child: InkWell(
          borderRadius: OlfaRadius.all(18),
          onTap: () => context.push(Routes.editSection(section.name)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(12)),
                child: Icon(section.icon, size: 22, color: OlfaColors.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(section.title(l), style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700)),
                  Text(section.sub(l), style: t.caption, maxLines: 2),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: OlfaRadius.all(4),
                    child: LinearProgressIndicator(value: done / total, minHeight: 5, color: OlfaColors.primary, backgroundColor: OlfaColors.gray),
                  ),
                ]),
              ),
              const SizedBox(width: 12),
              Column(children: [
                Icon(full ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, size: 20, color: full ? OlfaColors.primary : OlfaColors.textMuted),
                const SizedBox(height: 4),
                Text('$done/$total', textDirection: TextDirection.ltr, style: t.caption),
              ]),
              const SizedBox(width: 4),
              Icon(Directionality.of(context) == TextDirection.rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, color: OlfaColors.textMuted),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One section on its own page (from Edit profile).
class EditProfileSectionScreen extends ConsumerStatefulWidget {
  const EditProfileSectionScreen({super.key, required this.section});
  final ProfileSection section;
  @override
  ConsumerState<EditProfileSectionScreen> createState() => _EditProfileSectionScreenState();
}

class _EditProfileSectionScreenState extends ConsumerState<EditProfileSectionScreen> {
  late final ProfileDraft _original = ref.read(profileDraftProvider);
  bool _busy = false;
  bool _submitted = false;

  Future<void> _save() async {
    setState(() => _submitted = true);
    final errors = profileErrors(ref.read(profileDraftProvider));
    if (widget.section.fields.any((k) => errors[k] != null)) return;
    setState(() => _busy = true);
    final ok = await _saveDraft(context, ref, _original);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      _saved = true;
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final errors = profileErrors(ref.watch(profileDraftProvider));
    final s = widget.section;
    return PopScope(
      // leaving without saving puts the section back as it was
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && !_busy && !_savedOrUnchanged()) ref.read(profileDraftProvider.notifier).update((_) => _original);
      },
      child: FormPage(
        title: s.title(l),
        action: PrimaryButton(label: l.save, loading: _busy, onPressed: _save),
        children: [
          Text(s.sub(l), style: context.type.bodyMedium.copyWith(color: OlfaColors.textMuted)),
          const SizedBox(height: 18),
          ProfileSectionFields(section: s, e: (k) => _submitted ? profileErrorText(l, errors[k]) : null),
        ],
      ),
    );
  }

  bool _saved = false;
  bool _savedOrUnchanged() => _saved || identical(ref.read(profileDraftProvider), _original);
}
