import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:olfa/shared/models/models.dart';
import 'package:olfa/shared/utils/gender_mix.dart';

/// Same contract as backend/test/unit/gender-mix.test.ts.
void main() {
  List<(String, Gender)> people(int n, Gender g) => [for (var i = 0; i < n; i++) ('${g.name}$i', g)];
  int women(List<(String, Gender)> xs) => xs.where((x) => x.$2 == Gender.female).length;

  test('women → 15 of 20, men → 5 of 20, order kept inside each gender', () {
    for (var s = 1; s <= 30; s++) {
      final page = mixByGender([...people(40, Gender.male), ...people(40, Gender.female)], (x) => x.$2, InterestedIn.women, limit: 20, random: Random(s));
      expect(women(page), 15);
      expect(page.where((x) => x.$2 == Gender.female).map((x) => x.$1).toList(), people(15, Gender.female).map((x) => x.$1).toList());
    }
  });

  test('men → 75 % men; both → half and half', () {
    final m = mixByGender([...people(40, Gender.female), ...people(40, Gender.male)], (x) => x.$2, InterestedIn.men, limit: 20, random: Random(3));
    expect(20 - women(m), 15);
    final b = mixByGender([...people(40, Gender.female), ...people(40, Gender.male)], (x) => x.$2, InterestedIn.both, limit: 20, random: Random(3));
    expect(women(b), 10);
  });

  test('one gender runs out → filled with the other', () {
    final page = mixByGender([...people(3, Gender.female), ...people(30, Gender.male)], (x) => x.$2, InterestedIn.women, limit: 20);
    expect(page.length, 20);
    expect(women(page), 3);
  });

  test('older accounts meant the other gender', () {
    expect(defaultInterest(Gender.male), InterestedIn.women);
    expect(defaultInterest(Gender.female), InterestedIn.men);
  });
}
