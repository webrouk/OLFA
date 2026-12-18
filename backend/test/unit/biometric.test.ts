import { describe, expect, it } from 'vitest';
import { checkBiometric } from '../../src/domain/biometric';

const now = new Date('2026-12-01T10:00:00Z');
const day = 86_400_000;
const base = { deviceId: 'd-1', createdAt: new Date(now.getTime() - 10 * day), lastUsedAt: null, revokedAt: null };

describe('biometric sign-in', () => {
  it('works on the enrolled device', () => expect(checkBiometric(base, 'd-1', now, 90)).toBe('ok'));
  it('never on another device', () => expect(checkBiometric(base, 'd-2', now, 90)).toBe('other_device'));
  it('not once turned off', () => expect(checkBiometric({ ...base, revokedAt: now }, 'd-1', now, 90)).toBe('revoked'));
  it('lapses after a long idle period (then the SMS code is needed)', () => {
    expect(checkBiometric({ ...base, createdAt: new Date(now.getTime() - 100 * day) }, 'd-1', now, 90)).toBe('idle');
    expect(checkBiometric({ ...base, createdAt: new Date(now.getTime() - 100 * day), lastUsedAt: new Date(now.getTime() - 5 * day) }, 'd-1', now, 90)).toBe('ok');
  });
});
