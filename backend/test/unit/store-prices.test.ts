import { describe, expect, it } from 'vitest';
import { currencyExponent, currentApplePrices, decimalToMinor, googleMoneyToMinor, referencePriceFor } from '../../src/domain/store-prices';

describe('store prices', () => {
  it('uses ISO 4217 minor units', () => {
    expect(currencyExponent('AED')).toBe(2);
    expect(currencyExponent('kwd')).toBe(3);
    expect(currencyExponent('JPY')).toBe(0);
  });
  it('parses store decimal prices into minor units', () => {
    expect(decimalToMinor('39.99', 'AED')).toBe(3999);
    expect(decimalToMinor('4.5', 'KWD')).toBe(4500);
    expect(decimalToMinor('1200', 'JPY')).toBe(1200);
    expect(decimalToMinor('3.999', 'AED')).toBeNull(); // more precision than the currency has
    expect(decimalToMinor('0', 'AED')).toBeNull();
    expect(decimalToMinor('abc', 'AED')).toBeNull();
  });
  it('converts Google Money units/nanos', () => {
    expect(googleMoneyToMinor({ currencyCode: 'SAR', units: '39', nanos: 990_000_000 })).toBe(3999);
    expect(googleMoneyToMinor({ currencyCode: 'KWD', units: 3, nanos: 250_000_000 })).toBe(3250);
    expect(googleMoneyToMinor({ currencyCode: 'EGP', units: '0' })).toBeNull();
  });
  it('takes the current Apple price per territory, ignoring scheduled ones', () => {
    const a3 = { ARE: 'AE', SAU: 'SA' };
    const out = currentApplePrices(
      [
        { territory: 'ARE', currency: 'AED', customerPrice: '36.99', startDate: null },
        { territory: 'ARE', currency: 'AED', customerPrice: '39.99', startDate: '2026-06-01' },
        { territory: 'ARE', currency: 'AED', customerPrice: '44.99', startDate: '2027-03-01' },
        { territory: 'SAU', currency: 'SAR', customerPrice: '39.99', startDate: null },
        { territory: 'XXX', currency: 'USD', customerPrice: '9.99', startDate: null },
      ],
      a3,
      '2026-12-01',
    );
    expect(out).toEqual([
      { country: 'AE', currency: 'AED', amountMinor: 3999 },
      { country: 'SA', currency: 'SAR', amountMinor: 3999 },
    ]);
  });
  it('falls back to the base price when the storefront is not synced', () => {
    const rows = [{ country: 'EG', currency: 'EGP', amountMinor: BigInt(29999) }];
    expect(referencePriceFor('eg', { referencePriceMinor: 3999, currency: 'AED' }, rows)).toEqual({ referencePriceMinor: 29999, currency: 'EGP', priceCountry: 'EG' });
    expect(referencePriceFor('MA', { referencePriceMinor: 3999, currency: 'AED' }, rows)).toEqual({ referencePriceMinor: 3999, currency: 'AED', priceCountry: null });
    expect(referencePriceFor(null, { referencePriceMinor: null, currency: null }, rows).priceCountry).toBeNull();
  });
});
