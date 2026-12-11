import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../../core/localization/generated/app_localizations.dart';
import '../models/models.dart';

/// Localised labels for domain enums — one place, reused by every screen.
extension DomainLabels on AppLocalizations {
  String maritalLabel(MaritalStatus m) => switch (m) {
        MaritalStatus.neverMarried => maritalNever,
        MaritalStatus.divorced => maritalDivorced,
        MaritalStatus.widowed => maritalWidowed,
      };

  String educationLabel(Education e) => switch (e) {
        Education.highSchool => eduHighSchool,
        Education.diploma => eduDiploma,
        Education.bachelor => eduBachelor,
        Education.master => eduMaster,
        Education.doctorate => eduDoctorate,
      };

  String timelineLabel(MarriageTimeline t) => switch (t) {
        MarriageTimeline.within6Months => timeline6m,
        MarriageTimeline.within1Year => timeline1y,
        MarriageTimeline.within2Years => timeline2y,
        MarriageTimeline.notSure => timelineNotSure,
      };

  String planLabel(PlanCode p) => switch (p) {
        PlanCode.free => planFree,
        PlanCode.premium => 'Premium',
      };
}

String langOf(BuildContext context) => Localizations.localeOf(context).languageCode;

/// A language's own name (shown the same in every UI language, as iOS and
/// Android do) and its name in the current UI language.
const kNativeLanguageNames = {'ar': 'العربية', 'en': 'English', 'fr': 'Français', 'es': 'Español'};

/// Flag artwork for each language (vector, not emoji, so it looks the same on
/// every device): Arabic — the League of Arab States (the language of 22
/// countries, not one of them); English — the United Kingdom; French — France;
/// Spanish — Spain (the civil flag, without the coat of arms, as on most apps).
const kLanguageFlagAssets = {'ar': 'assets/flags/arab_league.svg', 'en': 'assets/flags/gb.svg', 'fr': 'assets/flags/fr.svg', 'es': 'assets/flags/es.svg'};
String languageNameIn(String uiLang, String code) => switch (uiLang) {
      'ar' => const {'ar': 'العربية', 'en': 'الإنجليزية', 'fr': 'الفرنسية', 'es': 'الإسبانية'}[code]!,
      'fr' => const {'ar': 'Arabe', 'en': 'Anglais', 'fr': 'Français', 'es': 'Espagnol'}[code]!,
      'es' => const {'ar': 'Árabe', 'en': 'Inglés', 'fr': 'Francés', 'es': 'Español'}[code]!,
      _ => const {'ar': 'Arabic', 'en': 'English', 'fr': 'French', 'es': 'Spanish'}[code]!,
    };

String interestLabel(BuildContext context, String key) => interestByKey(key)?.label(langOf(context)) ?? key;

String countryLabel(BuildContext context, String iso) => countryByIso(iso).label(langOf(context));

/// Relative / clock time formatted for the active locale (Latin digits).
String shortTime(BuildContext context, DateTime t) {
  final locale = langOf(context);
  final now = DateTime.now();
  final sameDay = now.year == t.year && now.month == t.month && now.day == t.day;
  if (sameDay) return DateFormat.Hm(locale).format(t);
  if (now.difference(t).inDays < 7) return DateFormat.E(locale).format(t);
  return DateFormat.yMd(locale).format(t);
}

/// Who runs a managed account ("Managed by: Father").
String relationLabel(AppLocalizations l, ManagedRelation r) => switch (r) {
      ManagedRelation.father => l.relFather,
      ManagedRelation.mother => l.relMother,
      ManagedRelation.brother => l.relBrother,
      ManagedRelation.sister => l.relSister,
      ManagedRelation.grandparent => l.relGrandparent,
      ManagedRelation.uncle => l.relUncle,
      ManagedRelation.aunt => l.relAunt,
      ManagedRelation.legalGuardian => l.relLegalGuardian,
      ManagedRelation.relative => l.relRelative,
      ManagedRelation.friend => l.relFriend,
    };
