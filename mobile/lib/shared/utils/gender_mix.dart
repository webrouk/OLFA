import 'dart:math';

import '../models/models.dart';

/// "Interested in" (v0.61) — the same rule as the server
/// (backend/src/domain/gender-mix.ts): women → ~75 % women and 25 % men,
/// men → ~75 % men and 25 % women, both → a random mix. A balance, not a
/// wall: members of any gender can meet. The order inside each gender is kept;
/// when one gender runs out the page is filled with the other.
double womenShare(InterestedIn i) => switch (i) {
      InterestedIn.women => 0.75,
      InterestedIn.men => 0.25,
      InterestedIn.both => 0.5,
    };

/// What an account that has not chosen yet meant before v0.61.
InterestedIn defaultInterest(Gender? g) => switch (g) {
      Gender.male => InterestedIn.women,
      Gender.female => InterestedIn.men,
      null => InterestedIn.both,
    };

List<T> mixByGender<T>(List<T> items, Gender Function(T) genderOf, InterestedIn interestedIn, {int? limit, Random? random}) {
  final rnd = random ?? Random();
  final women = items.where((x) => genderOf(x) == Gender.female).toList();
  final men = items.where((x) => genderOf(x) != Gender.female).toList();
  final share = womenShare(interestedIn);
  final max = limit ?? items.length;
  final out = <T>[];
  var wi = 0, mi = 0, wCount = 0;
  while (out.length < max && (wi < women.length || mi < men.length)) {
    final gap = share * (out.length + 1) - wCount;
    var woman = gap >= 1 ? true : gap <= 0 ? false : rnd.nextDouble() < gap;
    if (woman && wi >= women.length) woman = false;
    if (!woman && mi >= men.length) woman = true;
    if (woman) {
      out.add(women[wi++]);
      wCount++;
    } else {
      out.add(men[mi++]);
    }
  }
  return out;
}
