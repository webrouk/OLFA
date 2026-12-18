import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:olfa/shared/components/profile_card.dart';
import 'package:olfa/shared/models/models.dart';
import 'package:olfa/shared/services/demo_backend.dart';

import '../helpers.dart';

void main() {
  late UserProfile p;
  setUpAll(() async => p = await DemoBackend().profile('d1'));

  Widget card({double like = 0, double pass = 0}) => host(SizedBox(width: 360, height: 560, child: ProfileCard(profile: p, likeOpacity: like, passOpacity: pass)));

  testWidgets('photo first: name and details sit on the photo (no separate white panel)', (tester) async {
    await tester.pumpWidget(card());
    final cardRect = tester.getRect(find.byType(ProfileCard));
    final name = tester.getRect(find.textContaining(p.name));
    expect(name.bottom, greaterThan(cardRect.top + cardRect.height * 0.7), reason: 'details at the bottom of the photo');
    expect(tester.widget<Text>(find.textContaining(p.name)).style?.color, Colors.white);
    expect(find.byIcon(Icons.favorite_rounded), findsNothing);
    expect(find.byIcon(Icons.heart_broken_rounded), findsNothing);
  });

  testWidgets('dragging to like shows a heart; to pass, a broken heart', (tester) async {
    await tester.pumpWidget(card(like: 1));
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    await tester.pumpWidget(card(pass: 0.8));
    expect(find.byIcon(Icons.heart_broken_rounded), findsOneWidget);
  });
}
