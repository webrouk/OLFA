import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { DEFAULT_WELCOME, parseWelcome, PLAN_TIERS, welcomeProblems, withWelcome } from '../../src/domain/plan-tiers';

const lim = (n: number) => (n === -1 ? Infinity : n);

describe('plans (v0.61): Free and Premium', () => {
  test('only two plans', () => assert.deepEqual(Object.keys(PLAN_TIERS), ['FREE', 'PREMIUM']));
  test('v0.62: conversations, voice notes and undos are unlimited on every plan', () => {
    for (const k of ['daily_undos', 'visible_conversations', 'voice_notes_per_conversation'] as const) {
      assert.equal(PLAN_TIERS.FREE[k], -1, k);
      assert.equal(PLAN_TIERS.PREMIUM[k], -1, k);
    }
  });
  test('every other number is higher on Premium', () => {
    for (const k of ['daily_likes', 'daily_messages', 'monthly_compliments', 'daily_exposure'] as const) {
      assert.ok(lim(PLAN_TIERS.FREE[k]) < lim(PLAN_TIERS.PREMIUM[k]), `${k} free<premium`);
    }
    assert.ok(PLAN_TIERS.FREE.boost_interval_hours > PLAN_TIERS.PREMIUM.boost_interval_hours, 'boosts come more often on Premium');
  });
  test('Premium includes every feature, never ads, and limits high enough not to be felt', () => {
    for (const k of ['advanced_filters', 'search_outside_country', 'see_who_liked_you', 'see_profile_viewers', 'incognito', 'priority_visibility'] as const) assert.equal(PLAN_TIERS.PREMIUM[k], true, k);
    assert.equal(PLAN_TIERS.PREMIUM.show_ads, false);
    assert.equal(PLAN_TIERS.PREMIUM.daily_likes, 150);
    assert.ok(PLAN_TIERS.PREMIUM.daily_likes >= 5 * PLAN_TIERS.FREE.daily_likes);
    assert.equal(PLAN_TIERS.PREMIUM.visible_conversations, -1);
  });
  test('Free stays usable every day', () => {
    assert.ok(PLAN_TIERS.FREE.daily_likes >= 20);
    assert.ok(PLAN_TIERS.FREE.daily_messages >= 3);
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
    assert.equal(withWelcome({ ...ent, dailyUndos: -1 }, DEFAULT_WELCOME, created, new Date('2026-12-02T00:00:00Z')).dailyUndos, -1);
  });
  test('0 days switches it off; bad settings fall back', () => {
    assert.equal(withWelcome(ent, { ...DEFAULT_WELCOME, days: 0 }, created, created).welcomeUntil, null);
    assert.deepEqual(parseWelcome({ days: 'x' }), DEFAULT_WELCOME);
    assert.deepEqual(welcomeProblems({ ...DEFAULT_WELCOME }), []);
    assert.equal(welcomeProblems({ ...DEFAULT_WELCOME, days: 200 }).length, 1);
  });
});
