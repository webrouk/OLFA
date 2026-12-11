import 'dart:async';
import 'dart:math' show Random;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/failure.dart';
import '../../core/localization/locale_provider.dart';
import '../utils/gender_mix.dart';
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
  /// Whom this demo member wants to meet (v0.61); the sign-up step and Partner preferences set it.
  InterestedIn interestedIn = InterestedIn.women;
  bool online = true;

  // ── entitlements (server-managed, editable from the admin dashboard) ──
  PlanCode plan = PlanCode.free;
  int likesUsed = 3;
  int messagesUsed = 0;
  int undosUsed = 0;

  final Map<PlanCode, PlanInfo> plans = const {
    // the plan ladder (backend/src/domain/plan-tiers.ts)
    PlanCode.free: PlanInfo(code: PlanCode.free, dailyLikes: 25, dailyMessages: 3, dailyUndos: 1, advancedFilters: false, seeWhoLikedYou: false, priorityVisibility: false, boostIntervalHours: 48, dailyExposure: 60, monthlyCompliments: 5, visibleConversations: 10, voiceNotesPerConversation: 15, showAds: true),
    // demo prices: the recommended UAE storefront prices (docs/PRICING.md); a real build shows the store's
    PlanCode.premium: PlanInfo(code: PlanCode.premium, dailyLikes: 300, dailyMessages: 50, dailyUndos: 30, advancedFilters: true, seeWhoLikedYou: true, priorityVisibility: true, seeProfileViewers: true, boostIntervalHours: 24, dailyExposure: 150, monthlyCompliments: 30, visibleConversations: -1, voiceNotesPerConversation: -1, searchOutsideCountry: true, incognito: true, storeProductId: 'olfa.premium.monthly', referencePriceMinor: 5499, currency: 'AED', highlight: true, offers: [
      PremiumOffer(durationDays: 30, productId: 'olfa.premium.monthly', price: 'AED 54.99', rawPrice: 54.99, currencyCode: 'AED'),
      PremiumOffer(durationDays: 90, productId: 'olfa.premium.quarterly', price: 'AED 129.99', rawPrice: 129.99, currencyCode: 'AED'),
      PremiumOffer(durationDays: 365, productId: 'olfa.premium.yearly', price: 'AED 329.99', rawPrice: 329.99, currencyCode: 'AED'),
    ]),
  };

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
    final welcome = plan == PlanCode.free;
    return Entitlements(
      plan: plan,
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
  Future<List<PlanInfo>> listPlans() => _call(() => plans.values.toList());

  Future<void> purchase(PlanCode code) => _call(() {
        // Real flow: StoreKit / Play Billing → server receipt validation.
        plan = code;
        _payments.insert(
          0,
          PaymentRecord(
            id: 'TX-${8800 + _payments.length}',
            plan: code,
            store: 'App Store',
            date: DateTime.now(),
            status: PaymentStatus.succeeded,
            amountMinor: code == PlanCode.premium ? 7999 : 3999,
            currency: 'AED',
            reference: 'DEMO${8800 + _payments.length}',
          ),
        );
      }, ms: 900);

  Future<List<PaymentRecord>> payments() => _call(() => [..._payments]..sort((a, b) => b.date.compareTo(a.date)));

  // ───────────── discovery ─────────────
  Future<List<UserProfile>> discover(DiscoverFilters f) => _call(() {
        if (f.usesPaidFilters && !plans[plan]!.advancedFilters) {
          throw const EntitlementRequiredFailure('advancedFilters');
        }
        // Same rule as the server: outside the current country needs Premium.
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
        // every gender can meet (v0.61); "interested in" sets the mix, like the server
        final ranked = _all()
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
        return mixByGender(ranked, (p) => p.gender, interestedIn, random: Random(7));
      }, ms: 650);

  Future<UserProfile> profile(String id) => _call(() {
        if (_blocked.contains(id)) throw const ServerFailure('not_found');
        final p = _everyone().firstWhere((p) => p.id == id, orElse: () => throw const ServerFailure('not_found'));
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
  int get monthlyCompliments => switch (plan) { PlanCode.free => 5, PlanCode.premium => 30 };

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
          final m = MatchItem(id: 'm-$id', peer: _everyone().firstWhere((p) => p.id == id), createdAt: DateTime.now(), isNew: true);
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
        final all = _everyone();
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

  int get visibleLimit => switch (plan) { PlanCode.free => 10, PlanCode.premium => -1 };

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

  Future<Conversation> conversation(String id) => _call(() {
        final ix = _index();
        if (ix.locked.any((c) => c.id == id)) throw const EntitlementRequiredFailure('visibleConversations');
        return ix.visible.firstWhere((c) => c.id == id, orElse: () => throw const ServerFailure('not_found'));
      }, ms: 150);

  _DemoConv _state(String id) => _conv[id] ?? (throw const ServerFailure('not_found'));

  Future<void> setFolder(String id, ConversationSection folder) => _call(() {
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

  /// Demo: disappearing-message timers per chat, and the notice both people see.
  final _disappear = <String, int>{};
  int disappearOf(String convId) => _disappear[convId] ?? 0;
  Future<void> setDisappearing(String convId, int seconds) => _call(() {
        _disappear[convId] = seconds;
        final m = ChatMessage(
          id: 'srv-sys-${DateTime.now().microsecondsSinceEpoch}',
          clientId: 'sys-${DateTime.now().microsecondsSinceEpoch}',
          conversationId: convId,
          fromMe: true,
          body: 'disappear:$seconds',
          sentAt: DateTime.now(),
          status: MessageStatus.sent,
          kind: MessageKind.system,
        );
        _messages.putIfAbsent(convId, () => []).add(m);
        _events.add(ChatEvent.newMessage(m));
      }, ms: 200);

  Future<ChatMessage> send(String convId, String clientId, String body, {OutgoingMedia? media, String? replyToId}) => _call(() {
        final list = _messages.putIfAbsent(convId, () => []);
        if (_sentClientIds.contains(clientId)) {
          return list.firstWhere((m) => m.clientId == clientId); // idempotent retry
        }
        final peerId = convId.substring(2);
        if (_blocked.contains(peerId)) throw const ServerFailure('blocked');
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
          kind: media == null ? MessageKind.text : (media.isVoice ? MessageKind.voice : (media.isDocuments ? MessageKind.file : MessageKind.image)),
          expiresAt: (_disappear[convId] ?? 0) > 0 ? DateTime.now().add(Duration(seconds: _disappear[convId]!)) : null,
          containsPhone: containsPhoneNumber(body),
          replyTo: replyToId == null
              ? null
              : list.where((m) => m.id == replyToId).map((q) => MessageQuote(id: q.id, fromMe: q.fromMe, kind: q.kind, body: q.body.length > 160 ? q.body.substring(0, 160) : q.body)).firstOrNull,
          attachments: media == null
              ? const []
              : media.isVoice
                  ? [ChatAttachment(kind: MessageKind.voice, localPath: media.voice!.path, durationMs: media.voice!.durationMs, waveform: media.voice!.waveform)]
                  : media.isDocuments
                      ? [for (final d in media.documents) ChatAttachment(kind: MessageKind.file, localPath: d.path, fileName: d.name, bytes: d.bytes.length)]
                      : [for (final f in media.files) ChatAttachment(kind: MessageKind.image, localPath: f.path, width: f.width, height: f.height)],
        );
        list.add(msg);
        _events.add(ChatEvent.newMessage(msg)); // like the server's echo to my devices
        _scheduleReply(convId, msg);
        return msg;
      }, ms: 250);

  ({int limit, int? remaining}) _voiceLeft(String convId) {
    final limit = switch (plan) { PlanCode.free => 15, PlanCode.premium => -1 };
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

  // ───────────── store subscription (demo) ─────────────

  PlanCode? pendingDowngrade;
  bool autoRenew = true;
  bool billingIssue = false;
  Future<StoreSubscription?> storeSubscription() => _call(
        () => plan == PlanCode.free
            ? null
            : StoreSubscription(
                plan: plan,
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
        final all = _everyone();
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
        final l = lang == 'ar' || lang == 'fr' || lang == 'es' ? lang : 'en';
        // same entries as backend/prisma/seed.sql
        const rows = <(String, Map<String, String>, Map<String, String>)>[
          ('account', {"ar": "لماذا أحتاج إلى التحقق من رقم هاتفي؟", "en": "Why do I need to verify my phone number?", "fr": "Pourquoi dois-je vérifier mon numéro de téléphone ?"}, {"ar": "التحقق برمز يُرسل إلى هاتفك يضمن أن كل حساب يعود لشخص حقيقي ويحمي المجتمع من الحسابات الوهمية. لا نعرض رقمك لأي مستخدم.", "en": "A code sent to your phone makes sure every account belongs to a real person and keeps fake accounts out. Your number is never shown to other members.", "fr": "Un code envoyé sur votre téléphone garantit que chaque compte appartient à une personne réelle. Votre numéro n’est jamais montré aux autres membres."}),
          ('account', {"ar": "ما الفرق بين تجميد الحساب وحذفه؟", "en": "What is the difference between freezing and deleting my account?", "fr": "Quelle différence entre geler et supprimer mon compte ?"}, {"ar": "التجميد يخفي ملفك مؤقتاً ويمكنك إعادة تفعيله في أي وقت. الحذف يزيل حسابك وبياناتك نهائياً بعد مهلة الاسترجاع الموضحة في الإعدادات.", "en": "Freezing hides your profile for now and you can reactivate any time. Deleting removes your account and data for good after the recovery period shown in Settings.", "fr": "Le gel masque votre profil temporairement ; vous pouvez le réactiver à tout moment. La suppression efface définitivement votre compte après le délai indiqué dans les Réglages."}),
          ('account', {"ar": "لماذا يظهر لي أن حسابي مغلق؟", "en": "Why does it say my account is closed?", "fr": "Pourquoi mon compte apparaît-il comme fermé ?"}, {"ar": "تُغلق الحسابات التي تخالف سياسة المجتمع إما لمدة محددة (وتُفتح تلقائياً عند انتهائها) أو نهائياً. يظهر لك السبب والمدة على شاشة الحساب المغلق، ويمكنك التواصل مع الدعم.", "en": "Accounts that break the community policy are closed either for a set period (they reopen by themselves when it ends) or permanently. The closed-account screen shows the reason and the period, and you can contact support.", "fr": "Les comptes qui enfreignent la charte sont fermés pour une durée déterminée (réouverture automatique ensuite) ou définitivement. L’écran indique le motif et la durée ; vous pouvez contacter le support."}),
          ('verification', {"ar": "كيف تحمي ميتيديا صوري الشخصية؟", "en": "How does Meetedia protect my photos?", "fr": "Comment Meetedia protège-t-elle mes photos ?"}, {"ar": "تُراجع الصور قبل ظهورها، ويمنع التطبيق لقطات الشاشة وتسجيلها على أندرويد، ويخفي المحتوى عند التسجيل أو في قائمة التطبيقات على iOS. لا يمكن لأي تطبيق منع تصوير الشاشة بكاميرا أخرى، لذا شارك ما ترتاح له فقط.", "en": "Photos are reviewed before they appear. On Android the app blocks screenshots and screen recording; on iOS it hides content while the screen is recorded and in the app switcher. No app can stop someone photographing the screen with another camera, so share only what you are comfortable with.", "fr": "Les photos sont vérifiées avant publication. Sur Android, l’app bloque captures et enregistrements d’écran ; sur iOS, elle masque le contenu pendant un enregistrement et dans le sélecteur d’apps. Aucune app ne peut empêcher de photographier l’écran avec un autre appareil : ne partagez que ce qui vous convient."}),
          ('verification', {"ar": "لماذا يُطلب مني سيلفي عند التسجيل؟", "en": "Why do I need to take a selfie when I sign up?", "fr": "Pourquoi dois-je prendre un selfie à l’inscription ?"}, {"ar": "بعد رفع صورك نطلب سيلفي مباشرة مع إشارة يد عشوائية ليتأكد فريق التحقق أن الصور لك وأنك شخص حقيقي. السيلفي خاصة ولا تظهر في ملفك، وتُحذف بعد القرار. يمكنك طلب أن تراجعها موظفة.", "en": "After your photos we ask for a live selfie with a random hand gesture, so the verification team can confirm the photos are you and that you are a real person. The selfie is private, never shown on your profile, and deleted after the decision. You can ask that a woman from the team reviews it.", "fr": "Après vos photos, nous demandons un selfie en direct avec un geste aléatoire, afin que l’équipe confirme que les photos sont bien vous et que vous êtes une vraie personne. Le selfie est privé, n’apparaît jamais sur votre profil et est supprimé après la décision. Vous pouvez demander qu’une femme de l’équipe le vérifie."}),
          ('account', {"ar": "من يرى مكاني على الخريطة؟", "en": "Who can see where I am on the Map?", "fr": "Qui peut voir où je suis sur la carte ?"}, {"ar": "أنت تختار من الخريطة أو من «الخصوصية»: مخفي (لا تظهر على الخريطة ولا في «بالقرب» ولا تظهر مسافتك)، أو ضمن الأقرب فقط (يظهر بُعدك التقريبي دون نقطة على الخريطة)، أو على الخريطة (نقطة في منطقة تقريبية بحجم كيلومترين تقريبًا، وليست مكانك الحقيقي أبدًا). لا يظهر موقعك الدقيق لأحد.", "en": "You choose, on the Map or in Privacy: Hidden (not on the map, not in Nearby, no distance on your profile), Nearby only (your approximate distance shows, never a point on the map), or On the map (a point in an approximate area of about 2 km — never your real spot). Nobody ever sees your exact location.", "fr": "Vous choisissez, sur la carte ou dans Confidentialité : Masqué (ni sur la carte, ni dans « À proximité », sans distance sur votre profil), À proximité seulement (votre distance approximative s’affiche, jamais un point sur la carte) ou Sur la carte (un point dans une zone approximative d’environ 2 km — jamais votre position réelle). Personne ne voit jamais votre position exacte."}),
          ('payment', {"ar": "كيف أستعيد اشتراكي على جهاز جديد؟", "en": "How do I restore my subscription on a new phone?", "fr": "Comment restaurer mon abonnement sur un nouveau téléphone ?"}, {"ar": "سجّل الدخول بنفس رقم الهاتف ثم افتح «الاشتراكات» واضغط «استعادة المشتريات». يُدار الاشتراك وإلغاؤه من متجر التطبيقات.", "en": "Sign in with the same phone number, open Subscriptions and tap “Restore purchases”. Billing and cancellation are managed by the app store.", "fr": "Connectez-vous avec le même numéro, ouvrez Abonnements et touchez « Restaurer les achats ». La facturation et la résiliation se gèrent dans le store."}),
          ('technical', {"ar": "لا تصلني الإشعارات، ماذا أفعل؟", "en": "I am not getting notifications — what can I do?", "fr": "Je ne reçois pas les notifications, que faire ?"}, {"ar": "تأكد من السماح بإشعارات ميتيديا في إعدادات الهاتف ومن تفعيلها في «الإشعارات» داخل التطبيق، ثم أعد فتح التطبيق.", "en": "Make sure Meetedia notifications are allowed in your phone settings and switched on under Notifications in the app, then reopen the app.", "fr": "Vérifiez que les notifications d’Meetedia sont autorisées dans les réglages du téléphone et activées dans l’app, puis rouvrez l’app."}),
          ('other', {"ar": "كيف أتواصل مع الدعم؟", "en": "How do I contact support?", "fr": "Comment contacter le support ?"}, {"ar": "من «المساعدة والدعم» اضغط «طلب جديد»، اكتب رسالتك وأرفق صورة أو ملف PDF إن لزم. تصلك ردود الفريق في نفس الصفحة وبإشعار.", "en": "In Help & Support tap “New request”, write your message and attach an image or a PDF if needed. Replies arrive on the same page and as a notification.", "fr": "Dans Aide et support, touchez « Nouvelle demande », écrivez votre message et joignez une image ou un PDF si besoin. Les réponses arrivent sur la même page et par notification."}),
        ];
        return [for (final (i, r) in rows.indexed) FaqEntry(id: 'f$i', category: r.$1, question: r.$2[l] ?? r.$2['en']!, answer: r.$3[l] ?? r.$3['en']!)];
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
        final pool = _all().where((p) => !_liked.contains(p.id) && !_passed.contains(p.id) && !_blocked.contains(p.id)).toList()
          ..sort((a, b) => b.compatibility.compareTo(a.compatibility));
        final now = DateTime.now();
        var next = DateTime(now.year, now.month, now.day, 9);
        if (!next.isAfter(now)) next = next.add(const Duration(days: 1));
        return DailyPicks(items: mixByGender(pool, (p) => p.gender, interestedIn, limit: 7, random: Random(9)), refreshIn: next.difference(now), seen: {..._picksSeen});
      });
  void pickSeen(String id) => _picksSeen.add(id);

  // ───────────── the Map tab (demo: sample members around Dubai, clearly sample data) ─────────────

  /// Sample people near the demo member: distance in km, and an offset in degrees
  /// for those who chose "on the map" (null = "nearby only", no point).
  List<(UserProfile, (double, double)?)> _mapSample() => [
        (_p('m1', 'رنا', 'Rana', 26, Gender.female, 'AE', 'دبي', 'Dubai', MaritalStatus.neverMarried, Education.bachelor, 'مصممة', 'Designer', MarriageTimeline.within1Year, 'أحب الفن والمشي على البحر.', 'I love art and walks by the sea.', ['art', 'travel'], 86, true, true, distance: 2), (0.012, 0.018)),
        (_p('m2', 'دانة', 'Dana', 29, Gender.female, 'AE', 'دبي', 'Dubai', MaritalStatus.neverMarried, Education.master, 'مهندسة', 'Engineer', MarriageTimeline.within1Year, 'هادئة ومحبة للعائلة.', 'Calm and family-minded.', ['family', 'reading'], 81, true, false, distance: 5), (-0.028, 0.031)),
        (_p('m3', 'آمنة', 'Amna', 27, Gender.female, 'AE', 'دبي', 'Dubai', MaritalStatus.neverMarried, Education.bachelor, 'محاسبة', 'Accountant', MarriageTimeline.within2Years, 'أقدّر الصدق والوضوح.', 'I value honesty and clarity.', ['cooking', 'nature'], 77, true, false, distance: 5), null),
        (_p('m4', 'سلمى', 'Salma', 31, Gender.female, 'AE', 'الشارقة', 'Sharjah', MaritalStatus.divorced, Education.master, 'معلمة', 'Teacher', MarriageTimeline.within1Year, 'أحب التعليم والقراءة.', 'I love teaching and reading.', ['reading', 'volunteering'], 74, true, false, distance: 20), (0.115, 0.205)),
        (_p('m5', 'جود', 'Joud', 25, Gender.female, 'AE', 'دبي', 'Dubai', MaritalStatus.neverMarried, Education.bachelor, 'صيدلانية', 'Pharmacist', MarriageTimeline.within2Years, 'اجتماعية وأحب السفر.', 'Sociable and love travel.', ['travel', 'languages'], 72, true, true, distance: 10), (0.052, -0.041)),
        (_p('m6', 'فيصل', 'Faisal', 30, Gender.male, 'AE', 'دبي', 'Dubai', MaritalStatus.neverMarried, Education.master, 'مهندس', 'Engineer', MarriageTimeline.within1Year, 'أحب الرياضة والعائلة.', 'Into sports and family.', ['fitness', 'family'], 83, true, true, distance: 2), (0.009, -0.016)),
        (_p('m7', 'سالم', 'Salem', 33, Gender.male, 'AE', 'دبي', 'Dubai', MaritalStatus.neverMarried, Education.bachelor, 'طيار', 'Pilot', MarriageTimeline.within1Year, 'أحب السفر والقراءة.', 'I love travel and reading.', ['travel', 'reading'], 79, true, false, distance: 10), (-0.061, 0.044)),
        (_p('m8', 'ماجد', 'Majed', 29, Gender.male, 'AE', 'دبي', 'Dubai', MaritalStatus.neverMarried, Education.bachelor, 'محاسب', 'Accountant', MarriageTimeline.within2Years, 'هادئ ومنظم.', 'Calm and organised.', ['nature', 'cooking'], 75, true, false, distance: 5), null),
      ];

  static const _mapCentre = (25.08, 55.14); // demo: Dubai Marina

  /// Explore's sample members and the map's.
  List<UserProfile> _everyone() => [..._all(), for (final x in _mapSample()) x.$1];

  Future<PeopleMap> peopleMap() => _call(() {
        final sample = _mapSample().where((x) => !_passed.contains(x.$1.id) && !_blocked.contains(x.$1.id) && !_liked.contains(x.$1.id)).toList()
          ..sort((a, b) => (a.$1.distanceKm ?? 0).compareTo(b.$1.distanceKm ?? 0));
        return PeopleMap(
          visibility: privacy.mapVisibility,
          located: true,
          centreLat: _mapCentre.$1,
          centreLng: _mapCentre.$2,
          pins: [for (final (p, o) in sample) if (o != null) MapPin(id: p.id, lat: _mapCentre.$1 + o.$1, lng: _mapCentre.$2 + o.$2)],
          nearby: [for (final x in sample) x.$1],
        );
      }, ms: 350);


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

  UserProfile _p(String id, String nAr, String nEn, int age, Gender g, String iso, String cAr, String cEn, MaritalStatus m, Education e, String jAr, String jEn, MarriageTimeline t, String bAr, String bEn, List<String> ints, int cmp, bool reviewed, bool live, {int completeness = 85, int? distance}) {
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
      distanceKm: distance ?? const {'AE': 12, 'SA': 870, 'EG': 2420, 'JO': 2050, 'KW': 850, 'QA': 380, 'OM': 340, 'BH': 480}[iso] ?? (id.hashCode % 40 + 3),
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

