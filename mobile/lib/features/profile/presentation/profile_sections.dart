import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/components/reference_pickers.dart';
import '../../../shared/models/models.dart';
import '../application/profile_controllers.dart';
import '../domain/profile_draft.dart';

/// The member profile in six sections. Sign-up shows them one after another
/// ("about you"); the edit page lists them with their progress and opens one
/// at a time; the profile page shows the same order to others.
enum ProfileSection { basics, family, work, faith, lifestyle, about }

extension ProfileSectionInfo on ProfileSection {
  IconData get icon => switch (this) {
        ProfileSection.basics => Icons.person_outline_rounded,
        ProfileSection.family => Icons.family_restroom_rounded,
        ProfileSection.work => Icons.work_outline_rounded,
        ProfileSection.faith => Icons.diversity_3_outlined,
        ProfileSection.lifestyle => Icons.spa_outlined,
        ProfileSection.about => Icons.favorite_border_rounded,
      };

  String title(AppLocalizations l) => switch (this) {
        ProfileSection.basics => l.secBasics,
        ProfileSection.family => l.secFamily,
        ProfileSection.work => l.secWork,
        ProfileSection.faith => l.secFaith,
        ProfileSection.lifestyle => l.secLifestyle,
        ProfileSection.about => l.secAbout,
      };

  String sub(AppLocalizations l) => switch (this) {
        ProfileSection.basics => l.secBasicsSub,
        ProfileSection.family => l.secFamilySub,
        ProfileSection.work => l.secWorkSub,
        ProfileSection.faith => l.secFaithSub,
        ProfileSection.lifestyle => l.secLifestyleSub,
        ProfileSection.about => l.secAboutSub,
      };

  /// Field keys of the section (also the anchors used to scroll to an error).
  List<String> get fields => switch (this) {
        ProfileSection.basics => const ['name', 'country', 'region', 'city', 'nationality'],
        ProfileSection.family => const ['marital', 'hasChildren', 'wantsChildren'],
        ProfileSection.work => const ['education', 'job', 'languages'],
        ProfileSection.faith => const ['religion', 'religiosity', 'ethnicity'],
        ProfileSection.lifestyle => const ['height', 'smoking', 'relocate'],
        ProfileSection.about => const ['timeline', 'bio', 'interests'],
      };

  /// (answered, total) for the progress shown on the edit page.
  (int, int) progress(ProfileDraft d) {
    final done = switch (this) {
      ProfileSection.basics => [d.name.trim().isNotEmpty, true, d.regionCode != null || regionsOf(d.countryIso).isEmpty, d.city.trim().isNotEmpty, d.nationality != null],
      ProfileSection.family => [d.maritalStatus != null, d.hasChildren != null, d.wantsChildren != null],
      ProfileSection.work => [d.education != null, d.occupation.isNotEmpty, d.languages.isNotEmpty],
      ProfileSection.faith => [d.religion != null, d.religiosity != null || d.religion == 'undisclosed', d.ethnicity != null],
      ProfileSection.lifestyle => [d.heightCm != null || d.weightKg != null, d.smoking != null, d.willingToRelocate != null],
      ProfileSection.about => [d.timeline != null, d.bio.trim().length >= 20, d.interests.isNotEmpty],
    };
    return (done.where((x) => x).length, done.length);
  }
}

/// Whole-profile completion (all sections), 0–100.
int draftCompletion(ProfileDraft d) {
  var done = 0, total = 0;
  for (final s in ProfileSection.values) {
    final (a, b) = s.progress(d);
    done += a;
    total += b;
  }
  final photos = (d.photoCount.clamp(0, 4)) / 4; // up to four photos count
  return (((done / total) * 0.8 + photos * 0.2) * 100).round();
}

/// Section heading: icon, title and one line on what it is for.
class InfoSection extends StatelessWidget {
  const InfoSection({super.key, required this.icon, required this.title, required this.sub, this.first = false});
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

/// Yes / No / not answered, for optional family and lifestyle questions.
class TriChoice extends StatelessWidget {
  const TriChoice({super.key, required this.label, required this.value, required this.onChanged, this.yes, this.no});
  final String label;
  final bool? value;
  final String? yes;
  final String? no;
  final ValueChanged<bool?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: context.type.inputLabel),
        const SizedBox(height: 8),
        ChoiceWrap<bool?>(
          options: const [true, false, null],
          label: (v) => v == null ? l.preferNotToSay : (v ? (yes ?? l.yes) : (no ?? l.no)),
          isSelected: (v) => value == v,
          onTap: onChanged,
        ),
      ]),
    );
  }
}

/// The fields of one section, bound to the shared profile draft.
/// [e] returns the error text for a field key (null = fine); [at] wraps a field
/// so the page can scroll to it.
class ProfileSectionFields extends ConsumerWidget {
  const ProfileSectionFields({super.key, required this.section, required this.e, this.at, this.restored = 0});
  final ProfileSection section;
  final String? Function(String key) e;
  final Widget Function(String key, Widget child)? at;
  final int restored;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final d = ref.watch(profileDraftProvider);
    final ctrl = ref.read(profileDraftProvider.notifier);
    final lang = langOf(context);
    Widget a(String k, Widget w) => at == null ? w : at!(k, w);
    Widget fieldError(String k) {
      final msg = e(k);
      return msg == null
          ? const SizedBox(height: 18)
          : Padding(padding: const EdgeInsets.only(top: 6, bottom: 12), child: Text(msg, style: context.type.bodySmall.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w500)));
    }

    final children = switch (section) {
      ProfileSection.basics => [
          a('name', OlfaTextField(key: ValueKey('name$restored'), label: l.displayName, hint: l.displayNameHint, initialValue: d.name, error: e('name'), autofillHints: const [AutofillHints.givenName], onChanged: (v) => ctrl.update((x) => x.copyWith(name: v)))),
          CountryField(label: l.countryOfResidence, value: d.countryIso, onChanged: (v) => ctrl.update((x) => v == null ? x : x.withCountry(v))),
          a('region', RegionField(country: d.countryIso, value: d.regionCode, onChanged: (v) => ctrl.update((x) => x.copyWith(regionCode: () => v)))),
          a('city', OlfaTextField(key: ValueKey('city$restored'), label: l.cityOrArea, initialValue: d.city, error: e('city'), onChanged: (v) => ctrl.update((x) => x.copyWith(city: v)))),
          NationalityField(
            label: l.nationality,
            value: d.nationality,
            female: d.gender == Gender.female,
            helper: d.nationalityEdited ? null : l.nationalityAutoHint,
            onChanged: (v) => ctrl.update((x) => x.copyWith(nationality: v, nationalityEdited: true)),
          ),
        ],
      ProfileSection.family => [
          a('marital', Text(l.maritalStatus, style: context.type.inputLabel)),
          const SizedBox(height: 8),
          ChoiceWrap<MaritalStatus>(options: MaritalStatus.values, label: l.maritalLabel, isSelected: (m) => d.maritalStatus == m, onTap: (m) => ctrl.update((x) => x.copyWith(maritalStatus: m))),
          fieldError('marital'),
          TriChoice(label: l.hasChildrenQ, value: d.hasChildren, onChanged: (v) => ctrl.update((x) => x.copyWith(hasChildren: () => v))),
          TriChoice(label: l.wantsChildrenQ, value: d.wantsChildren, onChanged: (v) => ctrl.update((x) => x.copyWith(wantsChildren: () => v))),
        ],
      ProfileSection.work => [
          a('education', Text(l.education, style: context.type.inputLabel)),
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
          a('job', OccupationField(label: l.occupation, value: d.occupation.isEmpty ? null : d.occupation, error: e('job'), onChanged: (v) => ctrl.update((x) => x.copyWith(occupation: v ?? '')))),
          a('languages', LanguagesField(selected: d.languages, onChanged: (v) => ctrl.update((x) => x.copyWith(languages: v)))),
        ],
      ProfileSection.faith => [
          a(
            'religion',
            ReligionSectFields(
              religion: d.religion,
              sect: d.sect,
              consent: d.religionConsent,
              error: switch (e('religion')) { null => null, _ when d.religion != null => l.religionConsentRequired, final m => m },
              onReligion: (v) => ctrl.update((x) => x.withReligion(v)),
              onSect: (v) => ctrl.update((x) => x.copyWith(sect: () => v)),
              onConsent: (v) => ctrl.update((x) => x.copyWith(religionConsent: v)),
            ),
          ),
          if (d.religion != null && d.religion != 'undisclosed') ...[
            a('religiosity', Text(l.religiosity, style: context.type.inputLabel)),
            const SizedBox(height: 8),
            ChoiceWrap<Religiosity>(options: Religiosity.values, label: (r) => religiosityLabel(l, r), isSelected: (r) => d.religiosity == r, onTap: (r) => ctrl.update((x) => x.copyWith(religiosity: () => x.religiosity == r ? null : r))),
            const SizedBox(height: 18),
          ],
          a(
            'ethnicity',
            EthnicityField(
              value: d.ethnicity,
              consent: d.ethnicityConsent,
              error: e('ethnicity') == null ? null : l.ethnicityConsentRequired,
              onChanged: (v) => ctrl.update((x) => x.copyWith(ethnicity: () => v)),
              onConsent: (v) => ctrl.update((x) => x.copyWith(ethnicityConsent: v)),
            ),
          ),
        ],
      ProfileSection.lifestyle => [
          a(
            'height',
            BodyMetricsFields(
              heightCm: d.heightCm,
              weightKg: d.weightKg,
              onHeight: (v) => ctrl.update((x) => x.copyWith(heightCm: () => v)),
              onWeight: (v) => ctrl.update((x) => x.copyWith(weightKg: () => v)),
            ),
          ),
          TriChoice(label: l.smokingQ, value: d.smoking, yes: l.smoker, no: l.nonSmoker, onChanged: (v) => ctrl.update((x) => x.copyWith(smoking: () => v))),
          TriChoice(label: l.relocateQ, value: d.willingToRelocate, onChanged: (v) => ctrl.update((x) => x.copyWith(willingToRelocate: () => v))),
        ],
      ProfileSection.about => [
          a('timeline', Text(l.marriageTimeline, style: context.type.inputLabel)),
          const SizedBox(height: 8),
          ChoiceWrap<MarriageTimeline>(options: MarriageTimeline.values, label: l.timelineLabel, isSelected: (t) => d.timeline == t, onTap: (t) => ctrl.update((x) => x.copyWith(timeline: t))),
          fieldError('timeline'),
          a('bio', OlfaTextField(key: ValueKey('bio$restored'), label: l.bio, hint: l.bioHint, initialValue: d.bio, maxLines: 4, maxLength: ProfileDraft.bioMax, counter: true, error: e('bio'), onChanged: (v) => ctrl.update((x) => x.copyWith(bio: v)))),
          a(
            'interests',
            Row(children: [
              Expanded(child: Text(l.interests, style: context.type.inputLabel)),
              Text(l.interestsCount(d.interests.length, ProfileDraft.maxInterests), style: context.type.caption),
            ]),
          ),
          const SizedBox(height: 8),
          ChoiceWrap<Interest>(options: kInterests, label: (i) => i.label(lang), isSelected: (i) => d.interests.contains(i.key), onTap: (i) => ctrl.toggleInterest(i.key)),
          fieldError('interests'),
        ],
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }
}
