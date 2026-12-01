/**
 * Boosts and fair exposure — pure rules, no I/O.
 *
 * Boost credits
 *   Each plan earns one credit every `intervalHours` (Free 48 h, Plus 24 h,
 *   Premium 12 h — admin-editable plan feature `boost_interval_hours`). Every
 *   credit lives `expiryHours` (72 h = 3 days) from the moment it was earned;
 *   unused credits add up until they expire, so at most
 *   ceil(expiry / interval) are ever held (Free 2, Plus 3, Premium 6).
 *   Credits are granted lazily (on read or use) at their exact schedule
 *   times, so the result is the same whenever it is computed.
 *
 * Exposure
 *   Every member has a daily exposure share: how many times the profile is
 *   shown in Explore per rolling 24 h at normal priority (plan feature
 *   `daily_exposure`). Within the order a viewer asked for (nearest / best
 *   match) profiles are placed in three tiers:
 *     0. boosted right now (at most `maxBoostedPerPage` per page, then they
 *        drop back to their normal place),
 *     1. still within their daily share,
 *     2. over their share (still shown, just after everyone else).
 *   So nobody disappears, popular profiles don't take all the attention, and
 *   a boost is a short, measurable burst on top.
 */

const H = 3_600_000;

export type AccrualResult = { grants: Date[]; nextGrantAt: Date | null };

/**
 * Credits earned up to `now`. `nextGrantAt` null = never accrued (first visit:
 * one credit right away). `intervalHours` ≤ 0 = this plan earns none.
 * Grants that would already be expired are skipped (no backlog after a long
 * absence), and the loop is bounded by the expiry window.
 */
export function accrueBoostCredits(nextGrantAt: Date | null, now: Date, intervalHours: number, expiryHours: number): AccrualResult {
  if (!(intervalHours > 0) || !(expiryHours > 0)) return { grants: [], nextGrantAt };
  const step = intervalHours * H;
  const life = expiryHours * H;
  let next = nextGrantAt ? nextGrantAt.getTime() : now.getTime();
  const t = now.getTime();
  // jump over grants that expired long ago, keeping the schedule aligned
  if (next + life <= t) next += Math.floor((t - life - next) / step + 1) * step;
  const grants: Date[] = [];
  while (next <= t) {
    if (next + life > t) grants.push(new Date(next));
    next += step;
  }
  return { grants, nextGrantAt: new Date(next) };
}

/** After a plan change: an upgrade brings the next credit closer, a downgrade never delays one already scheduled. */
export function rescheduleOnPlanChange(nextGrantAt: Date, now: Date, intervalHours: number): Date {
  if (!(intervalHours > 0)) return nextGrantAt;
  const soonest = new Date(now.getTime() + intervalHours * H);
  return nextGrantAt > soonest ? soonest : nextGrantAt;
}

/** The most credits a plan can hold at once. */
export const maxBoostCredits = (intervalHours: number, expiryHours: number) => (intervalHours > 0 && expiryHours > 0 ? Math.ceil(expiryHours / intervalHours) : 0);

export type ExposureInfo = {
  /** members boosted right now */
  boosted: ReadonlySet<string>;
  /** times shown in Explore during the last 24 h */
  shown24h: ReadonlyMap<string, number>;
  /** daily share per member (missing = no cap) */
  dailyShare: ReadonlyMap<string, number>;
};

/**
 * Re-orders an already sorted list (nearest / best match) into the exposure
 * tiers, keeping the viewer's order inside each tier (stable).
 */
export function applyExposure<T>(sorted: readonly T[], idOf: (x: T) => string, info: ExposureInfo, maxBoostedPerPage = 3): T[] {
  const boosted: T[] = [];
  const within: T[] = [];
  const over: T[] = [];
  for (const x of sorted) {
    const id = idOf(x);
    if (info.boosted.has(id) && boosted.length < maxBoostedPerPage) {
      boosted.push(x);
      continue;
    }
    const share = info.dailyShare.get(id);
    const shown = info.shown24h.get(id) ?? 0;
    (share == null || shown < share ? within : over).push(x);
  }
  return [...boosted, ...within, ...over];
}
