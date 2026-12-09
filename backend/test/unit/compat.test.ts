import { test } from 'node:test';
import assert from 'node:assert/strict';
import { pickQuestionSets, scoreCompat, topicAgreement, type CompatQuestionDef } from '../../src/domain/compat';

const opts = (n: number) => Array.from({ length: n }, (_, v) => ({ key: `o${v}`, value: v }));
const Q: CompatQuestionDef[] = [
  { id: 'budget', topic: 'fin_budget', domain: 'FINANCE', weight: 4, scoring: 'SCALE', options: opts(5) },
  { id: 'work_m', topic: 'fut_work', domain: 'FUTURE', weight: 5, scoring: 'SCALE', options: opts(4) },
  { id: 'work_f', topic: 'fut_work', domain: 'FUTURE', weight: 5, scoring: 'SCALE', options: opts(4) },
  { id: 'dec', topic: 'fam_decisions', domain: 'FAMILY_ROLES', weight: 4, scoring: 'MATCH', options: opts(2) },
];

test('topic agreement: scale distance and exact match', () => {
  assert.equal(topicAgreement('SCALE', 0, 4, 0, 4), 0);
  assert.equal(topicAgreement('SCALE', 2, 2, 0, 4), 1);
  assert.equal(topicAgreement('SCALE', 1, 2, 0, 4), 0.75);
  assert.equal(topicAgreement('MATCH', 1, 2, 0, 4), 0);
});

test('identical answers → 100; men and women versions compared by topic', () => {
  const r = scoreCompat(Q, { budget: 'o1', work_m: 'o2', dec: 'o1' }, { budget: 'o1', work_f: 'o2', dec: 'o1' });
  assert.equal(r.score, 100);
  assert.equal(r.agreed, 3);
  assert.deepEqual(r.domains.map((d) => d.domain), ['FINANCE', 'FUTURE', 'FAMILY_ROLES']);
  assert.deepEqual(r.talkAbout, []);
});

test('weighted mean and talking points', () => {
  // budget 0 vs 4 → 0 (w4); work 3 vs 3 → 1 (w5); decisions differ → 0 (w4) ⇒ 5/13 = 38 %
  const r = scoreCompat(Q, { budget: 'o0', work_m: 'o3', dec: 'o0' }, { budget: 'o4', work_f: 'o3', dec: 'o1' });
  assert.equal(r.score, 38);
  assert.deepEqual(r.talkAbout.sort(), ['fam_decisions', 'fin_budget']);
  assert.equal(r.domains.find((d) => d.domain === 'FUTURE')!.score, 100);
});

test('topics only one side answered are skipped; unknown option keys ignored', () => {
  const r = scoreCompat(Q, { budget: 'o2', dec: 'zz' }, { budget: 'o2', work_f: 'o0' });
  assert.equal(r.score, 100);
  assert.equal(r.domains.length, 1);
});

test('question sets per gender keep the bank order', () => {
  const s = pickQuestionSets([
    { id: 'b', audience: 'ALL', sortOrder: 20 },
    { id: 'm', audience: 'MALE', sortOrder: 10 },
    { id: 'f', audience: 'FEMALE', sortOrder: 11 },
    { id: 'a', audience: 'ALL', sortOrder: 0 },
  ]);
  assert.deepEqual(s.male, ['a', 'm', 'b']);
  assert.deepEqual(s.female, ['a', 'f', 'b']);
});

// ── v0.51: core vs secondary, verdicts, rounds ──
import { nextPack, summarize, trend } from '../../src/domain/compat';

const opt = (n: number) => Array.from({ length: n }, (_, i) => ({ key: `o${i}`, value: i }));
const Q2: CompatQuestionDef[] = [
  { id: 'kids', topic: 'kids', domain: 'FUTURE', weight: 5, scoring: 'SCALE', options: opt(5), tier: 'CORE' },
  { id: 'faith', topic: 'faith', domain: 'LIFESTYLE', weight: 5, scoring: 'MATCH', options: opt(3), tier: 'CORE' },
  { id: 'trip', topic: 'trip', domain: 'LIFESTYLE', weight: 2, scoring: 'SCALE', options: opt(5), tier: 'SECONDARY' },
  { id: 'food', topic: 'food', domain: 'LIFESTYLE', weight: 2, scoring: 'SCALE', options: opt(5), tier: 'SECONDARY' },
];

test('core and secondary are scored apart; the total leans 70 % on the core', () => {
  const r = scoreCompat(Q2, { kids: 'o2', faith: 'o1', trip: 'o0', food: 'o0' }, { kids: 'o2', faith: 'o1', trip: 'o4', food: 'o4' });
  assert.equal(r.core, 100);
  assert.equal(r.secondary, 0);
  assert.equal(r.score, 70);
});

test('verdicts: agreement, difference, and core gaps always go to "talk about"', () => {
  const r = scoreCompat(Q2, { kids: 'o0', faith: 'o0', trip: 'o0', food: 'o0' }, { kids: 'o1', faith: 'o1', trip: 'o2', food: 'o0' });
  const v = Object.fromEntries(r.items.map((x) => [x.topic, x.verdict]));
  assert.deepEqual(v, { kids: 'AGREE', faith: 'DISCUSS', trip: 'DIFFER', food: 'AGREE' }); // kids 0.75 · faith MATCH miss (core) · trip 0.5
  assert.deepEqual(r.talkAbout, ['faith']);
  assert.equal(r.items[0].tier, 'CORE'); // core topics first
});

test('answers stay attached to each side (for the shared report)', () => {
  const r = scoreCompat(Q2, { kids: 'o3' }, { kids: 'o1' });
  assert.deepEqual([r.items[0].a.optionKey, r.items[0].b.optionKey], ['o3', 'o1']);
});

test('the overall picture combines every round', () => {
  const r1 = scoreCompat(Q2, { kids: 'o2', trip: 'o0' }, { kids: 'o2', trip: 'o4' });
  const r2 = scoreCompat(Q2, { faith: 'o1', food: 'o1' }, { faith: 'o1', food: 'o1' });
  const all = summarize([...r1.items, ...r2.items]);
  assert.equal(all.core, 100);
  assert.equal(all.secondary, 50);
  assert.equal(all.score, 85);
});

test('next pack: released, with enough topics never asked in this chat', () => {
  const now = new Date('2026-12-09T00:00:00Z');
  const packs = [{ id: 1, releasedAt: new Date('2026-01-01') }, { id: 2, releasedAt: new Date('2026-06-01') }, { id: 3, releasedAt: new Date('2027-01-01') }];
  const byPack = new Map([[1, ['a', 'b', 'c', 'd']], [2, ['e', 'f', 'g', 'h', 'a']], [3, ['i', 'j', 'k', 'l']]]);
  assert.equal(nextPack(packs, byPack, new Set(), now), 1);
  assert.equal(nextPack(packs, byPack, new Set(['a', 'b', 'c', 'd']), now), 2);
  assert.equal(nextPack(packs, byPack, new Set(['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h']), now), null); // pack 3 not released yet
});

test('trend between rounds', () => {
  const t = trend({ score: 70, domains: [{ domain: 'FINANCE', score: 60, topics: 2 }] }, { score: 78, domains: [{ domain: 'FINANCE', score: 80, topics: 3 }, { domain: 'FUTURE', score: 50, topics: 1 }] });
  assert.deepEqual(t, { score: 8, domains: [{ domain: 'FINANCE', change: 20 }] });
  assert.equal(trend(null, { score: 1, domains: [] }), null);
});
