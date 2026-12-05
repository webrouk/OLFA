import '../../../shared/models/models.dart';

/// Everything collected during profile setup (screens 7–10) and edited later.
class ProfileDraft {
  const ProfileDraft({
    this.gender,
    this.name = '',
    this.birthDate,
    this.countryIso = 'AE',
    this.nationality = 'AE',
    this.nationalityEdited = false,
    this.city = '',
    this.maritalStatus,
    this.education,
    this.occupation = '',
    this.heightCm,
    this.weightKg,
    this.timeline,
    this.bio = '',
    this.interests = const {},
    this.prefAgeMin = 24,
    this.prefAgeMax = 36,
    this.prefSameCountry = false,
    this.prefMarital = const {MaritalStatus.neverMarried},
    this.prefWantsChildren = true,
    this.photoSlots = const [false, false, false, false, false, false],
    this.photoIds = const [null, null, null, null, null, null],
    this.videoSlots = const [false, false, false, false, false, false],
    this.photoRightsConfirmed = false,
    this.policyAccepted = false,
    this.accountType,
    this.religion,
    this.sect,
    this.religionConsent = false,
    this.ethnicity,
    this.ethnicityConsent = false,
    this.prefReligions = const {},
    this.prefSects = const {},
    this.regionCode,
    this.languages = const {},
    this.religiosity,
    this.hasChildren,
    this.wantsChildren,
    this.smoking,
    this.willingToRelocate,
  });

  /// Emirate / province / state inside [countryIso] (ISO 3166-2), optional.
  final String? regionCode;

  /// Spoken languages (ISO 639), up to 8.
  final Set<String> languages;

  /// Religious practice; needs a shared religion (same consent).
  final Religiosity? religiosity;

  /// Family & lifestyle (null = not answered).
  final bool? hasChildren;
  final bool? wantsChildren;
  final bool? smoking;
  final bool? willingToRelocate;

  /// Chosen on the step after gender; decides the rest of the sign-up flow.
  final AccountType? accountType;

  /// Religion key (shared/reference/religions.tsv), its sect, and the explicit
  /// consent to store it ("undisclosed" needs none).
  final String? religion;
  final String? sect;
  final bool religionConsent;

  /// Optional ethnic origin (shared/reference/ethnicities.tsv) and the explicit
  /// consent to store it ("undisclosed" needs none). Never used in scores.
  final String? ethnicity;
  final bool ethnicityConsent;
  bool get ethnicityValid => ethnicity == null || ethnicity == 'undisclosed' || ethnicityConsent;

  /// Partner preference: accepted religions and "religion.sect" keys (empty = any).
  final Set<String> prefReligions;
  final Set<String> prefSects;

  bool get religionValid => religion != null && (religion == 'undisclosed' || religionConsent);

  static const maxInterests = 8;
  static const minPhotos = 2;
  static const bioMax = 500;

  final Gender? gender;
  final String name;
  final DateTime? birthDate;
  final String countryIso;

  /// Independent of the residence country; follows it until the user picks one.
  final String? nationality;
  final bool nationalityEdited;
  final String city;
  final MaritalStatus? maritalStatus;
  final Education? education;
  final String occupation;
  final int? heightCm;
  final int? weightKg;
  final MarriageTimeline? timeline;
  final String bio;
  final Set<String> interests;
  final int prefAgeMin;
  final int prefAgeMax;
  final bool prefSameCountry;
  final Set<MaritalStatus> prefMarital;
  final bool? prefWantsChildren; // null = doesn't matter
  final List<bool> photoSlots; // true = slot holds an uploaded photo
  final List<String?> photoIds; // server photo ids (API mode)
  final List<bool> videoSlots; // true = that slot holds a short video (≤ 15 s), not a photo
  final bool photoRightsConfirmed;
  final bool policyAccepted;

  /// Selecting a residence country picks its nationality — unless the user changed it.
  /// A region of the old country is dropped.
  ProfileDraft withCountry(String iso) => copyWith(
        countryIso: iso,
        nationality: nationalityEdited ? nationality : countryOrNull(iso)?.nationality,
        regionCode: () => regionCode != null && regionCode!.startsWith('$iso-') ? regionCode : null,
      );

  /// How much of the profile is filled in, by section (for the edit page).
  int get filledOptional => [regionCode != null, languages.isNotEmpty, heightCm != null, religiosity != null, ethnicity != null, hasChildren != null, wantsChildren != null, smoking != null, willingToRelocate != null].where((x) => x).length;
  static const optionalCount = 9;

  int get photoCount => photoSlots.where((x) => x).length;
  bool get photosReady => photoCount >= minPhotos && photoRightsConfirmed && policyAccepted;

  /// Professionals need one clear professional photo.
  bool get professionalPhotosReady => photoCount >= 1 && photoRightsConfirmed && policyAccepted;

  ProfileDraft copyWith({
    Gender? gender,
    String? name,
    DateTime? birthDate,
    String? countryIso,
    String? nationality,
    bool? nationalityEdited,
    String? city,
    MaritalStatus? maritalStatus,
    Education? education,
    String? occupation,
    int? Function()? heightCm,
    int? Function()? weightKg,
    MarriageTimeline? timeline,
    String? bio,
    Set<String>? interests,
    int? prefAgeMin,
    int? prefAgeMax,
    bool? prefSameCountry,
    Set<MaritalStatus>? prefMarital,
    bool? Function()? prefWantsChildren,
    List<bool>? photoSlots,
    List<String?>? photoIds,
    List<bool>? videoSlots,
    bool? photoRightsConfirmed,
    bool? policyAccepted,
    AccountType? accountType,
    String? Function()? religion,
    String? Function()? sect,
    bool? religionConsent,
    String? Function()? ethnicity,
    bool? ethnicityConsent,
    Set<String>? prefReligions,
    Set<String>? prefSects,
    String? Function()? regionCode,
    Set<String>? languages,
    Religiosity? Function()? religiosity,
    bool? Function()? hasChildren,
    bool? Function()? wantsChildren,
    bool? Function()? smoking,
    bool? Function()? willingToRelocate,
  }) =>
      ProfileDraft(
        gender: gender ?? this.gender,
        name: name ?? this.name,
        birthDate: birthDate ?? this.birthDate,
        countryIso: countryIso ?? this.countryIso,
        nationality: nationality ?? this.nationality,
        nationalityEdited: nationalityEdited ?? this.nationalityEdited,
        city: city ?? this.city,
        maritalStatus: maritalStatus ?? this.maritalStatus,
        education: education ?? this.education,
        occupation: occupation ?? this.occupation,
        heightCm: heightCm != null ? heightCm() : this.heightCm,
        weightKg: weightKg != null ? weightKg() : this.weightKg,
        timeline: timeline ?? this.timeline,
        bio: bio ?? this.bio,
        interests: interests ?? this.interests,
        prefAgeMin: prefAgeMin ?? this.prefAgeMin,
        prefAgeMax: prefAgeMax ?? this.prefAgeMax,
        prefSameCountry: prefSameCountry ?? this.prefSameCountry,
        prefMarital: prefMarital ?? this.prefMarital,
        prefWantsChildren: prefWantsChildren != null ? prefWantsChildren() : this.prefWantsChildren,
        photoSlots: photoSlots ?? this.photoSlots,
        photoIds: photoIds ?? this.photoIds,
        videoSlots: videoSlots ?? this.videoSlots,
        photoRightsConfirmed: photoRightsConfirmed ?? this.photoRightsConfirmed,
        policyAccepted: policyAccepted ?? this.policyAccepted,
        accountType: accountType ?? this.accountType,
        religion: religion != null ? religion() : this.religion,
        sect: sect != null ? sect() : this.sect,
        religionConsent: religionConsent ?? this.religionConsent,
        ethnicity: ethnicity != null ? ethnicity() : this.ethnicity,
        ethnicityConsent: ethnicityConsent ?? this.ethnicityConsent,
        prefReligions: prefReligions ?? this.prefReligions,
        prefSects: prefSects ?? this.prefSects,
        regionCode: regionCode != null ? regionCode() : this.regionCode,
        languages: languages ?? this.languages,
        religiosity: religiosity != null ? religiosity() : this.religiosity,
        hasChildren: hasChildren != null ? hasChildren() : this.hasChildren,
        wantsChildren: wantsChildren != null ? wantsChildren() : this.wantsChildren,
        smoking: smoking != null ? smoking() : this.smoking,
        willingToRelocate: willingToRelocate != null ? willingToRelocate() : this.willingToRelocate,
      );

  /// Changing the religion clears a sect that does not belong to it; keeping it
  /// private also withdraws the practice level.
  ProfileDraft withReligion(String? key) => copyWith(
        religion: () => key,
        sect: () => sect != null && key != null && sectOf(key, sect) != null ? sect : null,
        religiosity: () => key == null || key == 'undisclosed' ? null : religiosity,
      );

  factory ProfileDraft.fromProfile(UserProfile p) => ProfileDraft(
        gender: p.gender,
        name: p.name,
        countryIso: p.countryIso,
        nationality: p.nationality ?? countryOrNull(p.countryIso)?.nationality,
        nationalityEdited: p.nationality != null && p.nationality != countryOrNull(p.countryIso)?.nationality,
        city: p.city,
        maritalStatus: p.maritalStatus,
        education: p.education,
        occupation: p.occupation,
        heightCm: p.heightCm,
        weightKg: p.weightKg,
        timeline: p.timeline,
        bio: p.bio,
        interests: p.interests.toSet(),
        photoSlots: [for (var i = 0; i < 6; i++) i < p.photos.length],
        photoIds: [for (var i = 0; i < 6; i++) i < p.photos.length ? p.photos[i].id : null],
        videoSlots: [for (var i = 0; i < 6; i++) i < p.photos.length && p.photos[i].isVideo],
        photoRightsConfirmed: true,
        policyAccepted: true,
        accountType: AccountType.member,
        religion: p.religion ?? 'undisclosed',
        sect: p.sect,
        religionConsent: p.religion != null,
        ethnicity: p.ethnicity,
        ethnicityConsent: p.ethnicity != null,
        regionCode: p.regionCode,
        languages: p.languages.toSet(),
        religiosity: p.religiosity,
        hasChildren: p.hasChildren,
        wantsChildren: p.wantsChildren,
        smoking: p.smoking,
        willingToRelocate: p.willingToRelocate,
      );
}

/// Field validators return an error key (mapped to l10n) or null.
abstract final class ProfileValidators {
  static String? name(String v) {
    final t = v.trim();
    if (t.isEmpty) return 'required';
    if (t.length < 2 || t.length > 40) return 'nameLength';
    if (RegExp(r'[0-9@#$%^&*()_+=<>/\\|{}\[\]]').hasMatch(t)) return 'nameChars';
    return null;
  }

  static String? required(Object? v) => (v == null || (v is String && v.trim().isEmpty)) ? 'required' : null;

  static String? bio(String v) {
    if (v.trim().length < 20) return 'bioShort';
    if (v.length > ProfileDraft.bioMax) return 'bioLong';
    // Contact details in bios are not allowed (anti-spam, safety).
    if (RegExp(r'(\+?\d[\d\s]{7,})|@|https?://|www\.').hasMatch(v)) return 'bioContact';
    return null;
  }
}

/// Sign-up progress kept on the device (encrypted, see [SecureStore]) so a
/// member who leaves the app half-way — or whose phone closes it — finds every
/// answer where they left it. Uploaded photos live on the server; only their
/// ids are kept here. Cleared once the profile is submitted or on sign-out.
abstract final class ProfileDraftCodec {
  static const version = 1;

  static Map<String, Object?> encode(ProfileDraft d) => {
        'v': version,
        'gender': d.gender?.name,
        'name': d.name,
        'birthDate': d.birthDate?.toIso8601String(),
        'countryIso': d.countryIso,
        'nationality': d.nationality,
        'nationalityEdited': d.nationalityEdited,
        'city': d.city,
        'maritalStatus': d.maritalStatus?.name,
        'education': d.education?.name,
        'occupation': d.occupation,
        'heightCm': d.heightCm,
        'weightKg': d.weightKg,
        'timeline': d.timeline?.name,
        'bio': d.bio,
        'interests': d.interests.toList(),
        'prefAgeMin': d.prefAgeMin,
        'prefAgeMax': d.prefAgeMax,
        'prefSameCountry': d.prefSameCountry,
        'prefMarital': d.prefMarital.map((m) => m.name).toList(),
        'prefWantsChildren': d.prefWantsChildren,
        'photoSlots': d.photoSlots,
        'photoIds': d.photoIds,
        'videoSlots': d.videoSlots,
        'photoRightsConfirmed': d.photoRightsConfirmed,
        'policyAccepted': d.policyAccepted,
        'accountType': d.accountType?.name,
        'religion': d.religion,
        'sect': d.sect,
        'religionConsent': d.religionConsent,
        'ethnicity': d.ethnicity,
        'ethnicityConsent': d.ethnicityConsent,
        'prefReligions': d.prefReligions.toList(),
        'prefSects': d.prefSects.toList(),
        'regionCode': d.regionCode,
        'languages': d.languages.toList(),
        'religiosity': d.religiosity?.name,
        'hasChildren': d.hasChildren,
        'wantsChildren': d.wantsChildren,
        'smoking': d.smoking,
        'willingToRelocate': d.willingToRelocate,
      };

  /// Unknown or damaged data → null (start fresh rather than crash).
  static ProfileDraft? decode(Map<String, Object?> j) {
    try {
      if (j['v'] != version) return null;
      T? en<T extends Enum>(List<T> values, Object? v) => v is String ? values.where((e) => e.name == v).firstOrNull : null;
      List<T> list<T>(Object? v) => v is List ? v.whereType<T>().toList() : <T>[];
      final slots = list<bool>(j['photoSlots']);
      final vids = list<bool>(j['videoSlots']);
      final ids = j['photoIds'] is List ? (j['photoIds'] as List).map((x) => x is String ? x : null).toList() : <String?>[];
      return ProfileDraft(
        gender: en(Gender.values, j['gender']),
        name: j['name'] as String? ?? '',
        birthDate: j['birthDate'] is String ? DateTime.tryParse(j['birthDate'] as String) : null,
        countryIso: j['countryIso'] as String? ?? 'AE',
        nationality: j['nationality'] as String?,
        nationalityEdited: j['nationalityEdited'] == true,
        city: j['city'] as String? ?? '',
        maritalStatus: en(MaritalStatus.values, j['maritalStatus']),
        education: en(Education.values, j['education']),
        occupation: j['occupation'] as String? ?? '',
        heightCm: (j['heightCm'] as num?)?.toInt(),
        weightKg: (j['weightKg'] as num?)?.toInt(),
        timeline: en(MarriageTimeline.values, j['timeline']),
        bio: j['bio'] as String? ?? '',
        interests: list<String>(j['interests']).toSet(),
        prefAgeMin: (j['prefAgeMin'] as num?)?.toInt() ?? 24,
        prefAgeMax: (j['prefAgeMax'] as num?)?.toInt() ?? 36,
        prefSameCountry: j['prefSameCountry'] == true,
        prefMarital: _nonEmpty(list<String>(j['prefMarital']).map((m) => en(MaritalStatus.values, m)).whereType<MaritalStatus>().toSet()),
        prefWantsChildren: j['prefWantsChildren'] as bool?,
        photoSlots: slots.length == 6 ? slots : const [false, false, false, false, false, false],
        photoIds: ids.length == 6 ? ids : const [null, null, null, null, null, null],
        videoSlots: vids.length == 6 ? vids : const [false, false, false, false, false, false],
        photoRightsConfirmed: j['photoRightsConfirmed'] == true,
        policyAccepted: j['policyAccepted'] == true,
        accountType: en(AccountType.values, j['accountType']),
        religion: j['religion'] as String?,
        sect: j['sect'] as String?,
        religionConsent: j['religionConsent'] == true,
        ethnicity: j['ethnicity'] as String?,
        ethnicityConsent: j['ethnicityConsent'] == true,
        prefReligions: list<String>(j['prefReligions']).toSet(),
        prefSects: list<String>(j['prefSects']).toSet(),
        regionCode: j['regionCode'] as String?,
        languages: list<String>(j['languages']).toSet(),
        religiosity: en(Religiosity.values, j['religiosity']),
        hasChildren: j['hasChildren'] as bool?,
        wantsChildren: j['wantsChildren'] as bool?,
        smoking: j['smoking'] as bool?,
        willingToRelocate: j['willingToRelocate'] as bool?,
      );
    } catch (_) {
      return null;
    }
  }

  static Set<MaritalStatus> _nonEmpty(Set<MaritalStatus> s) => s.isEmpty ? const {MaritalStatus.neverMarried} : s;
}
