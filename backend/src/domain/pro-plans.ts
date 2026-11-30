/**
 * Counselor plans — the rules in one place.
 *
 * Licensed professionals (psychologists, family counselors) never use
 * Discovery, likes or member search, and never see ads (ads run in Discovery
 * only). Their paid plans sell visibility and insight instead:
 *   - directory_boost  0 / 1 / 2: placed higher in the counselor directory
 *                      (boost first, then rating, then number of ratings);
 *   - featured_badge   a "Featured counselor" mark on their card and profile;
 *   - profile_insights profile views, unique visitors and paid requests over
 *                      the last 30 days (who looked is never shown).
 * A plan is for members or for professionals, never both; FREE is everyone's base.
 */

export type AccountKind = 'MEMBER' | 'PSYCHOLOGIST' | 'FAMILY_COUNSELOR';
export type Audience = 'MEMBER' | 'PROFESSIONAL';

export const isProfessional = (t: AccountKind | null | undefined): boolean => t === 'PSYCHOLOGIST' || t === 'FAMILY_COUNSELOR';

/** May an account of this type hold this plan? (Also a DB trigger, P0076.) */
export function planFitsAccount(audience: Audience, accountType: AccountKind | null | undefined): boolean {
  if (!accountType) return true; // not chosen yet: nothing to buy before sign-up ends anyway
  return (audience === 'PROFESSIONAL') === isProfessional(accountType);
}

/** Which plan audience an account type shops in. */
export const audienceOf = (t: AccountKind | null | undefined): Audience => (isProfessional(t) ? 'PROFESSIONAL' : 'MEMBER');

/** How the directory is ordered. Every order ends with the counselor id so pages never overlap. */
export const DIRECTORY_SORTS = ['recommended', 'rating', 'experience'] as const;
export type DirectorySort = (typeof DIRECTORY_SORTS)[number];

/** Directory page cursor: the last row's sort key. */
export interface DirectoryKey {
  boost: number;
  rating: number;
  count: number;
  years: number;
  id: string;
}

/** The key columns of each order (all descending, then the id ascending). */
export function directoryKeyOf(sort: DirectorySort, k: DirectoryKey): number[] {
  switch (sort) {
    case 'rating':
      return [k.rating, k.count];
    case 'experience':
      return [k.years, k.rating];
    default:
      return [k.boost, k.rating, k.count]; // counselor plans first (Premium, Plus), then rating
  }
}

export function encodeDirectoryCursor(sort: DirectorySort, k: DirectoryKey): string {
  return Buffer.from(`${sort}|${k.boost}|${k.rating}|${k.count}|${k.years}|${k.id}`).toString('base64url');
}

/** Lenient: a bad cursor, or one from another order, restarts from the top instead of failing. */
export function decodeDirectoryCursor(s: string | undefined, sort: DirectorySort = 'recommended'): DirectoryKey | null {
  if (!s) return null;
  const parts = Buffer.from(s, 'base64url').toString('utf8').split('|');
  if (parts.length !== 6 || parts[0] !== sort) return null;
  const [, b, r, c, y, id] = parts;
  const boost = Number(b), rating = Number(r), count = Number(c), years = Number(y);
  if (![0, 1, 2].includes(boost) || !Number.isFinite(rating) || rating < 0 || rating > 5 || !Number.isInteger(count) || count < 0 || !Number.isInteger(years) || years < 0 || years > 80) return null;
  if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
  return { boost, rating, count, years, id };
}

/** The directory order as a comparator (tests mirror the SQL with it). */
export function compareDirectory(a: DirectoryKey, b: DirectoryKey, sort: DirectorySort = 'recommended'): number {
  const ka = directoryKeyOf(sort, a), kb = directoryKeyOf(sort, b);
  for (let i = 0; i < ka.length; i++) if (ka[i] !== kb[i]) return kb[i] - ka[i];
  return a.id < b.id ? -1 : a.id > b.id ? 1 : 0;
}

/** Insights over the last 30 days; conversion is requests per unique visitor (0–1, 2 decimals). */
export function insightsSummary(views: number, uniqueVisitors: number, requests: number) {
  const conversion = uniqueVisitors > 0 ? Math.round(Math.min(1, requests / uniqueVisitors) * 100) / 100 : 0;
  return { days: 30, views, uniqueVisitors, requests, conversion };
}
