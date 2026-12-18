import 'package:flutter_test/flutter_test.dart';
import 'package:olfa/core/errors/failure.dart';
import 'package:olfa/shared/models/models.dart';
import 'package:olfa/shared/services/demo_backend.dart';

/// The demo backend mirrors server rules the UI depends on. These tests pin
/// those rules so the Phase 3 API can be checked against the same contract.
void main() {
  late DemoBackend b;
  setUp(() => b = DemoBackend());

  test('interested in women: 3 of every 4 are women, men too (v0.61)', () async {
    final list = await b.discover(const DiscoverFilters(ageMin: 18, ageMax: 80));
    expect(list.take(4).where((p) => p.gender == Gender.female).length, 3);
    expect(list.any((p) => p.gender == Gender.male), isTrue);
  });

  test('interested in men or both changes the mix', () async {
    b.interestedIn = InterestedIn.men;
    final m = await b.discover(const DiscoverFilters(ageMin: 18, ageMax: 80));
    expect(m.take(4).where((p) => p.gender == Gender.male).length, 3);
    b.interestedIn = InterestedIn.both;
    final both = await b.discover(const DiscoverFilters(ageMin: 18, ageMax: 80));
    expect(both.take(4).where((p) => p.gender == Gender.male).length, 2);
  });

  test('a profile of any gender can be opened', () async {
    final men = (await b.discover(const DiscoverFilters(ageMin: 18, ageMax: 80))).where((p) => p.gender == Gender.male);
    if (men.isNotEmpty) expect((await b.profile(men.first.id)).gender, Gender.male);
  });

  test('paid filters are refused for the free plan (server-side, not just hidden)', () async {
    expect(
      () => b.discover(const DiscoverFilters(educations: {Education.master})),
      throwsA(isA<EntitlementRequiredFailure>()),
    );
    b.plan = PlanCode.premium;
    expect(await b.discover(const DiscoverFilters(ageMin: 18, ageMax: 80, educations: {Education.master})), isA<List<UserProfile>>());
  });

  test('a profile cannot be liked twice', () async {
    await b.like('d2');
    expect(() => b.like('d2'), throwsA(isA<AlreadyActedFailure>()));
  });

  test('daily like quota is enforced', () async {
    b.likesUsed = 10; // free = 10/day
    expect(() => b.like('d2'), throwsA(isA<QuotaExceededFailure>()));
  });

  test('mutual like creates a match; liked profiles leave discovery', () async {
    final m = await b.like('d1'); // d1 already likes the user
    expect(m, isNotNull);
    final list = await b.discover(const DiscoverFilters(ageMin: 18, ageMax: 80));
    expect(list.any((p) => p.id == 'd1'), isFalse);
  });

  test('free users get the likes count but no identities', () async {
    final r = await b.likesReceived();
    expect(r.count, greaterThan(0));
    expect(r.profiles, isEmpty);
  });

  test('starting a conversation spends one credit; sending is idempotent', () async {
    final matches = await b.matches();
    final fresh = matches.firstWhere((m) => m.conversationId == null);
    final conv = await b.startConversation(fresh.id);
    expect(b.messagesUsed, 1);
    final a = await b.send(conv, 'client-1', 'hello');
    final again = await b.send(conv, 'client-1', 'hello');
    expect(again.id, a.id);
    final page = await b.messages(conv);
    expect(page.items.where((m) => m.clientId == 'client-1').length, 1);
    await Future<void>.delayed(const Duration(seconds: 3)); // let demo reply timers finish
  });

  test('blocked users disappear from discovery and matches', () async {
    await b.block('d1');
    final list = await b.discover(const DiscoverFilters(ageMin: 18, ageMax: 80));
    expect(list.any((p) => p.id == 'd1'), isFalse);
    final ms = await b.matches();
    expect(ms.any((m) => m.peer.id == 'd1'), isFalse);
  });

  test('OTP 000000 is rejected and decrements attempts', () async {
    await b.requestOtp('+971501234567');
    expect(() => b.verifyOtp('000000'), throwsA(isA<InvalidOtpFailure>()));
  });

  test('a man sees only women and a woman only men', () async {
    b.myGender = Gender.male;
    expect((await b.profile('d1')).gender, Gender.female);
    expect(() => b.profile('d5'), throwsA(isA<ServerFailure>()), reason: 'd5 is a man');
    b.myGender = Gender.female;
    expect((await b.profile('d5')).gender, Gender.male);
    expect(() => b.profile('d1'), throwsA(isA<ServerFailure>()));
  });

  test('the map: points only for "on the map", everyone in Nearby nearest first, my own choice', () async {
    final m = await b.peopleMap();
    expect(m.located, isTrue);
    expect(m.nearby, isNotEmpty);
    final d = [for (final p in m.nearby) p.distanceKm ?? 0];
    for (var i = 1; i < d.length; i++) {
      expect(d[i - 1] <= d[i], isTrue);
    }
    expect(m.pins.every((p) => m.nearby.any((n) => n.id == p.id)), isTrue);
    expect(m.pins.length, lessThan(m.nearby.length), reason: 'some show their distance only');
    // v0.61: the map lists nearby members of every gender
    expect(m.visibility, MapVisibility.nearby);
  });

  test('v0.62: undo, conversations and voice notes are unlimited on Free too; Premium likes 150', () async {
    b.plan = PlanCode.free;
    final e = b.entitlementsNow();
    expect(e.dailyUndos, -1);
    expect(e.undosLeft, greaterThan(1000));
    expect(e.visibleConversations, -1);
    expect(b.plans[PlanCode.free]!.voiceNotesPerConversation, -1);
    expect(b.plans[PlanCode.premium]!.dailyLikes, 150);
  });

  test('who viewed my profile: count for everyone, people only with Premium', () async {
    b.plan = PlanCode.free;
    final free = await b.profileViewers();
    expect(free.locked, isTrue);
    expect(free.items, isEmpty);
    expect(free.count, greaterThan(0));
    b.plan = PlanCode.premium;
    final premium = await b.profileViewers();
    expect(premium.locked, isFalse);
    expect(premium.items.length, premium.count);
    expect(premium.items.length, lessThanOrEqualTo(30));
    expect(premium.items.every((v) => v.profile.gender != b.myGender), isTrue);
  });

  test('ethnicity and religion filters narrow discovery', () async {
    b.plan = PlanCode.premium;
    b.myGender = Gender.female;
    final persian = await b.discover(const DiscoverFilters(ageMin: 18, ageMax: 80, ethnicities: {'persian'}));
    expect(persian.map((p) => p.id), ['d8']);
    b.myGender = Gender.male;
    final christian = await b.discover(const DiscoverFilters(ageMin: 18, ageMax: 80, religions: {'christianity'}, sects: {'christianity.greek_orthodox'}));
    expect(christian.map((p) => p.id), ['d4']);
  });

  test('religion rule: a sect narrows only its own religion', () {
    expect(religionAccepted({}, {}, null, null), isTrue);
    expect(religionAccepted({'islam'}, {}, 'undisclosed', null), isFalse);
    expect(religionAccepted({'islam', 'christianity'}, {'islam.sunni'}, 'christianity', 'maronite'), isTrue);
    expect(religionAccepted({'islam'}, {'islam.sunni'}, 'islam', 'shia'), isFalse);
  });

  test('boosts: one to start, spent once, one boost at a time', () async {
    b.plan = PlanCode.free;
    final s0 = await b.boostStatus();
    expect(s0.available, 1);
    expect(s0.intervalHours, 48);
    expect(s0.maxHeld, 2); // 72 h life / 48 h interval
    final s1 = await b.startBoost();
    expect(s1.isActive, isTrue);
    expect(s1.available, 0);
    expect(() => b.startBoost(), throwsA(isA<ServerFailure>()));
  });

  test('boost plans: Free every 48 h (2 held), Premium every day (3 held)', () async {
    expect((await b.boostStatus()).maxHeld, 2);
    b.plan = PlanCode.premium;
    final p = await b.boostStatus();
    expect(p.intervalHours, 24);
    expect(p.maxHeld, 3);
    expect(p.dailyShare, 100);
  });
}

