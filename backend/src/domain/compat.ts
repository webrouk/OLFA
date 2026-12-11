/**
 * In-chat compatibility questions: scoring.
 *
 * Each person answers the questions for their gender. Answers are compared per
 * TOPIC (a men's and a women's version of a question share a topic and use the
 * same value scale). Every topic has a weight; the score is the weighted mean
 * of per-topic agreement, 0–100. The result only exists once BOTH people have
 * answered everything (also enforced by the database).
 */

export type CompatDomain = 'FINANCE' | 'FUTURE' | 'FAMILY_ROLES' | 'LIFESTYLE' | 'MARRIAGE';
export const COMPAT_DOMAINS: readonly CompatDomain[] = ['FINANCE', 'FUTURE', 'FAMILY_ROLES', 'LIFESTYLE', 'MARRIAGE'];

export interface CompatOption {
  key: string;
  value: number; // whole number 0..10
}

export interface CompatQuestionDef {
  id: string;
  topic: string;
  domain: CompatDomain;
  weight: number; // 1..10
  scoring: 'SCALE' | 'MATCH';
  options: CompatOption[];
  /** CORE: what a marriage rests on (money, children, work, faith, roles) · SECONDARY: everyday preferences. */
  tier?: CompatTier;
}

export type CompatTier = 'CORE' | 'SECONDARY';
/** The overall score leans on the core: 70 % core, 30 % secondary (when both exist). */
export const CORE_SHARE = 0.7;
/** agreement ≥ this → a point of agreement; below DISCUSS_BELOW → to talk about (core topics: anything not agreed). */
export const AGREE_AT = 0.75;
export const DISCUSS_BELOW = 0.5;

export type TopicVerdict = 'AGREE' | 'DIFFER' | 'DISCUSS';

export interface TopicItem {
  topic: string;
  domain: CompatDomain;
  tier: CompatTier;
  weight: number;
  agreement: number; // 0..1
  verdict: TopicVerdict;
  /** each side's own question and option (revealed only once both finished) */
  a: { questionId: string; optionKey: string };
  b: { questionId: string; optionKey: string };
}

export interface CompatDomainScore {
  domain: CompatDomain;
  score: number; // 0..100
  topics: number;
}

export interface CompatOutcome {
  score: number; // 0..100
  /** core and secondary agreement separately (null when the round had none of that tier) */
  core: number | null;
  secondary: number | null;
  domains: CompatDomainScore[];
  /** every compared topic with its verdict, most important first inside each verdict */
  items: TopicItem[];
  /** Topics where both answered the same way (count). */
  agreed: number;
  /** Topics worth talking about: agreement below 50 %, strongest gaps first (topic keys). */
  talkAbout: string[];
}

/** Agreement on one topic, 0..1. SCALE: closeness on the shared value range; MATCH: same value. */
export function topicAgreement(scoring: 'SCALE' | 'MATCH', a: number, b: number, min: number, max: number): number {
  if (scoring === 'MATCH' || max <= min) return a === b ? 1 : 0;
  return 1 - Math.abs(a - b) / (max - min);
}

/**
 * Scores two people's answers. `mine`/`theirs` map questionId → optionKey for
 * each person's own question set. Topics answered by only one side are skipped.
 */
export function scoreCompat(
  questions: CompatQuestionDef[],
  answersA: Record<string, string>,
  answersB: Record<string, string>,
): CompatOutcome {
  const byId = new Map(questions.map((q) => [q.id, q]));
  type Side = { q: CompatQuestionDef; value: number; key: string };
  const sideOf = (answers: Record<string, string>) => {
    const out = new Map<string, Side>();
    for (const [qid, key] of Object.entries(answers)) {
      const q = byId.get(qid);
      const o = q?.options.find((x) => x.key === key);
      if (q && o) out.set(q.topic, { q, value: o.value, key });
    }
    return out;
  };
  const a = sideOf(answersA);
  const b = sideOf(answersB);
  const items: TopicItem[] = [];
  for (const [topic, sa] of a) {
    const sb = b.get(topic);
    if (!sb) continue;
    const values = [...sa.q.options, ...sb.q.options].map((o) => o.value);
    // a pair's weight is the mean of both versions' weights; a topic is core if either version is
    const weight = (sa.q.weight + sb.q.weight) / 2;
    const tier: CompatTier = sa.q.tier === 'CORE' || sb.q.tier === 'CORE' ? 'CORE' : 'SECONDARY';
    const scoring = sa.q.scoring === 'MATCH' || sb.q.scoring === 'MATCH' ? 'MATCH' : 'SCALE';
    const agreement = topicAgreement(scoring, sa.value, sb.value, Math.min(...values), Math.max(...values));
    const verdict: TopicVerdict = agreement >= AGREE_AT ? 'AGREE' : agreement < DISCUSS_BELOW || tier === 'CORE' ? 'DISCUSS' : 'DIFFER';
    items.push({ topic, domain: sa.q.domain, tier, weight, agreement, verdict, a: { questionId: sa.q.id, optionKey: sa.key }, b: { questionId: sb.q.id, optionKey: sb.key } });
  }
  return summarize(items);
}

/** Totals from compared topics (one round, or several rounds together for the overall picture). */
export function summarize(items: TopicItem[]): CompatOutcome {
  const mean = (xs: TopicItem[]) => {
    const w = xs.reduce((t, x) => t + x.weight, 0);
    return w > 0 ? xs.reduce((t, x) => t + x.weight * x.agreement, 0) / w : null;
  };
  const core = mean(items.filter((x) => x.tier === 'CORE'));
  const secondary = mean(items.filter((x) => x.tier === 'SECONDARY'));
  const overall = core != null && secondary != null ? CORE_SHARE * core + (1 - CORE_SHARE) * secondary : core ?? secondary ?? 0;
  const pct = (x: number | null) => (x == null ? null : Math.round(100 * x));
  const order = (x: TopicItem, y: TopicItem) => (x.tier === y.tier ? 0 : x.tier === 'CORE' ? -1 : 1) || y.weight - x.weight || x.agreement - y.agreement;
  const sorted = [...items].sort(order);
  const domains = COMPAT_DOMAINS.filter((d) => items.some((x) => x.domain === d)).map((d) => {
    const xs = items.filter((x) => x.domain === d);
    return { domain: d, score: pct(mean(xs)) ?? 0, topics: xs.length };
  });
  return {
    score: Math.round(100 * overall),
    core: pct(core),
    secondary: pct(secondary),
    domains,
    items: sorted,
    agreed: items.filter((x) => x.agreement === 1).length,
    talkAbout: sorted.filter((x) => x.verdict === 'DISCUSS').sort((x, y) => order(x, y) || x.agreement - y.agreement).slice(0, 3).map((x) => x.topic),
  };
}

/**
 * Continuous assessment: the next question set for a conversation — the
 * earliest released pack with enough topics never asked in this chat
 * (topics are never repeated across rounds).
 */
export function nextPack(
  packs: { id: number; releasedAt: Date }[],
  activeByPack: Map<number, string[]>, // pack → its active topics
  askedTopics: ReadonlySet<string>,
  now: Date,
  minTopics = 4,
): number | null {
  for (const p of [...packs].sort((x, y) => x.id - y.id)) {
    if (p.releasedAt > now) continue;
    const fresh = (activeByPack.get(p.id) ?? []).filter((t) => !askedTopics.has(t));
    if (new Set(fresh).size >= minTopics) return p.id;
  }
  return null;
}

/** Change between two rounds (overall and per domain), for the "how you've grown" view. */
export function trend(prev: { score: number; domains: CompatDomainScore[] } | null, cur: { score: number; domains: CompatDomainScore[] }) {
  if (!prev) return null;
  return {
    score: cur.score - prev.score,
    domains: cur.domains.filter((d) => prev.domains.some((p) => p.domain === d.domain)).map((d) => ({ domain: d.domain, change: d.score - prev.domains.find((p) => p.domain === d.domain)!.score })),
  };
}

/** Which question set a person answers: theirs by gender, plus the shared ones (picked at start). */
export function pickQuestionSets(active: { id: string; audience: 'ALL' | 'MALE' | 'FEMALE'; sortOrder: number }[]) {
  const sorted = [...active].sort((x, y) => x.sortOrder - y.sortOrder);
  return {
    male: sorted.filter((q) => q.audience !== 'FEMALE').map((q) => q.id),
    female: sorted.filter((q) => q.audience !== 'MALE').map((q) => q.id),
  };
}
