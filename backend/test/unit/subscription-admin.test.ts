import { describe, expect, it } from 'vitest';
import { sweepStatus, validPrice, validProductId } from '../../src/domain/subscription-admin';

const now = new Date('2026-12-01T12:00:00Z');
const h = (n: number) => new Date(now.getTime() + n * 3_600_000);

describe('subscription management rules', () => {
  it('store product ids per store', () => {
    expect(validProductId('APPLE', 'olfa.premium.quarterly')).toBe(true);
    expect(validProductId('APPLE', 'olfa premium')).toBe(false);
    expect(validProductId('GOOGLE', 'olfa_premium_quarterly')).toBe(true);
    expect(validProductId('GOOGLE', 'Olfa_Premium')).toBe(false);
    expect(validProductId('GOOGLE', '_olfa')).toBe(false);
  });

  it('reference price: both or neither, whole minor units, ISO currency', () => {
    expect(validPrice({ referencePriceMinor: null, currency: null })).toBe(true);
    expect(validPrice({ referencePriceMinor: 3999, currency: 'AED' })).toBe(true);
    expect(validPrice({ referencePriceMinor: 3999, currency: null })).toBe(false);
    expect(validPrice({ referencePriceMinor: 39.99, currency: 'AED' })).toBe(false);
    expect(validPrice({ referencePriceMinor: 3999, currency: 'aed' })).toBe(false);
    expect(validPrice({ referencePriceMinor: -1, currency: 'AED' })).toBe(false);
  });

  it('sweep: corrects statuses the stores never reported', () => {
    expect(sweepStatus({ status: 'ACTIVE', expiresAt: h(-2), graceUntil: null, autoRenew: true }, now)).toBeNull(); // renewal may be late
    expect(sweepStatus({ status: 'ACTIVE', expiresAt: h(-25), graceUntil: null, autoRenew: true }, now)).toBe('EXPIRED');
    expect(sweepStatus({ status: 'ACTIVE', expiresAt: h(-2), graceUntil: null, autoRenew: false }, now)).toBe('EXPIRED');
    expect(sweepStatus({ status: 'CANCELLED', expiresAt: h(-2), graceUntil: null, autoRenew: false }, now)).toBe('EXPIRED');
    expect(sweepStatus({ status: 'CANCELLED', expiresAt: h(5), graceUntil: null, autoRenew: false }, now)).toBeNull();
    expect(sweepStatus({ status: 'GRACE_PERIOD', expiresAt: h(-48), graceUntil: h(-2), autoRenew: true }, now)).toBe('BILLING_RETRY');
    expect(sweepStatus({ status: 'GRACE_PERIOD', expiresAt: h(-48), graceUntil: h(20), autoRenew: true }, now)).toBeNull();
    expect(sweepStatus({ status: 'REFUNDED', expiresAt: h(-48), graceUntil: null, autoRenew: false }, now)).toBeNull();
  });
});
