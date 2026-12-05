/**
 * Location & country scope for discovery. Pure functions — unit-tested.
 *
 * Privacy: coordinates are rounded to 2 decimals (~1.1 km) before they are
 * stored, and only a rounded distance ever leaves the server.
 */

export const roundCoord = (x: number) => Math.round(x * 100) / 100;

export function haversineKm(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const r = (d: number) => (d * Math.PI) / 180;
  const a = Math.sin(r(lat2 - lat1) / 2) ** 2 + Math.cos(r(lat1)) * Math.cos(r(lat2)) * Math.sin(r(lng2 - lng1) / 2) ** 2;
  return 2 * 6371 * Math.asin(Math.sqrt(a));
}

/**
 * Distance shown to users, in steps — never an exact number, so moving one's own
 * reported position around cannot triangulate where someone lives:
 * 2 · 5 · 10 km, then every 5 km up to 50, every 10 km up to 200, every 50 km
 * up to 500; hidden beyond 500 km.
 */
export function publicDistanceKm(km: number | null | undefined, candidateSharesLocation: boolean): number | null {
  if (km == null || !candidateSharesLocation || km > 500) return null;
  if (km <= 2) return 2;
  if (km <= 5) return 5;
  if (km <= 10) return 10;
  const step = km <= 50 ? 5 : km <= 200 ? 10 : 50;
  return Math.ceil(km / step) * step;
}

/**
 * Is a new reported position believable after the previous one? Faster than an
 * airliner (1,000 km/h) over more than 300 km is refused; so are mock/test
 * positions and the null island (0, 0).
 */
export function locationProblem(
  next: { lat: number; lng: number; mocked?: boolean },
  prev: { lat: number | null; lng: number | null; at: Date | null } | null,
  now: Date,
): 'mocked' | 'null_island' | 'impossible_travel' | null {
  if (next.mocked) return 'mocked';
  if (Math.abs(next.lat) < 0.01 && Math.abs(next.lng) < 0.01) return 'null_island';
  if (prev && prev.lat != null && prev.lng != null && prev.at) {
    const km = haversineKm(prev.lat, prev.lng, next.lat, next.lng);
    const hours = Math.max((now.getTime() - prev.at.getTime()) / 3_600_000, 1 / 60);
    if (km > 300 && km / hours > 1000) return 'impossible_travel';
  }
  return null;
}

/**
 * Which country to record: the device's reverse-geocoded country is kept only
 * when another independent signal agrees (the network's country, the phone
 * number's country, or the country already on file); otherwise none is stored
 * and the coordinates alone count.
 */
export function trustedCountry(claimed: string | undefined, signals: { ip?: string | null; phone?: string | null; previous?: string | null }): string | null {
  if (!claimed) return null;
  const c = claimed.toUpperCase();
  return [signals.ip, signals.phone, signals.previous].some((x) => x && x.toUpperCase() === c) ? c : null;
}

/** 0 ≤10 km · 1 ≤50 km · 2 ≤200 km · 3 same country · 4 other country. */
export function proximityTier(km: number | null | undefined, sameCountry: boolean): number {
  if (km != null) {
    if (km <= 10) return 0;
    if (km <= 50) return 1;
    if (km <= 200 && sameCountry) return 2;
  }
  return sameCountry ? 3 : 4;
}

export interface ScopeInput {
  /** Where the viewer is now (detected), falling back to residence. */
  homeCountry: string;
  /** Explicit filter from the request, if any. */
  requestedCountry?: string | null;
  /** Several countries at once (chosen one by one, or a language group expanded). */
  requestedCountries?: readonly string[];
  /** Saved partner preferences. */
  prefSameCountryOnly: boolean;
  prefCountries: string[];
  /** Feature entitlement `search_outside_country`. */
  canSearchOutside: boolean;
}

export type Scope = { ok: true; countries: string[] | null } | { ok: false; reason: 'outside_country_requires_plan' };

/**
 * Which countries discovery may return. Free plans stay inside the viewer's
 * own country; asking for another country is refused (the app shows the
 * upgrade sheet), never silently widened.
 */
export function discoveryScope(i: ScopeInput): Scope {
  const home = i.homeCountry.toUpperCase();
  const asked = [...new Set([...(i.requestedCountry ? [i.requestedCountry] : []), ...(i.requestedCountries ?? [])].map((c) => c.toUpperCase()))];
  if (!i.canSearchOutside) {
    // Free: only the viewer's own country; asking for any other is refused, never widened or narrowed silently.
    if (asked.some((c) => c !== home)) return { ok: false, reason: 'outside_country_requires_plan' };
    return { ok: true, countries: [home] };
  }
  let countries: string[] | null = null;
  if (i.prefSameCountryOnly) countries = [home];
  else if (i.prefCountries.length) countries = i.prefCountries.map((c) => c.toUpperCase());
  // A search narrows the saved preferences; it never widens them.
  if (asked.length) countries = countries ? countries.filter((c) => asked.includes(c)) : asked;
  return { ok: true, countries };
}

export interface Placed<T> {
  item: T;
  score: number;
  distanceKm: number | null;
  countryCode: string;
}

/** "Nearest" ordering: proximity tier first, then compatibility, stable. */
export function sortNearest<T>(rows: Placed<T>[], homeCountry: string): Placed<T>[] {
  return rows
    .map((r, i) => ({ r, i, t: proximityTier(r.distanceKm, r.countryCode === homeCountry) }))
    .sort((a, b) => a.t - b.t || b.r.score - a.r.score || (a.r.distanceKm ?? 1e9) - (b.r.distanceKm ?? 1e9) || a.i - b.i)
    .map((x) => x.r);
}
