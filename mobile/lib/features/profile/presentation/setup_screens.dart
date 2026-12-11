import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import '../../../shared/utils/gender_mix.dart';
import '../application/profile_controllers.dart';
import '../data/profile_repository_impl.dart';
import '../domain/profile_draft.dart';
import 'profile_sections.dart';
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

/// Sign-up steps shown in the progress bar: gender (and whom you'd like to meet),
/// about you, partner, location, photos, and the verification selfie last.
/// v0.62: every account is its owner's — there is no "who is this account for" step.
int setupTotal(ProfileDraft d) => 6;

/// 7 — Gender (step 1)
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
                padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
                child: Column(
                  children: [
                    CircleAvatar(radius: 26, backgroundColor: on ? OlfaColors.primary : OlfaColors.gray, child: Icon(icon, size: 26, color: on ? OlfaColors.white : OlfaColors.black)),
                    const SizedBox(height: 10),
                    Text(label, style: context.type.h3.copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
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
      action: PrimaryButton(label: l.continueLabel, onPressed: g == null || d.interestedIn == null ? null : () => context.pushOnce(Routes.profileInfo)),
      children: [
        PageHeading(l.genderTitle, body: l.genderBody),
        Row(children: [card(Gender.male, l.man, Icons.male_rounded), const SizedBox(width: 12), card(Gender.female, l.woman, Icons.female_rounded)]),
        // v0.61: right under gender — whom they want to meet (a balance of Explore, not a wall)
        // v0.63: a section of its own, with a divider, a title, one line and three tiles
        const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Divider(height: 1)),
        Text(l.interestedTitle, style: context.type.h2.copyWith(fontSize: 19)),
        const SizedBox(height: 4),
        Text(l.interestedBody, style: context.type.bodySmall.copyWith(color: OlfaColors.textMuted)),
        const SizedBox(height: 14),
        InterestedInChoice(value: d.interestedIn, onChanged: (v) => ctrl.update((x) => x.copyWith(interestedIn: v))),
        // height and weight are asked once, in the "lifestyle" chapter of About you
        const SizedBox(height: 22),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.lock_outline_rounded, size: 16, color: OlfaColors.textMuted),
          const SizedBox(width: 8),
          Expanded(child: Text(l.genderNote, style: context.type.caption)),
        ]),
      ],
    );
  }
}

/// Women · Men · Both, with one line saying what the choice means for Explore.
/// Used under gender at sign-up and at the top of Partner preferences.
class InterestedInChoice extends StatelessWidget {
  const InterestedInChoice({super.key, required this.value, required this.onChanged});
  final InterestedIn? value;
  final ValueChanged<InterestedIn> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    String label(InterestedIn i) => switch (i) {
          InterestedIn.women => l.interestedWomen,
          InterestedIn.men => l.interestedMen,
          InterestedIn.both => l.interestedBoth,
        };
    IconData icon(InterestedIn i) => switch (i) {
          InterestedIn.women => Icons.female_rounded,
          InterestedIn.men => Icons.male_rounded,
          InterestedIn.both => Icons.people_alt_outlined,
        };
    final v = value;
    Widget tile(InterestedIn i) {
      final on = v == i;
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: Material(
            color: on ? OlfaColors.primary : OlfaColors.white,
            shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(14), side: BorderSide(color: on ? OlfaColors.primary : OlfaColors.gray, width: 1.5)),
            child: InkWell(
              borderRadius: OlfaRadius.all(14),
              onTap: () => onChanged(i),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
                child: Column(children: [
                  Icon(icon(i), size: 22, color: on ? OlfaColors.white : OlfaColors.black),
                  const SizedBox(height: 6),
                  Text(label(i), maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: on ? OlfaColors.white : OlfaColors.black)),
                ]),
              ),
            ),
          ),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [tile(InterestedIn.women), const SizedBox(width: 10), tile(InterestedIn.men), const SizedBox(width: 10), tile(InterestedIn.both)]),
      AnimatedSize(
        duration: const Duration(milliseconds: 180),
        child: v == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(children: [
                  const Icon(Icons.pie_chart_outline_rounded, size: 16, color: OlfaColors.textMuted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      switch (v) {
                        InterestedIn.women => l.interestedMixWomen,
                        InterestedIn.men => l.interestedMixMen,
                        InterestedIn.both => l.interestedMixBoth,
                      },
                      style: context.type.caption,
                    ),
                  ),
                ]),
              ),
      ),
    ]);
  }
}

/// 8 — "About you". At sign-up it is a short guided journey: one chapter at a
/// time (basics → family → work & studies → faith → lifestyle → about you),
/// each with its own question-like heading, only its own required answers
/// checked, one quiet progress line, the action appearing when the part is
/// done (or while scrolling down), encouragement between chapters, and a
/// last look at everything before moving on. Answers are saved on the device
/// as they are typed, so the journey resumes at the first unfinished chapter.
/// In edit mode ([editMode]) the same fields are one scrollable page.
class ProfileInfoScreen extends ConsumerStatefulWidget {
  const ProfileInfoScreen({super.key, this.editMode = false});
  final bool editMode;
  @override
  ConsumerState<ProfileInfoScreen> createState() => _ProfileInfoScreenState();
}

/// Required answers of one chapter (the rest of the chapter is optional).
Map<String, String?> sectionErrors(ProfileSection s, ProfileDraft d) {
  final all = profileErrors(d);
  return {for (final k in s.fields) if (all.containsKey(k)) k: all[k]};
}

bool sectionValid(ProfileSection s, ProfileDraft d) => sectionErrors(s, d).values.every((v) => v == null);

class _ProfileInfoScreenState extends ConsumerState<ProfileInfoScreen> {
  bool _submitted = false;

  /// Chapter shown (0–5), or 6 = the review of all answers.
  int _step = 0;
  bool _forward = true;
  final _scroll = ScrollController();
  static final _chapters = ProfileSection.values;

  /// One anchor per field, in screen order, to scroll to the first one that needs attention.
  final _anchors = {for (final s in ProfileSection.values) for (final k in s.fields) k: GlobalKey()};

  Widget _at(String key, Widget child) => KeyedSubtree(key: _anchors[key], child: child);

  @override
  void initState() {
    super.initState();
    if (!widget.editMode) {
      // resume where the person stopped: the first chapter still missing a required answer
      final d = ref.read(profileDraftProvider);
      final first = _chapters.indexWhere((c) => !sectionValid(c, d) || c.progress(d).$1 == 0);
      _step = first < 0 ? _chapters.length : first;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _showFirstError(Map<String, String?> errors) {
    final first = _anchors.entries.where((e) => errors[e.key] != null).map((e) => e.value.currentContext).whereType<BuildContext>().firstOrNull;
    if (first != null) Scrollable.ensureVisible(first, alignment: 0.15, duration: motion(context, const Duration(milliseconds: 300)));
    showToast(context, AppLocalizations.of(context).completeHighlighted);
  }

  void _go(int to) {
    if (to == _step) return;
    HapticFeedback.selectionClick();
    setState(() {
      _forward = to > _step;
      _step = to;
      _submitted = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _next() {
    final d = ref.read(profileDraftProvider);
    if (_step >= _chapters.length) {
      // the review: everything required is there → partner preferences
      final bad = _chapters.indexWhere((c) => !sectionValid(c, d));
      if (bad >= 0) {
        _go(bad);
        setState(() => _submitted = true);
        return;
      }
      context.pushOnce(Routes.preferences);
      return;
    }
    final errors = sectionErrors(_chapters[_step], d);
    if (errors.values.any((v) => v != null)) {
      setState(() => _submitted = true);
      HapticFeedback.mediumImpact();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showFirstError(errors);
      });
      return;
    }
    _go(_step + 1);
  }

  @override
  Widget build(BuildContext context) => widget.editMode ? _editPage(context) : _journey(context);

  /// Edit mode: every chapter on one page (unchanged).
  Widget _editPage(BuildContext context) {
    final l = AppLocalizations.of(context);
    final d = ref.watch(profileDraftProvider);
    final restored = ref.watch(draftRestoredProvider);
    final errors = profileErrors(d);
    String? e(String k) => _submitted ? _err(l, errors[k]) : null;
    final valid = errors.values.every((v) => v == null);
    return FormPage(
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
        for (final s in ProfileSection.values) ...[
          InfoSection(icon: s.icon, title: s.title(l), sub: s.sub(l), first: s == ProfileSection.values.first),
          ProfileSectionFields(section: s, e: e, at: _at, restored: restored),
        ],
      ],
    );
  }

  Widget _journey(BuildContext context) {
    final l = AppLocalizations.of(context);
    final d = ref.watch(profileDraftProvider);
    final restored = ref.watch(draftRestoredProvider);
    final errors = profileErrors(d);
    String? e(String k) => _submitted ? _err(l, errors[k]) : null;
    final review = _step >= _chapters.length;
    final chapter = review ? null : _chapters[_step];
    final optional = chapter != null && sectionErrors(chapter, d).isEmpty;

    final body = review
        ? _Review(onEdit: _go)
        : Column(
            key: ValueKey('chapter-${chapter!.name}'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ChapterHero(section: chapter),
              if (_step == 0 && restored > 0) ...[InfoBanner(icon: Icons.restore_rounded, accent: true, text: l.draftRestored), const SizedBox(height: 16)],
              ProfileSectionFields(section: chapter, e: e, at: _at, restored: restored),
            ],
          );

    return PopScope(
      // back goes to the previous chapter first
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0) _go(_step - 1);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(l.infoTitle)),
        body: SafeArea(
          top: false,
          bottom: false,
          child: ContentWidth(
            child: Column(children: [
              // one quiet progress line: which part, how many, optional or not
              _ChapterProgress(current: _step, total: _chapters.length, label: review ? l.ayReview : chapter!.title(l), optional: !review && optional),
              Expanded(
                child: GlassActionLayout(
                  // shown as soon as the part is complete; otherwise it appears while scrolling down
                  ready: review || sectionValid(chapter!, d),
                  builder: (context, bottom) => SingleChildScrollView(
                    controller: _scroll,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(20, 4, 20, bottom),
                    child: AnimatedSwitcher(
                      duration: motion(context, const Duration(milliseconds: 280)),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, a) {
                        final dir = Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;
                        final from = Offset((_forward ? 0.12 : -0.12) * dir, 0);
                        return FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: from, end: Offset.zero).animate(a), child: child));
                      },
                      layoutBuilder: (cur, prev) => Stack(alignment: AlignmentDirectional.topStart, children: [...prev, if (cur != null) cur]),
                      child: body,
                    ),
                  ),
                  // the actions float in glass, like the tab bar, and never move with the content
                  action: Column(mainAxisSize: MainAxisSize.min, children: [
                    Row(children: [
                      if (_step > 0) ...[
                        IconButton(icon: const Icon(Icons.arrow_back_rounded), tooltip: l.ayPrevious, onPressed: () => _go(_step - 1)),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: PrimaryButton(
                          label: review ? l.ayAllGood : (optional && chapter.progress(d).$1 == 0 ? l.aySkipForNow : (_step == _chapters.length - 1 ? l.ayReview : l.continueLabel)),
                          icon: review ? Icons.check_rounded : Icons.arrow_forward_rounded,
                          onPressed: _next,
                        ),
                      ),
                    ]),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The chapter's question-like title and one line on why it matters —
/// nothing else, so the fields get the room.
class _ChapterHero extends StatelessWidget {
  const _ChapterHero({required this.section});
  final ProfileSection section;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final (q, why) = switch (section) {
      ProfileSection.basics => (l.ayQBasics, l.ayWhyBasics),
      ProfileSection.family => (l.ayQFamily, l.ayWhyFamily),
      ProfileSection.work => (l.ayQWork, l.ayWhyWork),
      ProfileSection.faith => (l.ayQFaith, l.ayWhyFaith),
      ProfileSection.lifestyle => (l.ayQLifestyle, l.ayWhyLifestyle),
      ProfileSection.about => (l.ayQAbout, l.ayWhyAbout),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(q, style: t.h2)),
        const SizedBox(height: 6),
        Text(why, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted)),
      ]),
    );
  }
}

/// Thin segments (one per part) with "2 of 6 · Family" under them.
class _ChapterProgress extends StatelessWidget {
  const _ChapterProgress({required this.current, required this.total, required this.label, required this.optional});
  final int current, total;
  final String label;
  final bool optional;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final done = current.clamp(0, total);
    return Semantics(
      label: '${l.ayChapterOf(done < total ? done + 1 : total, total)} · $label',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            for (var i = 0; i < total; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              Expanded(
                child: AnimatedContainer(
                  duration: motion(context, const Duration(milliseconds: 240)),
                  height: 4,
                  decoration: BoxDecoration(color: i <= current ? OlfaColors.primary : OlfaColors.gray, borderRadius: OlfaRadius.all(2)),
                ),
              ),
            ],
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Text(done < total ? '${done + 1}/$total' : '$total/$total', textDirection: TextDirection.ltr, style: t.caption.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w700)),
            const SizedBox(width: 8),
            Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption.copyWith(color: OlfaColors.textMuted))),
            if (optional) Text(l.ayOptional, style: t.caption.copyWith(color: OlfaColors.textMuted)),
          ]),
        ]),
      ),
    );
  }
}

/// The last look before partner preferences: each chapter with what was
/// answered, a check when its required answers are there, and "edit".
class _Review extends ConsumerWidget {
  const _Review({required this.onEdit});
  final ValueChanged<int> onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final d = ref.watch(profileDraftProvider);
    final pct = draftCompletion(d);
    String summary(ProfileSection s) {
      final parts = switch (s) {
        ProfileSection.basics => [d.name.trim(), if (d.regionCode != null) regionByCode(d.regionCode)?.label(langOf(context)) ?? ''],
        ProfileSection.family => [if (d.maritalStatus != null) l.maritalLabel(d.maritalStatus!)],
        ProfileSection.work => [if (d.education != null) l.educationLabel(d.education!), if (d.occupation.isNotEmpty) occupationLabel(context, d.occupation)],
        ProfileSection.faith => [if (d.religion != null) religionLabel(context, d.religion)],
        ProfileSection.lifestyle => [if (d.heightCm != null) '${d.heightCm} cm', if (d.smoking != null) (d.smoking! ? l.smoker : l.nonSmoker)],
        ProfileSection.about => [if (d.timeline != null) l.timelineLabel(d.timeline!), if (d.interests.isNotEmpty) l.interestsCount(d.interests.length, ProfileDraft.maxInterests)],
      };
      final x = parts.where((p) => p.isNotEmpty).join(' · ');
      return x.isEmpty ? l.ayNotAnswered : x;
    }

    return Column(key: const ValueKey('review'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 8),
      Center(
        child: SizedBox(
          width: 96,
          height: 96,
          child: Stack(alignment: Alignment.center, children: [
            SizedBox.expand(child: CircularProgressIndicator(value: pct / 100, strokeWidth: 7, strokeCap: StrokeCap.round, color: OlfaColors.primary, backgroundColor: OlfaColors.gray)),
            Text('$pct%', textDirection: TextDirection.ltr, style: t.number(22)),
          ]),
        ),
      ),
      const SizedBox(height: 14),
      Center(child: Semantics(header: true, child: Text(l.ayReviewTitle, style: t.h1, textAlign: TextAlign.center))),
      const SizedBox(height: 6),
      Center(child: Text(pct >= 90 ? l.ayReviewGreat : l.ayReviewBody, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted), textAlign: TextAlign.center)),
      const SizedBox(height: 18),
      for (final (i, s) in ProfileSection.values.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            color: OlfaColors.white,
            shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(16), side: BorderSide(color: sectionValid(s, d) ? OlfaColors.gray : OlfaColors.primary)),
            child: InkWell(
              borderRadius: OlfaRadius.all(16),
              onTap: () => onEdit(i),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(12)),
                    child: Icon(s.icon, size: 20, color: OlfaColors.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(s.title(l), style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700)),
                      Text(summary(s), style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ]),
                  ),
                  Icon(sectionValid(s, d) ? Icons.check_circle_rounded : Icons.error_outline_rounded, color: OlfaColors.primary, size: 20),
                  const SizedBox(width: 6),
                  Text(l.edit, style: t.caption.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}

/// Required answers of the member profile (error key per field, null = fine).
Map<String, String?> profileErrors(ProfileDraft d) => {
      'name': ProfileValidators.name(d.name),
      'region': regionsOf(d.countryIso).isNotEmpty && d.regionCode == null ? 'required' : null,
      'marital': ProfileValidators.required(d.maritalStatus),
      'education': ProfileValidators.required(d.education),
      'job': ProfileValidators.required(d.occupation),
      'timeline': ProfileValidators.required(d.timeline),
      'bio': ProfileValidators.bio(d.bio),
      'interests': d.interests.isEmpty ? 'required' : null,
      'religion': d.religion == null ? 'required' : (!d.religionValid ? 'consent' : null),
      'ethnicity': d.ethnicityValid ? null : 'consent',
    };

/// Error text for a field error key.
String? profileErrorText(AppLocalizations l, String? key) => _err(l, key);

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
      header: SetupProgress(step: 3, total: setupTotal(d)),
      action: PrimaryButton(label: l.continueLabel, onPressed: () => context.pushOnce(Routes.location)),
      children: [
        PageHeading(l.prefsTitle, body: l.prefsBody),
        PartnerPreferencesFields(draft: d, showInterest: false, onChanged: (next) => ctrl.update((_) => next)),
      ],
    );
  }
}

/// Age range, country, marital status, children and religion — one widget for
/// sign-up and for editing later, so both always offer the same choices.
class PartnerPreferencesFields extends StatelessWidget {
  const PartnerPreferencesFields({super.key, required this.draft, required this.onChanged, this.showInterest = true});
  final ProfileDraft draft;
  final ValueChanged<ProfileDraft> onChanged;
  /// Sign-up asks "who would you like to meet" under gender, so its partner step leaves it out.
  final bool showInterest;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final d = draft;
    void set(ProfileDraft Function(ProfileDraft x) f) => onChanged(f(d));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (showInterest) ...[
        Text(l.interestedTitle, style: context.type.inputLabel),
        const SizedBox(height: 8),
        InterestedInChoice(value: d.interestedIn ?? defaultInterest(d.gender), onChanged: (v) => set((x) => x.copyWith(interestedIn: v))),
        const SizedBox(height: 22),
      ],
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
      a.interestedIn == b.interestedIn &&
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
      action: PrimaryButton(label: l.continueLabel, onPressed: d.photosReady ? _submit : null),
      children: [
        PageHeading(l.photosTitle, body: l.photosBody),
        PhotoGrid(slots: d.photoSlots, videos: d.videoSlots, onToggle: ctrl.togglePhoto, onAddVideo: ctrl.addVideo),
        const SizedBox(height: 18),
        // v0.63: one short paragraph instead of four separate tip lines
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.tips_and_updates_outlined, size: 18, color: OlfaColors.textMuted)),
          const SizedBox(width: 8),
          Expanded(child: Text(l.photoTipsShort, style: context.type.bodySmall.copyWith(color: OlfaColors.textMuted, height: 1.5))),
        ]),
        const SizedBox(height: 14),
        InfoBanner(text: l.selfieNextNote, icon: Icons.photo_camera_front_outlined, accent: true),
        const SizedBox(height: 14),
        OlfaCheck(value: d.photoRightsConfirmed, onChanged: (v) => ctrl.update((x) => x.copyWith(photoRightsConfirmed: v)), label: l.photoRights),
        OlfaCheck(value: d.policyAccepted, onChanged: (v) => ctrl.update((x) => x.copyWith(policyAccepted: v)), label: l.photoPolicy),
      ],
    );
  }
}

/// Shared 3×2 media grid (setup + edit profile). An empty slot asks: photo,
/// video from the gallery, or record a video (≤ 15 s); a filled slot deletes it.
/// A video in the first slot plays by itself, muted and looping, in Discover.
class PhotoGrid extends StatefulWidget {
  const PhotoGrid({super.key, required this.slots, required this.onToggle, this.videos = const [false, false, false, false, false, false], this.onAddVideo});
  final List<bool> slots;
  final List<bool> videos;
  final Future<void> Function(int) onToggle;
  final Future<void> Function(int, {bool camera})? onAddVideo;

  @override
  State<PhotoGrid> createState() => _PhotoGridState();
}

class _PhotoGridState extends State<PhotoGrid> {
  int? _busy;

  /// Empty slot: photo or video? (photo straight away when videos aren't offered)
  Future<void> _add(int i) async {
    final addVideo = widget.onAddVideo;
    if (addVideo == null) return _tap(i);
    final l = AppLocalizations.of(context);
    final pick = await showModalBottomSheet<int>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(leading: const Icon(Icons.photo_outlined, color: OlfaColors.primary), title: Text(l.addPhoto), onTap: () => Navigator.of(sheet).pop(0)),
            ListTile(leading: const Icon(Icons.video_library_outlined, color: OlfaColors.primary), title: Text(l.addVideo), subtitle: Text(l.videoLimit(kMaxVideoSeconds)), onTap: () => Navigator.of(sheet).pop(1)),
            ListTile(leading: const Icon(Icons.videocam_outlined, color: OlfaColors.primary), title: Text(l.recordVideo), subtitle: Text(l.videoLimit(kMaxVideoSeconds)), onTap: () => Navigator.of(sheet).pop(2)),
          ]),
        ),
      ),
    );
    if (pick == null || !mounted) return;
    if (pick == 0) return _tap(i);
    return _tap(i, () => addVideo(i, camera: pick == 2));
  }

  Future<void> _tap(int i, [Future<void> Function()? action]) async {
    if (_busy != null) return;
    setState(() => _busy = i);
    try {
      await (action ?? () => widget.onToggle(i))();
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
                          if (i < widget.videos.length && widget.videos[i])
                            Center(child: ExcludeSemantics(child: Container(width: 40, height: 40, decoration: BoxDecoration(color: OlfaColors.black.withValues(alpha: 0.45), shape: BoxShape.circle), child: const Icon(Icons.play_arrow_rounded, color: OlfaColors.white)))),
                          if (i < widget.videos.length && widget.videos[i])
                            PositionedDirectional(top: 8, start: 8, child: OlfaTag(l.videoBadge(kMaxVideoSeconds), style: OlfaTagStyle.onImage, icon: Icons.videocam_rounded)),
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
                      label: widget.onAddVideo == null ? l.addPhoto : l.addPhotoOrVideo,
                      child: InkWell(
                        borderRadius: OlfaRadius.all(18),
                        onTap: () => _add(i),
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
