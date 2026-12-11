/**
 * Store prices per storefront. Prices are set in App Store Connect and Google
 * Play Console from one base country; Apple and Google convert them to every
 * storefront's currency (exchange rates, local taxes, local price patterns).
 * Meetedia never sets or edits a price: it copies what the stores publish and, in
 * the app, always shows the price the store itself returns for the buyer.
 */

/** ISO 4217 minor units for currencies that do not use 2. */
const EXPONENT: Record<string, number> = {
  BIF: 0, CLP: 0, DJF: 0, GNF: 0, ISK: 0, JPY: 0, KMF: 0, KRW: 0, PYG: 0, RWF: 0, UGX: 0, UYI: 0, VND: 0, VUV: 0, XAF: 0, XOF: 0, XPF: 0,
  BHD: 3, IQD: 3, JOD: 3, KWD: 3, LYD: 3, OMR: 3, TND: 3,
};
export const currencyExponent = (currency: string) => EXPONENT[currency.toUpperCase()] ?? 2;

/** "39.99" in AED → 3999; "4.500" in KWD → 4500; "1200" in JPY → 1200. Null if not a price. */
export function decimalToMinor(amount: string, currency: string): number | null {
  const m = /^(\d+)(?:\.(\d+))?$/.exec(amount.trim());
  if (!m) return null;
  const e = currencyExponent(currency);
  const frac = (m[2] ?? '').padEnd(e, '0');
  if (frac.length > e && /[1-9]/.test(frac.slice(e))) return null; // more precision than the currency has
  const minor = Number(m[1]) * 10 ** e + Number(frac.slice(0, e) || '0');
  return Number.isSafeInteger(minor) && minor > 0 ? minor : null;
}

/** Google Play Money {units, nanos} → minor units of its currency. */
export function googleMoneyToMinor(p: { currencyCode: string; units?: string | number; nanos?: number }): number | null {
  const e = currencyExponent(p.currencyCode);
  const units = Number(p.units ?? 0);
  const minor = units * 10 ** e + Math.round((p.nanos ?? 0) / 10 ** (9 - e));
  return Number.isSafeInteger(minor) && minor > 0 ? minor : null;
}

export type StorefrontPrice = { country: string; currency: string; amountMinor: number };

/**
 * App Store Connect lists each territory's price schedule (current and future
 * entries). The current price is the latest entry whose start date is not in
 * the future (no start date = since the beginning).
 */
export function currentApplePrices(
  entries: { territory: string; currency: string; customerPrice: string; startDate: string | null }[],
  alpha3: Record<string, string>,
  today = new Date().toISOString().slice(0, 10),
): StorefrontPrice[] {
  const best = new Map<string, { start: string; price: StorefrontPrice }>();
  for (const x of entries) {
    const country = alpha3[x.territory];
    if (!country) continue;
    const start = x.startDate ?? '0000-00-00';
    if (start > today) continue;
    const amountMinor = decimalToMinor(x.customerPrice, x.currency);
    if (amountMinor == null) continue;
    const cur = best.get(country);
    if (!cur || start > cur.start) best.set(country, { start, price: { country, currency: x.currency.toUpperCase(), amountMinor } });
  }
  return [...best.values()].map((v) => v.price).sort((a, b) => a.country.localeCompare(b.country));
}

/**
 * The reference price the app falls back to (only when the store price can't
 * load): the buyer's storefront if synced, else the product's base price.
 */
export function referencePriceFor(
  country: string | null | undefined,
  base: { referencePriceMinor: number | null; currency: string | null },
  storefronts: { country: string; currency: string; amountMinor: bigint | number }[],
): { referencePriceMinor: number | null; currency: string | null; priceCountry: string | null } {
  const hit = country ? storefronts.find((s) => s.country === country.toUpperCase()) : undefined;
  if (hit) return { referencePriceMinor: Number(hit.amountMinor), currency: hit.currency, priceCountry: hit.country };
  return { referencePriceMinor: base.referencePriceMinor, currency: base.currency, priceCountry: null };
}
