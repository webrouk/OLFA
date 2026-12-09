import '../models/models.dart';

/// API ⇄ domain mapping. Backend enums are SCREAMING_SNAKE (WITHIN_6_MONTHS),
/// Dart enums are lowerCamel (within6Months).
String toApiEnum(Enum e) => e.name
    .replaceAllMapped(RegExp(r'(?<=[a-z])(?=[A-Z0-9])|(?<=[0-9])(?=[A-Za-z])'), (_) => '_')
    .toUpperCase();

T fromApiEnum<T extends Enum>(List<T> values, Object? api, T fallback) {
  for (final v in values) {
    if (toApiEnum(v) == api) return v;
  }
  return fallback;
}

abstract final class ApiMappers {
  /// A photo, or a short video (kind = video: HD + SD MP4, poster in the image URLs).
  static ProfilePhoto photo(Map<String, dynamic> j) => ProfilePhoto.fromJson(j);

  /// Public profile (GET /profiles/:id, discovery items, match peers).
  static UserProfile profile(Map<String, dynamic> j) => UserProfile(
        id: j['id'] as String,
        name: j['displayName'] as String? ?? '',
        age: (j['age'] as num?)?.toInt() ?? 0,
        gender: fromApiEnum(Gender.values, j['gender'], Gender.male),
        countryIso: j['countryCode'] as String? ?? '',
        city: j['city'] as String? ?? '',
        maritalStatus: fromApiEnum(MaritalStatus.values, j['maritalStatus'], MaritalStatus.neverMarried),
        education: fromApiEnum(Education.values, j['education'], Education.bachelor),
        occupation: j['occupation'] as String? ?? '',
        heightCm: (j['heightCm'] as num?)?.toInt(),
        weightKg: (j['weightKg'] as num?)?.toInt(),
        religion: j['religion'] as String?,
        sect: j['sect'] as String?,
        ethnicity: j['ethnicity'] as String?,
        timeline: fromApiEnum(MarriageTimeline.values, j['marriageTimeline'], MarriageTimeline.notSure),
        bio: j['bio'] as String? ?? '',
        interests: (j['interests'] as List? ?? const []).cast<String>(),
        photos: (j['photos'] as List? ?? const []).map((p) => photo(Map<String, dynamic>.from(p as Map))).toList(),
        photosReviewed: j['isPhotosReviewed'] as bool? ?? false,
        livenessVerified: j['isLivenessVerified'] as bool? ?? false,
        identityVerified: j['isIdentityVerified'] as bool? ?? false,
        managedBy: j['managedBy'] is Map ? fromApiEnum(ManagedRelation.values, (j['managedBy'] as Map)['relation'], ManagedRelation.relative) : null,
        compatibility: (j['compatibility'] as num?)?.toInt() ?? 0,
        completeness: (j['completeness'] as num?)?.toInt() ?? 0,
        showLocation: j['showLocation'] as bool? ?? true,
        nationality: j['nationality'] as String?,
        distanceKm: (j['distanceKm'] as num?)?.round(),
        photosBlurred: j['photosBlurred'] == true,
        underReview: j['underReview'] == true,
        online: j['online'] == true, // reciprocal; computed by the server
        activity: ActivityBucket.values.asNameMap()[j['activity']], // server sends 'today' | 'yesterday' | 'week' | 'month' | 'year'
        regionCode: j['regionCode'] as String?,
        languages: (j['languages'] as List? ?? const []).whereType<String>().toList(),
        religiosity: ReligiosityApi.parse(j['religiosity']),
        hasChildren: j['hasChildren'] as bool?,
        wantsChildren: j['wantsChildren'] as bool?,
        smoking: j['smoking'] as bool?,
        willingToRelocate: j['willingToRelocate'] as bool?,
      );

  /// GET /me/entitlements
  static Entitlements entitlements(Map<String, dynamic> j) {
    Map<String, dynamic> m(String k) => Map<String, dynamic>.from(j[k] as Map);
    final f = m('features');
    int n(Map<String, dynamic> x, String k) => (x[k] as num).toInt();
    return Entitlements(
      plan: fromApiEnum(PlanCode.values, j['plan'], PlanCode.free),
      welcomeUntil: j['welcomeUntil'] is String ? DateTime.parse(j['welcomeUntil'] as String).toLocal() : null,
      dailyLikes: n(m('likes'), 'limit'),
      likesUsed: n(m('likes'), 'used'),
      dailyMessages: n(m('messages'), 'limit'),
      messagesUsed: n(m('messages'), 'used'),
      dailyUndos: n(m('undos'), 'limit'),
      undosUsed: n(m('undos'), 'used'),
      advancedFilters: f['advancedFilters'] == true,
      seeWhoLikedYou: f['seeWhoLikedYou'] == true,
      incognito: f['incognito'] == true,
      resetsAt: j['resetsAt'] is String ? DateTime.tryParse(j['resetsAt'] as String)?.toLocal() : null,
      searchOutsideCountry: f['searchOutsideCountry'] == true,
      visibleConversations: (f['visibleConversations'] as num?)?.toInt() ?? 5,
      monthlyCompliments: j['compliments'] is Map ? n(m('compliments'), 'limit') : 0,
      complimentsUsed: j['compliments'] is Map ? n(m('compliments'), 'used') : 0,
      complimentsResetAt: j['compliments'] is Map && m('compliments')['resetsAt'] is String ? DateTime.tryParse(m('compliments')['resetsAt'] as String)?.toLocal() : null,
      accountActive: j['accountStatus'] == null || j['accountStatus'] == 'ACTIVE' || j['accountStatus'] == 'RESTRICTED',
      ads: discoveryAds(j['ads'], j['plan']),
    );
  }

  /// `ads` in GET /me/entitlements. Anything unexpected → no ads; a paid plan → no ads.
  static DiscoveryAds discoveryAds(Object? raw, Object? plan) {
    if (plan != 'FREE' || raw is! Map || raw['enabled'] != true) return DiscoveryAds.off;
    int n(String k, int d) => raw[k] is num ? (raw[k] as num).toInt() : d;
    final units = raw['units'] is Map ? raw['units'] as Map : const {};
    return DiscoveryAds(
      enabled: true,
      firstAfter: n('firstAfter', 4),
      interval: n('interval', 6),
      maxPerSession: n('maxPerSession', 8),
      preloadAhead: n('preloadAhead', 2),
      personalized: raw['personalized'] == true,
      maxAdContentRating: raw['maxAdContentRating'] is String ? raw['maxAdContentRating'] as String : 'PG',
      androidUnitId: units['android'] is String ? units['android'] as String : '',
      iosUnitId: units['ios'] is String ? units['ios'] as String : '',
    );
  }

  /// GET /plans
  static PlanInfo plan(Map<String, dynamic> j) {
    final e = Map<String, dynamic>.from(j['entitlements'] as Map);
    int n(String k) => (e[k] as num?)?.toInt() ?? 0;
    final products = (j['products'] as List? ?? const []).cast<Map>();
    return PlanInfo(
      code: fromApiEnum(PlanCode.values, j['code'], PlanCode.free),
      dailyLikes: n('daily_likes'),
      dailyMessages: n('daily_messages'),
      dailyUndos: n('daily_undos'),
      advancedFilters: e['advanced_filters'] == true,
      seeWhoLikedYou: e['see_who_liked_you'] == true,
      priorityVisibility: e['priority_visibility'] == true,
      seeProfileViewers: e['see_profile_viewers'] == true,
      boostIntervalHours: n('boost_interval_hours'),
      dailyExposure: n('daily_exposure'),
      storeProductId: products.isEmpty ? null : products.first['productId'] as String?,
      // the shortest active period (products arrive sorted by duration)
      durationDays: products.isEmpty ? 30 : (products.first['durationDays'] as num?)?.toInt() ?? 30,
      referencePriceMinor: products.isEmpty ? null : (products.first['referencePriceMinor'] as num?)?.toInt(),
      currency: products.isEmpty ? null : products.first['currency'] as String?,
      highlight: j['highlight'] == true,
      taglines: {
        for (final (k, f) in [('ar', 'taglineAr'), ('en', 'taglineEn'), ('fr', 'taglineFr')])
          if ((j[f] as String?)?.trim().isNotEmpty ?? false) k: (j[f] as String).trim(),
      },
      names: {
        for (final (k, f) in [('ar', 'nameAr'), ('en', 'nameEn'), ('fr', 'nameFr')])
          if ((j[f] as String?)?.trim().isNotEmpty ?? false) k: (j[f] as String).trim(),
      },
      monthlyCompliments: n('monthly_compliments'),
      visibleConversations: (e['visible_conversations'] as num?)?.toInt() ?? 0,
      voiceNotesPerConversation: (e['voice_notes_per_conversation'] as num?)?.toInt() ?? 0,
      searchOutsideCountry: e['search_outside_country'] == true,
      incognito: e['incognito'] == true,
      showAds: e['show_ads'] == true,
      directoryBoost: n('directory_boost').clamp(0, 2),
      featuredBadge: e['featured_badge'] == true,
      profileInsights: e['profile_insights'] == true,
      commissionPercent: (e['commission_percent'] as num?)?.toInt(),
    );
  }

  static ProInsights proInsights(Map<String, dynamic> j) => ProInsights(
        available: j['available'] == true,
        plan: fromApiEnum(PlanCode.values, j['plan'], PlanCode.free),
        featured: j['featured'] == true,
        boost: (j['boost'] as num?)?.toInt() ?? 0,
        views: (j['views'] as num?)?.toInt() ?? 0,
        uniqueVisitors: (j['uniqueVisitors'] as num?)?.toInt() ?? 0,
        requests: (j['requests'] as num?)?.toInt() ?? 0,
        conversion: (j['conversion'] as num?)?.toDouble() ?? 0,
      );

  static ChatMessage message(Map<String, dynamic> j, String conversationId, String myId) {
    final receipts = (j['receipts'] as List? ?? const []).cast<Map>();
    final read = receipts.any((r) => r['readAt'] != null);
    final delivered = receipts.any((r) => r['deliveredAt'] != null);
    DateTime? at(String k) => receipts.map((r) => r[k]).whereType<String>().map((x) => DateTime.parse(x).toLocal()).fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    final mine = j['senderId'] == myId;
    final rq = j['replyTo'] is Map ? Map<String, dynamic>.from(j['replyTo'] as Map) : null;
    return ChatMessage(
      id: j['id'] as String,
      clientId: j['clientMessageId'] as String,
      conversationId: conversationId,
      fromMe: mine,
      body: j['body'] as String? ?? '',
      sentAt: DateTime.parse(j['createdAt'] as String).toLocal(),
      status: !mine ? MessageStatus.delivered : (read ? MessageStatus.read : (delivered ? MessageStatus.delivered : MessageStatus.sent)),
      kind: switch (j['type']) { 'IMAGE' => MessageKind.image, 'VOICE' => MessageKind.voice, 'COMPAT' => MessageKind.compat, _ => MessageKind.text },
      compat: j['compat'] is Map ? compatResult(Map<String, dynamic>.from(j['compat'] as Map)) : null,
      containsPhone: j['containsPhone'] == true,
      seq: (j['seq'] as num?)?.toInt(),
      deliveredAt: mine ? at('deliveredAt') : null,
      readAt: mine ? at('readAt') : null,
      replyTo: rq == null
          ? null
          : MessageQuote(
              id: rq['id'] as String,
              fromMe: rq['senderId'] == myId,
              kind: switch (rq['type']) { 'IMAGE' => MessageKind.image, 'VOICE' => MessageKind.voice, 'COMPAT' => MessageKind.compat, _ => MessageKind.text },
              body: rq['body'] as String? ?? '',
              deleted: rq['deleted'] == true,
            ),
      attachments: (j['attachments'] as List? ?? const [])
          .map((x) => Map<String, dynamic>.from(x as Map))
          .map((a) => ChatAttachment(
                id: a['id'] as String?,
                kind: a['kind'] == 'VOICE' ? MessageKind.voice : MessageKind.image,
                url: a['url'] as String?,
                width: (a['width'] as num?)?.toInt(),
                height: (a['height'] as num?)?.toInt(),
                durationMs: (a['durationMs'] as num?)?.toInt(),
                waveform: (a['waveform'] as List? ?? const []).map((v) => (v as num).toInt()).toList(),
              ))
          .toList(),
    );
  }

  static NotificationKind notificationKind(String type) => switch (type) {
        'NEW_MATCH' => NotificationKind.match,
        'NEW_LIKE' => NotificationKind.like,
        'NEW_COMPLIMENT' => NotificationKind.compliment,
        'NEW_MESSAGE' => NotificationKind.message,
        'VERIFICATION_APPROVED' || 'VERIFICATION_REJECTED' || 'COUNSELOR_APPROVED' || 'COUNSELOR_REJECTED' => NotificationKind.verification,
        'CONSULTATION_REQUEST' || 'CONSULTATION_CONFIRMED' || 'CONSULTATION_DECLINED' || 'CONSULTATION_COMPLETED' => NotificationKind.consultation,
        'REMATCH_REQUEST' || 'REMATCH_ACCEPTED' => NotificationKind.rematch,
        'CONVERSATION_EXPIRING' => NotificationKind.chatExpiring,
        'NEW_SUGGESTION' => NotificationKind.suggestion,
        'DAILY_PICKS' => NotificationKind.picks,
        'SUBSCRIPTION' || 'SYSTEM' => NotificationKind.account,
        _ => NotificationKind.reminder,
      };

  static DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

  /// One row of GET /conversations (unlocked).
  static Map<String, String> _i18n(Object? j) => j is Map ? j.map((k, v) => MapEntry(k as String, v as String)) : const {};

  static CompatResult compatResult(Map<String, dynamic> j) => CompatResult(
        score: (j['score'] as num?)?.toInt() ?? 0,
        round: (j['round'] as num?)?.toInt() ?? 1,
        core: (j['core'] as num?)?.toInt(),
        secondary: (j['secondary'] as num?)?.toInt(),
        at: _date(j['computedAt']),
        agreed: (j['agreed'] as num?)?.toInt() ?? 0,
        talkAbout: (j['talkAbout'] as List? ?? const []).cast<String>(),
        domains: (j['domains'] as List? ?? const [])
            .map((d) => Map<String, dynamic>.from(d as Map))
            .map((d) => CompatDomainScore(domain: fromApiEnum(CompatDomain.values, d['domain'], CompatDomain.lifestyle), score: (d['score'] as num).toInt()))
            .toList(),
      );

  static CompatReport compatReport(Map<String, dynamic> j) {
    List<CompatTopicView> topics(String k) => [
          for (final x in (j[k] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)))
            CompatTopicView(
              domain: fromApiEnum(CompatDomain.values, x['domain'], CompatDomain.lifestyle),
              verdict: switch (x['verdict']) { 'AGREE' => CompatVerdict.agree, 'DIFFER' => CompatVerdict.differ, _ => CompatVerdict.discuss },
              agreement: (x['agreement'] as num?)?.toInt() ?? 0,
              core: x['tier'] == 'CORE',
              prompt: _i18n(x['prompt']),
              mine: _i18n(x['mine']),
              theirs: _i18n(x['theirs']),
            ),
        ];
    return CompatReport(
      result: compatResult(j),
      agreements: topics('agreements'),
      differences: topics('differences'),
      discuss: topics('discuss'),
      trend: ((j['trend'] as Map?)?['score'] as num?)?.toInt(),
    );
  }

  static CompatState compatState(Map<String, dynamic> j) {
    final me = j['me'] as Map?;
    final peer = j['peer'] as Map?;
    return CompatState(
      status: switch (j['status']) { 'RESULT' => CompatStatus.result, 'IN_PROGRESS' => CompatStatus.inProgress, _ => CompatStatus.notStarted },
      enabled: j['enabled'] != false,
      myAnswered: (me?['answered'] as num?)?.toInt() ?? 0,
      myTotal: (me?['total'] as num?)?.toInt() ?? 0,
      peerStarted: peer?['started'] == true,
      peerCompleted: peer?['completed'] == true,
      result: j['result'] is Map ? compatResult(Map<String, dynamic>.from(j['result'] as Map)) : null,
      round: (j['round'] as num?)?.toInt() ?? 0,
      packTitle: (j['pack'] as Map?)?['title'] == null ? const {} : _i18n((j['pack'] as Map)['title']),
      history: [for (final h in (j['history'] as List? ?? const [])) compatResult(Map<String, dynamic>.from(h as Map))],
      overall: j['overall'] is Map ? compatResult(Map<String, dynamic>.from(j['overall'] as Map)) : null,
      trend: ((j['trend'] as Map?)?['score'] as num?)?.toInt(),
      next: j['next'] is Map
          ? CompatNext(ready: (j['next'] as Map)['ready'] == true, availableAt: DateTime.parse((j['next'] as Map)['availableAt'] as String).toLocal(), title: _i18n((j['next'] as Map)['title']))
          : null,
      questions: (j['questions'] as List? ?? const []).map((q) => Map<String, dynamic>.from(q as Map)).map((q) => CompatQuestionItem(
            id: q['id'] as String,
            core: q['tier'] == 'CORE',
            domain: fromApiEnum(CompatDomain.values, q['domain'], CompatDomain.lifestyle),
            prompt: _i18n(q['prompt']),
            answer: q['answer'] as String?,
            options: (q['options'] as List? ?? const []).map((o) => Map<String, dynamic>.from(o as Map)).map((o) => CompatOptionItem(key: o['key'] as String, label: _i18n(o['label']))).toList(),
          )).toList(),
    );
  }

  static AccountManagerInfo? manager(Object? j) {
    if (j is! Map) return null;
    return AccountManagerInfo(
      managerName: j['managerName'] as String? ?? '',
      relation: fromApiEnum(ManagedRelation.values, j['relation'], ManagedRelation.relative),
      phoneHolder: fromApiEnum(ManagedPhoneHolder.values, j['phoneHolder'], ManagedPhoneHolder.manager),
      ownerConsentAt: _date(j['ownerConsentAt']),
    );
  }

  static Conversation conversation(Map<String, dynamic> j) {
    final last = j['lastMessage'] as Map?;
    final rm = j['rematch'] as Map?;
    final k = j['consultation'] as Map?;
    final c = k?['counselor'] as Map?;
    final client = k?['client'] as Map?;
    return Conversation(
      id: j['id'] as String,
      section: fromApiEnum(ConversationSection.values, j['section'], ConversationSection.inbox),
      peer: j['peer'] is Map ? profile(Map<String, dynamic>.from(j['peer'] as Map)) : null,
      counselor: k == null
          ? null
          : CounselorChatInfo(
              consultationId: k['id'] as String,
              // member side: the counselor's name · counselor side: the client's first name
              name: (c?['displayName'] ?? client?['displayName']) as String? ?? '',
              counselorSide: c == null && client != null,
              service: k['service'] == null ? null : fromApiEnum(ConsultationService.values, k['service'], ConsultationService.marital),
              status: fromApiEnum(ConsultationStatus.values, k['status'], ConsultationStatus.confirmed),
              scheduledAt: _date(k['scheduledAt']),
            ),
      consultState: fromApiEnum(ConsultChatState.values, j['consultState'] == 'ARCHIVE' ? 'ARCHIVED' : j['consultState'], ConsultChatState.active),
      lastMessage: last?['body'] as String?,
      lastMessageKind: switch (last?['type']) { 'IMAGE' => MessageKind.image, 'VOICE' => MessageKind.voice, 'COMPAT' => MessageKind.compat, _ => MessageKind.text },
      lastFromMe: last?['mine'] == true,
      lastStatus: last?['mine'] == true ? switch (last?['status']) { 'READ' => MessageStatus.read, 'DELIVERED' => MessageStatus.delivered, _ => MessageStatus.sent } : null,
      lastAt: _date(j['lastMessageAt']),
      unread: (j['unread'] as num?)?.toInt() ?? 0,
      expiresAt: _date(j['expiresAt']),
      expiringSoon: j['expiringSoon'] == true,
      unmatchedByMe: j['unmatchedByMe'] as bool?,
      rematch: rm == null ? null : RematchInfo(status: fromApiEnum(RematchStatus.values, rm['status'], RematchStatus.pending), byMe: rm['byMe'] == true),
    );
  }

  static CounselorOffering offering(Map<String, dynamic> j) => CounselorOffering(
        id: j['id'] as String,
        service: fromApiEnum(ConsultationService.values, j['service'], ConsultationService.marital),
        language: j['language'] as String,
        durationMinutes: (j['durationMinutes'] as num).toInt(),
        priceMinor: (j['priceMinor'] as num).toInt(),
        currency: j['currency'] as String,
        active: j['active'] as bool? ?? true,
      );

  static Counselor counselor(Map<String, dynamic> j) => Counselor(
        id: j['userId'] as String,
        kind: fromApiEnum(CounselorKind.values, j['kind'], CounselorKind.familyCounselor),
        name: j['displayName'] as String? ?? '',
        headline: j['headline'] as String? ?? '',
        bio: j['bio'] as String? ?? '',
        yearsExperience: (j['yearsExperience'] as num?)?.toInt() ?? 0,
        licenseAuthority: j['licenseAuthority'] as String? ?? '',
        licenseCountry: j['licenseCountry'] as String? ?? '',
        languages: (j['languages'] as List? ?? const []).cast<String>(),
        services: (j['services'] as List? ?? const []).map((x) => fromApiEnum(ConsultationService.values, x, ConsultationService.marital)).toList(),
        offerings: (j['offerings'] as List? ?? const []).map((x) => offering(Map<String, dynamic>.from(x as Map))).toList(),
        // Prisma Decimal arrives as a string
        ratingAvg: double.tryParse('${j['ratingAvg'] ?? 0}') ?? 0,
        ratingCount: (j['ratingCount'] as num?)?.toInt() ?? 0,
        reviews: (j['reviews'] as List? ?? const [])
            .map((x) => Map<String, dynamic>.from(x as Map))
            .map((r) => CounselorReview(rating: (r['rating'] as num).toInt(), comment: r['comment'] as String?, by: r['by'] as String?, reply: r['reply'] as String?, createdAt: _date(r['createdAt']) ?? DateTime.now()))
            .toList(),
        status: j['status'] == null ? null : fromApiEnum(CounselorStatus.values, j['status'], CounselorStatus.pending),
        rejectReason: j['rejectReason'] as String?,
        featured: j['featured'] == true,
      );

  static Consultation consultation(Map<String, dynamic> j) {
    final c = j['counselor'] as Map?;
    final client = j['client'] as Map?;
    return Consultation(
      id: j['id'] as String,
      counselorId: (c?['userId'] ?? j['counselorId'] ?? '') as String,
      counselorName: c?['displayName'] as String? ?? '',
      clientName: (client?['profile'] as Map?)?['displayName'] as String?,
      service: fromApiEnum(ConsultationService.values, j['service'], ConsultationService.marital),
      language: j['language'] as String,
      durationMinutes: (j['durationMinutes'] as num).toInt(),
      priceMinor: (j['priceMinor'] as num).toInt(),
      currency: j['currency'] as String,
      status: fromApiEnum(ConsultationStatus.values, j['status'], ConsultationStatus.awaitingPayment),
      createdAt: _date(j['createdAt']) ?? DateTime.now(),
      note: j['clientNote'] as String?,
      scheduledAt: _date(j['scheduledAt']),
      expiresAt: _date(j['expiresAt']),
      conversationId: (j['conversation'] as Map?)?['id'] as String?,
      myRating: ((j['review'] as Map?)?['rating'] as num?)?.toInt(),
      declineReason: j['declineReason'] as String?,
      preferredTime: _date(j['preferredTime']),
      escrow: j['escrowStatus'] as String?,
    );
  }
}
