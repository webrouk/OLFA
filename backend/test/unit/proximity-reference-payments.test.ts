import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { discoveryScope, haversineKm, proximityTier, publicDistanceKm, roundCoord, sortNearest } from '../../src/domain/proximity';
import { defaultNationality, isCountry, isNationality, isOccupation, referenceCounts } from '../../src/domain/reference';
import { currencyExponent, splitFee, verifyStripeSignature } from '../../src/domain/payments';

describe('proximity', () => {
  test('coordinates are rounded to ~1 km before storage', () => {
    assert.equal(roundCoord(25.20482), 25.2);
    assert.equal(roundCoord(55.27078), 55.27);
  });
  test('haversine: Dubai → Abu Dhabi ≈ 123 km', () => {
    assert.ok(Math.abs(haversineKm(25.2, 55.27, 24.45, 54.38) - 122.6) < 1);
  });
  test('public distance is coarse and hidden when the candidate hides location', () => {
    assert.equal(publicDistanceKm(0.2, true), 2);
    assert.equal(publicDistanceKm(3.1, true), 5);
    assert.equal(publicDistanceKm(12.4, true), 15);
    assert.equal(publicDistanceKm(73, true), 80);
    assert.equal(publicDistanceKm(260, true), 300);
    assert.equal(publicDistanceKm(12.4, false), null);
    assert.equal(publicDistanceKm(800, true), null);
  });
  test('tiers: nearest first (any side of a border), then own country, then abroad', () => {
    assert.deepEqual([proximityTier(3, true), proximityTier(30, true), proximityTier(150, true), proximityTier(400, true), proximityTier(null, true), proximityTier(5, false), proximityTier(150, false)], [0, 1, 2, 3, 3, 0, 4]);
  });
  test('nearest first, then the rest of the own country; compatibility orders each tier', () => {
    const rows = [
      { item: 'far-best', score: 99, distanceKm: 300, countryCode: 'AE' },
      { item: 'abroad', score: 100, distanceKm: 20, countryCode: 'SA' },
      { item: 'near-ok', score: 60, distanceKm: 4, countryCode: 'AE' },
      { item: 'near-best', score: 90, distanceKm: 8, countryCode: 'AE' },
      { item: 'unknown', score: 95, distanceKm: null, countryCode: 'AE' },
    ];
    assert.deepEqual(sortNearest(rows, 'AE').map((r) => r.item), ['near-best', 'near-ok', 'abroad', 'far-best', 'unknown']);
  });
});

describe('country scope (free vs paid)', () => {
  const base = { homeCountry: 'AE', prefSameCountryOnly: false, prefCountries: [] as string[] };
  test('free plan is limited to the country it is in', () => {
    assert.deepEqual(discoveryScope({ ...base, canSearchOutside: false }), { ok: true, countries: ['AE'] });
    assert.deepEqual(discoveryScope({ ...base, canSearchOutside: false, requestedCountry: 'AE' }), { ok: true, countries: ['AE'] });
  });
  test('free plan asking for another country is refused, not widened', () => {
    assert.deepEqual(discoveryScope({ ...base, canSearchOutside: false, requestedCountry: 'SA' }), { ok: false, reason: 'outside_country_requires_plan' });
  });
  test('free plan: saved "any country" preferences cannot leak other countries', () => {
    assert.deepEqual(discoveryScope({ ...base, prefCountries: ['SA', 'EG'], canSearchOutside: false }), { ok: true, countries: ['AE'] });
  });
  test('paid plan may search anywhere, within its saved preferences', () => {
    assert.deepEqual(discoveryScope({ ...base, canSearchOutside: true }), { ok: true, countries: null });
    assert.deepEqual(discoveryScope({ ...base, canSearchOutside: true, requestedCountry: 'sa' }), { ok: true, countries: ['SA'] });
    assert.deepEqual(discoveryScope({ ...base, prefCountries: ['EG'], canSearchOutside: true, requestedCountry: 'SA' }), { ok: true, countries: [] });
    // several countries / a language group (v0.30)
    assert.deepEqual(discoveryScope({ ...base, canSearchOutside: true, requestedCountries: ['sa', 'EG', 'SA'] }), { ok: true, countries: ['SA', 'EG'] });
    assert.deepEqual(discoveryScope({ ...base, prefCountries: ['EG', 'MA'], canSearchOutside: true, requestedCountries: ['MA', 'FR'] }), { ok: true, countries: ['MA'] });
    assert.deepEqual(discoveryScope({ ...base, canSearchOutside: false, requestedCountries: ['AE', 'SA'] }), { ok: false, reason: 'outside_country_requires_plan' });
    assert.deepEqual(discoveryScope({ ...base, canSearchOutside: false, requestedCountries: ['ae'] }), { ok: true, countries: ['AE'] });
  });
});

describe('reference data', () => {
  test('complete lists', () => {
    const c = referenceCounts();
    assert.ok(c.countries >= 240 && c.nationalities >= 195 && c.occupations >= 150, JSON.stringify(c));
  });
  test('validation', () => {
    assert.ok(isCountry('AE') && !isCountry('XX'));
    assert.ok(isNationality('EG') && !isNationality('PR'), 'territories are not nationalities');
    assert.ok(isOccupation('software_engineer') && !isOccupation('astronaut_wizard'));
  });
  test('country → default nationality (territory maps to sovereign)', () => {
    assert.equal(defaultNationality('SA'), 'SA');
    assert.equal(defaultNationality('PR'), 'US');
    assert.equal(defaultNationality('GF'), 'FR');
  });
});

describe('payments', () => {
  test('platform fee split always sums to the price', () => {
    for (const [p, f] of [[30000, 15], [999, 15], [1, 15], [12345, 0], [12345, 100]] as const) {
      const s = splitFee(p, f);
      assert.equal(s.platformMinor + s.counselorMinor, p);
    }
    assert.deepEqual(splitFee(30000, 15), { platformMinor: 4500, counselorMinor: 25500 });
    assert.throws(() => splitFee(10.5, 15));
  });
  test('currency exponents follow ISO-4217 (KWD has 3 decimals)', () => {
    assert.equal(currencyExponent('AED'), 2);
    assert.equal(currencyExponent('KWD'), 3);
    assert.throws(() => currencyExponent('XYZ'));
  });
  test('Stripe webhook signature: valid, tampered, replayed', () => {
    const secret = 'whsec_test', body = '{"id":"evt_1"}', t = 1_800_000_000;
    const sig = createHmac('sha256', secret).update(`${t}.${body}`).digest('hex');
    const header = `t=${t},v1=${sig}`;
    assert.equal(verifyStripeSignature(body, header, secret, t + 10), true);
    assert.equal(verifyStripeSignature(body + ' ', header, secret, t + 10), false);
    assert.equal(verifyStripeSignature(body, header, 'other', t + 10), false);
    assert.equal(verifyStripeSignature(body, header, secret, t + 3600), false);
    assert.equal(verifyStripeSignature(body, undefined, secret, t), false);
  });
});

describe('reference: country language groups and occupations (v0.30)', () => {
  // eslint-disable-next-line @typescript-eslint/no-require-imports
  const ref = require('../../src/reference/reference.json') as { countries: string[]; countryGroups: Record<string, string[]>; occupationCategories: Record<string, string> };
  test('every grouped country is a real country, once', () => {
    for (const [k, cs] of Object.entries(ref.countryGroups)) {
      assert.ok(cs.length > 0, k);
      assert.equal(new Set(cs).size, cs.length, k);
      for (const c of cs) assert.ok(ref.countries.includes(c), `${k}:${c}`);
    }
  });
  test('the Arabic group holds the 22 Arab League states', () => {
    const league = 'AE BH DJ DZ EG IQ JO KM KW LB LY MA MR OM PS QA SA SD SO SY TN YE'.split(' ');
    for (const c of league) assert.ok(ref.countryGroups.ar.includes(c), c);
    for (const c of ['GB', 'US', 'CA', 'AU', 'NZ', 'IE', 'IN', 'NG', 'ZA']) assert.ok(ref.countryGroups.en.includes(c), c);
    for (const c of ['FR', 'BE', 'CH', 'CA', 'SN', 'CI', 'MA', 'TN', 'DZ', 'LB']) assert.ok(ref.countryGroups.fr.includes(c), c);
  });
  test('occupations cover the main sectors', () => {
    const cats = new Set(Object.values(ref.occupationCategories));
    for (const c of ['education', 'sports', 'industry', 'engineering', 'business', 'retail', 'law', 'government', 'health', 'tech']) assert.ok(cats.has(c), c);
    assert.ok(Object.keys(ref.occupationCategories).length >= 500);
  });
});
