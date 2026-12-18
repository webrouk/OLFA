/**
 * Subscription management rules shared by the dashboard API and the daily sweep.
 *
 * Prices: App Store / Google Play set the price the user pays. The dashboard
 * keeps a reference price per store product (shown in the dashboard, and in the
 * app only when the store price can't be loaded) — never charged.
 */

export const DURATIONS = [7, 30, 60, 90, 180, 365] as const;
export type Duration = (typeof DURATIONS)[number];

/** App Store product ids: letters, digits, dots, underscores. Google: lowercase, digits, dots, underscores, starting with a letter or digit. */
export function validProductId(provider: 'APPLE' | 'GOOGLE', id: string): boolean {
  if (provider === 'APPLE') return /^[A-Za-z0-9._]{1,100}$/.test(id);
  return /^[a-z0-9][a-z0-9._]{0,99}$/.test(id);
}

export interface PriceInput {
  referencePriceMinor: number | null;
  currency: string | null;
}

/** Both set or both empty; a whole number of minor units; an ISO 4217 code. */
export function validPrice(p: PriceInput): boolean {
  if (p.referencePriceMinor === null && p.currency === null) return true;
  if (p.referencePriceMinor === null || p.currency === null) return false;
  return Number.isInteger(p.referencePriceMinor) && p.referencePriceMinor >= 0 && p.referencePriceMinor <= 100_000_000 && /^[A-Z]{3}$/.test(p.currency);
}

export type SubStatus = 'ACTIVE' | 'GRACE_PERIOD' | 'BILLING_RETRY' | 'ON_HOLD' | 'PAUSED' | 'CANCELLED' | 'EXPIRED' | 'REFUNDED' | 'REVOKED' | 'PENDING';

/**
 * Safety net for when a store notification never arrives. Access already ends
 * at `expiresAt` (entitlements read the date); this only corrects the stored
 * status for the dashboard and sends the "expired" notice once.
 *  - auto-renewing ACTIVE: a day's slack for a late renewal notice → EXPIRED
 *  - CANCELLED (auto-renew off): an hour → EXPIRED
 *  - GRACE_PERIOD past its grace end: → BILLING_RETRY (no access; the store keeps retrying)
 * A later store notice still wins (it re-reads the store and overwrites).
 */
export function sweepStatus(s: { status: SubStatus; expiresAt: Date; graceUntil: Date | null; autoRenew: boolean }, now: Date): SubStatus | null {
  const ago = (ms: number) => now.getTime() - ms;
  if (s.status === 'ACTIVE' && s.expiresAt.getTime() < ago(s.autoRenew ? 86_400_000 : 3_600_000)) return 'EXPIRED';
  if (s.status === 'CANCELLED' && s.expiresAt.getTime() < ago(3_600_000)) return 'EXPIRED';
  if (s.status === 'GRACE_PERIOD' && (s.graceUntil ?? s.expiresAt).getTime() < ago(3_600_000)) return 'BILLING_RETRY';
  return null;
}

/** Statuses in which the user currently has the plan's features. */
export const ENTITLED: SubStatus[] = ['ACTIVE', 'GRACE_PERIOD', 'CANCELLED'];
