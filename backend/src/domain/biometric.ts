/**
 * Face ID / fingerprint sign-in. The phone never sends a face or a fingerprint:
 * the operating system checks it and, only then, releases a device secret kept
 * in the Keychain / Android Keystore. The server stores the SHA-256 of that
 * secret, bound to the device id, and replaces it on every use (a copied secret
 * stops working after the real device signs in once).
 *
 * The first sign-in on a device is always by SMS code; biometrics only make the
 * next ones faster, and lapse after a long idle period.
 */
export interface BiometricCredentialState {
  deviceId: string;
  createdAt: Date;
  lastUsedAt: Date | null;
  revokedAt: Date | null;
}

export type BiometricCheck = 'ok' | 'revoked' | 'other_device' | 'idle';

export function checkBiometric(c: BiometricCredentialState, deviceId: string, now: Date, maxIdleDays: number): BiometricCheck {
  if (c.revokedAt) return 'revoked';
  if (c.deviceId !== deviceId) return 'other_device';
  const last = (c.lastUsedAt ?? c.createdAt).getTime();
  if (now.getTime() - last > maxIdleDays * 86_400_000) return 'idle';
  return 'ok';
}
