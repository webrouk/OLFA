import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { DEFAULT_WELCOME, parseWelcome, PLAN_TIERS, welcomeProblems, withWelcome } from '../../src/domain/plan-tiers';

const lim = (n: number) => (n === -1 ? Infinity : n);

describe('plan ladder (v0.33)', () => {
  test('every number climbs Free < Plus < Premium', () => {
    for (const k of ['daily_likes', 'daily_messages', 'daily_undos', 'monthly_compliments', 'visible_conversations', 'voice_notes_per_conversation', 'daily_exposure'] as const) {
      assert.ok(lim(PLAN_TIERS.FREE[k]) < lim(PLAN_TIERS.PLUS[k]), `${k} free<plus`);
      assert.ok(lim(PLAN_TIERS.PLUS[k]) < lim(PLAN_TIERS.PREMIUM[k]), `${k} plus<premium`);
    }
    // boosts come more often on higher plans
    assert.ok(PLAN_TIERS.FREE.boost_interval_hours > PLAN_TIERS.PLUS.boost_interval_hours);
    assert.ok(PLAN_TIERS.PLUS.boost_interval_hours > PLAN_TIERS.PREMIUM.boost_interval_hours);
  });
  test('Premium is far ahead of Plus, Plus well ahead of Free', () => {
    assert.ok(PLAN_TIERS.PREMIUM.daily_likes >= 4 * PLAN_TIERS.PLUS.daily_likes);
    assert.ok(PLAN_TIERS.PLUS.daily_likes >= 4 * PLAN_TIERS.FREE.daily_likes);
    // Premium-only features
    for (const k of ['see_profile_viewers', 'incognito', 'priority_visibility'] as const) assert.equal(PLAN_TIERS.PLUS[k], false, k), assert.equal(PLAN_TIERS.PREMIUM[k], true, k);
    // paid plans never show ads
    assert.equal(PLAN_TIERS.PLUS.show_ads, false);
    assert.equal(PLAN_TIERS.PREMIUM.show_ads, false);
  });
  test('Free stays usable every day', () => {
    assert.ok(PLAN_TIERS.FREE.daily_likes >= 20);
    assert.ok(PLAN_TIERS.FREE.daily_messages >= 3);
    assert.ok(PLAN_TIERS.FREE.daily_undos >= 1);
  });
});

describe('Free welcome period', () => {
  const ent = { dailyLikes: 25, dailyMessages: 3, dailyUndos: 1, monthlyCompliments: 5 };
  const created = new Date('2026-12-01T00:00:00Z');
  test('raises the limits during the first days', () => {
    const r = withWelcome(ent, DEFAULT_WELCOME, created, new Date('2026-12-05T00:00:00Z'));
    assert.equal(r.dailyLikes, 50);
    assert.equal(r.dailyMessages, 5);
    assert.equal(r.welcomeUntil?.toISOString(), '2026-12-15T00:00:00.000Z');
  });
  test('ends after the period, and never lowers a limit', () => {
    assert.equal(withWelcome(ent, DEFAULT_WELCOME, created, new Date('2026-12-16T00:00:00Z')).welcomeUntil, null);
    const r = withWelcome({ ...ent, dailyLikes: 80 }, DEFAULT_WELCOME, created, new Date('2026-12-02T00:00:00Z'));
    assert.equal(r.dailyLikes, 80);
  });
  test('0 days switches it off; bad settings fall back', () => {
    assert.equal(withWelcome(ent, { ...DEFAULT_WELCOME, days: 0 }, created, created).welcomeUntil, null);
    assert.deepEqual(parseWelcome({ days: 'x' }), DEFAULT_WELCOME);
    assert.deepEqual(welcomeProblems({ ...DEFAULT_WELCOME }), []);
    assert.equal(welcomeProblems({ ...DEFAULT_WELCOME, days: 200 }).length, 1);
  });
});
