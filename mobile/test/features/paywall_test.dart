import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:olfa/core/errors/failure.dart';
import 'package:olfa/core/localization/generated/app_localizations.dart';
import 'package:olfa/features/subscriptions/data/subscription_repository_impl.dart';
import 'package:olfa/features/subscriptions/domain/subscription_repository.dart';
import 'package:olfa/features/subscriptions/presentation/paywall_sheet.dart';
import 'package:olfa/shared/models/models.dart';

import '../helpers.dart';

/// A store that answers the way the test says: cancel first, then succeed.
class _FakeSubs implements SubscriptionRepository {
  _FakeSubs(this.plan, {this.outcomes = const []});
  PlanCode plan;
  final List<Object> outcomes; // ServerFailure to throw, or true (pending) / false (done)
  int bought = 0;

  @override
  Future<Entitlements> entitlements() async => Entitlements(
        plan: plan,
        dailyLikes: plan == PlanCode.free ? 10 : (plan == PlanCode.plus ? 100 : 200),
        likesUsed: 10,
        dailyMessages: 1,
        messagesUsed: 1,
        dailyUndos: 0,
        undosUsed: 0,
        advancedFilters: false,
        seeWhoLikedYou: false,
        incognito: false,
        resetsAt: DateTime.now().add(const Duration(hours: 3)),
      );

  @override
  Future<List<PlanInfo>> plans({bool professional = false}) async => const [
        PlanInfo(code: PlanCode.free, dailyLikes: 10, dailyMessages: 1, dailyUndos: 0, advancedFilters: false, seeWhoLikedYou: false, priorityVisibility: false),
        PlanInfo(code: PlanCode.plus, dailyLikes: 100, dailyMessages: 5, dailyUndos: 3, advancedFilters: true, seeWhoLikedYou: true, priorityVisibility: false, referencePriceMinor: 3999, currency: 'AED', highlight: true, taglines: {'en': 'More likes, more chances'}),
        PlanInfo(code: PlanCode.premium, dailyLikes: 200, dailyMessages: 10, dailyUndos: 10, advancedFilters: true, seeWhoLikedYou: true, priorityVisibility: true, localizedPrice: '\$21.99', durationDays: 365),
      ];

  @override
  Future<bool> purchase(PlanCode p, {PlanCode? from}) async {
    final o = outcomes.length > bought ? outcomes[bought] : false;
    bought++;
    if (o is ServerFailure) throw o;
    plan = p;
    return o == true;
  }

  @override
  Future<StoreSubscription?> storeSubscription() async => null;
  @override
  Future<int> restore() async => 0;
  @override
  Future<List<PaymentRecord>> payments() async => const [];
}

void main() {
  Widget app(_FakeSubs repo) => ProviderScope(
        overrides: [subscriptionRepositoryProvider.overrideWithValue(repo)],
        child: host(
          Builder(builder: (c) => Center(child: FilledButton(onPressed: () => showPaywall(c, PaywallReason.likes), child: const Text('open')))),
          locale: const Locale('en'),
        ),
      );

  Future<AppLocalizations> open(WidgetTester tester, _FakeSubs repo) async {
    await tester.pumpWidget(app(repo));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return AppLocalizations.delegate.load(const Locale('en'));
  }

  testWidgets('free member out of likes: says why, offers Plus and Premium with server prices and periods', (tester) async {
    final l = await open(tester, _FakeSubs(PlanCode.free));
    expect(find.text(l.paywallLikesTitle), findsOneWidget);
    expect(find.textContaining('10'), findsWidgets, reason: 'the real daily limit');
    expect(find.text('Plus'), findsOneWidget);
    expect(find.text('Premium'), findsOneWidget);
    expect(find.textContaining('AED'), findsOneWidget, reason: 'reference price when the store has none');
    expect(find.textContaining('\$21.99 / ${l.periodYear}'), findsOneWidget, reason: 'store price + period from the server');
    expect(find.text('More likes, more chances'), findsOneWidget, reason: 'dashboard tagline');
    expect(find.text(l.planLikesPerDay(100)), findsOneWidget, reason: 'the limit just reached comes first');
    expect(find.text(l.mostPopular), findsOneWidget);
  });

  testWidgets('Plus member: only Premium is offered', (tester) async {
    await open(tester, _FakeSubs(PlanCode.plus));
    expect(find.text('Premium'), findsOneWidget);
    expect(find.text('Plus'), findsNothing);
  });

  testWidgets('top plan: no sale, just when the limits renew', (tester) async {
    final l = await open(tester, _FakeSubs(PlanCode.premium));
    expect(find.text(l.paywallContinue), findsOneWidget);
    expect(find.textContaining(l.subscribe), findsNothing);
  });

  testWidgets('cancel → nothing charged, choose again; then success', (tester) async {
    final repo = _FakeSubs(PlanCode.free, outcomes: [const ServerFailure('purchase_cancelled'), false]);
    final l = await open(tester, repo);
    Future<void> buy() async {
      await tester.tap(find.text(l.subscribeTo('Plus')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.subscribe).last); // demo build confirms first
      await tester.pumpAndSettle();
    }

    await buy();
    expect(find.text(l.paywallCancelled), findsOneWidget);
    expect(find.text(l.subscribeTo('Plus')), findsOneWidget, reason: 'back to choosing');
    await buy();
    expect(find.text(l.paywallSuccessTitle('Plus')), findsOneWidget);
    expect(repo.plan, PlanCode.plus);
  });

  testWidgets('pending payment (Ask to Buy) is explained, not shown as done', (tester) async {
    final repo = _FakeSubs(PlanCode.free, outcomes: [true]);
    final l = await open(tester, repo);
    await tester.tap(find.text(l.subscribeTo('Plus')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.subscribe).last);
    await tester.pumpAndSettle();
    expect(find.text(l.paywallPendingTitle), findsOneWidget);
  });
}
