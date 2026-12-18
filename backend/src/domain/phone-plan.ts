import plans from '../reference/phone-plans.json';

/**
 * One numbering plan per country (see reference/gen-phone-plans.py): calling
 * code `d`, mobile lengths `l` after it, how mobiles start `p` (optional) and,
 * for Dominican Republic / Puerto Rico, the other area codes `a` a full
 * 10-digit number may use.
 */
export interface PhonePlan {
  d: string;
  l: number[];
  p?: string;
  a?: string[];
  x: string;
}

export const PHONE_PLANS = plans as Record<string, PhonePlan>;

export type PhoneCheck = { ok: true; e164: string; national: string } | { ok: false; reason: 'country' | 'dial' | 'length' | 'prefix' };

/**
 * Normalises what a person typed for a country (spaces, dashes, a leading 0,
 * the country code pasted in front) and checks it against that country's
 * mobile plan. The calling code must be the one of the chosen country, so a
 * number can never be sent to the wrong country.
 */
export function checkPhone(iso: string, dialCode: string, typed: string): PhoneCheck {
  const plan = PHONE_PLANS[iso?.toUpperCase()];
  if (!plan) return { ok: false, reason: 'country' };
  if (dialCode.replace(/\D/g, '') !== plan.d) return { ok: false, reason: 'dial' };
  let n = typed.replace(/\D/g, '');
  const max = Math.max(...plan.l);
  // pasted in international form: 00971 50…, +971 50…, 971 50…
  if (n.startsWith('00' + plan.d) && n.length > max) n = n.slice(2 + plan.d.length);
  else if (n.startsWith(plan.d) && n.length > max) n = n.slice(plan.d.length);
  // NANP territories with their own area code in the calling code (+1 809 …)
  if (plan.d.length === 4 && plan.d.startsWith('1') && n.length === 10) {
    const area = n.slice(0, 3);
    if (area === plan.d.slice(1)) n = n.slice(3);
    else if (plan.a?.includes(area)) return { ok: true, e164: `+1${n}`, national: n };
  }
  // trunk prefix (0 / 8 in some plans is not used for mobiles): drop leading zeros
  // unless the plan's mobiles really start with 0 (Côte d'Ivoire, Congo)
  if (!(plan.p && /^0/.test(plan.p))) n = n.replace(/^0+/, '');
  if (!plan.l.includes(n.length)) return { ok: false, reason: 'length' };
  if (plan.p && !new RegExp(`^(?:${plan.p})`).test(n)) return { ok: false, reason: 'prefix' };
  return { ok: true, e164: `+${plan.d}${n}`, national: n };
}

/** Who owns a calling code shared by several countries, when nothing else says. */
const PRIMARY: Record<string, string> = { '1': 'US', '7': 'RU', '44': 'GB', '61': 'AU', '262': 'RE', '590': 'GP', '599': 'CW', '47': 'NO', '358': 'FI', '212': 'MA', '500': 'FK', '64': 'NZ', '39': 'IT' };

/** The country of an E.164 number (longest calling code wins; shared codes → their main owner). */
export function countryOfE164(e164: string, prefer?: string): string {
  const digits = e164.replace(/\D/g, '');
  if (prefer && PHONE_PLANS[prefer] && digits.startsWith(PHONE_PLANS[prefer].d)) return prefer;
  let best = 'ZZ';
  let len = 0;
  for (const [iso, p] of Object.entries(PHONE_PLANS)) {
    if (!digits.startsWith(p.d)) continue;
    if (p.d.length > len || (p.d.length === len && PRIMARY[p.d] === iso)) [best, len] = [iso, p.d.length];
  }
  return best;
}
