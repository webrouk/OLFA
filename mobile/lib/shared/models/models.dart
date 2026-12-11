// Shared domain models. Plain immutable Dart classes with JSON mapping so the
// data layer can swap the demo data source for the REST API without touching
// presentation code.

import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

export '../reference/reference_data.dart';

enum Gender { male, female }

/// Whom a member wants to meet (v0.61): Explore shows ~75 % of that gender, a random mix for [both].
enum InterestedIn { women, men, both }

enum MaritalStatus { neverMarried, divorced, widowed }

enum Education { highSchool, diploma, bachelor, master, doctorate }

enum MarriageTimeline { within6Months, within1Year, within2Years, notSure }

enum VerificationStatus { pending, rejected, approved }

/// How much of a member's identity is confirmed, shown as ONE mark by the name.
/// Only the live selfie and the ID document count — the routine photo review
/// every live profile passes does not.
enum VerificationLevel {
  /// Neither selfie nor ID — no mark at all.
  none,

  /// Exactly one of selfie / ID — grey mark.
  partial,

  /// Both selfie and ID — black mark.
  full;

  static VerificationLevel of({required bool selfie, required bool identity}) =>
      selfie && identity ? full : (selfie || identity ? partial : none);
}

/// "Active today / a day ago / this week / this month / this year" — never an exact time.
enum ActivityBucket { today, yesterday, week, month, year, older }

/// The colour of someone's activity dot: online or active in the last 24 h ·
/// active more than a day ago (up to a week) · more than a week ago.
enum ActivityLevel { recent, away, inactive }

/// null = nothing to show (they don't share their activity, or it's unknown).
ActivityLevel? activityLevel({required bool online, ActivityBucket? activity}) {
  if (online) return ActivityLevel.recent;
  return switch (activity) {
    ActivityBucket.today => ActivityLevel.recent,
    ActivityBucket.yesterday || ActivityBucket.week => ActivityLevel.away,
    ActivityBucket.month || ActivityBucket.year || ActivityBucket.older => ActivityLevel.inactive,
    null => null,
  };
}

/// Member plans.
/// v0.61: one paid plan.
enum PlanCode { free, premium }

T _enum<T extends Enum>(List<T> values, Object? name, T fallback) =>
    values.firstWhere((e) => e.name == name, orElse: () => fallback);

class Interest {
  const Interest(this.key, this.ar, this.en, this.fr, {this.basic = true, this.es = ''});
  final String key;
  final String ar;
  final String en;
  final String fr;
  final String es;
  final bool basic; // usable in free filters

  String label(String lang) => switch (lang) { 'ar' => ar, 'fr' => fr, 'es' when es.isNotEmpty => es, _ => en };
}

const kInterests = <Interest>[
  Interest('reading', 'القراءة', 'Reading', 'Lecture', es: 'Lectura'),
  Interest('travel', 'السفر', 'Travel', 'Voyages', es: 'Viajes'),
  Interest('cooking', 'الطبخ', 'Cooking', 'Cuisine', es: 'Cocina'),
  Interest('fitness', 'الرياضة', 'Fitness', 'Sport', es: 'Deporte'),
  Interest('nature', 'الطبيعة', 'Nature', 'Nature', es: 'Naturaleza'),
  Interest('volunteering', 'العمل التطوعي', 'Volunteering', 'Bénévolat', basic: false, es: 'Voluntariado'),
  Interest('technology', 'التقنية', 'Technology', 'Technologie', basic: false, es: 'Tecnología'),
  Interest('languages', 'اللغات', 'Languages', 'Langues', basic: false, es: 'Idiomas'),
  Interest('arts', 'الفنون', 'Arts', 'Arts', basic: false, es: 'Artes'),
  Interest('photography', 'التصوير', 'Photography', 'Photographie', basic: false, es: 'Fotografía'),
  Interest('family', 'الأسرة', 'Family time', 'Moments en famille', basic: false, es: 'Tiempo en familia'),
  Interest('hiking', 'المشي', 'Hiking', 'Randonnée', basic: false, es: 'Senderismo'),
];

Interest? interestByKey(String key) {
  for (final i in kInterests) {
    if (i.key == key) return i;
  }
  return null;
}

/// One of the six profile media: a photo, or a short video (≤ 15 s) of the
/// member. A video's thumb/card/full are its poster frame.
class ProfilePhoto {
  const ProfilePhoto({required this.id, this.thumbUrl, this.cardUrl, this.fullUrl, this.videoUrl, this.videoSdUrl, this.durationMs});
  final String id;
  final String? thumbUrl; // 320px
  final String? cardUrl; // 1080px — used in discovery, never the original
  final String? fullUrl; // 2048px — used in the full-screen gallery only
  final String? videoUrl; // HD MP4 (≤ 1920 px), H.264/AAC, re-encoded on the server
  final String? videoSdUrl; // 720p MP4 — Discover autoplay, light on mobile data
  final int? durationMs; // ≤ 15000

  bool get isVideo => videoUrl != null;

  factory ProfilePhoto.fromJson(Map<String, dynamic> j) {
    final v = j['variants'] as Map?;
    final video = j['kind'] == 'video' ? j['videoUrl'] as String? : null;
    return ProfilePhoto(
      id: j['id'] as String,
      thumbUrl: j['thumbUrl'] as String? ?? v?['thumb'] as String?,
      cardUrl: j['cardUrl'] as String? ?? v?['card'] as String?,
      fullUrl: j['fullUrl'] as String? ?? v?['full'] as String?,
      videoUrl: video,
      videoSdUrl: video == null ? null : j['videoSdUrl'] as String? ?? video,
      durationMs: j['durationMs'] as int?,
    );
  }
}

/// How a member describes their religious practice (stored with the religion consent).
enum Religiosity { veryPracticing, practicing, moderate, notPracticing, preferNot }

extension ReligiosityApi on Religiosity {
  String get api => switch (this) {
        Religiosity.veryPracticing => 'very_practicing',
        Religiosity.practicing => 'practicing',
        Religiosity.moderate => 'moderate',
        Religiosity.notPracticing => 'not_practicing',
        Religiosity.preferNot => 'prefer_not',
      };
  static Religiosity? parse(Object? v) => Religiosity.values.where((r) => r.api == v).firstOrNull;
}

class UserProfile {
  const UserProfile({
    required this.id,
    required this.name,
    required this.age,
    required this.gender,
    required this.countryIso,
    required this.city,
    required this.maritalStatus,
    required this.education,
    required this.occupation,
    required this.timeline,
    required this.bio,
    required this.interests,
    required this.photos,
    this.photosReviewed = false,
    this.livenessVerified = false,
    this.identityVerified = false,
    this.compatibility = 0,
    this.completeness = 0,
    this.showLocation = true,
    this.online = false,
    this.activity,
    this.nationality,
    this.distanceKm,
    this.photosBlurred = false,
    this.heightCm,
    this.weightKg,
    this.underReview = false,
    this.religion,
    this.sect,
    this.ethnicity,
    this.regionCode,
    this.languages = const [],
    this.religiosity,
    this.hasChildren,
    this.wantsChildren,
    this.smoking,
    this.willingToRelocate,
  });

  /// First-level region (ISO 3166-2, e.g. AE-DU); hidden with the city.
  final String? regionCode;

  /// Spoken languages (ISO 639 codes).
  final List<String> languages;

  /// Religious practice; null = not shared.
  final Religiosity? religiosity;

  /// Family and lifestyle (null = not answered).
  final bool? hasChildren;
  final bool? wantsChildren;
  final bool? smoking;
  final bool? willingToRelocate;

  /// Key from shared/reference/ethnicities.tsv; null when not shared.
  final String? ethnicity;

  /// Keys from shared/reference/religions.tsv; null when not shared ("prefer not to say").
  final String? religion;
  final String? sect;

  /// New account awaiting moderation: shown with basics only.
  final bool underReview;

  /// The owner shows photos only after a match (server sends blurred copies).
  final bool photosBlurred;

  /// Optional; shown on the profile and usable as filters.
  final int? heightCm;
  final int? weightKg;

  /// ISO code of the nationality (independent of the residence country).
  final String? nationality;

  /// Rounded distance from the viewer (≥1 km); null when hidden or unknown.
  final int? distanceKm;

  final String id;
  final String name;
  final int age;
  final Gender gender;
  final String countryIso;
  final String city;
  final MaritalStatus maritalStatus;
  final Education education;
  final String occupation;
  final MarriageTimeline timeline;
  final String bio;
  final List<String> interests;
  final List<ProfilePhoto> photos;
  final bool photosReviewed;
  final bool livenessVerified;
  final bool identityVerified;
  final int compatibility;
  final int completeness;
  final bool showLocation;
  final bool online;

  /// How recently they were active (coarse; reciprocal "show activity"); null = hidden or long ago.
  final ActivityBucket? activity;

  ProfilePhoto? get mainPhoto => photos.isEmpty ? null : photos.first;

  /// Selfie + ID → full; one of them → partial; neither → none.
  VerificationLevel get verificationLevel =>
      VerificationLevel.of(selfie: livenessVerified, identity: identityVerified);

  factory UserProfile.fromJson(Map<String, dynamic> j) => UserProfile(
        id: j['id'] as String,
        name: j['displayName'] as String,
        age: j['age'] as int,
        gender: _enum(Gender.values, j['gender'], Gender.male),
        countryIso: j['countryCode'] as String,
        city: j['city'] as String? ?? '',
        maritalStatus: _enum(MaritalStatus.values, j['maritalStatus'], MaritalStatus.neverMarried),
        education: _enum(Education.values, j['education'], Education.bachelor),
        occupation: j['occupation'] as String? ?? '',
        timeline: _enum(MarriageTimeline.values, j['marriageTimeline'], MarriageTimeline.notSure),
        bio: j['bio'] as String? ?? '',
        interests: (j['interests'] as List? ?? const []).cast<String>(),
        photos: (j['photos'] as List? ?? const [])
            .map((p) => ProfilePhoto.fromJson(p as Map<String, dynamic>))
            .toList(),
        photosReviewed: j['isPhotosReviewed'] as bool? ?? false,
        livenessVerified: j['isLivenessVerified'] as bool? ?? false,
        identityVerified: j['isIdentityVerified'] as bool? ?? false,
        compatibility: j['compatibility'] as int? ?? 0,
        completeness: j['completeness'] as int? ?? 0,
        showLocation: j['showLocation'] as bool? ?? true,
      );
}

/// Feature entitlements as returned by the backend. The UI reads these to
/// decide what to show; the server enforces them independently.
class Entitlements {
  const Entitlements({
    required this.plan,
    required this.dailyLikes,
    required this.likesUsed,
    required this.dailyMessages,
    required this.messagesUsed,
    required this.dailyUndos,
    required this.undosUsed,
    required this.advancedFilters,
    required this.seeWhoLikedYou,
    required this.incognito,
    this.resetsAt,
    this.searchOutsideCountry = false,
    this.visibleConversations = 5,
    this.monthlyCompliments = 0,
    this.complimentsUsed = 0,
    this.complimentsResetAt,
    this.accountActive = true,
    this.ads = DiscoveryAds.off,
    this.welcomeUntil,
  });

  /// Native ads between Discovery cards. Off on every paid plan (the server
  /// decides; the app also never shows ads unless [plan] is Free).
  final DiscoveryAds ads;

  /// Free accounts in their first days: the raised welcome limits end then (null = none).
  final DateTime? welcomeUntil;

  /// Compliments (a message sent with a like) per calendar month (Free 5, Premium 30 by default).
  final int monthlyCompliments;
  final int complimentsUsed;
  final DateTime? complimentsResetAt;
  int get complimentsLeft => (monthlyCompliments - complimentsUsed).clamp(0, monthlyCompliments);

  /// False while the profile awaits review: discovery is read-only.
  final bool accountActive;

  /// Discovery beyond the user's current country (Premium).
  final bool searchOutsideCountry;

  /// Inbox + archive conversations shown; -1 = unlimited.
  final int visibleConversations;

  /// When today's quotas renew (server computes it in UTC; render in local time).
  final DateTime? resetsAt;
  final PlanCode plan;
  final int dailyLikes;
  final int likesUsed;
  final int dailyMessages; // credits to START new conversations
  final int messagesUsed;
  final int dailyUndos;
  final int undosUsed;
  final bool advancedFilters;
  final bool seeWhoLikedYou;
  final bool incognito;

  int get likesLeft => (dailyLikes - likesUsed).clamp(0, dailyLikes);
  int get messagesLeft => (dailyMessages - messagesUsed).clamp(0, dailyMessages);
  /// -1 = unlimited (every plan since v0.62).
  int get undosLeft => dailyUndos < 0 ? 1 << 30 : (dailyUndos - undosUsed).clamp(0, dailyUndos);

  Entitlements copyWith({int? likesUsed, int? messagesUsed, int? undosUsed, int? complimentsUsed}) => Entitlements(
        plan: plan,
        dailyLikes: dailyLikes,
        likesUsed: likesUsed ?? this.likesUsed,
        dailyMessages: dailyMessages,
        messagesUsed: messagesUsed ?? this.messagesUsed,
        dailyUndos: dailyUndos,
        undosUsed: undosUsed ?? this.undosUsed,
        advancedFilters: advancedFilters,
        seeWhoLikedYou: seeWhoLikedYou,
        incognito: incognito,
        resetsAt: resetsAt,
        searchOutsideCountry: searchOutsideCountry,
        visibleConversations: visibleConversations,
        monthlyCompliments: monthlyCompliments,
        complimentsUsed: complimentsUsed ?? this.complimentsUsed,
        complimentsResetAt: complimentsResetAt,
        accountActive: accountActive,
        ads: ads,
      );
}

/// Discovery ad settings for this member (GET /me/entitlements → `ads`).
/// Managed in the admin dashboard (Ads page); nothing about the member is
/// sent to the ad network.
class DiscoveryAds {
  const DiscoveryAds({
    required this.enabled,
    this.firstAfter = 4,
    this.interval = 6,
    this.maxPerSession = 8,
    this.preloadAhead = 2,
    this.personalized = false,
    this.maxAdContentRating = 'PG',
    this.androidUnitId = '',
    this.iosUnitId = '',
  });

  static const off = DiscoveryAds(enabled: false);

  final bool enabled;

  /// First ad after this many profiles (liked or passed) in a session.
  final int firstAfter;

  /// Then one ad every [interval] profiles.
  final int interval;
  final int maxPerSession;

  /// Start loading the next ad this many profiles before it is due.
  final int preloadAhead;

  /// False → non-personalized ads only (npa=1).
  final bool personalized;
  final String maxAdContentRating;
  final String androidUnitId;
  final String iosUnitId;

  @override
  bool operator ==(Object other) =>
      other is DiscoveryAds &&
      other.enabled == enabled &&
      other.firstAfter == firstAfter &&
      other.interval == interval &&
      other.maxPerSession == maxPerSession &&
      other.preloadAhead == preloadAhead &&
      other.personalized == personalized &&
      other.maxAdContentRating == maxAdContentRating &&
      other.androidUnitId == androidUnitId &&
      other.iosUnitId == iosUnitId;

  @override
  int get hashCode => Object.hash(enabled, firstAfter, interval, maxPerSession, preloadAhead, personalized, maxAdContentRating, androidUnitId, iosUnitId);
}

class PlanInfo {
  const PlanInfo({
    required this.code,
    required this.dailyLikes,
    required this.dailyMessages,
    required this.dailyUndos,
    required this.advancedFilters,
    required this.seeWhoLikedYou,
    required this.priorityVisibility,
    this.seeProfileViewers = false,
    this.boostIntervalHours = 0,
    this.dailyExposure = 0,
    this.storeProductId,
    this.localizedPrice,
    this.durationDays = 30,
    this.referencePriceMinor,
    this.currency,
    this.highlight = false,
    this.taglines = const {},
    this.names = const {},
    this.monthlyCompliments = 0,
    this.visibleConversations = 0,
    this.voiceNotesPerConversation = 0,
    this.searchOutsideCountry = false,
    this.incognito = false,
    this.showAds = false,
    this.offers = const [],
  });
  final PlanCode code;

  /// Premium: the lengths on sale (1 month, 3 months, 1 year), shortest first,
  /// each with the store's price for this storefront.
  final List<PremiumOffer> offers;

  /// Compliments a month; conversations kept visible and voice notes per chat
  /// (-1 = unlimited); search in other countries; incognito; ads (Free only).
  final int monthlyCompliments;
  final int visibleConversations;
  final int voiceNotesPerConversation;
  final bool searchOutsideCountry;
  final bool incognito;
  final bool showAds;

  /// Billing period of the plan's store product (dashboard-managed).
  final int durationDays;

  /// Dashboard reference price — shown only when the store price can't be
  /// loaded; the store's price is what the user pays.
  final int? referencePriceMinor;
  final String? currency;

  /// "Most popular" (dashboard).
  final bool highlight;

  /// Short line per language ('ar' / 'en' / 'fr'), dashboard-managed.
  final Map<String, String> taglines;

  /// Plan name per language from the dashboard (falls back to Premium).
  final Map<String, String> names;

  PlanInfo withOffers(List<PremiumOffer> o) => PlanInfo(
        code: code, dailyLikes: dailyLikes, dailyMessages: dailyMessages, dailyUndos: dailyUndos, advancedFilters: advancedFilters,
        seeWhoLikedYou: seeWhoLikedYou, priorityVisibility: priorityVisibility, seeProfileViewers: seeProfileViewers,
        boostIntervalHours: boostIntervalHours, dailyExposure: dailyExposure, storeProductId: o.isEmpty ? storeProductId : o.first.productId,
        localizedPrice: o.isEmpty ? localizedPrice : o.first.price, durationDays: durationDays, referencePriceMinor: referencePriceMinor,
        currency: currency, highlight: highlight, taglines: taglines, names: names, monthlyCompliments: monthlyCompliments,
        visibleConversations: visibleConversations, voiceNotesPerConversation: voiceNotesPerConversation,
        searchOutsideCountry: searchOutsideCountry, incognito: incognito, showAds: showAds, offers: o,
      );

  PlanInfo withStore({String? productId, String? price}) => PlanInfo(
        code: code,
        dailyLikes: dailyLikes,
        dailyMessages: dailyMessages,
        dailyUndos: dailyUndos,
        advancedFilters: advancedFilters,
        seeWhoLikedYou: seeWhoLikedYou,
        priorityVisibility: priorityVisibility,
        seeProfileViewers: seeProfileViewers,
        boostIntervalHours: boostIntervalHours,
        dailyExposure: dailyExposure,
        storeProductId: productId ?? storeProductId,
        localizedPrice: price ?? localizedPrice,
        durationDays: durationDays,
        referencePriceMinor: referencePriceMinor,
        currency: currency,
        highlight: highlight,
        taglines: taglines,
        names: names,
        monthlyCompliments: monthlyCompliments,
        visibleConversations: visibleConversations,
        voiceNotesPerConversation: voiceNotesPerConversation,
        searchOutsideCountry: searchOutsideCountry,
        incognito: incognito,
        showAds: showAds,
        offers: offers,
      );

  final int dailyLikes;
  final int dailyMessages;
  final int dailyUndos;
  final bool advancedFilters;
  final bool seeWhoLikedYou;
  final bool priorityVisibility;

  /// Premium: who opened your profile (the last 30).
  final bool seeProfileViewers;

  /// One boost credit every N hours (0 = none); credits live 72 h and add up.
  final int boostIntervalHours;

  /// Times the profile is shown per rolling 24 h at normal priority.
  final int dailyExposure;
  final String? storeProductId;
  final String? localizedPrice; // from StoreKit / Play Billing, never hard-coded
}

/// One store product from the server's catalogue (`GET /subscriptions/products`).
class StoreProductRef {
  const StoreProductRef({required this.plan, required this.provider, required this.productId, this.durationDays = 30});
  final PlanCode plan;
  final String provider; // APPLE | GOOGLE
  final String productId;
  final int durationDays; // 30 · 90 · 365
}

/// One length of Premium on sale, with the store's price for this storefront
/// (never hard-coded). [rawPrice] lets the app show the price per month and
/// what a longer length saves.
class PremiumOffer {
  const PremiumOffer({required this.durationDays, required this.productId, this.price, this.rawPrice, this.currencyCode});
  final int durationDays;
  final String productId;
  final String? price;
  final double? rawPrice;
  final String? currencyCode;

  int get months => (durationDays / 30).round().clamp(1, 12);
  double? get perMonth => rawPrice == null ? null : rawPrice! / months;

  /// Percent saved a month against [monthly] (null when prices are unknown or not lower).
  int? savingAgainst(PremiumOffer? monthly) {
    final a = perMonth, b = monthly?.perMonth;
    if (a == null || b == null || b <= 0 || months <= 1) return null;
    final s = ((1 - a / b) * 100).round();
    return s >= 5 ? s : null;
  }
}

/// Where discovery looks. Nearest first is always the order; outside the
/// user's current country requires Premium (enforced by the server).
enum DiscoveryScope { nearby, myCountry, otherCountry }

/// Order of Explore: closest first (then own country), or best compatibility.
/// Free for every plan; boosted profiles and fair exposure apply in both.
enum DiscoverySort { nearest, best }

class DiscoverFilters {
  const DiscoverFilters({
    this.scope = DiscoveryScope.nearby,
    this.nationality,
    this.ageMin = 22,
    this.ageMax = 38,
    this.countryIso,
    this.city = '',
    this.interests = const {},
    this.maritalStatuses = const {},
    this.educations = const {},
    this.profession = '',
    this.minCompatibility,
    this.height,
    this.weight,
    this.religions = const {},
    this.sects = const {},
    this.ethnicities = const {},
    this.sort = DiscoverySort.nearest,
    this.regions = const {},
    this.languages = const {},
    this.religiosity = const {},
    this.occupationCategories = const {},
    this.countries = const {},
    this.countryGroups = const {},
  });

  final DiscoverySort sort;

  /// Premium, with [DiscoveryScope.otherCountry]: single countries
  /// (ISO 3166-1) and whole language groups ('ar' | 'en' | 'fr' | 'es', expanded by
  /// the server). Both empty = no country chosen yet.
  final Set<String> countries;
  final Set<String> countryGroups;

  /// The one country whose regions can be searched: my country, or the only
  /// country chosen outside it. Null when several are searched.
  String? get regionCountry => switch (scope) {
        DiscoveryScope.nearby => null,
        DiscoveryScope.myCountry => countryIso,
        DiscoveryScope.otherCountry => countryGroups.isEmpty && countries.length == 1 ? countries.first : null,
      };

  /// Free: regions of the searched country (ISO 3166-2).
  final Set<String> regions;

  /// Free: speaks at least one of these languages.
  final Set<String> languages;

  /// Free: religious practice (only members who shared theirs).
  final Set<Religiosity> religiosity;

  /// Paid: fields of work (occupation categories).
  final Set<String> occupationCategories;

  /// Free for every plan; never part of the compatibility score. Members who
  /// did not share theirs are left out only when this is set.
  final Set<String> ethnicities;

  /// Free for every plan. Sects are "religion.sect" and narrow only their own religion.
  final Set<String> religions;
  final Set<String> sects;

  /// Inclusive ranges; null = any. Members who left the value empty are not shown when a range is set.
  final (int, int)? height; // cm
  final (int, int)? weight; // kg

  final int ageMin;
  final int ageMax;
  final DiscoveryScope scope;
  final String? countryIso; // set for myCountry / otherCountry
  final String? nationality; // paid
  final String city;
  final Set<String> interests;
  final Set<MaritalStatus> maritalStatuses; // paid
  final Set<Education> educations; // paid
  final String profession; // paid · occupation key
  final int? minCompatibility; // paid

  /// Filters that differ from the defaults (shown as a count on the Discover
  /// filter button and on "Show results").
  int get activeCount {
    const d = DiscoverFilters();
    return [
      ageMin != d.ageMin || ageMax != d.ageMax,
      scope != d.scope,
      scope == DiscoveryScope.otherCountry && (countries.isNotEmpty || countryGroups.isNotEmpty),
      nationality != null,
      city.trim().isNotEmpty,
      interests.isNotEmpty,
      maritalStatuses.isNotEmpty,
      educations.isNotEmpty,
      profession.isNotEmpty,
      minCompatibility != null,
      height != null,
      weight != null,
      religions.isNotEmpty || sects.isNotEmpty,
      ethnicities.isNotEmpty,
      sort != d.sort,
      regions.isNotEmpty,
      languages.isNotEmpty,
      religiosity.isNotEmpty,
      occupationCategories.isNotEmpty,
    ].where((x) => x).length;
  }

  bool get usesPaidFilters =>
      maritalStatuses.isNotEmpty ||
      nationality != null ||
      educations.isNotEmpty ||
      profession.isNotEmpty ||
      minCompatibility != null ||
      occupationCategories.isNotEmpty ||
      interests.length > 1 ||
      interests.any((k) => interestByKey(k)?.basic == false);

  DiscoverFilters copyWith({
    DiscoveryScope? scope,
    String? Function()? nationality,
    int? ageMin,
    int? ageMax,
    String? Function()? countryIso,
    String? city,
    Set<String>? interests,
    Set<MaritalStatus>? maritalStatuses,
    Set<Education>? educations,
    String? profession,
    int? Function()? minCompatibility,
    (int, int)? Function()? height,
    (int, int)? Function()? weight,
    Set<String>? religions,
    Set<String>? sects,
    Set<String>? ethnicities,
    DiscoverySort? sort,
    Set<String>? regions,
    Set<String>? languages,
    Set<Religiosity>? religiosity,
    Set<String>? occupationCategories,
    Set<String>? countries,
    Set<String>? countryGroups,
  }) =>
      DiscoverFilters(
        countries: countries ?? this.countries,
        countryGroups: countryGroups ?? this.countryGroups,
        scope: scope ?? this.scope,
        nationality: nationality != null ? nationality() : this.nationality,
        ageMin: ageMin ?? this.ageMin,
        ageMax: ageMax ?? this.ageMax,
        countryIso: countryIso != null ? countryIso() : this.countryIso,
        city: city ?? this.city,
        interests: interests ?? this.interests,
        maritalStatuses: maritalStatuses ?? this.maritalStatuses,
        educations: educations ?? this.educations,
        profession: profession ?? this.profession,
        minCompatibility: minCompatibility != null ? minCompatibility() : this.minCompatibility,
        height: height != null ? height() : this.height,
        weight: weight != null ? weight() : this.weight,
        religions: religions ?? this.religions,
        sects: sects ?? this.sects,
        ethnicities: ethnicities ?? this.ethnicities,
        sort: sort ?? this.sort,
        // regions belong to one country: a new country drops them
        regions: regions ??
            ((countryIso != null && countryIso() != this.countryIso) || (countries != null && !_sameSet(countries, this.countries)) || (countryGroups != null && countryGroups.isNotEmpty)
                ? const {}
                : this.regions),
        languages: languages ?? this.languages,
        religiosity: religiosity ?? this.religiosity,
        occupationCategories: occupationCategories ?? this.occupationCategories,
      );

  /// Same search: applying unchanged filters must not reload Explore.
  @override
  bool operator ==(Object o) =>
      o is DiscoverFilters &&
      o.scope == scope && o.nationality == nationality && o.ageMin == ageMin && o.ageMax == ageMax && o.countryIso == countryIso &&
      o.city == city && o.profession == profession && o.minCompatibility == minCompatibility && o.height == height && o.weight == weight &&
      o.sort == sort && _sameSet(o.interests, interests) && _sameSet(o.maritalStatuses, maritalStatuses) && _sameSet(o.educations, educations) &&
      _sameSet(o.religions, religions) && _sameSet(o.sects, sects) && _sameSet(o.ethnicities, ethnicities) &&
      _sameSet(o.regions, regions) && _sameSet(o.languages, languages) && _sameSet(o.religiosity, religiosity) && _sameSet(o.occupationCategories, occupationCategories) &&
      _sameSet(o.countries, countries) && _sameSet(o.countryGroups, countryGroups);

  @override
  int get hashCode => Object.hash(scope, nationality, ageMin, ageMax, countryIso, city, profession, minCompatibility, height, weight, sort,
      Object.hashAllUnordered(interests), Object.hashAllUnordered(maritalStatuses), Object.hashAllUnordered(educations),
      Object.hashAllUnordered(religions), Object.hashAllUnordered(sects), Object.hashAllUnordered(ethnicities),
      Object.hash(Object.hashAllUnordered(regions), Object.hashAllUnordered(languages), Object.hashAllUnordered(religiosity), Object.hashAllUnordered(occupationCategories),
          Object.hashAllUnordered(countries), Object.hashAllUnordered(countryGroups)));

  static bool _sameSet<T>(Set<T> a, Set<T> b) => a.length == b.length && a.containsAll(b);

  Map<String, dynamic> toQuery() => {
        'ageMin': ageMin,
        'ageMax': ageMax,
        if (countryIso != null) 'country': countryIso,
        if (countries.isNotEmpty) 'countries': countries.join(','),
        if (countryGroups.isNotEmpty) 'countryGroups': countryGroups.join(','),
        if (city.isNotEmpty) 'city': city,
        if (interests.isNotEmpty) 'interests': interests.join(','),
        if (maritalStatuses.isNotEmpty) 'marital': maritalStatuses.map((e) => e.name).join(','),
        if (educations.isNotEmpty) 'education': educations.map((e) => e.name).join(','),
        if (profession.isNotEmpty) 'profession': profession,
        if (minCompatibility != null) 'minCompatibility': minCompatibility,
      };
}

/// One like received; compliments carry their message and arrive first.
class ReceivedLike {
  const ReceivedLike({required this.profile, required this.at, this.compliment});
  final UserProfile profile;
  final DateTime at;
  final String? compliment;
}

class LikesInbox {
  const LikesInbox({required this.count, required this.compliments, required this.items, required this.locked, this.nextCursor});
  final int count;

  /// Always visible with the sender, whatever the plan.
  final List<ReceivedLike> compliments;

  /// Empty when [locked] (Free: count only).
  final List<ReceivedLike> items;
  final bool locked;
  final String? nextCursor;
}

/// Today's picks: a fixed set prepared once per local day, in a rotation that
/// never repeats someone within 30 days (server rules). Free on every plan.
class DailyPicks {
  const DailyPicks({required this.items, required this.refreshIn, this.seen = const {}});
  final List<UserProfile> items;
  final Duration refreshIn;
  final Set<String> seen;
}

class MatchItem {
  const MatchItem({required this.id, required this.peer, required this.createdAt, this.conversationId, this.isNew = false, this.paused = false});

  /// The other person froze their account (taking a break).
  final bool paused;
  final String id;
  final UserProfile peer;
  final DateTime createdAt;
  final String? conversationId; // null until someone spends a start-credit
  final bool isNew;
}

/// queued = saved on the phone while offline; it is sent by itself when the connection returns.
enum MessageStatus { queued, sending, sent, delivered, read, failed }

/// compat = the compatibility result card (its own item in the thread);
/// file = documents (PDF, Office, text); system = a notice in the thread
/// (e.g. "disappearing messages turned on"), centred, never a bubble.
/// location / contact / bank (v0.66) = an item shared from the attach menu;
/// its details travel as a small JSON body (see [ChatShare]).
enum MessageKind { text, image, voice, compat, file, system, location, contact, bank }

/// A location, a contact card or bank account details shared in a chat.
/// The same JSON is the message body on the server (sealed at rest there).
@immutable
class ChatShare {
  const ChatShare(this.kind, this.data);

  /// [MessageKind.location], [MessageKind.contact] or [MessageKind.bank].
  final MessageKind kind;
  final Map<String, Object?> data;

  static bool isShare(MessageKind k) => k == MessageKind.location || k == MessageKind.contact || k == MessageKind.bank;

  factory ChatShare.location({required double lat, required double lng, String label = ''}) =>
      ChatShare(MessageKind.location, {'v': 1, 'lat': (lat * 1e5).roundToDouble() / 1e5, 'lng': (lng * 1e5).roundToDouble() / 1e5, 'label': label.trim()});
  factory ChatShare.contact({required String name, required String phone}) =>
      ChatShare(MessageKind.contact, {'v': 1, 'name': name.trim(), 'phone': phone.replaceAll(RegExp(r'[\s\-().]'), '')});
  factory ChatShare.bank({required String holder, required String bank, required String account, String swift = ''}) => ChatShare(MessageKind.bank, {
        'v': 1,
        'holder': holder.trim(),
        'bank': bank.trim(),
        'account': account.replaceAll(RegExp(r'[\s-]'), '').toUpperCase(),
        if (swift.trim().isNotEmpty) 'swift': swift.replaceAll(RegExp(r'\s'), '').toUpperCase(),
      });

  /// The item inside a message body; null when the body isn't one.
  static ChatShare? tryParse(MessageKind kind, String body) {
    if (!isShare(kind)) return null;
    try {
      final j = jsonDecode(body);
      return j is Map ? ChatShare(kind, Map<String, Object?>.from(j)) : null;
    } catch (_) {
      return null;
    }
  }

  String get apiKind => switch (kind) { MessageKind.location => 'LOCATION', MessageKind.contact => 'CONTACT', _ => 'BANK' };

  /// What POST /conversations/:id/messages takes as `share`.
  Map<String, Object?> toApi() => {'kind': apiKind, ...data}..remove('v');

  /// The message body (same JSON as the server stores).
  String toBody() => jsonEncode(data);

  String str(String k) => (data[k] ?? '').toString();
  double? num_(String k) => (data[k] as num?)?.toDouble();

  /// Plain text for "Copy".
  String get plainText => switch (kind) {
        MessageKind.location => [if (str('label').isNotEmpty) str('label'), 'https://maps.google.com/?q=${str('lat')},${str('lng')}'].join('\n'),
        MessageKind.contact => '${str('name')}\n${str('phone')}',
        _ => [str('holder'), str('bank'), str('account'), if (str('swift').isNotEmpty) str('swift')].join('\n'),
      };
}

/// A photo, document or voice note. [url] is short-lived and signed (private
/// storage): photos at their original size, documents as a download.
/// [previewUrl] is the light picture for the bubble; [localPath] is set while
/// the sender's copy is still uploading.
class ChatAttachment {
  const ChatAttachment({required this.kind, this.id, this.url, this.previewUrl, this.localPath, this.width, this.height, this.durationMs, this.waveform = const [], this.fileName, this.bytes});
  final MessageKind kind;
  final String? id;
  final String? url;
  final String? previewUrl;
  final String? localPath;
  final int? width;
  final int? height;
  final int? durationMs;
  final List<int> waveform; // 0–100 peaks for the voice bubble

  /// Documents: the name on the bubble and the size ("1.2 MB").
  final String? fileName;
  final int? bytes;
}

/// Disappearing-message timers offered in a chat (seconds): 1 min · 2 min · 5 min · 1 h · 1 day · 1 week.
const kDisappearOptions = [60, 120, 300, 3600, 86400, 604800];

/// The longest text message (the server enforces the same).
const kMaxMessageChars = 1500;

/// The message a reply quotes: who wrote it, its kind and a short excerpt
/// (empty when the quoted message was deleted).
class MessageQuote {
  const MessageQuote({required this.id, required this.fromMe, required this.kind, required this.body, this.deleted = false});
  final String id;
  final bool fromMe;
  final MessageKind kind;
  final String body;
  final bool deleted;

  Map<String, Object?> toJson() => {'id': id, 'fromMe': fromMe, 'kind': kind.name, 'body': body, 'deleted': deleted};
  static MessageQuote fromJson(Map<String, dynamic> j) => MessageQuote(
        id: j['id'] as String,
        fromMe: j['fromMe'] == true,
        kind: MessageKind.values.asNameMap()[j['kind']] ?? MessageKind.text,
        body: j['body'] as String? ?? '',
        deleted: j['deleted'] == true,
      );
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.clientId,
    required this.conversationId,
    required this.fromMe,
    required this.body,
    required this.sentAt,
    required this.status,
    this.kind = MessageKind.text,
    this.attachments = const [],
    this.containsPhone = false,
    this.seq,
    this.compat,
    this.replyTo,
    this.deliveredAt,
    this.readAt,
    this.expiresAt,
  });

  /// Disappearing messages: hidden on both phones at this moment, then deleted by the server.
  final DateTime? expiresAt;
  bool isExpired([DateTime? now]) => expiresAt != null && !expiresAt!.isAfter(now ?? DateTime.now());

  /// The message this one answers (shown quoted above it).
  final MessageQuote? replyTo;

  /// My messages: when the other person's phone received it and when they read it
  /// (read only when both keep read receipts on). Shown in "Message info".
  final DateTime? deliveredAt;
  final DateTime? readAt;

  /// The result card when [kind] is [MessageKind.compat].
  final CompatResult? compat;
  final String id;
  final String clientId; // idempotency key

  /// Position in the conversation, assigned by the server (1, 2, 3 …). Null until the
  /// server accepted the message. The thread is ordered by it.
  final int? seq;
  final String conversationId;
  final bool fromMe;
  final String body; // text, or the caption of photos
  final DateTime sentAt;
  final MessageStatus status;
  final MessageKind kind;
  final List<ChatAttachment> attachments;

  /// Set by the server when the text looks like a phone number — both people see a safety note.
  final bool containsPhone;

  bool get isPending => status == MessageStatus.queued || status == MessageStatus.sending || status == MessageStatus.failed;

  ChatMessage copyWith({String? id, MessageStatus? status, List<ChatAttachment>? attachments, int? seq, DateTime? deliveredAt, DateTime? readAt}) => ChatMessage(
        id: id ?? this.id,
        clientId: clientId,
        conversationId: conversationId,
        fromMe: fromMe,
        body: body,
        sentAt: sentAt,
        status: status ?? this.status,
        kind: kind,
        attachments: attachments ?? this.attachments,
        containsPhone: containsPhone,
        seq: seq ?? this.seq,
        compat: compat,
        replyTo: replyTo,
        deliveredAt: deliveredAt ?? this.deliveredAt,
        readAt: readAt ?? this.readAt,
        expiresAt: expiresAt,
      );
}

/// One page of a thread, oldest → newest, plus the other person's positions.
class MessagePage {
  const MessagePage({required this.items, required this.hasMore, this.lastSeq, this.peerDeliveredSeq, this.peerReadSeq, this.disappearSeconds = 0});

  /// The chat's disappearing-message timer (0 = off).
  final int disappearSeconds;

  final List<ChatMessage> items;
  final bool hasMore;
  final int? lastSeq;
  final int? peerDeliveredSeq;

  /// Null when read receipts are off for this pair.
  final int? peerReadSeq;
}

/// What the composer hands to the repository: text, up to 4 photos, up to 4
/// documents, or one voice note.
class OutgoingMedia {
  const OutgoingMedia.photos(this.files) : voice = null, documents = const [];
  const OutgoingMedia.voice(VoiceClip this.voice) : files = const [], documents = const [];
  const OutgoingMedia.documents(this.documents) : files = const [], voice = null;
  final List<PreparedPhoto> files;
  final List<PreparedDocument> documents;
  final VoiceClip? voice;
  bool get isVoice => voice != null;
  bool get isDocuments => documents.isNotEmpty;
}

/// A document picked to send (PDF, Word, Excel, PowerPoint, text; ≤ 25 MB).
class PreparedDocument {
  const PreparedDocument({required this.path, required this.name, required this.mime, required this.bytes});
  final String path;
  final String name;
  final String mime;
  final List<int> bytes;
}

/// Profile media limits (the server enforces the same: it trims to 15 s).
const int kMaxVideoSeconds = 15;

/// A photo at its original size (only the metadata — EXIF, GPS — removed on the device).
class PreparedPhoto {
  const PreparedPhoto({required this.path, required this.bytes, required this.width, required this.height});
  final String path;
  final List<int> bytes;
  final int width;
  final int height;
}

/// A recorded voice note (AAC-LC, 48 kHz mono, ≤ 60 s).
class VoiceClip {
  const VoiceClip({required this.path, required this.bytes, required this.durationMs, required this.waveform});
  final String path;
  final List<int> bytes;
  final int durationMs;
  final List<int> waveform;
}

/// Result of the messages search field: matching names and matching messages.
class ChatSearchResult {
  const ChatSearchResult({required this.conversationIds, required this.messages});
  final List<String> conversationIds;
  final List<ChatMessage> messages;
  static const empty = ChatSearchResult(conversationIds: [], messages: []);
}

/// Where a conversation is listed. Inbox and archive share the plan's
/// visible-conversation limit; unmatched chats do not.
enum ConversationSection { inbox, archive, unmatched }

/// Whole days left before a deletion date, never negative ("today" = 0).
int daysUntil(DateTime at, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final h = at.difference(n).inHours;
  return h <= 0 ? 0 : (h / 24).ceil();
}

enum RematchStatus { pending, accepted, declined }

/// The single re-match request a conversation may ever carry.
class RematchInfo {
  const RematchInfo({required this.status, required this.byMe});
  final RematchStatus status;
  final bool byMe;
}

class Conversation {
  const Conversation({
    required this.id,
    this.peer,
    this.section = ConversationSection.inbox,
    this.lastMessage,
    this.lastMessageKind = MessageKind.text,
    this.lastFromMe = false,
    this.lastStatus,
    this.lastAt,
    this.unread = 0,
    this.expiresAt,
    this.expiringSoon = false,
    this.rematch,
    this.unmatchedByMe,
    this.disappearSeconds = 0,
  });
  final String id;
  final UserProfile? peer;

  /// Disappearing-message timer of this chat (0 = off).
  final int disappearSeconds;
  final ConversationSection section;
  final String? lastMessage;
  final MessageKind lastMessageKind;

  /// The last message was sent by me (the row shows "You: …").
  final bool lastFromMe;

  /// Ticks of my last message in the list: sent · delivered · read (null when
  /// the last message is theirs). "Read" only when both keep receipts on.
  final MessageStatus? lastStatus;
  final DateTime? lastAt;
  final int unread;

  /// When the server will remove it from this section (null = never).
  final DateTime? expiresAt;

  /// Inside the warning window (inbox: after day 10 of 15; archive: last 7 of 30).
  final bool expiringSoon;
  final RematchInfo? rematch;
  final bool? unmatchedByMe;

  String get title => peer?.name ?? '';
  bool get isUnmatched => section == ConversationSection.unmatched;

  /// One request per conversation, ever.
  bool get canRequestRematch => isUnmatched && rematch == null;
  bool get canAnswerRematch => isUnmatched && rematch?.status == RematchStatus.pending && rematch?.byMe == false;
  bool get canWrite => !isUnmatched;

  /// A new message arrived or was sent: preview, time and unread change (the list re-sorts).
  Conversation withMessage({required String preview, required MessageKind kind, required bool fromMe, required DateTime at, required bool countUnread}) => Conversation(
        id: id,
        peer: peer,
        section: section,
        lastMessage: preview,
        lastMessageKind: kind,
        lastFromMe: fromMe,
        lastStatus: fromMe ? MessageStatus.sent : null,
        lastAt: at,
        unread: fromMe ? unread : unread + (countUnread ? 1 : 0),
        expiresAt: expiresAt,
        expiringSoon: false,
        rematch: rematch,
        unmatchedByMe: unmatchedByMe,
        disappearSeconds: disappearSeconds,
      );

  Conversation withUnread(int n) => _copy(unread: n);

  /// The timer changed (either person, from the chat).
  Conversation withDisappear(int seconds) => _copy(disappearSeconds: seconds);

  /// The other person received / read my last message.
  Conversation withLastStatus(MessageStatus s) {
    if (!lastFromMe || lastStatus == MessageStatus.read || (s == MessageStatus.delivered && lastStatus == MessageStatus.delivered)) return this;
    return _copy(lastStatus: s);
  }

  Conversation _copy({int? unread, MessageStatus? lastStatus, int? disappearSeconds}) => Conversation(
        id: id, peer: peer, section: section, lastMessage: lastMessage, lastMessageKind: lastMessageKind,
        lastFromMe: lastFromMe, lastStatus: lastStatus ?? this.lastStatus, lastAt: lastAt, unread: unread ?? this.unread, expiresAt: expiresAt,
        expiringSoon: expiringSoon, rematch: rematch, unmatchedByMe: unmatchedByMe, disappearSeconds: disappearSeconds ?? this.disappearSeconds,
      );
}

/// Latest activity first; conversations without messages go last (stable by id).
int byLatestActivity(Conversation a, Conversation b) {
  final x = a.lastAt, y = b.lastAt;
  if (x == null && y == null) return a.id.compareTo(b.id);
  if (x == null) return 1;
  if (y == null) return -1;
  final c = y.compareTo(x);
  return c != 0 ? c : a.id.compareTo(b.id);
}

/// A row past the plan's visible-conversation limit: the server sends no
/// identity or preview for it.
class LockedConversation {
  const LockedConversation({required this.id, required this.section});
  final String id;
  final ConversationSection section;
}

/// Everything the Messages tab needs in one call.
class ConversationIndex {
  const ConversationIndex({required this.visible, required this.locked, required this.visibleLimit});
  final List<Conversation> visible;
  final List<LockedConversation> locked;

  /// -1 = unlimited.
  final int visibleLimit;

  List<Conversation> section(ConversationSection s) => visible.where((c) => c.section == s).toList();
  List<LockedConversation> lockedIn(ConversationSection s) => locked.where((c) => c.section == s).toList();
  int count(ConversationSection s) => section(s).length + lockedIn(s).length;
}

enum NotificationKind { match, like, compliment, message, verification, rematch, chatExpiring, account, reminder, suggestion, picks }

class AppNotification {
  const AppNotification({required this.id, required this.kind, required this.title, required this.createdAt, this.body, this.data = const {}, this.read = false});
  final String id;
  final NotificationKind kind;
  final String title; // localised from the server's key
  final String? body;
  final Map<String, String> data; // conversationId, fromUserId…
  final DateTime createdAt;
  final bool read;

  AppNotification copyWith({bool? read}) => AppNotification(id: id, kind: kind, title: title, body: body, data: data, createdAt: createdAt, read: read ?? this.read);
}

enum PaymentStatus { pending, succeeded, refunded, failed }

/// One row of GET /me/payments: a store subscription charge.
class PaymentRecord {
  const PaymentRecord({
    required this.id,
    required this.plan,
    required this.store,
    required this.date,
    required this.status,
    this.amountMinor,
    this.currency,
    this.reference,
    this.refundedAt,
    this.description,
    this.amountLabel,
  });
  final String id;
  final PlanCode plan;
  final String store; // App Store · Google Play
  final DateTime date;
  final PaymentStatus status;
  final int? amountMinor; // integer minor units
  final String? currency;
  final String? reference; // short receipt reference for support
  final DateTime? refundedAt;
  final String? description;
  final String? amountLabel;
}

class FaqEntry {
  const FaqEntry({required this.id, required this.category, required this.question, required this.answer});
  final String id;
  final String category;
  final String question;
  final String answer;
}

class VerificationInfo {
  const VerificationInfo({required this.status, this.reason, this.fixSteps = const [], this.rejectCode, this.selfieRequired = false, this.selfieStatus, this.selfieRejectCode});
  final VerificationStatus status;
  final String? reason;
  final List<String> fixSteps;
  final String? rejectCode;

  /// First sign-up: a live selfie must be taken (and is not approved yet).
  final bool selfieRequired;

  /// null (none yet) · PENDING · APPROVED · REJECTED
  final String? selfieStatus;
  final String? selfieRejectCode;

  /// The team asked for a new selfie (or none was taken yet).
  bool get needsSelfie => selfieRequired && (selfieStatus == null || selfieStatus == 'REJECTED');
}

/// Privacy choices — stored and enforced by the server (GET/PUT /me/privacy).
class PrivacySettings {
  const PrivacySettings({
    this.discoverable = true,
    this.showCity = true,
    this.blurPhotosUntilMatch = false,
    this.showOnline = true,
    this.readReceipts = true,
    this.incognito = false,
    this.mapVisibility = MapVisibility.nearby,
  });

  /// The Map tab: hidden · nearby only (a rounded distance) · on the map (an approximate area).
  final MapVisibility mapVisibility;

  /// Off: hidden from discovery; existing matches and chats continue.
  final bool discoverable;
  final bool showCity;
  final bool blurPhotosUntilMatch;

  /// Reciprocal: hiding yours also hides other people's from you.
  final bool showOnline;

  /// Reciprocal, like [showOnline].
  final bool readReceipts;

  /// Premium: only people you liked can see you.
  final bool incognito;

  PrivacySettings copyWith({bool? discoverable, bool? showCity, bool? blurPhotosUntilMatch, bool? showOnline, bool? readReceipts, bool? incognito, MapVisibility? mapVisibility}) =>
      PrivacySettings(
        mapVisibility: mapVisibility ?? this.mapVisibility,
        discoverable: discoverable ?? this.discoverable,
        showCity: showCity ?? this.showCity,
        blurPhotosUntilMatch: blurPhotosUntilMatch ?? this.blurPhotosUntilMatch,
        showOnline: showOnline ?? this.showOnline,
        readReceipts: readReceipts ?? this.readReceipts,
        incognito: incognito ?? this.incognito,
      );

  factory PrivacySettings.fromJson(Map<String, dynamic> j) => PrivacySettings(
        discoverable: j['discoverable'] as bool? ?? true,
        showCity: j['showCity'] as bool? ?? true,
        blurPhotosUntilMatch: j['blurPhotos'] as bool? ?? false,
        showOnline: j['showOnline'] as bool? ?? true,
        readReceipts: j['readReceipts'] as bool? ?? true,
        incognito: j['incognito'] as bool? ?? false,
        mapVisibility: MapVisibility.fromApi(j['mapVisibility'] as String?),
      );

  Map<String, dynamic> toJson() => {
        'discoverable': discoverable,
        'showCity': showCity,
        'blurPhotos': blurPhotosUntilMatch,
        'showOnline': showOnline,
        'readReceipts': readReceipts,
        'incognito': incognito,
        'mapVisibility': mapVisibility.api,
      };

  /// How others currently find you (shown on My profile).
  ProfileVisibility get visibility => !discoverable
      ? ProfileVisibility.hidden
      : incognito
          ? ProfileVisibility.incognito
          : ProfileVisibility.visible;
}

enum ProfileVisibility { visible, incognito, hidden }

/// How a member appears to people near them (the Map tab).
///  - hidden: not on the map, not in Nearby, no distance on their profile;
///  - nearby: in the Nearby list with a rounded distance, never a point;
///  - map: also a point in an approximate area (~2 km), never the real spot.
enum MapVisibility {
  hidden,
  nearby,
  map;

  String get api => name.toUpperCase();
  static MapVisibility fromApi(String? s) => values.firstWhere((v) => v.api == s, orElse: () => nearby);
}

/// A point on the map: someone who chose "on the map", placed in an approximate area.
class MapPin {
  const MapPin({required this.id, required this.lat, required this.lng});
  final String id;
  final double lat;
  final double lng;
}

/// Everything the Map tab shows (GET /map/people).
class PeopleMap {
  const PeopleMap({required this.visibility, required this.located, this.centreLat, this.centreLng, this.radiusKm = 50, this.cellKm = 2, this.pins = const [], this.nearby = const [], this.version = '', this.refreshSeconds = 60});

  /// Changes only when what the map shows changed (the app then redraws).
  final String version;

  /// How often the open map asks for news (the server also pushes "the map moved").
  final int refreshSeconds;

  /// My own choice.
  final MapVisibility visibility;

  /// False until my location is known (the map then asks for it).
  final bool located;

  /// The centre of my own ~2 km area.
  final double? centreLat;
  final double? centreLng;
  final int radiusKm;
  final int cellKm;
  final List<MapPin> pins;

  /// Nearest first: everyone who shows at least their distance (with or without a point).
  final List<UserProfile> nearby;

  /// The people with a point on the map.
  Set<String> get onMapIds => pins.map((p) => p.id).toSet();

  PeopleMap withVisibility(MapVisibility v) =>
      PeopleMap(visibility: v, located: located, centreLat: centreLat, centreLng: centreLng, radiusKm: radiusKm, cellKm: cellKm, pins: pins, nearby: nearby, version: version, refreshSeconds: refreshSeconds);
}

/// A signed-in device (one session per device; GET /auth/sessions).
class DeviceSession {
  const DeviceSession({required this.id, required this.platform, required this.lastUsedAt, required this.createdAt, this.appVersion, this.current = false});
  final String id;
  final String platform; // ios | android
  final String? appVersion;
  final DateTime createdAt;
  final DateTime lastUsedAt;
  final bool current;
}

class BlockedUser {
  const BlockedUser({required this.userId, required this.name, required this.blockedAt});
  final String userId;
  final String name;
  final DateTime blockedAt;
}

/// Realtime chat event (WebSocket in production).
class ChatEvent {
  const ChatEvent._(this.conversationId, {this.message, this.typing, this.readClientId, this.movedTo, this.readByMe = false, this.readUpTo, this.deliveredUpTo, this.reconnected = false, this.compatChangedFlag = false});

  /// Compatibility progress changed (the other person started or finished).
  factory ChatEvent.compatChanged(String convId) => ChatEvent._(convId, compatChangedFlag: true);
  final bool compatChangedFlag;

  /// The other person read / received my messages up to this position.
  factory ChatEvent.readUpToSeq(String convId, int seq) => ChatEvent._(convId, readUpTo: seq);
  factory ChatEvent.deliveredUpToSeq(String convId, int seq) => ChatEvent._(convId, deliveredUpTo: seq);

  /// The realtime connection came back: open threads and the list catch up.
  factory ChatEvent.reconnectedEvent() => const ChatEvent._('*', reconnected: true);
  final int? readUpTo;
  final int? deliveredUpTo;
  final bool reconnected;
  factory ChatEvent.newMessage(ChatMessage m) => ChatEvent._(m.conversationId, message: m);
  factory ChatEvent.typingChanged(String convId, bool on) => ChatEvent._(convId, typing: on);
  /// The other person read my messages (only when both keep read receipts on).
  factory ChatEvent.readReceipt(String convId, String clientId) => ChatEvent._(convId, readClientId: clientId);

  /// I read this conversation (here or on another device): unread badges clear.
  factory ChatEvent.readByMeEvent(String convId) => ChatEvent._(convId, readByMe: true);

  /// Unmatch / re-match / archive moved the conversation to another section.
  factory ChatEvent.moved(String convId, ConversationSection to) => ChatEvent._(convId, movedTo: to);

  final String conversationId;
  final ChatMessage? message;
  final bool? typing;
  final String? readClientId;
  final ConversationSection? movedTo;
  final bool readByMe;
}


// ───────────── store subscription state ─────────────

enum StoreSubStatus { active, gracePeriod, billingRetry, onHold, paused, cancelled, expired, refunded, revoked, pending }

/// The store subscription as the server last verified it with Apple / Google.
class StoreSubscription {
  const StoreSubscription({required this.plan, required this.status, required this.autoRenew, this.expiresAt, this.graceUntil, this.pendingPlan, this.isApple = true, this.manageUrl});
  final PlanCode plan;
  final StoreSubStatus status;
  final bool autoRenew;
  final DateTime? expiresAt;
  final DateTime? graceUntil; // features stay on until then while the store retries the payment
  final PlanCode? pendingPlan; // downgrade that starts at the next renewal
  final bool isApple;
  final String? manageUrl;
  bool get billingIssue => status == StoreSubStatus.gracePeriod || status == StoreSubStatus.billingRetry || status == StoreSubStatus.onHold;
}


// ───────────────────────── in-chat compatibility ─────────────────────────

enum CompatDomain { finance, future, familyRoles, lifestyle, marriage }

class CompatOptionItem {
  const CompatOptionItem({required this.key, required this.label});
  final String key;

  /// {ar, en, fr}
  final Map<String, String> label;
  String text(String lang) => label[lang] ?? label['en'] ?? key;
}

class CompatQuestionItem {
  const CompatQuestionItem({required this.id, required this.domain, required this.prompt, required this.options, this.answer, this.core = false});
  final String id;
  final CompatDomain domain;

  /// A core question (money, children, work, faith, roles…): counts for 70 % of the score.
  final bool core;
  final Map<String, String> prompt;
  final List<CompatOptionItem> options;

  /// My chosen option key (null = not answered yet).
  final String? answer;
  String text(String lang) => prompt[lang] ?? prompt['en'] ?? '';
  CompatQuestionItem answered(String? key) => CompatQuestionItem(id: id, domain: domain, prompt: prompt, options: options, answer: key, core: core);
}

class CompatDomainScore {
  const CompatDomainScore({required this.domain, required this.score});
  final CompatDomain domain;
  final int score;
}

/// Shown only after BOTH people answered everything (enforced by the server).
class CompatResult {
  const CompatResult({required this.score, required this.domains, this.agreed = 0, this.talkAbout = const [], this.round = 1, this.core, this.secondary, this.at});
  final int score;
  final int round;

  /// Core (what a marriage rests on) and secondary (everyday preferences) agreement, 0–100.
  final int? core;
  final int? secondary;
  final DateTime? at;
  final List<CompatDomainScore> domains;
  final int agreed;

  /// Topic keys worth talking about (biggest differences first).
  final List<String> talkAbout;
}

enum CompatStatus { notStarted, inProgress, result }

/// The next round: a released pack with questions never asked in this chat.
class CompatNext {
  const CompatNext({required this.ready, required this.availableAt, this.title = const {}});
  final bool ready;
  final DateTime availableAt;
  final Map<String, String> title;
}

enum CompatVerdict { agree, differ, discuss }

/// One topic in the shared report (both answers — shown only after both finished).
class CompatTopicView {
  const CompatTopicView({required this.domain, required this.verdict, required this.agreement, required this.prompt, required this.mine, required this.theirs, this.core = false});
  final CompatDomain domain;
  final CompatVerdict verdict;
  final int agreement; // 0–100
  final bool core;
  final Map<String, String> prompt;
  final Map<String, String> mine;
  final Map<String, String> theirs;
}

class CompatReport {
  const CompatReport({required this.result, this.agreements = const [], this.differences = const [], this.discuss = const [], this.trend});
  final CompatResult result;
  final List<CompatTopicView> agreements;
  final List<CompatTopicView> differences;
  final List<CompatTopicView> discuss;

  /// Score change since the previous round (null for round 1).
  final int? trend;
}

/// What I can see of the questionnaire in one chat: my questions and answers,
/// the other person's progress (never their answers), and the result.
class CompatState {
  const CompatState({
    required this.status,
    this.enabled = true,
    this.myAnswered = 0,
    this.myTotal = 0,
    this.peerStarted = false,
    this.peerCompleted = false,
    this.questions = const [],
    this.result,
    this.round = 0,
    this.packTitle = const {},
    this.history = const [],
    this.overall,
    this.trend,
    this.next,
  });
  final CompatStatus status;

  /// Current round (0 = never started); every finished round is in [history].
  final int round;
  final Map<String, String> packTitle;
  final List<CompatResult> history;

  /// Every round together (from round 2 on).
  final CompatResult? overall;

  /// Score change between the last two rounds.
  final int? trend;
  final CompatNext? next;
  final bool enabled;
  final int myAnswered;
  final int myTotal;
  final bool peerStarted;
  final bool peerCompleted;
  final List<CompatQuestionItem> questions;
  final CompatResult? result;

  bool get iCompleted => myTotal > 0 && myAnswered >= myTotal;
  bool get nextReady => status != CompatStatus.inProgress && (next?.ready ?? false) && round > 0;
  static const empty = CompatState(status: CompatStatus.notStarted);

  CompatState copyWithAnswers({required int myAnswered, required List<CompatQuestionItem> questions}) => CompatState(
        status: status, enabled: enabled, myAnswered: myAnswered, myTotal: myTotal, peerStarted: peerStarted, peerCompleted: peerCompleted,
        questions: questions, result: result, round: round, packTitle: packTitle, history: history, overall: overall, trend: trend, next: next,
      );
}

/// One of my own recent decisions in Discovery (the last 30 likes and passes).
class SwipeRecord {
  const SwipeRecord({required this.liked, required this.at, required this.profile, this.matched = false, this.compliment});
  final bool liked;
  final DateTime at;
  final UserProfile profile;

  /// The like became a match.
  final bool matched;
  final String? compliment;
}

/// One member who opened my profile (heart page, "Viewed you"; Premium).
class ProfileVisit {
  const ProfileVisit({required this.profile, required this.at});
  final UserProfile profile;
  final DateTime at;
}

/// The last 30 people who viewed my profile. Everyone sees [count]; the
/// people themselves need Premium ([locked] = false).
class ProfileViewers {
  const ProfileViewers({required this.count, required this.locked, this.items = const []});
  final int count;
  final bool locked;
  final List<ProfileVisit> items;
}

/// A boost window and what it brought (times shown in Explore, likes received).
class BoostWindow {
  const BoostWindow({required this.startsAt, required this.endsAt, this.shown = 0, this.likes = 0});
  final DateTime startsAt;
  final DateTime endsAt;
  final int shown;
  final int likes;
}

/// Boost credits and exposure (GET /v1/boosts). One credit is earned every
/// [intervalHours] (Free 48, Premium 24); each lives [expiryHours]
/// (72) and unused ones add up until then, at most [maxHeld].
class BoostStatus {
  const BoostStatus({
    required this.plan,
    required this.intervalHours,
    required this.expiryHours,
    required this.durationMinutes,
    required this.maxHeld,
    required this.credits,
    this.nextGrantAt,
    this.active,
    this.last,
    this.shown24h = 0,
    this.dailyShare = 0,
  });
  final PlanCode plan;
  final int intervalHours;
  final int expiryHours;
  final int durationMinutes;
  final int maxHeld;

  /// Expiry of each credit held, soonest first.
  final List<DateTime> credits;
  final DateTime? nextGrantAt;
  final BoostWindow? active;
  final BoostWindow? last;

  /// Times shown in Explore during the last 24 h, against the plan's daily share.
  final int shown24h;
  final int dailyShare;

  int get available => credits.length;
  bool get isActive => active != null && active!.endsAt.isAfter(DateTime.now());
}

