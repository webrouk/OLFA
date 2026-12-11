import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/failure.dart';
import '../../core/localization/locale_provider.dart';
import '../models/models.dart';
import '../utils/phone_detect.dart';
import '../utils/text_fold.dart';
import 'demo_compat_bank.dart';
import 'demo_compat_scoring.dart';

/// In-memory stand-in for the Meetedia REST API + realtime gateway, used during
/// the UI phase (Phase 2). It enforces the same rules the real server will
/// (quotas, entitlements, duplicate protection, block lists) so the UI is
/// built against realistic behaviour. Replaced by HTTP repositories in Phase 3.
///
/// ALL DATA HERE IS DEMO DATA.
class DemoBackend {
  DemoBackend();

  String lang = 'ar';
  Gender myGender = Gender.male;
  bool online = true;

  // ── entitlements (server-managed, editable from the admin dashboard) ──
  PlanCode plan = PlanCode.free;
  int likesUsed = 3;
  int messagesUsed = 0;
  int undosUsed = 0;

  final Map<PlanCode, PlanInfo> plans = const {
    // the plan ladder (backend/src/domain/plan-tiers.ts)
    PlanCode.free: PlanInfo(code: PlanCode.free, commissionPercent: 15, dailyLikes: 25, dailyMessages: 3, dailyUndos: 1, advancedFilters: false, seeWhoLikedYou: false, priorityVisibility: false, boostIntervalHours: 48, dailyExposure: 60, monthlyCompliments: 5, visibleConversations: 10, voiceNotesPerConversation: 15, showAds: true),
    PlanCode.plus: PlanInfo(code: PlanCode.plus, dailyLikes: 100, dailyMessages: 10, dailyUndos: 5, advancedFilters: true, seeWhoLikedYou: true, priorityVisibility: false, boostIntervalHours: 24, dailyExposure: 90, monthlyCompliments: 15, visibleConversations: 30, voiceNotesPerConversation: 50, searchOutsideCountry: true, storeProductId: 'olfa.plus.monthly', referencePriceMinor: 3999, currency: 'AED', highlight: true),
    PlanCode.premium: PlanInfo(code: PlanCode.premium, dailyLikes: 500, dailyMessages: 40, dailyUndos: 50, advancedFilters: true, seeWhoLikedYou: true, priorityVisibility: true, seeProfileViewers: true, boostIntervalHours: 8, dailyExposure: 150, monthlyCompliments: 40, visibleConversations: -1, voiceNotesPerConversation: -1, searchOutsideCountry: true, incognito: true, storeProductId: 'olfa.premium.monthly', referencePriceMinor: 7999, currency: 'AED'),
    PlanCode.proPlus: PlanInfo(code: PlanCode.proPlus, dailyLikes: 0, dailyMessages: 0, dailyUndos: 0, advancedFilters: false, seeWhoLikedYou: false, priorityVisibility: false, storeProductId: 'olfa.pro.plus.monthly', directoryBoost: 1, profileInsights: true, commissionPercent: 12, referencePriceMinor: 9900, currency: 'AED', highlight: true),
    PlanCode.proPremium: PlanInfo(code: PlanCode.proPremium, dailyLikes: 0, dailyMessages: 0, dailyUndos: 0, advancedFilters: false, seeWhoLikedYou: false, priorityVisibility: false, storeProductId: 'olfa.pro.premium.monthly', directoryBoost: 2, featuredBadge: true, profileInsights: true, commissionPercent: 10, referencePriceMinor: 19900, currency: 'AED'),
  };

  /// The counselor account's own plan (demo): counselor plans never mix with member ones.
  PlanCode proPlan = PlanCode.free;

  final _liked = <String>{};
  final _passed = <String>{};
  final _blocked = <String>{};
  final _likesMe = <String>{'d1', 'd3', 'd5', 'd7'};
  final _matches = <String, MatchItem>{};
  final _messages = <String, List<ChatMessage>>{};
  final _conv = <String, _DemoConv>{};
  final _sentClientIds = <String>{};
  final _events = StreamController<ChatEvent>.broadcast();
  final _payments = <PaymentRecord>[];
  bool _notificationsRead = false;
  int _otpAttempts = 5;
  VerificationStatus verification = VerificationStatus.pending;
  bool selfieSubmitted = false;
  PrivacySettings privacy = const PrivacySettings();
  bool deletionScheduled = false;
  String? locationCountry; // set by the location step

  Stream<ChatEvent> get events => _events.stream;

  Future<T> _call<T>(T Function() body, {int ms = 380}) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    if (!online) throw const NetworkFailure();
    return body();
  }

  // ───────────── auth ─────────────
  Future<void> requestOtp(String e164) => _call(() {
        if (e164.replaceAll(RegExp(r'\D'), '').length < 9) throw const ValidationFailure('phone');
        _otpAttempts = 5;
      }, ms: 700);

  Future<void> verifyOtp(String code) => _call(() {
        if (code == '000000') {
          _otpAttempts--;
          throw InvalidOtpFailure(_otpAttempts);
        }
      }, ms: 600);

  // ───────────── profile & verification ─────────────
  Future<void> submitForReview() => _call(() => verification = VerificationStatus.pending, ms: 900);

  Future<VerificationInfo> verificationInfo() => _call(() => VerificationInfo(
        status: verification,
        reason: verification == VerificationStatus.rejected
            ? (lang == 'ar' ? 'الصورة الرئيسية غير واضحة — يجب أن يظهر وجهك بوضوح.' : 'Main photo is unclear — your face must be clearly visible.')
            : null,
        fixSteps: verification == VerificationStatus.rejected
            ? (lang == 'ar'
                ? ['استبدل الصورة الرئيسية بصورة حديثة وواضحة', 'تأكد من الإضاءة الجيدة وعدم وجود نظارات شمسية']
                : ['Replace your main photo with a clear, recent one', 'Use good lighting and no sunglasses'])
            : const [],
        selfieRequired: verification != VerificationStatus.approved,
        selfieStatus: verification == VerificationStatus.approved ? 'APPROVED' : (selfieSubmitted ? 'PENDING' : null),
      ));

  Future<UserProfile> me() => _call(() => _me());

  // ───────────── entitlements & plans ─────────────
  Entitlements entitlementsNow() {
    final p = plans[plan]!;
    // demo member: a new Free account in its welcome period (server: plans.freeWelcome)
    final welcome = plan == PlanCode.free && !accountType.isProfessional;
    return Entitlements(
      // a counselor account shows its counselor plan
      plan: accountType.isProfessional ? proPlan : plan,
      welcomeUntil: welcome ? DateTime.now().add(const Duration(days: 12)) : null,
      dailyLikes: welcome ? 50 : p.dailyLikes,
      likesUsed: likesUsed,
      dailyMessages: welcome ? 5 : p.dailyMessages,
      messagesUsed: messagesUsed,
      dailyUndos: welcome ? 3 : p.dailyUndos,
      undosUsed: undosUsed,
      advancedFilters: p.advancedFilters,
      seeWhoLikedYou: p.seeWhoLikedYou,
      incognito: plan == PlanCode.premium,
      searchOutsideCountry: plan != PlanCode.free,
      monthlyCompliments: monthlyCompliments,
      complimentsUsed: complimentsUsed,
      complimentsResetAt: DateTime(DateTime.now().year, DateTime.now().month + 1),
      visibleConversations: visibleLimit,
      // Demo build: Google's public *test* native ad units (ads are labelled "Test Ad").
      ads: plan == PlanCode.free
          ? const DiscoveryAds(enabled: true, firstAfter: 3, interval: 5, androidUnitId: 'ca-app-pub-3940256099942544/2247696110', iosUnitId: 'ca-app-pub-3940256099942544/3986624511')
          : DiscoveryAds.off,
      resetsAt: DateTime.now().toUtc().add(const Duration(days: 1)).copyWith(hour: 0, minute: 0, second: 0, millisecond: 0, microsecond: 0).toLocal(),
    );
  }

  Future<Entitlements> entitlements() => _call(entitlementsNow, ms: 200);
  Future<List<PlanInfo>> listPlans({bool professional = false}) =>
      _call(() => plans.values.where((p) => p.code == PlanCode.free || p.code.isPro == professional).toList());

  /// Counselor insights (demo figures, clearly sample data in demo mode only).
  Future<ProInsights> proInsights() => _call(() {
        final paid = proPlan != PlanCode.free;
        return ProInsights(
          available: paid,
          plan: proPlan,
          featured: proPlan == PlanCode.proPremium,
          boost: proPlan == PlanCode.proPremium ? 2 : (proPlan == PlanCode.proPlus ? 1 : 0),
          views: paid ? 184 : 0,
          uniqueVisitors: paid ? 121 : 0,
          requests: paid ? 9 : 0,
          conversion: paid ? 0.07 : 0,
        );
      }, ms: 300);

  Future<void> purchase(PlanCode code) => _call(() {
        // Real flow: StoreKit / Play Billing → server receipt validation.
        if (code.isPro) {
          proPlan = code;
        } else {
          plan = code;
        }
        _payments.insert(
          0,
          PaymentRecord(
            id: 'TX-${8800 + _payments.length}',
            plan: code,
            store: 'App Store',
            date: DateTime.now(),
            status: PaymentStatus.succeeded,
            amountMinor: code == PlanCode.premium || code == PlanCode.proPremium ? 7999 : 3999,
            currency: 'AED',
            reference: 'DEMO${8800 + _payments.length}',
          ),
        );
      }, ms: 900);

  Future<List<PaymentRecord>> payments() => _call(() {
        _seedConsultations();
        // consultation payments appear next to store purchases, like GET /me/payments
        final consult = [
          for (final k in _bookings.where((b) => b.status != ConsultationStatus.awaitingPayment && b.status != ConsultationStatus.expired))
            PaymentRecord(
              id: 'P-${k.id}',
              kind: PaymentKind.consultation,
              plan: plan,
              store: 'Card',
              date: k.createdAt,
              status: k.status == ConsultationStatus.refunded ? PaymentStatus.refunded : PaymentStatus.succeeded,
              amountMinor: k.priceMinor,
              currency: k.currency,
              reference: 'DEMO-${k.id.toUpperCase()}',
              description: '${k.counselorName} · ${k.durationMinutes}′',
            ),
        ];
        return [..._payments, ...consult]..sort((a, b) => b.date.compareTo(a.date));
      });

  // ───────────── discovery ─────────────
  Future<List<UserProfile>> discover(DiscoverFilters f) => _call(() {
        if (f.usesPaidFilters && !plans[plan]!.advancedFilters) {
          throw const EntitlementRequiredFailure('advancedFilters');
        }
        // Same rule as the server: outside the current country needs Plus/Premium.
        final home = locationCountry ?? _me().countryIso;
        // chosen countries / language groups (otherCountry scope), expanded like the server does
        final chosen = f.scope == DiscoveryScope.otherCountry
            ? <String>{
                ...f.countries,
                for (final g in kCountryGroups)
                  if (f.countryGroups.contains(g.key)) ...g.countries,
              }
            : <String>{};
        if (plan == PlanCode.free && ((f.countryIso != null && f.countryIso != home) || chosen.any((c) => c != home))) {
          throw const EntitlementRequiredFailure('searchOutsideCountry');
        }
        final onlyHome = f.countryIso == null && plan == PlanCode.free;
        return _all()
            .where((p) => p.gender != myGender) // mutual base preference
            .where((p) => !onlyHome || p.countryIso == home)
            .where((p) => f.nationality == null || p.nationality == f.nationality)
            .where((p) => f.profession.isEmpty || p.occupation == f.profession)
            .where((p) => !_liked.contains(p.id) && !_passed.contains(p.id) && !_blocked.contains(p.id))
            .where((p) => p.age >= f.ageMin && p.age <= f.ageMax)
            .where((p) => f.countryIso == null || p.countryIso == f.countryIso)
            .where((p) => chosen.isEmpty || chosen.contains(p.countryIso))
            .where((p) => f.maritalStatuses.isEmpty || f.maritalStatuses.contains(p.maritalStatus))
            .where((p) => f.educations.isEmpty || f.educations.contains(p.education))
            .where((p) => f.minCompatibility == null || p.compatibility >= f.minCompatibility!)
            .where((p) => f.height == null || (p.heightCm != null && p.heightCm! >= f.height!.$1 && p.heightCm! <= f.height!.$2))
            .where((p) => f.weight == null || (p.weightKg != null && p.weightKg! >= f.weight!.$1 && p.weightKg! <= f.weight!.$2))
            .where((p) => religionAccepted(f.religions, f.sects, p.religion, p.sect))
            .where((p) => f.ethnicities.isEmpty || (p.ethnicity != null && f.ethnicities.contains(p.ethnicity)))
            .where((p) => f.regions.isEmpty || f.regions.contains(p.regionCode))
            .where((p) => f.languages.isEmpty || p.languages.any(f.languages.contains))
            .where((p) => f.religiosity.isEmpty || f.religiosity.contains(p.religiosity))
            .where((p) => f.occupationCategories.isEmpty || f.occupationCategories.contains(occupationByKey(p.occupation)?.category))
            .toList()
          // nearest first (unknown distance last), or best compatibility first
          ..sort((a, b) => f.sort == DiscoverySort.best
              ? b.compatibility.compareTo(a.compatibility)
              : (a.distanceKm ?? 1 << 30).compareTo(b.distanceKm ?? 1 << 30));
      }, ms: 650);

  Future<UserProfile> profile(String id) => _call(() {
        if (_blocked.contains(id)) throw const ServerFailure('not_found');
        final p = _all().firstWhere((p) => p.id == id, orElse: () => throw const ServerFailure('not_found'));
        // a man sees only women and a woman only men (same as the server)
        if (p.gender == myGender) throw const ServerFailure('not_found');
        return p;
      });

  // ── boosts (same rules as the server: domain/boosts.ts) ──
  DateTime? _boostNext;
  final List<(DateTime granted, DateTime expires)> _boostCredits = [];
  BoostWindow? _boostActive;
  BoostWindow? _boostLast;
  int _boostInterval() => plans[plan]?.boostIntervalHours ?? 48;
  static const _boostExpiryH = 72;
  static const _boostMinutes = 30;

  void _accrueBoosts(DateTime now) {
    final step = Duration(hours: _boostInterval());
    const life = Duration(hours: _boostExpiryH);
    var next = _boostNext ?? now;
    // plan upgraded: the next credit comes no later than one new interval from now
    if (next.isAfter(now.add(step))) next = now.add(step);
    while (!next.isAfter(now)) {
      if (next.add(life).isAfter(now) && !_boostCredits.any((c) => c.$1 == next)) _boostCredits.add((next, next.add(life)));
      next = next.add(step);
    }
    _boostNext = next;
    _boostCredits.removeWhere((c) => !c.$2.isAfter(now));
    _boostCredits.sort((a, b) => a.$2.compareTo(b.$2));
    if (_boostActive != null && !_boostActive!.endsAt.isAfter(now)) {
      _boostLast = BoostWindow(startsAt: _boostActive!.startsAt, endsAt: _boostActive!.endsAt, shown: 64, likes: 3);
      _boostActive = null;
    }
  }

  BoostStatus _boostStatus(DateTime now) {
    final share = plans[plan]?.dailyExposure ?? 50;
    final active = _boostActive == null
        ? null
        : BoostWindow(startsAt: _boostActive!.startsAt, endsAt: _boostActive!.endsAt, shown: (now.difference(_boostActive!.startsAt).inSeconds / 20).floor(), likes: now.difference(_boostActive!.startsAt).inMinutes ~/ 8);
    return BoostStatus(
      plan: plan,
      intervalHours: _boostInterval(),
      expiryHours: _boostExpiryH,
      durationMinutes: _boostMinutes,
      maxHeld: (_boostExpiryH / _boostInterval()).ceil(),
      credits: [for (final c in _boostCredits) c.$2],
      nextGrantAt: _boostNext,
      active: active,
      last: _boostLast,
      shown24h: 23 + (active?.shown ?? 0),
      dailyShare: share,
    );
  }

  Future<BoostStatus> boostStatus() => _call(() {
        final now = DateTime.now();
        _accrueBoosts(now);
        return _boostStatus(now);
      }, ms: 200);

  Future<BoostStatus> startBoost() => _call(() {
        final now = DateTime.now();
        _accrueBoosts(now);
        if (_boostActive != null) throw const ServerFailure('boost_active');
        if (_boostCredits.isEmpty) throw const QuotaExceededFailure('boosts');
        _boostCredits.removeAt(0); // the one that expires first
        _boostActive = BoostWindow(startsAt: now, endsAt: now.add(const Duration(minutes: _boostMinutes)));
        return _boostStatus(now);
      });

  /// Demo: members who opened my profile (deterministic sample, newest first).
  Future<ProfileViewers> profileViewers() => _call(() {
        final others = _all().where((p) => p.gender != myGender && !_blocked.contains(p.id)).toList();
        final now = DateTime.now();
        final visits = [for (var i = 0; i < others.length; i++) ProfileVisit(profile: others[i], at: now.subtract(Duration(hours: 3 + i * 7)))].take(30).toList();
        if (plan != PlanCode.premium) return ProfileViewers(count: visits.length, locked: true);
        return ProfileViewers(count: visits.length, locked: false, items: visits);
      }, ms: 250);

  /// Returns the created match, or null when the like is not mutual.
  int complimentsUsed = 0;
  int get monthlyCompliments => switch (plan) { PlanCode.free || PlanCode.proPlus || PlanCode.proPremium => 5, PlanCode.plus => 15, PlanCode.premium => 40 };

  Future<MatchItem?> like(String id, {String? compliment}) => _call(() {
        if (_liked.contains(id)) throw const AlreadyActedFailure();
        if (likesUsed >= plans[plan]!.dailyLikes) throw const QuotaExceededFailure('likes');
        if (compliment != null) {
          if (complimentsUsed >= monthlyCompliments) throw const QuotaExceededFailure('compliments');
          complimentsUsed++;
        }
        _liked.add(id);
        _history.insert(0, (id: id, liked: true, at: DateTime.now(), compliment: compliment));
        likesUsed++;
        if (_likesMe.contains(id)) {
          final m = MatchItem(id: 'm-$id', peer: _all().firstWhere((p) => p.id == id), createdAt: DateTime.now(), isNew: true);
          _matches[m.id] = m;
          return m;
        }
        return null;
      }, ms: 300);

  Future<void> pass(String id) => _call(() {
        if (_passed.contains(id)) throw const AlreadyActedFailure();
        _passed.add(id);
        _history.insert(0, (id: id, liked: false, at: DateTime.now(), compliment: null));
      }, ms: 250);

  /// My own likes and passes, newest first (demo memory).
  final _history = <({String id, bool liked, DateTime at, String? compliment})>[];

  Future<List<SwipeRecord>> recentSwipes() => _call(() {
        final all = _all();
        return [
          for (final h in _history.take(30))
            if (all.where((p) => p.id == h.id).firstOrNull case final p?)
              SwipeRecord(liked: h.liked, at: h.at, profile: p, matched: h.liked && _matches.containsKey('m-${h.id}'), compliment: h.compliment),
        ];
      }, ms: 250);

  Future<void> undo(String id) => _call(() {
        if (undosUsed >= plans[plan]!.dailyUndos) throw const QuotaExceededFailure('undos');
        if (_matches.containsKey('m-$id')) throw const ServerFailure('undo_after_match');
        undosUsed++;
        if (_liked.remove(id)) likesUsed--;
        _passed.remove(id);
        _history.removeWhere((h) => h.id == id);
      }, ms: 250);

  /// Free users get the count only — identities are never sent to them.
  Future<LikesInbox> likesReceived() => _call(() {
        final ps = _all().where((p) => _likesMe.contains(p.id) && !_blocked.contains(p.id) && !_liked.contains(p.id) && p.gender != myGender).toList();
        final now = DateTime.now();
        // Demo: the first one arrived with a compliment (always shown with the sender).
        final compliments = ps.take(1).map((p) => ReceivedLike(profile: p, at: now.subtract(const Duration(hours: 2)), compliment: lang == 'ar' ? 'أعجبتني نبذتك عن العائلة والطموح، تبدو صادقًا وواضحًا.' : 'I loved what you wrote about family and ambition — you seem genuine.')).toList();
        final rest = ps.skip(1).toList();
        return LikesInbox(
          count: ps.length + 8,
          compliments: compliments,
          items: plans[plan]!.seeWhoLikedYou ? [for (var i = 0; i < rest.length; i++) ReceivedLike(profile: rest[i], at: now.subtract(Duration(hours: 5 + i * 9)))] : const [],
          locked: !plans[plan]!.seeWhoLikedYou,
        );
      });

  // ───────────── matches & chat ─────────────
  Future<List<MatchItem>> matches() => _call(() {
        _seedMatches();
        return _matches.values
            .where((m) => !_blocked.contains(m.peer.id) && _conv[m.conversationId]?.section != ConversationSection.unmatched)
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      });

  Future<String> startConversation(String matchId) => _call(() {
        final m = _matches[matchId]!;
        if (m.conversationId != null) return m.conversationId!;
        if (messagesUsed >= plans[plan]!.dailyMessages) throw const QuotaExceededFailure('messages');
        messagesUsed++;
        final convId = 'c-${m.peer.id}';
        _matches[matchId] = MatchItem(id: m.id, peer: m.peer, createdAt: m.createdAt, conversationId: convId);
        _messages.putIfAbsent(convId, () => []);
        _conv.putIfAbsent(convId, _DemoConv.new);
        return convId;
      });

  // ───────────── conversations (same rules as olfa_conversation_list) ─────────────
  static const inboxDays = 15, inboxWarnAfter = 10, archiveDays = 30, archiveWarnBefore = 7, unmatchedDays = 30;

  int get visibleLimit => switch (plan) { PlanCode.free || PlanCode.proPlus || PlanCode.proPremium => 10, PlanCode.plus => 30, PlanCode.premium => -1 };

  Conversation _row(MatchItem m, _DemoConv st) {
    final msgs = _messages[m.conversationId] ?? const <ChatMessage>[];
    final now = DateTime.now();
    final (DateTime? exp, bool warn) = switch (st.section) {
      ConversationSection.inbox => (st.anchor.add(const Duration(days: inboxDays)), now.isAfter(st.anchor.add(const Duration(days: inboxWarnAfter)))),
      ConversationSection.archive => (
          st.anchor.add(const Duration(days: archiveDays)),
          now.isAfter(st.anchor.add(const Duration(days: archiveDays - archiveWarnBefore))),
        ),
      ConversationSection.unmatched => (st.unmatchedAt!.add(const Duration(days: unmatchedDays)), false),
      ConversationSection.consultation => (null, false),
    };
    return Conversation(
      id: m.conversationId!,
      peer: m.peer,
      section: st.section,
      lastMessage: msgs.isEmpty ? null : msgs.last.body,
      lastMessageKind: msgs.isEmpty ? MessageKind.text : msgs.last.kind,
      lastFromMe: msgs.isNotEmpty && msgs.last.fromMe,
      lastStatus: msgs.isNotEmpty && msgs.last.fromMe ? msgs.last.status : null,
      lastAt: msgs.isEmpty ? m.createdAt : msgs.last.sentAt,
      unread: msgs.where((x) => !x.fromMe && x.status != MessageStatus.read).length,
      expiresAt: exp,
      expiringSoon: warn,
      rematch: st.rematch,
      unmatchedByMe: st.section == ConversationSection.unmatched ? st.unmatchedByMe : null,
    );
  }

  ConversationIndex _index() {
    _seedMatches();
    final rows = <Conversation>[];
    for (final m in _matches.values) {
      final id = m.conversationId;
      if (id == null || _blocked.contains(m.peer.id)) continue;
      rows.add(_row(m, _conv.putIfAbsent(id, _DemoConv.new)));
    }
    _seedConsultations();
    // client side shows the counselor's name; the counselor desk shows the client's
    for (final k in [..._bookings, ..._desk].where((k) => k.conversationId != null)) {
      final msgs = _messages[k.conversationId] ?? const <ChatMessage>[];
      final exp = _consultExpiry(k, msgs);
      rows.add(Conversation(
        id: k.conversationId!,
        section: ConversationSection.consultation,
        counselor: CounselorChatInfo(consultationId: k.id, name: k.clientName ?? k.counselorName, status: k.status, scheduledAt: k.scheduledAt, counselorSide: k.clientName != null, service: k.service),
        consultState: _consultArchived.contains(k.conversationId) ? ConsultChatState.archived : (exp != null ? ConsultChatState.ended : ConsultChatState.active),
        expiresAt: exp,
        expiringSoon: exp != null && daysUntil(exp) <= 3,
        lastMessage: msgs.isEmpty ? null : msgs.last.body,
        lastMessageKind: msgs.isEmpty ? MessageKind.text : msgs.last.kind,
        lastFromMe: msgs.isNotEmpty && msgs.last.fromMe,
        lastStatus: msgs.isNotEmpty && msgs.last.fromMe ? msgs.last.status : null,
        lastAt: msgs.isEmpty ? k.createdAt : msgs.last.sentAt,
        unread: msgs.where((x) => !x.fromMe && x.status != MessageStatus.read).length,
      ));
    }
    rows.sort((a, b) => b.lastAt!.compareTo(a.lastAt!));
    final visible = <Conversation>[], locked = <LockedConversation>[];
    var pos = 0;
    for (final c in rows) {
      final counted = c.section == ConversationSection.inbox || c.section == ConversationSection.archive;
      if (counted && visibleLimit >= 0 && pos++ >= visibleLimit) {
        locked.add(LockedConversation(id: c.id, section: c.section));
      } else {
        visible.add(c);
      }
    }
    return ConversationIndex(visible: visible, locked: locked, visibleLimit: visibleLimit);
  }

  Future<ConversationIndex> conversationIndex() => _call(_index);

  // ───────────── in-chat compatibility (demo: the other person answers a few seconds after you) ─────────────

  final _compat = <String, List<_DemoCompat>>{}; // rounds, oldest first

  Gender get _peerGender => myGender == Gender.male ? Gender.female : Gender.male;

  CompatState _compatState(String id) {
    final rounds = _compat[id] ?? const <_DemoCompat>[];
    // demo: the next pack opens as soon as a round has its result (the server waits compat.roundGapDays)
    final nextPack = rounds.length + 1;
    final next = rounds.isEmpty || rounds.last.result == null
        ? null
        : demoCompatPackTitles.containsKey(nextPack)
            ? CompatNext(ready: true, availableAt: DateTime.now(), title: demoCompatPackTitles[nextPack]!)
            // the server's third pack is released later: shown as a date only
            : nextPack == 3
                ? CompatNext(ready: false, availableAt: DateTime(2026, 12, 23, 9), title: const {'ar': 'المستقبل معًا', 'en': 'The future together', 'fr': 'L’avenir ensemble'})
                : null;
    final history = [for (final r in rounds) if (r.result != null) r.result!];
    if (rounds.isEmpty) return const CompatState(status: CompatStatus.notStarted);
    final c = rounds.last;
    final mine = demoQuestionsFor(myGender, pack: c.pack);
    final all = <String, String>{}, allPeer = <String, String>{};
    for (final r in rounds.where((r) => r.result != null)) {
      all.addAll(r.mine);
      allPeer.addAll(r.peer);
    }
    return CompatState(
      status: c.result != null ? CompatStatus.result : CompatStatus.inProgress,
      round: rounds.length,
      packTitle: demoCompatPackTitles[c.pack] ?? const {},
      history: history,
      overall: history.length > 1 ? scoreDemoCompat(all, allPeer, round: 0) : null,
      trend: history.length > 1 ? history.last.score - history[history.length - 2].score : null,
      next: next,
      myAnswered: c.mine.length,
      myTotal: mine.length,
      peerStarted: c.peerStarted,
      peerCompleted: c.peer.isNotEmpty,
      result: c.result,
      questions: [
        for (final q in mine)
          CompatQuestionItem(
            id: q.id,
            domain: q.domain,
            core: q.core,
            prompt: q.prompt,
            answer: c.mine[q.id],
            options: [for (final o in q.options) CompatOptionItem(key: 'o${o.$1}', label: o.$2)],
          ),
      ],
    );
  }

  Future<CompatState> compat(String id) => _call(() => _compatState(id), ms: 250);

  Future<CompatReport> compatReport(String id, {int? round}) => _call(() {
        final rounds = (_compat[id] ?? const <_DemoCompat>[]).where((r) => r.result != null).toList();
        if (rounds.isEmpty) throw const ServerFailure('not_found');
        final r = round == null ? rounds.last : rounds.firstWhere((x) => x.result!.round == round, orElse: () => rounds.last);
        final cmp = demoCompare(r.mine, r.peer, round: r.result!.round);
        final i = rounds.indexOf(r);
        return CompatReport(
          result: r.result!,
          agreements: cmp.topics.where((t) => t.verdict == CompatVerdict.agree).toList(),
          differences: cmp.topics.where((t) => t.verdict == CompatVerdict.differ).toList(),
          discuss: cmp.topics.where((t) => t.verdict == CompatVerdict.discuss).toList(),
          trend: i > 0 ? r.result!.score - rounds[i - 1].result!.score : null,
        );
      }, ms: 250);

  Future<CompatState> startCompat(String id) => _call(() {
        if (_conv[id]?.section == ConversationSection.unmatched) throw const ServerFailure('conversation_closed');
        final rounds = _compat.putIfAbsent(id, () => []);
        final canStart = rounds.isEmpty || (rounds.last.result != null && demoCompatPackTitles.containsKey(rounds.length + 1));
        if (canStart) {
          final c = _DemoCompat(pack: rounds.length + 1);
          rounds.add(c);
          Timer(const Duration(seconds: 3), () {
            c.peerStarted = true;
            _events.add(ChatEvent.compatChanged(id));
          });
        }
        return _compatState(id);
      });

  Future<CompatState> answerCompat(String id, Map<String, String> answers) => _call(() {
        final rounds = _compat[id];
        final c = (rounds == null || rounds.isEmpty) ? (throw const ServerFailure('invalid_state')) : rounds.last;
        if (c.result != null) throw const ServerFailure('invalid_state');
        c.mine.addAll(answers);
        final total = demoQuestionsFor(myGender, pack: c.pack).length;
        if (c.mine.length >= total && c.peer.isEmpty && !c.finishing) {
          c.finishing = true;
          // the sample person finishes a little later, mostly agreeing
          Timer(const Duration(seconds: 4), () {
            final mineByTopic = {for (final q in demoCompatBank) if (c.mine[q.id] != null) q.topic: c.mine[q.id]!};
            var i = 0;
            for (final q in demoQuestionsFor(_peerGender, pack: c.pack)) {
              final keys = [for (final o in q.options) 'o${o.$1}'];
              final same = mineByTopic[q.topic];
              final shift = (id.hashCode + i++ + c.pack) % 3; // 0,1: agree · 2: one step apart
              final at = same == null ? 0 : keys.indexOf(same).clamp(0, keys.length - 1);
              c.peer[q.id] = keys[shift < 2 || keys.length < 2 ? at : (at + 1 < keys.length ? at + 1 : at - 1)];
            }
            c.result = scoreDemoCompat(c.mine, c.peer, round: rounds.length);
            final card = ChatMessage(
              id: 'compat-$id-${c.pack}', clientId: 'compat-$id-${c.pack}', conversationId: id, fromMe: false, body: '', sentAt: DateTime.now(),
              status: MessageStatus.read, kind: MessageKind.compat, compat: c.result,
            );
            _messages.putIfAbsent(id, () => []).add(card);
            _events
              ..add(ChatEvent.newMessage(card))
              ..add(ChatEvent.compatChanged(id));
          });
        }
        return _compatState(id);
      }, ms: 300);

  // ───────────── consultation chat retention (same rule as the server) ─────────────

  final _consultArchived = <String>{};
  static const consultRetentionDays = 30;

  /// Ended consultations: deleted 30 days after the end or the last message, whichever is later.
  DateTime? _consultExpiry(Consultation k, List<ChatMessage> msgs) {
    const ended = {ConsultationStatus.completed, ConsultationStatus.cancelled, ConsultationStatus.refunded, ConsultationStatus.declined, ConsultationStatus.expired};
    if (!ended.contains(k.status)) return null;
    final end = k.scheduledAt ?? k.createdAt;
    final last = msgs.isEmpty ? end : msgs.last.sentAt;
    return (last.isAfter(end) ? last : end).add(const Duration(days: consultRetentionDays));
  }

  DateTime? consultRetention(String conversationId) {
    final k = [..._bookings, ..._desk].where((x) => x.conversationId == conversationId).firstOrNull;
    return k == null ? null : _consultExpiry(k, _messages[conversationId] ?? const []);
  }

  Future<Conversation> conversation(String id) => _call(() {
        final ix = _index();
        if (ix.locked.any((c) => c.id == id)) throw const EntitlementRequiredFailure('visibleConversations');
        return ix.visible.firstWhere((c) => c.id == id, orElse: () => throw const ServerFailure('not_found'));
      }, ms: 150);

  _DemoConv _state(String id) => _conv[id] ?? (throw const ServerFailure('not_found'));

  Future<void> setFolder(String id, ConversationSection folder) => _call(() {
        if ([..._bookings, ..._desk].any((k) => k.conversationId == id)) {
          folder == ConversationSection.archive ? _consultArchived.add(id) : _consultArchived.remove(id);
          _events.add(ChatEvent.moved(id, ConversationSection.consultation));
          return;
        }
        final st = _state(id);
        if (st.section == ConversationSection.unmatched) throw const ServerFailure('conversation_closed');
        st
          ..section = folder
          ..anchor = DateTime.now();
        _events.add(ChatEvent.moved(id, folder));
      }, ms: 200);

  Future<void> unmatch(String id) => _call(() {
        final st = _state(id);
        if (st.section == ConversationSection.unmatched) throw const ServerFailure('invalid_state');
        st
          ..section = ConversationSection.unmatched
          ..unmatchedAt = DateTime.now()
          ..unmatchedByMe = true;
        _events.add(ChatEvent.moved(id, ConversationSection.unmatched));
      });

  /// One request per conversation, ever. In the demo the other person accepts after a moment.
  Future<void> requestRematch(String id) => _call(() {
        final st = _state(id);
        if (st.section != ConversationSection.unmatched) throw const ServerFailure('invalid_state');
        if (st.rematch != null) throw const ServerFailure('rematch_used');
        st.rematch = const RematchInfo(status: RematchStatus.pending, byMe: true);
        _events.add(ChatEvent.moved(id, ConversationSection.unmatched));
        Timer(const Duration(seconds: 4), () {
          if (st.rematch?.status != RematchStatus.pending) return;
          _acceptRematch(id, st, byMe: true);
        });
      });

  Future<void> respondRematch(String id, bool accept) => _call(() {
        final st = _state(id);
        if (st.rematch?.status != RematchStatus.pending || st.rematch!.byMe) throw const ServerFailure('invalid_state');
        if (accept) {
          _acceptRematch(id, st, byMe: false);
        } else {
          st.rematch = const RematchInfo(status: RematchStatus.declined, byMe: false);
          _events.add(ChatEvent.moved(id, ConversationSection.unmatched));
        }
      });

  void _acceptRematch(String id, _DemoConv st, {required bool byMe}) {
    st
      ..rematch = RematchInfo(status: RematchStatus.accepted, byMe: byMe)
      ..section = ConversationSection.inbox
      ..anchor = DateTime.now()
      ..unmatchedAt = null;
    _events.add(ChatEvent.moved(id, ConversationSection.inbox));
  }

  /// Cursor pagination: newest first page, [before] loads older.
  Future<({List<ChatMessage> items, bool hasMore})> messages(String convId, {DateTime? before, int limit = 20}) => _call(() {
        final all = _messages[convId] ?? const <ChatMessage>[];
        final older = before == null ? all : all.where((m) => m.sentAt.isBefore(before)).toList();
        final start = (older.length - limit).clamp(0, older.length);
        return (items: older.sublist(start), hasMore: start > 0);
      });

  /// Opening a thread (or a message arriving while it is open) reads it.
  Future<void> markRead(String convId) async {
    final list = _messages[convId];
    if (list == null) return;
    var changed = false;
    for (var i = 0; i < list.length; i++) {
      if (!list[i].fromMe && list[i].status != MessageStatus.read) {
        list[i] = list[i].copyWith(status: MessageStatus.read);
        changed = true;
      }
    }
    if (changed) _events.add(ChatEvent.readByMeEvent(convId));
  }

  Future<ChatMessage> send(String convId, String clientId, String body, {OutgoingMedia? media, String? replyToId}) => _call(() {
        final list = _messages.putIfAbsent(convId, () => []);
        if (_sentClientIds.contains(clientId)) {
          return list.firstWhere((m) => m.clientId == clientId); // idempotent retry
        }
        final peerId = convId.substring(2);
        if (_blocked.contains(peerId)) throw const ServerFailure('blocked');
        final k = _bookings.where((b) => b.conversationId == convId).firstOrNull;
        if (k != null && k.status != ConsultationStatus.confirmed && k.status != ConsultationStatus.completed) throw const ServerFailure('conversation_closed');
        final st = _conv[convId];
        if (st?.section == ConversationSection.unmatched) throw const ServerFailure('conversation_closed');
        if (_index().locked.any((c) => c.id == convId)) throw const EntitlementRequiredFailure('visibleConversations');
        if (media?.isVoice ?? false) {
          final q = _voiceLeft(convId);
          if (q.remaining == 0) throw const QuotaExceededFailure('voice');
        }
        st?.anchor = DateTime.now(); // a message keeps the chat (inbox and archive)
        _sentClientIds.add(clientId);
        final msg = ChatMessage(
          id: 'srv-$clientId',
          clientId: clientId,
          conversationId: convId,
          fromMe: true,
          body: body.trim(),
          sentAt: DateTime.now(),
          status: MessageStatus.sent,
          kind: media == null ? MessageKind.text : (media.isVoice ? MessageKind.voice : MessageKind.image),
          containsPhone: containsPhoneNumber(body),
          replyTo: replyToId == null
              ? null
              : list.where((m) => m.id == replyToId).map((q) => MessageQuote(id: q.id, fromMe: q.fromMe, kind: q.kind, body: q.body.length > 160 ? q.body.substring(0, 160) : q.body)).firstOrNull,
          attachments: media == null
              ? const []
              : media.isVoice
                  ? [ChatAttachment(kind: MessageKind.voice, localPath: media.voice!.path, durationMs: media.voice!.durationMs, waveform: media.voice!.waveform)]
                  : [for (final f in media.files) ChatAttachment(kind: MessageKind.image, localPath: f.path, width: f.width, height: f.height)],
        );
        list.add(msg);
        _events.add(ChatEvent.newMessage(msg)); // like the server's echo to my devices
        _scheduleReply(convId, msg);
        return msg;
      }, ms: 250);

  ({int limit, int? remaining}) _voiceLeft(String convId) {
    final limit = switch (plan) { PlanCode.free || PlanCode.proPlus || PlanCode.proPremium => 15, PlanCode.plus => 50, PlanCode.premium => -1 };
    if (limit < 0 || convId.startsWith('k-')) return (limit: -1, remaining: null);
    final used = (_messages[convId] ?? const <ChatMessage>[]).where((m) => m.fromMe && m.kind == MessageKind.voice).length;
    return (limit: limit, remaining: (limit - used).clamp(0, limit).toInt());
  }

  Future<({int limit, int? remaining})> voiceQuota(String convId) => _call(() => _voiceLeft(convId), ms: 100);

  /// Names and message text, like GET /conversations/search.
  Future<ChatSearchResult> searchChats(String q) => _call(() {
        final t = q.trim();
        if (t.length < 2) return ChatSearchResult.empty;
        final ix = _index();
        final ids = ix.visible.where((c) => foldedContains(c.title, t)).map((c) => c.id).toList();
        final allowed = ix.visible.map((c) => c.id).toSet();
        final msgs = [
          for (final e in _messages.entries)
            if (allowed.contains(e.key))
              for (final m in e.value)
                if (m.body.isNotEmpty && foldedContains(m.body, t)) m, // text and photo captions, Arabic-aware
        ]..sort((a, b) => b.sentAt.compareTo(a.sentAt));
        return ChatSearchResult(conversationIds: ids, messages: msgs.take(30).toList());
      }, ms: 120);

  void _scheduleReply(String convId, ChatMessage mine) {
    Timer(const Duration(milliseconds: 700), () {
      if (privacy.readReceipts) _events.add(ChatEvent.readReceipt(convId, mine.clientId)); // reciprocal
      _events.add(ChatEvent.typingChanged(convId, true));
    });
    Timer(const Duration(milliseconds: 2200), () {
      final reply = ChatMessage(
        id: 'srv-r${DateTime.now().microsecondsSinceEpoch}',
        clientId: 'r${DateTime.now().microsecondsSinceEpoch}',
        conversationId: convId,
        fromMe: false,
        body: lang == 'ar' ? 'جميل، يسعدني التعرف عليك أكثر' : 'Lovely, happy to get to know you more',
        sentAt: DateTime.now(),
        status: MessageStatus.delivered,
      );
      _messages[convId]?.add(reply);
      _events.add(ChatEvent.typingChanged(convId, false));
      _events.add(ChatEvent.newMessage(reply));
    });
  }

  // ───────────── consultations (demo data — sample counselors, clearly not real) ─────────────
  final _bookings = <Consultation>[];
  final _desk = <Consultation>[];
  Counselor? _myCounselor;
  int _bookingSeq = 0;

  CounselorOffering _o(String id, ConsultationService s, String lang, int d, int price) =>
      CounselorOffering(id: id, service: s, language: lang, durationMinutes: d, priceMinor: price, currency: 'AED');

  List<Counselor> _counselorsAll() {
    final ar = lang == 'ar';
    const s = ConsultationService.values;
    return [
      Counselor(
        id: 'k1',
        kind: CounselorKind.familyCounselor,
        name: ar ? 'د. هدى المنصوري (نموذج)' : 'Dr. Huda Al Mansoori (sample)',
        headline: ar ? 'مستشارة أسرية وزوجية' : 'Marriage & family counselor',
        bio: ar ? 'خبرة في الإرشاد قبل الزواج وتحسين الحوار بين الزوجين وحل الخلافات الأسرية بأسلوب عملي.' : 'Experienced in premarital guidance, couple communication and resolving family conflict with practical tools.',
        yearsExperience: 12,
        licenseAuthority: ar ? 'هيئة تنمية المجتمع' : 'Community Development Authority',
        licenseCountry: 'AE',
        languages: const ['ar', 'en'],
        services: [s[0], s[1], s[2]],
        offerings: [
          _o('o11', ConsultationService.premarital, 'ar', 45, 25000),
          _o('o12', ConsultationService.marital, 'ar', 60, 30000),
          _o('o13', ConsultationService.marital, 'en', 60, 30000),
          _o('o14', ConsultationService.family, 'ar', 90, 42000),
        ],
        ratingAvg: 4.9,
        ratingCount: 128,
        featured: true, // sample: on counselor Premium
      ),
      Counselor(
        id: 'k2',
        kind: CounselorKind.psychologist,
        name: ar ? 'د. عمر الخطيب (نموذج)' : 'Dr. Omar Al Khatib (sample)',
        headline: ar ? 'أخصائي نفسي إكلينيكي' : 'Clinical psychologist',
        bio: ar ? 'يساعد الأفراد والأزواج على التعامل مع القلق والضغوط والتعافي بعد الانفصال.' : 'Helps individuals and couples with anxiety, stress and recovery after separation.',
        yearsExperience: 9,
        licenseAuthority: ar ? 'هيئة الصحة بدبي' : 'Dubai Health Authority',
        licenseCountry: 'AE',
        languages: const ['ar', 'en', 'fr'],
        services: [s[4], s[5], s[1]],
        offerings: [
          _o('o21', ConsultationService.individual, 'ar', 45, 28000),
          _o('o22', ConsultationService.divorceRecovery, 'en', 60, 35000),
          _o('o23', ConsultationService.marital, 'fr', 60, 35000),
        ],
        ratingAvg: 4.8,
        ratingCount: 86,
      ),
      Counselor(
        id: 'k3',
        kind: CounselorKind.familyCounselor,
        name: ar ? 'أ. ريم السيد (نموذج)' : 'Reem Elsayed (sample)',
        headline: ar ? 'مستشارة تربوية وأسرية' : 'Parenting & family counselor',
        bio: ar ? 'تركّز على التربية الإيجابية والتوازن بين الحياة الزوجية والأبناء.' : 'Focused on positive parenting and balancing married life with children.',
        yearsExperience: 7,
        licenseAuthority: ar ? 'وزارة التضامن الاجتماعي' : 'Ministry of Social Solidarity',
        licenseCountry: 'EG',
        languages: const ['ar'],
        services: [s[3], s[2]],
        offerings: [_o('o31', ConsultationService.parenting, 'ar', 30, 15000), _o('o32', ConsultationService.family, 'ar', 60, 24000)],
        ratingAvg: 4.7,
        ratingCount: 41,
      ),
    ];
  }

  void _seedConsultations() {
    if (_bookingSeq > 0) return;
    _bookingSeq = 2;
    final c = _counselorsAll();
    final now = DateTime.now();
    Consultation mk(String id, Counselor k, CounselorOffering o, ConsultationStatus st, {String? conv, DateTime? at, int? rating}) => Consultation(
          id: id,
          counselorId: k.id,
          counselorName: k.name,
          service: o.service,
          language: o.language,
          durationMinutes: o.durationMinutes,
          priceMinor: o.priceMinor,
          currency: o.currency,
          status: st,
          createdAt: now.subtract(const Duration(days: 2)),
          scheduledAt: at,
          conversationId: conv,
          myRating: rating,
        );
    _bookings
      ..add(mk('b1', c[0], c[0].offerings[1], ConsultationStatus.confirmed, conv: 'k-b1', at: now.add(const Duration(days: 1, hours: 3))))
      ..add(mk('b2', c[1], c[1].offerings[0], ConsultationStatus.completed, conv: 'k-b2', at: now.subtract(const Duration(days: 3))));
    final ar = lang == 'ar';
    _messages['k-b1'] = [
      ChatMessage(
        id: 'kb1', clientId: 'kb1', conversationId: 'k-b1', fromMe: false, status: MessageStatus.delivered, sentAt: now.subtract(const Duration(hours: 5)),
        body: ar ? 'أهلًا بك، أنا د. هدى. يسعدني مساعدتك. هل تود أن تخبرني باختصار عن موضوع الجلسة؟' : "Welcome, I'm Dr. Huda. Happy to help — could you tell me briefly what you'd like to focus on?",
      ),
    ];
    _messages['k-b2'] = [
      ChatMessage(id: 'kb2', clientId: 'kb2', conversationId: 'k-b2', fromMe: false, status: MessageStatus.read, sentAt: now.subtract(const Duration(days: 3)), body: ar ? 'شكرًا لك على الجلسة، أتمنى لك التوفيق.' : 'Thank you for the session — wishing you all the best.'),
    ];
  }

  Future<List<Counselor>> counselors(CounselorKind? kind, ConsultationService? svc, String? language, int? duration, {String? name, CounselorSort sort = CounselorSort.recommended}) => _call(() {
        final n = name?.trim().toLowerCase() ?? '';
        final list = _counselorsAll()
            .where((c) => n.isEmpty || c.name.toLowerCase().contains(n))
            .where((c) => kind == null || c.kind == kind)
            .where((c) => c.offerings.any((o) => (svc == null || o.service == svc) && (language == null || o.language == language) && (duration == null || o.durationMinutes == duration)))
            .toList();
        int byRating(Counselor a, Counselor b) => b.ratingAvg.compareTo(a.ratingAvg) != 0 ? b.ratingAvg.compareTo(a.ratingAvg) : b.ratingCount.compareTo(a.ratingCount);
        list.sort(switch (sort) {
          CounselorSort.rating => byRating,
          CounselorSort.experience => (a, b) => b.yearsExperience.compareTo(a.yearsExperience) != 0 ? b.yearsExperience.compareTo(a.yearsExperience) : byRating(a, b),
          CounselorSort.recommended => (a, b) => (b.featured ? 1 : 0) - (a.featured ? 1 : 0) != 0 ? (b.featured ? 1 : 0) - (a.featured ? 1 : 0) : byRating(a, b),
        });
        return list;
      });

  Future<Counselor> counselor(String id) => _call(() {
        final c = _counselorsAll().firstWhere((x) => x.id == id, orElse: () => throw const ServerFailure('not_found'));
        final ar = lang == 'ar';
        return Counselor(
          id: c.id, kind: c.kind, name: c.name, headline: c.headline, bio: c.bio, yearsExperience: c.yearsExperience, licenseAuthority: c.licenseAuthority,
          licenseCountry: c.licenseCountry, languages: c.languages, services: c.services, offerings: c.offerings, ratingAvg: c.ratingAvg, ratingCount: c.ratingCount,
          featured: c.featured,
          reviews: [
            CounselorReview(rating: 5, by: ar ? 'مريم' : 'Mariam', comment: ar ? 'نصائح عملية غيّرت طريقة حوارنا.' : 'Practical advice that changed how we talk.', createdAt: DateTime.now().subtract(const Duration(days: 4))),
            CounselorReview(rating: 5, by: ar ? 'خالد' : 'Khaled', comment: ar ? 'مستمع رائع ومتفهم.' : 'A wonderful, understanding listener.', createdAt: DateTime.now().subtract(const Duration(days: 11))),
            CounselorReview(rating: 4, by: ar ? 'نور' : 'Nour', comment: ar ? 'جلسة مفيدة جدًا.' : 'A very helpful session.', createdAt: DateTime.now().subtract(const Duration(days: 20))),
          ],
        );
      });

  Future<BookingIntent> book(String offeringId, String? note) => _call(() {
        _seedConsultations();
        if (_bookings.any((b) => b.status == ConsultationStatus.completed && b.myRating == null)) throw const ServerFailure('review_required');
        final k = _counselorsAll().firstWhere((c) => c.offerings.any((o) => o.id == offeringId), orElse: () => throw const ServerFailure('not_found'));
        if (_bookings.any((b) => b.counselorId == k.id && (b.status == ConsultationStatus.awaitingPayment || b.status == ConsultationStatus.paid || b.status == ConsultationStatus.confirmed))) {
          throw const ServerFailure('conflict');
        }
        final o = k.offerings.firstWhere((x) => x.id == offeringId);
        final id = 'b${++_bookingSeq}';
        final exp = DateTime.now().add(const Duration(minutes: 30));
        _bookings.insert(0, Consultation(
          id: id, counselorId: k.id, counselorName: k.name, service: o.service, language: o.language, durationMinutes: o.durationMinutes,
          priceMinor: o.priceMinor, currency: o.currency, status: ConsultationStatus.awaitingPayment, createdAt: DateTime.now(), expiresAt: exp, note: note,
        ));
        return BookingIntent(consultationId: id, amountMinor: o.priceMinor, currency: o.currency, expiresAt: exp, provider: 'test');
      });

  void _setBooking(String id, Consultation Function(Consultation k) f) {
    final i = _bookings.indexWhere((b) => b.id == id);
    if (i < 0) throw const ServerFailure('not_found');
    _bookings[i] = f(_bookings[i]);
  }

  Consultation _with(Consultation k, {ConsultationStatus? status, String? conversationId, DateTime? scheduledAt, int? myRating}) => Consultation(
        id: k.id, counselorId: k.counselorId, counselorName: k.counselorName, clientName: k.clientName, service: k.service, language: k.language,
        durationMinutes: k.durationMinutes, priceMinor: k.priceMinor, currency: k.currency, status: status ?? k.status, createdAt: k.createdAt,
        note: k.note, scheduledAt: scheduledAt ?? k.scheduledAt, expiresAt: k.expiresAt, conversationId: conversationId ?? k.conversationId, myRating: myRating ?? k.myRating,
      );

  /// Demo payment: succeeds immediately; then the (sample) counselor confirms and writes first.
  Future<void> payBooking(String id) => _call(() {
        _setBooking(id, (k) {
          if (k.status != ConsultationStatus.awaitingPayment) throw const ServerFailure('invalid_state');
          return _with(k, status: ConsultationStatus.paid);
        });
        Timer(const Duration(seconds: 3), () {
          final k = _bookings.where((b) => b.id == id && b.status == ConsultationStatus.paid).firstOrNull;
          if (k == null) return;
          final conv = 'k-$id';
          _setBooking(id, (k) => _with(k, status: ConsultationStatus.confirmed, conversationId: conv, scheduledAt: DateTime.now().add(const Duration(days: 1))));
          _messages[conv] = [
            ChatMessage(id: 'k$id', clientId: 'k$id', conversationId: conv, fromMe: false, status: MessageStatus.delivered, sentAt: DateTime.now(),
                body: lang == 'ar' ? 'مرحبًا، تم تأكيد موعدك. أخبرني بما تود التركيز عليه في الجلسة.' : 'Hello, your session is confirmed. Tell me what you would like to focus on.'),
          ];
          _events.add(ChatEvent.moved(conv, ConversationSection.consultation));
        });
      }, ms: 1200);

  Future<BookingIntent> retryPayment(String id) => _call(() {
        final k = _bookings.firstWhere((b) => b.id == id, orElse: () => throw const ServerFailure('not_found'));
        if (k.status != ConsultationStatus.awaitingPayment) throw const ServerFailure('invalid_state');
        final exp = k.expiresAt ?? DateTime.now().add(const Duration(minutes: 30));
        if (exp.isBefore(DateTime.now())) throw const ServerFailure('invalid_state');
        return BookingIntent(consultationId: id, amountMinor: k.priceMinor, currency: k.currency, expiresAt: exp, provider: 'test');
      });

  Future<List<Consultation>> myConsultations() => _call(() {
        _seedConsultations();
        return List.unmodifiable(_bookings);
      });

  Future<void> cancelConsultation(String id) => _call(() => _setBooking(id, (k) {
        if (!k.canCancel) throw const ServerFailure('invalid_state');
        return _with(k, status: k.status == ConsultationStatus.paid ? ConsultationStatus.refunded : ConsultationStatus.cancelled);
      }));

  Future<void> reviewConsultation(String id, int rating) => _call(() => _setBooking(id, (k) {
        if (k.status != ConsultationStatus.completed) throw const ServerFailure('invalid_state');
        if (k.myRating != null) throw const ServerFailure('conflict');
        return _with(k, myRating: rating);
      }));

  // counselor side (demo: moderation approves after a few seconds)
  Future<Counselor?> myCounselor() => _call(() => _myCounselor, ms: 200);

  Future<Counselor> applyCounselor(CounselorKind kind, String name, String headline, String bio, int years, String authority, String country, List<String> langs, List<ConsultationService> svcs) => _call(() {
        final c = Counselor(id: 'me', kind: kind, name: name, headline: headline, bio: bio, yearsExperience: years, licenseAuthority: authority, licenseCountry: country, languages: langs, services: svcs, offerings: _myCounselor?.offerings ?? const [], status: CounselorStatus.pending);
        _myCounselor = c;
        Timer(const Duration(seconds: 5), () => _myCounselor = _counselorWith(status: CounselorStatus.approved));
        return c;
      }, ms: 900);

  Counselor _counselorWith({CounselorStatus? status, List<CounselorOffering>? offerings}) {
    final c = _myCounselor!;
    return Counselor(id: c.id, kind: c.kind, name: c.name, headline: c.headline, bio: c.bio, yearsExperience: c.yearsExperience, licenseAuthority: c.licenseAuthority, licenseCountry: c.licenseCountry, languages: c.languages, services: c.services, offerings: offerings ?? c.offerings, status: status ?? c.status);
  }

  Future<void> saveOffering(ConsultationService svc, String language, int duration, int price, String currency) => _call(() {
        final c = _myCounselor;
        if (c?.status != CounselorStatus.approved) throw const ServerFailure('invalid_state');
        final rest = c!.offerings.where((o) => !(o.service == svc && o.language == language && o.durationMinutes == duration));
        _myCounselor = _counselorWith(offerings: [...rest, CounselorOffering(id: 'mo${DateTime.now().microsecondsSinceEpoch}', service: svc, language: language, durationMinutes: duration, priceMinor: price, currency: currency)]);
      });

  Future<List<Consultation>> desk() => _call(() {
        if (_myCounselor?.status != CounselorStatus.approved) throw const ServerFailure('invalid_state');
        if (_desk.isEmpty) {
          final ar = lang == 'ar';
          Consultation d(String id, String client, ConsultationService s, int dur, int price) => Consultation(
              id: id, counselorId: 'me', counselorName: _myCounselor!.name, clientName: client, service: s, language: 'ar', durationMinutes: dur,
              priceMinor: price, currency: 'AED', status: ConsultationStatus.paid, createdAt: DateTime.now().subtract(const Duration(hours: 2)),
              note: ar ? 'نرغب في تحسين أسلوب الحوار بيننا.' : 'We would like to improve how we communicate.');
          _desk.addAll([d('dk1', ar ? 'عميل نموذجي ١' : 'Sample client 1', ConsultationService.marital, 60, 30000), d('dk2', ar ? 'عميل نموذجي ٢' : 'Sample client 2', ConsultationService.premarital, 45, 25000)]);
          // earlier sessions: their chats count down to deletion (30 days after the end or the last message)
          final now = DateTime.now();
          for (final (id, name, days, svc) in [
            ('dk3', ar ? 'عميلة نموذجية ٣' : 'Sample client 3', 26, ConsultationService.marital),
            ('dk4', ar ? 'عميل نموذجي ٤' : 'Sample client 4', 2, ConsultationService.family),
            ('dk5', ar ? 'عميلة نموذجية ٥' : 'Sample client 5', 12, ConsultationService.premarital),
          ]) {
            final at = now.subtract(Duration(days: days));
            _desk.add(_with(d(id, name, svc, 60, 30000), status: ConsultationStatus.completed, conversationId: 'k-$id', scheduledAt: at));
            _messages['k-$id'] = [
              ChatMessage(id: 'm$id', clientId: 'm$id', conversationId: 'k-$id', fromMe: false, status: MessageStatus.read, sentAt: at.add(const Duration(hours: 2)),
                  body: ar ? 'شكرًا على الجلسة، كانت مفيدة جدًا.' : 'Thank you for the session, it was very helpful.'),
            ];
          }
          _consultArchived.add('k-dk5');
        }
        return List.unmodifiable(_desk);
      });

  void _setDesk(String id, ConsultationStatus st, {String? conv, DateTime? at}) {
    final i = _desk.indexWhere((x) => x.id == id);
    if (i < 0) throw const ServerFailure('not_found');
    _desk[i] = _with(_desk[i], status: st, conversationId: conv, scheduledAt: at);
  }

  Future<String> confirmBooking(String id, DateTime at) => _call(() {
        final conv = 'k-$id';
        _setDesk(id, ConsultationStatus.confirmed, conv: conv, at: at);
        _messages.putIfAbsent(conv, () => []);
        return conv;
      });
  Future<void> declineBooking(String id) => _call(() => _setDesk(id, ConsultationStatus.refunded));
  Future<void> completeBooking(String id) => _call(() {
        _setDesk(id, ConsultationStatus.completed);
        _seedWallet();
        final k = _desk.firstWhere((x) => x.id == id);
        final fee = (k.priceMinor * commissionPercent + 50) ~/ 100;
        // held until the client confirms the session and rates it
        _escrow.add((id: id, net: k.priceMinor - fee, disputed: false));
      });


  // ───────────── account type (chosen at sign-up) ─────────────

  /// The demo starts as a marriage member; choosing a professional type in
  /// setup switches the app to the counselor workspace (desk, wallet).
  AccountType accountType = AccountType.member;
  Future<void> setAccountType(AccountType t) => _call(() => accountType = t, ms: 250);

  // ───────────── mandatory questionnaire ─────────────

  Future<List<PendingReview>> pendingReviews() => _call(() {
        _seedConsultations();
        return [
          for (final k in _bookings.where((b) => b.status == ConsultationStatus.completed && b.myRating == null))
            PendingReview(consultationId: k.id, counselorName: k.counselorName, service: k.service, durationMinutes: k.durationMinutes, completedAt: k.scheduledAt),
        ];
      }, ms: 200);

  /// "The session did not take place": no rating; the fee stays held for support.
  Future<void> reportNotHappened(String id, String reason) => _call(() {
        if (reason.trim().length < 3) throw const ValidationFailure('disputeReason');
        _setBooking(id, (k) {
          if (k.status != ConsultationStatus.completed) throw const ServerFailure('invalid_state');
          return _with(k, myRating: 0);
        });
      }, ms: 700);

  Future<void> submitReview(String id, ReviewAnswers a) => _call(() {
        if (!a.complete) throw const ValidationFailure('questionnaire');
        _setBooking(id, (k) {
          if (k.status != ConsultationStatus.completed) throw const ServerFailure('invalid_state');
          if (k.myRating != null) throw const ServerFailure('conflict');
          return _with(k, myRating: a.rating);
        });
      }, ms: 700);

  // ───────────── counselor wallet (demo ledger) ─────────────

  static const commissionPercent = 15, holdDays = 0;
  final _wallet = <WalletEntry>[];
  // escrow: net amounts paid by clients, not yet confirmed + rated (disputed = "did not happen")
  final _escrow = <({String id, int net, bool disputed})>[];
  final _payoutMethods = <PayoutMethod>[];
  final _withdrawals = <Withdrawal>[];
  IntegrityCase? integrityCase;

  void _seedWallet() {
    if (_wallet.isNotEmpty) return;
    final now = DateTime.now();
    WalletEntry earn(String id, int gross, int daysAgo, ConsultationService s, int dur) {
      final fee = (gross * commissionPercent + 50) ~/ 100;
      final at = now.subtract(Duration(days: daysAgo));
      return WalletEntry(id: id, kind: WalletEntryKind.earning, amountMinor: gross - fee, currency: 'AED', createdAt: at, availableAt: at.add(const Duration(days: holdDays)),
          pending: at.add(const Duration(days: holdDays)).isAfter(now), grossMinor: gross, feeMinor: fee, feePercent: commissionPercent, service: s, durationMinutes: dur);
    }
    _wallet.addAll([
      earn('w5', 30000, 2, ConsultationService.marital, 60),
      earn('w4', 25000, 5, ConsultationService.premarital, 45),
      earn('w3', 30000, 12, ConsultationService.marital, 60),
      earn('w2', 18000, 16, ConsultationService.family, 30),
      earn('w1', 30000, 24, ConsultationService.marital, 60),
    ]);
    _withdrawals.add(Withdrawal(id: 'wd1', amountMinor: 40000, currency: 'AED', status: WithdrawalStatus.paid, requestedAt: now.subtract(const Duration(days: 20)), processedAt: now.subtract(const Duration(days: 18)), reference: 'FT26110412', methodMask: 'AE07 •••• 3456', methodKind: PayoutKind.bankIban));
    _wallet.add(WalletEntry(id: 'w0', kind: WalletEntryKind.withdrawal, amountMinor: -40000, currency: 'AED', createdAt: now.subtract(const Duration(days: 20)), availableAt: now.subtract(const Duration(days: 20))));
    _escrow.addAll([(id: 'k-held-1', net: 25500, disputed: false), (id: 'k-held-2', net: 21250, disputed: false), (id: 'k-disp-1', net: 15300, disputed: true)]);
    _payoutMethods.add(const PayoutMethod(id: 'pm1', kind: PayoutKind.bankIban, holderName: 'Huda Al Mansoori', countryIso: 'AE', currency: 'AED', mask: 'AE07 •••• 3456', isDefault: true));
  }

  WalletSummary _walletSummary() {
    _seedWallet();
    final now = DateTime.now();
    var avail = 0, pending = 0, gross = 0, fee = 0, net = 0, withdrawn = 0, sessions = 0;
    for (final e in _wallet) {
      if (e.amountMinor < 0 || !e.availableAt.isAfter(now)) {
        avail += e.amountMinor;
      } else {
        pending += e.amountMinor;
      }
      if (e.kind == WalletEntryKind.earning) {
        gross += e.grossMinor ?? 0;
        fee += e.feeMinor ?? 0;
        net += e.amountMinor;
        sessions++;
      }
    }
    withdrawn = _withdrawals.where((w) => w.status == WithdrawalStatus.paid).fold(0, (a, w) => a + w.amountMinor);
    return WalletSummary(
      commissionPercent: commissionPercent,
      holdDays: holdDays,
      balances: [
        WalletBalance(
          currency: 'AED', availableMinor: avail, pendingMinor: pending, completedSessions: sessions, grossMinor: gross, platformFeeMinor: fee, netEarnedMinor: net, withdrawnMinor: withdrawn, minimumMinor: 5000,
          heldMinor: _escrow.where((e) => !e.disputed).fold(0, (a, e) => a + e.net),
          heldSessions: _escrow.where((e) => !e.disputed).length,
          disputedMinor: _escrow.where((e) => e.disputed).fold(0, (a, e) => a + e.net),
          disputedSessions: _escrow.where((e) => e.disputed).length,
        ),
      ],
      openWithdrawals: _withdrawals.where((w) => w.open).toList(),
      payoutsOnHold: integrityCase?.isOpen ?? false,
    );
  }

  Future<WalletSummary> wallet() => _call(_walletSummary, ms: 300);
  Future<List<WalletEntry>> walletEntries() => _call(() {
        _seedWallet();
        final now = DateTime.now();
        return [
          for (final e in _wallet..sort((a, b) => b.createdAt.compareTo(a.createdAt)))
            WalletEntry(id: e.id, kind: e.kind, amountMinor: e.amountMinor, currency: e.currency, createdAt: e.createdAt, availableAt: e.availableAt, pending: e.amountMinor > 0 && e.availableAt.isAfter(now), grossMinor: e.grossMinor, feeMinor: e.feeMinor, feePercent: e.feePercent, service: e.service, durationMinutes: e.durationMinutes, memo: e.memo),
        ];
      });
  Future<List<PayoutMethod>> payoutMethods() => _call(() {
        _seedWallet();
        return List.unmodifiable(_payoutMethods);
      });
  Future<PayoutMethod> addPayoutMethod(PayoutMethodDraft d) => _call(() {
        final id = (d.iban ?? d.accountNumber ?? d.email ?? '').replaceAll(' ', '').toUpperCase();
        final mask = d.email != null ? '${d.email!.substring(0, 2)}•••@${d.email!.split('@').last}' : '${id.substring(0, 4)} •••• ${id.substring(id.length - 4)}';
        if (_payoutMethods.any((m) => m.mask == mask)) throw const ServerFailure('conflict');
        final makeDefault = d.makeDefault || _payoutMethods.isEmpty;
        if (makeDefault) {
          for (var i = 0; i < _payoutMethods.length; i++) {
            final m = _payoutMethods[i];
            _payoutMethods[i] = PayoutMethod(id: m.id, kind: m.kind, holderName: m.holderName, countryIso: m.countryIso, currency: m.currency, mask: m.mask);
          }
        }
        final m = PayoutMethod(id: 'pm${DateTime.now().microsecondsSinceEpoch}', kind: d.kind, holderName: d.holderName, countryIso: d.countryIso, currency: d.currency, mask: mask, isDefault: makeDefault);
        _payoutMethods.insert(0, m);
        return m;
      }, ms: 700);
  Future<void> removePayoutMethod(String id) => _call(() {
        if (_withdrawals.any((w) => w.open && w.methodMask == _payoutMethods.firstWhere((m) => m.id == id).mask)) throw const ServerFailure('invalid_state');
        _payoutMethods.removeWhere((m) => m.id == id);
      });
  Future<Withdrawal> withdraw(String methodId, int amountMinor) => _call(() {
        final s = _walletSummary();
        final b = s.balances.first;
        if (amountMinor < b.minimumMinor) throw const ValidationFailure('amountMinor');
        if (amountMinor > b.availableMinor) throw const ServerFailure('insufficient_balance');
        if (_withdrawals.any((w) => w.open)) throw const ServerFailure('conflict');
        final m = _payoutMethods.firstWhere((x) => x.id == methodId);
        final w = Withdrawal(id: 'wd${_withdrawals.length + 1}', amountMinor: amountMinor, currency: 'AED', status: WithdrawalStatus.requested, requestedAt: DateTime.now(), methodMask: m.mask, methodKind: m.kind);
        _withdrawals.insert(0, w);
        _wallet.add(WalletEntry(id: 'e${w.id}', kind: WalletEntryKind.withdrawal, amountMinor: -amountMinor, currency: 'AED', createdAt: DateTime.now(), availableAt: DateTime.now()));
        return w;
      }, ms: 800);
  Future<List<Withdrawal>> withdrawals() => _call(() {
        _seedWallet();
        return List.unmodifiable(_withdrawals);
      });
  Future<void> cancelWithdrawal(String id) => _call(() {
        final i = _withdrawals.indexWhere((w) => w.id == id && w.status == WithdrawalStatus.requested);
        if (i < 0) throw const ServerFailure('invalid_state');
        final w = _withdrawals[i];
        _withdrawals[i] = Withdrawal(id: w.id, amountMinor: w.amountMinor, currency: w.currency, status: WithdrawalStatus.cancelled, requestedAt: w.requestedAt, processedAt: DateTime.now(), methodMask: w.methodMask, methodKind: w.methodKind);
        _wallet.add(WalletEntry(id: 'r${w.id}', kind: WalletEntryKind.withdrawalReturn, amountMinor: w.amountMinor, currency: 'AED', createdAt: DateTime.now(), availableAt: DateTime.now()));
      });

  Future<IntegrityCase?> myIntegrityCase() => _call(() => integrityCase, ms: 150);
  Future<IntegrityCase> respondIntegrity(String id, String text) => _call(() {
        final c = integrityCase!;
        return integrityCase = IntegrityCase(id: c.id, status: IntegrityCaseStatus.underReview, openedAt: c.openedAt, responseDueAt: c.responseDueAt, response: text);
      });

  // ───────────── store subscription (demo) ─────────────

  PlanCode? pendingDowngrade;
  bool autoRenew = true;
  bool billingIssue = false;
  Future<StoreSubscription?> storeSubscription() => _call(
        () => (accountType.isProfessional ? proPlan : plan) == PlanCode.free
            ? null
            : StoreSubscription(
                plan: accountType.isProfessional ? proPlan : plan,
                status: billingIssue ? StoreSubStatus.gracePeriod : (autoRenew ? StoreSubStatus.active : StoreSubStatus.cancelled),
                autoRenew: autoRenew,
                expiresAt: DateTime.now().add(const Duration(days: 23)),
                pendingPlan: pendingDowngrade,
                manageUrl: 'https://apps.apple.com/account/subscriptions',
              ),
        ms: 200,
      );

  /// Store rules: upgrades apply now; downgrades wait for the renewal date.
  Future<void> changePlan(PlanCode code) async {
    final current = code.isPro ? proPlan : plan;
    if (code.isPro) {
      if (current == PlanCode.free || code.index > current.index) {
        await purchase(code);
      } else {
        await _call(() => proPlan = code, ms: 700);
      }
      return;
    }
    if (plan == PlanCode.free || code.index > plan.index) {
      pendingDowngrade = null;
      await purchase(code);
      return;
    }
    await _call(() => pendingDowngrade = code == plan ? null : code, ms: 700);
  }

  Future<int> restore() => _call(() => plan == PlanCode.free ? 0 : 1, ms: 900);

  // ───────────── safety ─────────────
  Future<void> report(String userId, String reason, {bool block = false}) => _call(() {
        if (block) _blocked.add(userId);
      });

  Future<void> block(String userId) => _call(() => _blocked.add(userId));
  Future<int> blockedCount() => _call(() => _blocked.length);
  Future<List<BlockedUser>> blockedUsers() => _call(() {
        final all = _all();
        return [
          for (final id in _blocked)
            BlockedUser(userId: id, name: all.where((p) => p.id == id).firstOrNull?.name ?? id, blockedAt: DateTime.now().subtract(const Duration(days: 2))),
        ];
      });
  Future<void> unblock(String userId) => _call(() => _blocked.remove(userId));

  // ───────────── devices (demo: this phone + one tablet) ─────────────
  final _devices = <DeviceSession>[
    DeviceSession(id: 's-this', platform: 'ios', appVersion: '0.3.0', createdAt: DateTime.now().subtract(const Duration(days: 20)), lastUsedAt: DateTime.now(), current: true),
    DeviceSession(id: 's-tab', platform: 'android', appVersion: '0.3.0', createdAt: DateTime.now().subtract(const Duration(days: 40)), lastUsedAt: DateTime.now().subtract(const Duration(days: 3))),
  ];
  Future<List<DeviceSession>> devices() => _call(() => List.unmodifiable(_devices));
  Future<void> signOutDevice(String id) => _call(() => _devices.removeWhere((d) => d.id == id && !d.current));

  // ───────────── freeze ─────────────
  bool frozen = false;
  Future<void> freeze() => _call(() => frozen = true, ms: 600);
  Future<void> unfreeze() => _call(() => frozen = false, ms: 600);

  // ───────────── notifications ─────────────
  final _readNotifications = <String>{};
  final _removedNotifications = <String>{};

  Future<List<AppNotification>> notifications() => _call(() {
        final now = DateTime.now();
        final ar = lang == 'ar';
        AppNotification n(String id, NotificationKind k, String tAr, String tEn, String? bAr, String? bEn, Duration ago, {Map<String, String> data = const {}, bool read = false}) => AppNotification(
              id: id,
              kind: k,
              title: ar ? tAr : tEn,
              body: ar ? bAr : bEn,
              data: data,
              createdAt: now.subtract(ago),
              read: read || _notificationsRead || _readNotifications.contains(id),
            );
        return [
          n('n0', NotificationKind.compliment, 'رسالة إطراء من نور', 'A compliment from Nour', '«ابتسامتك جميلة وكلامك عن التطوع أعجبني»', '“Lovely smile — I liked what you wrote about volunteering”', const Duration(minutes: 1)),
          n('n1', NotificationKind.match, 'توافق جديد مع سارة', 'New match with Sara', 'أعجب كلٌّ منكما بالآخر — المحادثة مفتوحة الآن', 'You both liked each other — your chat is open', const Duration(minutes: 2), data: const {'conversationId': 'c-d1'}),
          n('n8', NotificationKind.picks, 'ترشيحات اليوم جاهزة', "Today's picks are ready", 'اخترنا لك أشخاصًا جددًا يناسبون تفضيلاتك', 'New people who fit what you are looking for', const Duration(minutes: 40)),
          n('n9', NotificationKind.suggestion, 'عضو جديد يناسبك', 'Someone new for you', 'انضم شخص يطابق تفضيلاتك — اطّلع على ملفه', 'A new member matches what you are looking for', const Duration(hours: 3), data: const {'userId': 'd3'}),
          n('n2', NotificationKind.like, 'لديك 3 إعجابات جديدة', 'You have 3 new likes', 'اطّلع على من أعجب بك', 'See who liked you', const Duration(hours: 1)),
          n('n6', NotificationKind.chatExpiring, 'محادثة ستُحذف قريبًا', 'A chat expires soon', 'أرسل رسالة لتبقى المحادثة', 'Send a message to keep it', const Duration(hours: 2)),
          n('n3', NotificationKind.verification, 'تم اعتماد ملفك وصورك', 'Your profile and photos were approved', 'ملفك ظاهر الآن لمن يناسبك', 'Your profile is now live', const Duration(hours: 3), read: true),
          // after a finished, unrated session: the review prompt lives here, not as a banner on a page
          if (_bookings.any((b) => b.status == ConsultationStatus.completed && b.myRating == null))
            n('n8', NotificationKind.consultation, 'كيف كانت جلستك؟', 'How was your session?', 'أجب عن أسئلة التقييم القصيرة — تقييمك يحمي المجتمع', 'Answer the short review — it keeps the community safe', const Duration(minutes: 30),
                data: {'_type': 'REVIEW_REQUIRED', 'consultationId': _bookings.firstWhere((b) => b.status == ConsultationStatus.completed && b.myRating == null).id}),
          n('n7', NotificationKind.consultation, 'تم تأكيد استشارتك', 'Consultation confirmed', 'يمكنك الآن التحدث مع الاستشاري', 'You can now chat with your counselor', const Duration(hours: 20), data: const {'conversationId': 'k-b1'}, read: true),
          n('n4', NotificationKind.message, 'رسالة جديدة من مريم', 'New message from Mariam', 'لديك رسالة جديدة', 'You have a new message', const Duration(days: 1), read: true),
          n('n5', NotificationKind.reminder, 'أكمل ملفك لزيادة فرص التوافق', 'Complete your profile to get better matches', 'أضف الطول والاهتمامات وصورة ثالثة', 'Add your height, interests and a third photo', const Duration(days: 4), read: true),
        ].where((x) => !_removedNotifications.contains(x.id)).toList();
      });

  Future<void> markAllNotificationsRead() => _call(() => _notificationsRead = true, ms: 150);
  Future<void> markNotificationRead(String id) => _call(() => _readNotifications.add(id), ms: 80);
  Future<void> removeNotification(String id) => _call(() => _removedNotifications.add(id), ms: 80);

  // ───────────── settings & support ─────────────
  Future<PrivacySettings> getPrivacy() => _call(() => privacy, ms: 200);
  Future<PrivacySettings> setPrivacy(PrivacySettings s) => _call(() {
        if (s.incognito && plan != PlanCode.premium) throw const EntitlementRequiredFailure('incognito');
        return privacy = s;
      }, ms: 200);

  Future<void> requestDeletion(String? reason) => _call(() => deletionScheduled = true, ms: 800);

  Future<List<FaqEntry>> faq() => _call(() {
        final l = lang == 'ar' || lang == 'fr' ? lang : 'en';
        // same entries as backend/prisma/seed.sql
        const rows = <(String, Map<String, String>, Map<String, String>)>[
          ('account', {"ar": "لماذا أحتاج إلى التحقق من رقم هاتفي؟", "en": "Why do I need to verify my phone number?", "fr": "Pourquoi dois-je vérifier mon numéro de téléphone ?"}, {"ar": "التحقق برمز يُرسل إلى هاتفك يضمن أن كل حساب يعود لشخص حقيقي ويحمي المجتمع من الحسابات الوهمية. لا نعرض رقمك لأي مستخدم.", "en": "A code sent to your phone makes sure every account belongs to a real person and keeps fake accounts out. Your number is never shown to other members.", "fr": "Un code envoyé sur votre téléphone garantit que chaque compte appartient à une personne réelle. Votre numéro n’est jamais montré aux autres membres."}),
          ('account', {"ar": "ما الفرق بين تجميد الحساب وحذفه؟", "en": "What is the difference between freezing and deleting my account?", "fr": "Quelle différence entre geler et supprimer mon compte ?"}, {"ar": "التجميد يخفي ملفك مؤقتاً ويمكنك إعادة تفعيله في أي وقت. الحذف يزيل حسابك وبياناتك نهائياً بعد مهلة الاسترجاع الموضحة في الإعدادات.", "en": "Freezing hides your profile for now and you can reactivate any time. Deleting removes your account and data for good after the recovery period shown in Settings.", "fr": "Le gel masque votre profil temporairement ; vous pouvez le réactiver à tout moment. La suppression efface définitivement votre compte après le délai indiqué dans les Réglages."}),
          ('account', {"ar": "لماذا يظهر لي أن حسابي مغلق؟", "en": "Why does it say my account is closed?", "fr": "Pourquoi mon compte apparaît-il comme fermé ?"}, {"ar": "تُغلق الحسابات التي تخالف سياسة المجتمع إما لمدة محددة (وتُفتح تلقائياً عند انتهائها) أو نهائياً. يظهر لك السبب والمدة على شاشة الحساب المغلق، ويمكنك التواصل مع الدعم.", "en": "Accounts that break the community policy are closed either for a set period (they reopen by themselves when it ends) or permanently. The closed-account screen shows the reason and the period, and you can contact support.", "fr": "Les comptes qui enfreignent la charte sont fermés pour une durée déterminée (réouverture automatique ensuite) ou définitivement. L’écran indique le motif et la durée ; vous pouvez contacter le support."}),
          ('verification', {"ar": "كيف تحمي ميتيديا صوري الشخصية؟", "en": "How does Meetedia protect my photos?", "fr": "Comment Meetedia protège-t-elle mes photos ?"}, {"ar": "تُراجع الصور قبل ظهورها، ويمنع التطبيق لقطات الشاشة وتسجيلها على أندرويد، ويخفي المحتوى عند التسجيل أو في قائمة التطبيقات على iOS. لا يمكن لأي تطبيق منع تصوير الشاشة بكاميرا أخرى، لذا شارك ما ترتاح له فقط.", "en": "Photos are reviewed before they appear. On Android the app blocks screenshots and screen recording; on iOS it hides content while the screen is recorded and in the app switcher. No app can stop someone photographing the screen with another camera, so share only what you are comfortable with.", "fr": "Les photos sont vérifiées avant publication. Sur Android, l’app bloque captures et enregistrements d’écran ; sur iOS, elle masque le contenu pendant un enregistrement et dans le sélecteur d’apps. Aucune app ne peut empêcher de photographier l’écran avec un autre appareil : ne partagez que ce qui vous convient."}),
          ('verification', {"ar": "لماذا يُطلب مني سيلفي عند التسجيل؟", "en": "Why do I need to take a selfie when I sign up?", "fr": "Pourquoi dois-je prendre un selfie à l’inscription ?"}, {"ar": "بعد رفع صورك نطلب سيلفي مباشرة مع إشارة يد عشوائية ليتأكد فريق التحقق أن الصور لك وأنك شخص حقيقي. السيلفي خاصة ولا تظهر في ملفك، وتُحذف بعد القرار. يمكنك طلب أن تراجعها موظفة.", "en": "After your photos we ask for a live selfie with a random hand gesture, so the verification team can confirm the photos are you and that you are a real person. The selfie is private, never shown on your profile, and deleted after the decision. You can ask that a woman from the team reviews it.", "fr": "Après vos photos, nous demandons un selfie en direct avec un geste aléatoire, afin que l’équipe confirme que les photos sont bien vous et que vous êtes une vraie personne. Le selfie est privé, n’apparaît jamais sur votre profil et est supprimé après la décision. Vous pouvez demander qu’une femme de l’équipe le vérifie."}),
          ('payment', {"ar": "متى يحصل المستشار على أجر الاستشارة؟", "en": "When does the counselor get paid for a consultation?", "fr": "Quand le conseiller est-il payé ?"}, {"ar": "يُحتجز المبلغ عند الدفع، ولا يُحوَّل إلى محفظة المستشار إلا بعد أن تؤكد أن الجلسة تمت وتقيّم المستشار. إن لم تتم الجلسة اختر «لم تتم» وسيراجع الدعم الحالة ويعيد المبلغ عند الاقتضاء.", "en": "The fee is held when you pay and only goes to the counselor’s wallet after you confirm the session took place and rate the counselor. If it did not happen, choose “It didn’t happen” and support will review it and refund you where appropriate.", "fr": "Le montant est retenu au paiement et n’est versé au conseiller qu’après votre confirmation que la séance a eu lieu et votre note. Si elle n’a pas eu lieu, choisissez « Elle n’a pas eu lieu » : le support examinera et remboursera si nécessaire."}),
          ('payment', {"ar": "كيف أستعيد اشتراكي على جهاز جديد؟", "en": "How do I restore my subscription on a new phone?", "fr": "Comment restaurer mon abonnement sur un nouveau téléphone ?"}, {"ar": "سجّل الدخول بنفس رقم الهاتف ثم افتح «الاشتراكات» واضغط «استعادة المشتريات». يُدار الاشتراك وإلغاؤه من متجر التطبيقات.", "en": "Sign in with the same phone number, open Subscriptions and tap “Restore purchases”. Billing and cancellation are managed by the app store.", "fr": "Connectez-vous avec le même numéro, ouvrez Abonnements et touchez « Restaurer les achats ». La facturation et la résiliation se gèrent dans le store."}),
          ('technical', {"ar": "لا تصلني الإشعارات، ماذا أفعل؟", "en": "I am not getting notifications — what can I do?", "fr": "Je ne reçois pas les notifications, que faire ?"}, {"ar": "تأكد من السماح بإشعارات ميتيديا في إعدادات الهاتف ومن تفعيلها في «الإشعارات» داخل التطبيق، ثم أعد فتح التطبيق.", "en": "Make sure Meetedia notifications are allowed in your phone settings and switched on under Notifications in the app, then reopen the app.", "fr": "Vérifiez que les notifications d’Meetedia sont autorisées dans les réglages du téléphone et activées dans l’app, puis rouvrez l’app."}),
          ('other', {"ar": "كيف أتواصل مع الدعم؟", "en": "How do I contact support?", "fr": "Comment contacter le support ?"}, {"ar": "من «المساعدة والدعم» اضغط «طلب جديد»، اكتب رسالتك وأرفق صورة أو ملف PDF إن لزم. تصلك ردود الفريق في نفس الصفحة وبإشعار.", "en": "In Help & Support tap “New request”, write your message and attach an image or a PDF if needed. Replies arrive on the same page and as a notification.", "fr": "Dans Aide et support, touchez « Nouvelle demande », écrivez votre message et joignez une image ou un PDF si besoin. Les réponses arrivent sur la même page et par notification."}),
        ];
        return [for (final (i, r) in rows.indexed) FaqEntry(id: 'f$i', category: r.$1, question: r.$2[l]!, answer: r.$3[l]!)];
      });

  Future<String> submitTicket(String category, String message) => _call(() {
        if (message.trim().length < 10) throw const ValidationFailure('message');
        return '#1042';
      }, ms: 700);

  // ───────────── demo data ─────────────
  void _seedMatches() {
    if (_matches.isNotEmpty) return;
    final peers = _all().where((p) => p.gender != myGender).take(5).toList();
    final now = DateTime.now();
    // Demo spread: 0 inbox · 1 inbox, quiet for 11 days (warning) · 2 archived 24 days ago (warning)
    // · 3 unmatched by the other person · 4 new match without a chat.
    final ages = [const Duration(hours: 1), const Duration(days: 11), const Duration(days: 24), const Duration(days: 3), const Duration(hours: 16)];
    for (var i = 0; i < peers.length; i++) {
      final p = peers[i];
      final convId = i < 4 ? 'c-${p.id}' : null;
      final t0 = now.subtract(ages[i]);
      _matches['m-${p.id}'] = MatchItem(id: 'm-${p.id}', peer: p, createdAt: t0.subtract(const Duration(hours: 2)), conversationId: convId, isNew: i == 4);
      if (convId != null) {
        _conv[convId] = _DemoConv()
          ..anchor = t0
          ..section = switch (i) { 2 => ConversationSection.archive, 3 => ConversationSection.unmatched, _ => ConversationSection.inbox }
          ..unmatchedAt = i == 3 ? t0 : null
          ..unmatchedByMe = false;
        _messages[convId] = List.generate(i == 0 ? 26 : 3, (k) {
          final mine = k.isOdd;
          final body = lang == 'ar'
              ? (mine ? 'سعدت بالحديث معك، ما الذي تبحث عنه في شريك الحياة؟' : 'السلام عليكم، سعيدة بالتوافق')
              : (mine ? 'Great talking to you — what matters most to you in a partner?' : 'Hello! Glad we matched');
          return ChatMessage(id: 's$i$k', clientId: 's$i$k', conversationId: convId, fromMe: mine, body: body, sentAt: t0.subtract(Duration(minutes: (i == 0 ? 26 : 3) * 3 - k * 3)), status: MessageStatus.read);
        });
      }
    }
  }

  UserProfile _me() => _p('me', myGender == Gender.male ? 'أحمد' : 'سارة', myGender == Gender.male ? 'Ahmed' : 'Sara', 32, myGender, 'AE', 'دبي', 'Dubai', MaritalStatus.neverMarried, Education.master, 'مهندس برمجيات', 'Software engineer', MarriageTimeline.within1Year, 'أحب الرياضة والسفر، وأبحث عن شريك حياة لبناء أسرة مستقرة.', 'Into sports and travel. Looking for a partner to build a stable family together.', ['fitness', 'travel', 'technology'], 0, true, true, completeness: 80);

  // ── daily picks (demo): the server prepares them once per local day ──
  final _picksSeen = <String>{};
  Future<DailyPicks> dailyPicks() => _call(() {
        final pool = _all().where((p) => p.gender != myGender && !_liked.contains(p.id) && !_passed.contains(p.id) && !_blocked.contains(p.id)).toList()
          ..sort((a, b) => b.compatibility.compareTo(a.compatibility));
        final now = DateTime.now();
        var next = DateTime(now.year, now.month, now.day, 9);
        if (!next.isAfter(now)) next = next.add(const Duration(days: 1));
        return DailyPicks(items: pool.take(7).toList(), refreshIn: next.difference(now), seen: {..._picksSeen});
      });
  void pickSeen(String id) => _picksSeen.add(id);

  List<UserProfile> _all() => [
        _p('d1', 'سارة', 'Sara', 27, Gender.female, 'AE', 'دبي', 'Dubai', MaritalStatus.neverMarried, Education.master, 'مهندسة معمارية', 'Architect', MarriageTimeline.within1Year, 'أحب التصميم والقراءة، وأبحث عن شريك حياة يقدّر الأسرة والطموح معًا.', 'I love design and reading. Looking for a partner who values both family and ambition.', ['reading', 'travel', 'cooking'], 92, true, true),
        _p('d2', 'مريم', 'Mariam', 29, Gender.female, 'SA', 'الرياض', 'Riyadh', MaritalStatus.neverMarried, Education.bachelor, 'طبيبة أسنان', 'Dentist', MarriageTimeline.within6Months, 'هادئة ومحبة للطبيعة. أقدّر الصدق والوضوح منذ البداية.', 'Calm and nature-loving. I value honesty and clarity from the start.', ['volunteering', 'fitness', 'nature'], 86, true, false),
        _p('d3', 'نور', 'Nour', 25, Gender.female, 'EG', 'القاهرة', 'Cairo', MaritalStatus.neverMarried, Education.bachelor, 'محللة بيانات', 'Data analyst', MarriageTimeline.within2Years, 'شغوفة بالتعلم واللغات. أبحث عن علاقة مبنية على الاحترام.', 'Passionate about learning and languages. Looking for a relationship built on respect.', ['technology', 'languages', 'arts'], 81, false, true),
        _p('d4', 'ليلى', 'Layla', 31, Gender.female, 'JO', 'عمّان', 'Amman', MaritalStatus.divorced, Education.master, 'معلمة', 'Teacher', MarriageTimeline.within1Year, 'أم لطفلة، أحب التعليم والطبخ، وأبحث عن شريك ناضج ومسؤول.', 'Mother of one, love teaching and cooking. Looking for a mature, responsible partner.', ['reading', 'cooking', 'volunteering'], 77, true, true),
        _p('d9', 'هند', 'Hind', 28, Gender.female, 'KW', 'الكويت', 'Kuwait City', MaritalStatus.neverMarried, Education.bachelor, 'صيدلانية', 'Pharmacist', MarriageTimeline.within1Year, 'اجتماعية ومحبة للعائلة، أبحث عن شريك يشاركني القيم.', 'Sociable and family-oriented. Looking for someone who shares my values.', ['family', 'travel', 'photography'], 74, true, false),
        _p('d5', 'أحمد', 'Ahmed', 32, Gender.male, 'AE', 'أبوظبي', 'Abu Dhabi', MaritalStatus.neverMarried, Education.master, 'مهندس برمجيات', 'Software engineer', MarriageTimeline.within1Year, 'أحب الرياضة والسفر، وأبحث عن شريكة حياة لبناء أسرة مستقرة.', 'Into sports and travel. Looking for a partner to build a stable family together.', ['technology', 'fitness', 'travel'], 90, true, true),
        _p('d6', 'يوسف', 'Youssef', 30, Gender.male, 'SA', 'جدة', 'Jeddah', MaritalStatus.neverMarried, Education.bachelor, 'محاسب', 'Accountant', MarriageTimeline.within6Months, 'هادئ ومنظم، أقدّر الحوار والتفاهم.', 'Calm and organised. I value dialogue and understanding.', ['reading', 'nature', 'cooking'], 84, true, false),
        _p('d7', 'عمر', 'Omar', 34, Gender.male, 'QA', 'الدوحة', 'Doha', MaritalStatus.divorced, Education.doctorate, 'طبيب', 'Doctor', MarriageTimeline.within1Year, 'طبيب يحب العمل التطوعي. أبحث عن شريكة متفهمة.', 'A doctor who loves volunteering. Looking for an understanding partner.', ['volunteering', 'languages', 'fitness'], 79, false, true),
        _p('d8', 'خالد', 'Khalid', 28, Gender.male, 'KW', 'الكويت', 'Kuwait City', MaritalStatus.neverMarried, Education.bachelor, 'رائد أعمال', 'Entrepreneur', MarriageTimeline.within2Years, 'أدير مشروعي الخاص، وأبحث عن علاقة جادة مبنية على الثقة.', 'I run my own business and want a serious relationship built on trust.', ['technology', 'travel', 'arts'], 75, true, true),
      ];

  UserProfile _p(String id, String nAr, String nEn, int age, Gender g, String iso, String cAr, String cEn, MaritalStatus m, Education e, String jAr, String jEn, MarriageTimeline t, String bAr, String bEn, List<String> ints, int cmp, bool reviewed, bool live, {int completeness = 85}) {
    final ar = lang == 'ar';
    return UserProfile(
      id: id,
      name: ar ? nAr : nEn,
      age: age,
      gender: g,
      countryIso: iso,
      city: ar ? cAr : cEn,
      maritalStatus: m,
      education: e,
      // stored as a reference key, like the server (labels come from reference_data)
      occupation: occupationByKey(jEn.toLowerCase().replaceAll(' ', '_'))?.key ?? (ar ? jAr : jEn),
      nationality: countryOrNull(iso)?.nationality,
      // demo sample values (shared with consent in the demo story)
      religion: id == 'd4' ? 'christianity' : 'islam',
      sect: id == 'd4' ? 'greek_orthodox' : 'sunni',
      ethnicity: id == 'd8' ? 'persian' : 'arab',
      // demo distances from Dubai, rounded like the server (≥1 km)
      distanceKm: const {'AE': 12, 'SA': 870, 'EG': 2420, 'JO': 2050, 'KW': 850, 'QA': 380, 'OM': 340, 'BH': 480}[iso] ?? (id.hashCode % 40 + 3),
      // demo sample values (deterministic per profile)
      heightCm: (g == Gender.female ? 155 : 168) + (id.codeUnits.fold<int>(0, (x, c) => x + c) % 18),
      weightKg: (g == Gender.female ? 52 : 68) + (id.codeUnits.fold<int>(0, (x, c) => x * 7 + c) % 20),
      timeline: t,
      bio: ar ? bAr : bEn,
      interests: ints,
      // No remote URLs in demo mode: the image widget renders its placeholder.
      photos: [for (var k = 0; k < 3; k++) ProfilePhoto(id: '$id-p$k')],
      photosReviewed: reviewed,
      livenessVerified: live,
      // demo: some members also passed the ID check, so both mark colours show
      identityVerified: const {'d1', 'd2', 'd4', 'd5', 'd8'}.contains(id),
      compatibility: cmp,
      completeness: completeness,
      // reciprocal, like the server: hiding your own status hides everyone's from you
      online: privacy.showOnline && (id == 'd1' || id == 'd5'),
      // demo sample: how recently each person was active (hidden when you hide yours)
      // demo sample structure: region of the city, languages, practice, family & lifestyle
      regionCode: const {'d1': 'AE-DU', 'd2': 'SA-01', 'd3': 'EG-C', 'd4': 'JO-AM', 'd9': 'KW-KU', 'd5': 'AE-AZ', 'd6': 'SA-02', 'd7': 'QA-DA', 'd8': 'KW-KU', 'me': 'AE-DU'}[id],
      languages: const {'d1': ['ar', 'en'], 'd2': ['ar', 'en'], 'd3': ['ar', 'en', 'fr'], 'd4': ['ar', 'en'], 'd9': ['ar'], 'd5': ['ar', 'en'], 'd6': ['ar'], 'd7': ['ar', 'en', 'fr'], 'd8': ['ar', 'fa', 'en']}[id] ?? const ['ar'],
      religiosity: const {'d1': Religiosity.practicing, 'd2': Religiosity.veryPracticing, 'd3': Religiosity.moderate, 'd4': Religiosity.practicing, 'd5': Religiosity.practicing, 'd6': Religiosity.veryPracticing, 'd7': Religiosity.moderate}[id],
      hasChildren: id == 'd4' || id == 'd7',
      wantsChildren: id == 'd8' ? null : true,
      smoking: id == 'd8' ? null : false,
      willingToRelocate: const {'d1': true, 'd3': true, 'd5': true, 'd7': false}[id],
      activity: !privacy.showOnline ? null : const {'d1': ActivityBucket.today, 'd2': ActivityBucket.yesterday, 'd3': ActivityBucket.week, 'd4': ActivityBucket.today, 'd5': ActivityBucket.today, 'd6': ActivityBucket.month, 'd7': ActivityBucket.week, 'd8': ActivityBucket.year}[id],
    );
  }
}

final demoBackendProvider = Provider<DemoBackend>((ref) {
  final b = DemoBackend();
  ref.listen(localeProvider, (_, next) => b.lang = next.languageCode, fireImmediately: true);
  return b;
});

/// Per-conversation lifecycle state kept by the demo server.
class _DemoCompat {
  _DemoCompat({this.pack = 1});
  final int pack;
  final mine = <String, String>{};
  final peer = <String, String>{};
  bool peerStarted = false;
  bool finishing = false;
  CompatResult? result;
}

class _DemoConv {
  ConversationSection section = ConversationSection.inbox;
  DateTime anchor = DateTime.now();
  DateTime? unmatchedAt;
  bool unmatchedByMe = false;
  RematchInfo? rematch;
}

/// Religion filter (same rule as the server): a sect list narrows only its own
/// religion; "prefer not to say" is left out whenever a religion is chosen.
bool religionAccepted(Set<String> religions, Set<String> sects, String? religion, String? sect) {
  if (religions.isEmpty && sects.isEmpty) return true;
  if (religion == null || religion == 'undisclosed') return false;
  final sectRels = {for (final s in sects) s.split('.').first};
  final relOk = religions.isEmpty ? sectRels.contains(religion) : religions.contains(religion);
  if (!relOk) return false;
  if (!sectRels.contains(religion)) return true;
  return sect != null && sects.contains('$religion.$sect');
}

