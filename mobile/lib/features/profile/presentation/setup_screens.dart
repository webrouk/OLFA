import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/navigation.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/components/reference_pickers.dart';
import '../../../shared/models/models.dart';
import '../application/profile_controllers.dart';
import '../data/profile_repository_impl.dart';
import '../domain/profile_draft.dart';
import '../../verification/domain/selfie_criteria.dart';
import '../../verification/presentation/selfie_screen.dart' show criterionFix;

String? _err(AppLocalizations l, String? key) => switch (key) {
      null => null,
      'required' => l.errorRequired,
      'nameLength' => l.errorNameLength,
      'nameChars' => l.errorNameChars,
      'bioShort' => l.errorBioShort,
      'bioLong' => l.errorBioLong,
      'bioContact' => l.errorBioContact,
      _ => l.errorValidation,
    };

/// Sign-up steps: members 6 (gender, account type, about you, partner,
/// location, photos); professionals 5 (no partner preferences).
/// Steps shown in the progress bar; the last one is the verification selfie (after the photos).
int setupTotal(ProfileDraft d) => d.accountType?.isProfessional ?? false ? 6 : 7;

/// 7 — Gender, with optional height and weight on the same page (step 1)
class GenderScreen extends ConsumerWidget {
  const GenderScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final g = ref.watch(profileDraftProvider).gender;
    final ctrl = ref.read(profileDraftProvider.notifier);

    Widget card(Gender value, String label, IconData icon) {
      final on = g == value;
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: Material(
            color: on ? OlfaColors.primaryTint() : OlfaColors.white,
            shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(18), side: BorderSide(color: on ? OlfaColors.primary : OlfaColors.gray, width: 1.5)),
            child: InkWell(
              borderRadius: OlfaRadius.all(18),
              onTap: () => ctrl.update((d) => d.copyWith(gender: value)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 8),
                child: Column(
                  children: [
                    CircleAvatar(radius: 32, backgroundColor: on ? OlfaColors.primary : OlfaColors.gray, child: Icon(icon, size: 30, color: on ? OlfaColors.white : OlfaColors.black)),
                    const SizedBox(height: 14),
                    Text(label, style: context.type.h3.copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final d = ref.watch(profileDraftProvider);
    return FormPage(
      header: SetupProgress(step: 1, total: setupTotal(d)),
      action: PrimaryButton(label: l.continueLabel, onPressed: g == null ? null : () => context.pushOnce(Routes.accountType)),
      children: [
        PageHeading(l.genderTitle, body: l.genderBody),
        Row(children: [card(Gender.male, l.man, Icons.male_rounded), const SizedBox(width: 12), card(Gender.female, l.woman, Icons.female_rounded)]),
        const SizedBox(height: 22),
        Text(l.bodyMetricsTitle, style: context.type.inputLabel.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(l.bodyMetricsNote, style: context.type.caption),
        const SizedBox(height: 10),
        BodyMetricsFields(
          heightCm: d.heightCm,
          weightKg: d.weightKg,
          onHeight: (v) => ctrl.update((x) => x.copyWith(heightCm: () => v)),
          onWeight: (v) => ctrl.update((x) => x.copyWith(weightKg: () => v)),
        ),
        InfoBanner(text: l.genderNote),
      ],
    );
  }
}

/// 8 — Profile information (step 2/4)
class ProfileInfoScreen extends ConsumerStatefulWidget {
  const ProfileInfoScreen({super.key, this.editMode = false});
  final bool editMode;
  @override
  ConsumerState<ProfileInfoScreen> createState() => _ProfileInfoScreenState();
}

class _ProfileInfoScreenState extends ConsumerState<ProfileInfoScreen> {
  bool _submitted = false;

  /// One anchor per field, in screen order, to scroll to the first one that needs attention.
  final _anchors = {for (final k in const ['name', 'city', 'marital', 'education', 'job', 'religion', 'ethnicity', 'timeline', 'bio', 'interests']) k: GlobalKey()};

  Widget _at(String key, Widget child) => KeyedSubtree(key: _anchors[key], child: child);

  void _showFirstError(Map<String, String?> errors) {
    final first = _anchors.entries.where((e) => errors[e.key] != null).map((e) => e.value.currentContext).whereType<BuildContext>().firstOrNull;
    if (first != null) Scrollable.ensureVisible(first, alignment: 0.15, duration: motion(context, const Duration(milliseconds: 300)));
    showToast(context, AppLocalizations.of(context).completeHighlighted);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final d = ref.watch(profileDraftProvider);
    final ctrl = ref.read(profileDraftProvider.notifier);
    final lang = langOf(context);
    // answers restored from the device: rebuild the text fields with them
    final restored = ref.watch(draftRestoredProvider);

    final errors = <String, String?>{
      'name': ProfileValidators.name(d.name),
      'city': ProfileValidators.required(d.city),
      'marital': ProfileValidators.required(d.maritalStatus),
      'education': ProfileValidators.required(d.education),
      'job': ProfileValidators.required(d.occupation),
      'timeline': ProfileValidators.required(d.timeline),
      'bio': ProfileValidators.bio(d.bio),
      'interests': d.interests.isEmpty ? 'required' : null,
      'religion': d.religion == null ? 'required' : (!d.religionValid ? 'consent' : null),
      'ethnicity': d.ethnicityValid ? null : 'consent',
    };
    String? e(String k) => _submitted ? _err(l, errors[k]) : null;
    final valid = errors.values.every((v) => v == null);

    Widget fieldError(String k) {
      final msg = e(k);
      return msg == null
          ? const SizedBox(height: 18)
          : Padding(padding: const EdgeInsets.only(top: 6, bottom: 12), child: Text(msg, style: context.type.bodySmall.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w500)));
    }

    return FormPage(
      header: widget.editMode ? null : SetupProgress(step: 3, total: setupTotal(d)),
      action: PrimaryButton(
        label: l.continueLabel,
        onPressed: () {
          setState(() => _submitted = true);
          if (valid) {
            context.pushOnce(Routes.preferences);
          } else {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _showFirstError(errors);
            });
          }
        },
      ),
      children: [
        PageHeading(l.infoTitle, body: l.infoBody),
        if (restored > 0 && !widget.editMode) ...[InfoBanner(icon: Icons.restore_rounded, accent: true, text: l.draftRestored), const SizedBox(height: 16)],
        _InfoSection(icon: Icons.person_outline_rounded, title: l.infoSectionBasics, sub: l.infoSectionBasicsSub, first: true),
        _at('name', OlfaTextField(key: ValueKey('name$restored'), label: l.displayName, hint: l.displayNameHint, initialValue: d.name, error: e('name'), autofillHints: const [AutofillHints.givenName], onChanged: (v) => ctrl.update((x) => x.copyWith(name: v)))),
        CountryField(label: l.countryOfResidence, value: d.countryIso, onChanged: (v) => ctrl.update((x) => v == null ? x : x.withCountry(v))),
        NationalityField(
          label: l.nationality,
          value: d.nationality,
          female: d.gender == Gender.female,
          helper: d.nationalityEdited ? null : l.nationalityAutoHint,
          onChanged: (v) => ctrl.update((x) => x.copyWith(nationality: v, nationalityEdited: true)),
        ),
        _at('city', OlfaTextField(key: ValueKey('city$restored'), label: l.city, initialValue: d.city, error: e('city'), onChanged: (v) => ctrl.update((x) => x.copyWith(city: v)))),
        _InfoSection(icon: Icons.school_outlined, title: l.infoSectionBackground, sub: l.infoSectionBackgroundSub),
        _at('marital', Text(l.maritalStatus, style: context.type.inputLabel)),
        const SizedBox(height: 8),
        ChoiceWrap<MaritalStatus>(options: MaritalStatus.values, label: l.maritalLabel, isSelected: (m) => d.maritalStatus == m, onTap: (m) => ctrl.update((x) => x.copyWith(maritalStatus: m))),
        fieldError('marital'),
        _at('education', Text(l.education, style: context.type.inputLabel)),
        const SizedBox(height: 8),
        DropdownButtonFormField<Education>(
          value: d.education,
          isExpanded: true,
          hint: Text(l.select),
          decoration: InputDecoration(errorText: e('education')),
          items: [for (final x in Education.values) DropdownMenuItem(value: x, child: Text(l.educationLabel(x)))],
          onChanged: (v) => ctrl.update((x) => x.copyWith(education: v)),
        ),
        const SizedBox(height: 18),
        KeyedSubtree(key: _anchors['job'], child: const SizedBox.shrink()),
        OccupationField(label: l.occupation, value: d.occupation.isEmpty ? null : d.occupation, error: e('job'), onChanged: (v) => ctrl.update((x) => x.copyWith(occupation: v ?? ''))),
        _InfoSection(icon: Icons.diversity_3_outlined, title: l.infoSectionFaith, sub: l.infoSectionFaithSub),
        KeyedSubtree(key: _anchors['religion'], child: const SizedBox.shrink()),
        ReligionSectFields(
          religion: d.religion,
          sect: d.sect,
          consent: d.religionConsent,
          error: switch (e('religion')) { null => null, _ when d.religion != null => l.religionConsentRequired, final m => m },
          onReligion: (v) => ctrl.update((x) => x.withReligion(v)),
          onSect: (v) => ctrl.update((x) => x.copyWith(sect: () => v)),
          onConsent: (v) => ctrl.update((x) => x.copyWith(religionConsent: v)),
        ),
        KeyedSubtree(key: _anchors['ethnicity'], child: const SizedBox.shrink()),
        EthnicityField(
          value: d.ethnicity,
          consent: d.ethnicityConsent,
          error: e('ethnicity') == null ? null : l.ethnicityConsentRequired,
          onChanged: (v) => ctrl.update((x) => x.copyWith(ethnicity: () => v)),
          onConsent: (v) => ctrl.update((x) => x.copyWith(ethnicityConsent: v)),
        ),
        if (widget.editMode)
          BodyMetricsFields(
            heightCm: d.heightCm,
            weightKg: d.weightKg,
            onHeight: (v) => ctrl.update((x) => x.copyWith(heightCm: () => v)),
            onWeight: (v) => ctrl.update((x) => x.copyWith(weightKg: () => v)),
          ),
        _InfoSection(icon: Icons.favorite_border_rounded, title: l.infoSectionIntentions, sub: l.infoSectionIntentionsSub),
        _at('timeline', Text(l.marriageTimeline, style: context.type.inputLabel)),
        const SizedBox(height: 8),
        ChoiceWrap<MarriageTimeline>(options: MarriageTimeline.values, label: l.timelineLabel, isSelected: (t) => d.timeline == t, onTap: (t) => ctrl.update((x) => x.copyWith(timeline: t))),
        fieldError('timeline'),
        KeyedSubtree(key: _anchors['bio'], child: const SizedBox.shrink()),
        OlfaTextField(key: ValueKey('bio$restored'), label: l.bio, hint: l.bioHint, initialValue: d.bio, maxLines: 4, maxLength: ProfileDraft.bioMax, counter: true, error: e('bio'), onChanged: (v) => ctrl.update((x) => x.copyWith(bio: v))),
        Row(
          key: _anchors['interests'],
          children: [
            Expanded(child: Text(l.interests, style: context.type.inputLabel)),
            Text(l.interestsCount(d.interests.length, ProfileDraft.maxInterests), style: context.type.caption),
          ],
        ),
        const SizedBox(height: 8),
        ChoiceWrap<Interest>(options: kInterests, label: (i) => i.label(lang), isSelected: (i) => d.interests.contains(i.key), onTap: (i) => ctrl.toggleInterest(i.key)),
        fieldError('interests'),
      ],
    );
  }
}

/// A section of "about you": icon, title and one line on what it is for.
class _InfoSection extends StatelessWidget {
  const _InfoSection({required this.icon, required this.title, required this.sub, this.first = false});
  final IconData icon;
  final String title;
  final String sub;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Padding(
      padding: EdgeInsets.only(top: first ? 4 : 18, bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!first) const Divider(height: 1, color: OlfaColors.gray),
        if (!first) const SizedBox(height: 18),
        Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(12)),
            child: Icon(icon, size: 20, color: OlfaColors.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Semantics(
              header: true,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700)),
                Text(sub, style: t.caption),
              ]),
            ),
          ),
        ]),
      ]),
    );
  }
}

/// 9 — Partner preferences during sign-up (the fields are shared with the
/// "Partner preferences" page in My profile).
class PreferencesScreen extends ConsumerWidget {
  const PreferencesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final d = ref.watch(profileDraftProvider);
    final ctrl = ref.read(profileDraftProvider.notifier);
    return FormPage(
      header: SetupProgress(step: 4, total: setupTotal(d)),
      action: PrimaryButton(label: l.continueLabel, onPressed: () => context.pushOnce(Routes.location)),
      children: [
        PageHeading(l.prefsTitle, body: l.prefsBody),
        PartnerPreferencesFields(draft: d, onChanged: (next) => ctrl.update((_) => next)),
      ],
    );
  }
}

/// Age range, country, marital status, children and religion — one widget for
/// sign-up and for editing later, so both always offer the same choices.
class PartnerPreferencesFields extends StatelessWidget {
  const PartnerPreferencesFields({super.key, required this.draft, required this.onChanged});
  final ProfileDraft draft;
  final ValueChanged<ProfileDraft> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final d = draft;
    void set(ProfileDraft Function(ProfileDraft x) f) => onChanged(f(d));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(l.ageRange, style: context.type.inputLabel),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(child: OlfaStepper(semanticLabel: l.ageMin, value: d.prefAgeMin, max: d.prefAgeMax, onChanged: (v) => set((x) => x.copyWith(prefAgeMin: v)))),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(l.to, style: context.type.caption)),
          Expanded(child: OlfaStepper(semanticLabel: l.ageMax, value: d.prefAgeMax, min: d.prefAgeMin, onChanged: (v) => set((x) => x.copyWith(prefAgeMax: v)))),
        ],
      ),
      const SizedBox(height: 22),
      Text(l.country, style: context.type.inputLabel),
      const SizedBox(height: 8),
      ChoiceWrap<bool>(options: const [true, false], label: (b) => b ? l.sameCountry : l.anyCountry, isSelected: (b) => d.prefSameCountry == b, onTap: (b) => set((x) => x.copyWith(prefSameCountry: b))),
      const SizedBox(height: 22),
      Text(l.acceptedMarital, style: context.type.inputLabel),
      const SizedBox(height: 8),
      ChoiceWrap<MaritalStatus>(
        options: MaritalStatus.values,
        label: l.maritalLabel,
        isSelected: d.prefMarital.contains,
        // at least one stays selected
        onTap: (m) {
          final next = {...d.prefMarital};
          if (next.contains(m)) {
            if (next.length > 1) next.remove(m);
          } else {
            next.add(m);
          }
          set((x) => x.copyWith(prefMarital: next));
        },
      ),
      const SizedBox(height: 22),
      Text(l.children, style: context.type.inputLabel),
      const SizedBox(height: 8),
      ChoiceWrap<bool?>(
        options: const [true, null],
        label: (b) => b == true ? l.wantsChildren : l.noPreference,
        isSelected: (b) => d.prefWantsChildren == b,
        onTap: (b) => set((x) => x.copyWith(prefWantsChildren: () => b)),
      ),
      const SizedBox(height: 22),
      Text(l.acceptedReligions, style: context.type.inputLabel),
      const SizedBox(height: 8),
      ReligionFilter(
        religions: d.prefReligions,
        sects: d.prefSects,
        onChanged: (r, s) => set((x) => x.copyWith(prefReligions: r, prefSects: s)),
      ),
      const SizedBox(height: 24),
      InfoBanner(text: l.mutualNote, icon: Icons.people_alt_outlined, accent: true),
    ]);
  }
}

/// My profile → Partner preferences: loads the saved preferences from the
/// server, saves them on their own (no new review) and warns before leaving
/// with unsaved changes. Not part of the sign-up flow.
class EditPartnerPreferencesScreen extends ConsumerStatefulWidget {
  const EditPartnerPreferencesScreen({super.key});
  @override
  ConsumerState<EditPartnerPreferencesScreen> createState() => _EditPartnerPreferencesScreenState();
}

class _EditPartnerPreferencesScreenState extends ConsumerState<EditPartnerPreferencesScreen> {
  ProfileDraft? _saved;
  ProfileDraft? _draft;
  Object? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await ref.read(profileRepositoryProvider).loadPreferences(const ProfileDraft());
      if (!mounted) return;
      setState(() => _saved = _draft = d);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  bool get _dirty => _draft != null && _saved != null && !_samePrefs(_draft!, _saved!);

  static bool _samePrefs(ProfileDraft a, ProfileDraft b) =>
      a.prefAgeMin == b.prefAgeMin &&
      a.prefAgeMax == b.prefAgeMax &&
      a.prefSameCountry == b.prefSameCountry &&
      a.prefWantsChildren == b.prefWantsChildren &&
      a.prefMarital.length == b.prefMarital.length &&
      a.prefMarital.containsAll(b.prefMarital) &&
      a.prefReligions.length == b.prefReligions.length &&
      a.prefReligions.containsAll(b.prefReligions) &&
      a.prefSects.length == b.prefSects.length &&
      a.prefSects.containsAll(b.prefSects);

  Future<void> _save() async {
    final l = AppLocalizations.of(context);
    setState(() => _saving = true);
    try {
      await ref.read(profileRepositoryProvider).savePreferences(_draft!);
      if (!mounted) return;
      setState(() => _saved = _draft);
      showToast(context, l.saved);
      context.pop();
    } catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final d = _draft;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showConfirmation(context, title: l.discardChangesTitle, body: l.discardChangesBody, confirmLabel: l.discard, icon: Icons.edit_off_rounded);
        if (leave && mounted) {
          setState(() => _draft = _saved);
          context.pop();
        }
      },
      child: d == null
          ? Scaffold(
              appBar: AppBar(title: Text(l.prefsTitleShort)),
              body: _error != null ? ErrorState(error: _error!, onRetry: _load) : const LoadingSkeleton(),
            )
          : FormPage(
              title: l.prefsTitleShort,
              action: PrimaryButton(label: l.save, loading: _saving, onPressed: _dirty ? _save : null),
              children: [
                Text(l.prefsBody, style: context.type.bodySmall.copyWith(color: OlfaColors.textMuted)),
                const SizedBox(height: 18),
                PartnerPreferencesFields(draft: d, onChanged: (next) => setState(() => _draft = next)),
              ],
            ),
    );
  }
}

/// 10 — Photo upload (step 4/4)
class PhotosScreen extends ConsumerStatefulWidget {
  const PhotosScreen({super.key});
  @override
  ConsumerState<PhotosScreen> createState() => _PhotosScreenState();
}

class _PhotosScreenState extends ConsumerState<PhotosScreen> {
  // Next: the verification selfie, which then sends the profile for review.
  void _submit() => context.pushOnce(Routes.selfie);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final d = ref.watch(profileDraftProvider);
    final ctrl = ref.read(profileDraftProvider.notifier);
    return FormPage(
      header: SetupProgress(step: setupTotal(d) - 1, total: setupTotal(d)),
      action: PrimaryButton(label: l.continueLabel, onPressed: (d.accountType?.isProfessional ?? false ? d.professionalPhotosReady : d.photosReady) ? _submit : null),
      children: [
        PageHeading(l.photosTitle, body: d.accountType?.isProfessional ?? false ? l.photosBodyProfessional : l.photosBody),
        PhotoGrid(slots: d.photoSlots, onToggle: ctrl.togglePhoto),
        const SizedBox(height: 18),
        for (final tip in [l.photoTip1, l.photoTip2, l.photoTip3])
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [const Icon(Icons.check_rounded, color: OlfaColors.primary, size: 18), const SizedBox(width: 10), Expanded(child: Text(tip, style: context.type.bodyMedium))]),
          ),
        const SizedBox(height: 10),
        InfoBanner(text: l.selfieNextNote, icon: Icons.photo_camera_front_outlined, accent: true),
        const SizedBox(height: 14),
        OlfaCheck(value: d.photoRightsConfirmed, onChanged: (v) => ctrl.update((x) => x.copyWith(photoRightsConfirmed: v)), label: l.photoRights),
        OlfaCheck(value: d.policyAccepted, onChanged: (v) => ctrl.update((x) => x.copyWith(policyAccepted: v)), label: l.photoPolicy),
      ],
    );
  }
}

/// Shared 3×2 photo grid (setup + edit profile). In API mode an empty slot
/// opens the picker and uploads; a filled slot deletes the photo.
class PhotoGrid extends StatefulWidget {
  const PhotoGrid({super.key, required this.slots, required this.onToggle});
  final List<bool> slots;
  final Future<void> Function(int) onToggle;

  @override
  State<PhotoGrid> createState() => _PhotoGridState();
}

class _PhotoGridState extends State<PhotoGrid> {
  int? _busy;

  Future<void> _tap(int i) async {
    if (_busy != null) return;
    setState(() => _busy = i);
    try {
      await widget.onToggle(i);
    } catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final slots = widget.slots;
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 3 / 4,
      children: [
        for (var i = 0; i < slots.length; i++)
          _busy == i
              ? const OlfaSkeleton(height: double.infinity, radius: 18)
              : slots[i]
                  ? ClipRRect(
                      borderRadius: OlfaRadius.all(18),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const PhotoPlaceholder(),
                          if (i == 0) PositionedDirectional(bottom: 8, start: 8, child: OlfaTag(l.mainPhoto, style: OlfaTagStyle.primary)),
                          PositionedDirectional(
                            top: 4,
                            end: 4,
                            child: OlfaIconButton(icon: Icons.close_rounded, tooltip: l.removePhoto, style: OlfaIconStyle.elevated, circle: true, size: 30, onPressed: () => _tap(i)),
                          ),
                        ],
                      ),
                    )
                  : Semantics(
                      button: true,
                      label: l.addPhoto,
                      child: InkWell(
                        borderRadius: OlfaRadius.all(18),
                        onTap: () => _tap(i),
                        child: DottedSlot(label: l.add),
                      ),
                    ),
      ],
    );
  }
}

class DottedSlot extends StatelessWidget {
  const DottedSlot({super.key, required this.label});
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(borderRadius: OlfaRadius.all(18), border: Border.all(color: OlfaColors.textDisabled, width: 1.5)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [Icon(Icons.add_rounded, color: OlfaColors.textMuted), Text(label, style: context.type.caption)],
        ),
      );
}

/// 11 — Verification status (pending / rejected / approved)
class VerificationScreen extends ConsumerWidget {
  const VerificationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final info = ref.watch(verificationProvider);
    return Scaffold(
      body: SafeArea(
        child: ContentWidth(
          child: AsyncView<VerificationInfo>(
            value: info,
            onRetry: () => ref.invalidate(verificationProvider),
            data: (v) {
              final (icon, title, body) = switch (v.status) {
                VerificationStatus.pending => (Icons.hourglass_top_rounded, l.verifPendingTitle, l.verifPendingBody),
                VerificationStatus.rejected => (Icons.error_outline_rounded, l.verifRejectedTitle, l.verifRejectedBody),
                VerificationStatus.approved => (Icons.check_rounded, l.verifApprovedTitle, l.verifApprovedBody),
              };
              final approved = v.status == VerificationStatus.approved;
              // selfie reasons → the matching criterion's "how to fix"
              final selfieFix = switch (v.rejectCode ?? v.selfieRejectCode) {
                'selfie_no_face' || 'selfie_face_covered' => [criterionFix(l, SelfieCriterion.visible)],
                'selfie_multiple_faces' => [criterionFix(l, SelfieCriterion.oneFace)],
                'selfie_blurry' || 'selfie_dark' => [criterionFix(l, SelfieCriterion.quality)],
                'selfie_gesture_wrong' => [criterionFix(l, SelfieCriterion.gesture)],
                'selfie_not_match' => [criterionFix(l, SelfieCriterion.samePerson)],
                'selfie_not_live' => [criterionFix(l, SelfieCriterion.live), criterionFix(l, SelfieCriterion.real)],
                _ => const <String>[],
              };
              final steps = [...v.fixSteps, ...selfieFix];
              return Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.all(20),
                      children: [
                        // Demo-only switcher so reviewers can see all three states.
                        Text(l.previewStates, style: t.caption),
                        const SizedBox(height: 8),
                        SegmentedButton<VerificationStatus>(
                          showSelectedIcon: false,
                          segments: [
                            ButtonSegment(value: VerificationStatus.pending, label: Text(l.statusPending)),
                            ButtonSegment(value: VerificationStatus.rejected, label: Text(l.statusRejected)),
                            ButtonSegment(value: VerificationStatus.approved, label: Text(l.statusApproved)),
                          ],
                          selected: {v.status},
                          onSelectionChanged: (s) => setDemoVerification(ref, s.first),
                        ),
                        const SizedBox(height: 34),
                        Center(
                          child: Container(
                            width: 88,
                            height: 88,
                            decoration: BoxDecoration(
                              color: approved ? OlfaColors.primary : (v.status == VerificationStatus.rejected ? OlfaColors.primaryTint() : OlfaColors.gray),
                              borderRadius: OlfaRadius.all(30),
                            ),
                            child: Icon(icon, size: 40, color: approved ? OlfaColors.white : OlfaColors.primary),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(title, style: t.h2, textAlign: TextAlign.center),
                        const SizedBox(height: 10),
                        Text(body, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted), textAlign: TextAlign.center),
                        const SizedBox(height: 28),
                        if (v.status == VerificationStatus.rejected)
                          OlfaCard(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(l.rejectReason, style: t.caption),
                                const SizedBox(height: 4),
                                Text(v.reason ?? '', style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                                const SizedBox(height: 14),
                                Text(l.howToFix, style: t.caption),
                                const SizedBox(height: 8),
                                for (var i = 0; i < steps.length; i++)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [OlfaTag('${i + 1}', style: OlfaTagStyle.accent), const SizedBox(width: 10), Expanded(child: Text(steps[i], style: t.bodyMedium))],
                                    ),
                                  ),
                              ],
                            ),
                          )
                        else
                          _Timeline(status: v.status),
                        if (v.selfieStatus != null || v.selfieRequired) ...[
                          const SizedBox(height: 12),
                          InfoBanner(
                            icon: Icons.photo_camera_front_outlined,
                            accent: v.needsSelfie,
                            text: switch (v.selfieStatus) {
                              'APPROVED' => l.selfieStatusApproved,
                              'PENDING' => l.selfieStatusPending,
                              'REJECTED' => l.selfieStatusRejected,
                              _ => l.selfieStatusMissing,
                            },
                          ),
                        ],
                        if (approved) ...[
                          const SizedBox(height: 8),
                          InfoBanner(text: '${l.photosReviewed} — ${l.notIdentityNote}', icon: Icons.verified_rounded),
                        ],
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    child: switch (v.status) {
                      VerificationStatus.approved => PrimaryButton(label: l.startDiscovering, onPressed: () => context.go(Routes.discover)),
                      // the team asked for a new selfie → retake (the profile goes back to review by itself)
                      _ when v.needsSelfie => PrimaryButton(label: l.selfieRetakeCta, icon: Icons.photo_camera_front_rounded, onPressed: () => context.pushOnce(Routes.selfieRetake)),
                      VerificationStatus.rejected => PrimaryButton(label: l.fixAndResubmit, onPressed: () => context.pushOnce(Routes.photos)),
                      VerificationStatus.pending => SecondaryButton(label: l.editProfile, onPressed: () => context.pushOnce(Routes.editProfile)),
                    },
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.status});
  final VerificationStatus status;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final steps = [
      (l.stepSubmitted, true),
      (l.stepAutoCheck, true),
      (l.stepHumanReview, status == VerificationStatus.approved),
      (l.stepLive, status == VerificationStatus.approved),
    ];
    return Column(
      children: [
        for (var i = 0; i < steps.length; i++)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: steps[i].$2 ? OlfaColors.primary : OlfaColors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: steps[i].$2 || (i > 0 && steps[i - 1].$2) ? OlfaColors.primary : OlfaColors.gray, width: 2),
                    ),
                    child: steps[i].$2
                        ? const Icon(Icons.check_rounded, size: 16, color: OlfaColors.white)
                        : Center(child: Text('${i + 1}', style: context.type.caption.copyWith(fontWeight: FontWeight.w700))),
                  ),
                  if (i < steps.length - 1) Container(width: 2, height: 26, color: steps[i].$2 ? OlfaColors.primary : OlfaColors.gray),
                ],
              ),
              const SizedBox(width: 14),
              Padding(padding: const EdgeInsets.only(top: 4), child: Text(steps[i].$1, style: context.type.bodyMedium.copyWith(fontWeight: FontWeight.w600))),
            ],
          ),
      ],
    );
  }
}
