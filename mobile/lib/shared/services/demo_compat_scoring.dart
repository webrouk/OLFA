import '../models/models.dart';
import 'demo_compat_bank.dart';

/// Same scoring as the server (backend/src/domain/compat.ts), for demo mode:
/// answers are compared per topic; agreement = 1 − |a − b| / range; core and
/// secondary are weight-averaged apart and the total is 70 % core + 30 %
/// secondary. Verdicts: agree ≥ 75 %; below 50 % — or any core topic not
/// agreed — is something to talk about; the rest are differences.
({CompatResult result, List<CompatTopicView> topics}) demoCompare(Map<String, String> answersA, Map<String, String> answersB, {int round = 1}) {
  final byId = {for (final q in demoCompatBank) q.id: q};
  Map<String, (DemoCompatQuestion, int, String)> side(Map<String, String> answers) => {
        for (final e in answers.entries)
          if (byId[e.key] case final q?)
            for (final o in q.options)
              if ('o${o.$1}' == e.value) q.topic: (q, o.$1, e.value),
      };
  final a = side(answersA), b = side(answersB);
  final topics = <CompatTopicView>[];
  final topicOf = <CompatTopicView, String>{};
  final rows = <(CompatDomain, bool, double, double, String)>[]; // domain, core, weight, agreement, topic
  var agreed = 0;
  for (final MapEntry(key: topic, value: (qa, va, _)) in a.entries) {
    final other = b[topic];
    if (other == null) continue;
    final (qb, vb, _) = other;
    final values = [...qa.options.map((o) => o.$1), ...qb.options.map((o) => o.$1)];
    final min = values.reduce((x, y) => x < y ? x : y), max = values.reduce((x, y) => x > y ? x : y);
    final agreement = max <= min ? (va == vb ? 1.0 : 0.0) : 1 - (va - vb).abs() / (max - min);
    final w = (qa.weight + qb.weight) / 2;
    final core = qa.core || qb.core;
    if (va == vb) agreed++;
    rows.add((qa.domain, core, w, agreement, topic));
    final view = CompatTopicView(
      domain: qa.domain,
      core: core,
      agreement: (100 * agreement).round(),
      verdict: agreement >= 0.75 ? CompatVerdict.agree : (agreement < 0.5 || core ? CompatVerdict.discuss : CompatVerdict.differ),
      prompt: qa.prompt,
      mine: qa.options.firstWhere((o) => o.$1 == va).$2,
      theirs: qb.options.firstWhere((o) => o.$1 == vb).$2,
    );
    topics.add(view);
    topicOf[view] = topic;
  }
  double? mean(Iterable<(CompatDomain, bool, double, double, String)> xs) {
    final w = xs.fold(0.0, (t, x) => t + x.$3);
    return w > 0 ? xs.fold(0.0, (t, x) => t + x.$3 * x.$4) / w : null;
  }
  final core = mean(rows.where((r) => r.$2)), secondary = mean(rows.where((r) => !r.$2));
  final overall = core != null && secondary != null ? 0.7 * core + 0.3 * secondary : (core ?? secondary ?? 0);
  topics.sort((x, y) => x.core == y.core ? x.agreement.compareTo(y.agreement) : (x.core ? -1 : 1));
  final talk = [for (final t in topics.where((t) => t.verdict == CompatVerdict.discuss).take(3)) topicOf[t]!];
  return (
    result: CompatResult(
      score: (100 * overall).round(),
      round: round,
      core: core == null ? null : (100 * core).round(),
      secondary: secondary == null ? null : (100 * secondary).round(),
      at: DateTime.now(),
      agreed: agreed,
      talkAbout: talk,
      domains: [
        for (final d in CompatDomain.values)
          if (mean(rows.where((r) => r.$1 == d)) case final m?) CompatDomainScore(domain: d, score: (100 * m).round()),
      ],
    ),
    topics: topics,
  );
}

CompatResult scoreDemoCompat(Map<String, String> answersA, Map<String, String> answersB, {int round = 1}) => demoCompare(answersA, answersB, round: round).result;

/// The questions one person answers in a pack: shared ones plus their gender's version.
List<DemoCompatQuestion> demoQuestionsFor(Gender g, {int pack = 1}) =>
    demoCompatBank.where((q) => q.pack == pack && (q.audience == 'ALL' || q.audience == (g == Gender.male ? 'MALE' : 'FEMALE'))).toList();
