import { describe, expect, it } from 'vitest';
import { accrueBoostCredits, applyExposure, maxBoostCredits, rescheduleOnPlanChange } from '../../src/domain/boosts';

const t0 = new Date('2026-12-01T00:00:00Z');
const at = (h: number) => new Date(t0.getTime() + h * 3_600_000);

describe('boost credits', () => {
  it('first visit grants one credit now', () => {
    const r = accrueBoostCredits(null, t0, 48, 72);
    expect(r.grants).toEqual([t0]);
    expect(r.nextGrantAt).toEqual(at(48));
  });
  it('Free: one every 48 h, at most 2 held', () => {
    // t=0 already granted; at t=50 the 48 h credit arrives
    const r = accrueBoostCredits(at(48), at(50), 48, 72);
    expect(r.grants).toEqual([at(48)]);
    expect(r.nextGrantAt).toEqual(at(96));
    expect(maxBoostCredits(48, 72)).toBe(2);
  });
  it('one a day: 3 at most; every 12 h: 6', () => {
    expect(maxBoostCredits(24, 72)).toBe(3);
    expect(maxBoostCredits(12, 72)).toBe(6);
  });
  it('Premium: missed grants are caught up exactly, expired ones skipped', () => {
    // last scheduled at t=12, user comes back at t=100: grants at 36..96 are alive (> 28), 12 and 24 are expired
    const r = accrueBoostCredits(at(12), at(100), 12, 72);
    expect(r.grants).toEqual([at(36), at(48), at(60), at(72), at(84), at(96)]);
    expect(r.grants.length).toBe(maxBoostCredits(12, 72));
    expect(r.nextGrantAt).toEqual(at(108));
  });
  it('a long absence creates no backlog and keeps the schedule aligned', () => {
    const r = accrueBoostCredits(at(24), at(24 * 365 + 5), 24, 72);
    expect(r.grants.length).toBe(3);
    expect(r.grants.every((g) => (g.getTime() - t0.getTime()) % (24 * 3_600_000) === 0)).toBe(true);
    expect(r.nextGrantAt!.getTime() > at(24 * 365 + 5).getTime()).toBe(true);
  });
  it('is idempotent: accruing twice gives nothing new', () => {
    const a = accrueBoostCredits(at(12), at(40), 12, 72);
    const b = accrueBoostCredits(a.nextGrantAt, at(40), 12, 72);
    expect(b.grants).toEqual([]);
  });
  it('a plan with no boosts earns none', () => {
    expect(accrueBoostCredits(null, t0, 0, 72).grants).toEqual([]);
  });
  it('upgrade brings the next credit closer; downgrade keeps it', () => {
    expect(rescheduleOnPlanChange(at(48), t0, 12)).toEqual(at(12));
    expect(rescheduleOnPlanChange(at(10), t0, 48)).toEqual(at(10));
  });
});

describe('exposure tiers', () => {
  const ids = ['a', 'b', 'c', 'd', 'e', 'f'];
  it('boosted first (capped), then within share, then over share — stable', () => {
    const out = applyExposure(ids, (x) => x, {
      boosted: new Set(['e', 'f']),
      shown24h: new Map([['a', 80], ['c', 10]]),
      dailyShare: new Map([['a', 50], ['b', 50], ['c', 50], ['d', 50], ['e', 50], ['f', 50]]),
    }, 1);
    // e boosted (cap 1); f falls back to its place; a is over its share
    expect(out).toEqual(['e', 'b', 'c', 'd', 'f', 'a']);
  });
  it('nobody is dropped', () => {
    const out = applyExposure(ids, (x) => x, { boosted: new Set(ids), shown24h: new Map(), dailyShare: new Map() }, 3);
    expect([...out].sort()).toEqual(ids);
  });
});
