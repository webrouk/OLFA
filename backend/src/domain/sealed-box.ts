import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';

/**
 * Secrets kept at rest (e.g. an admin's TOTP seed) are sealed with AES-256-GCM.
 * The key comes from the environment; the AAD names what the box is for, so a
 * box sealed for one purpose cannot be opened as another.
 * key: 32 bytes. Output: version(1) | iv(12) | tag(16) | ciphertext.
 */
export function seal(key: Buffer, plaintext: string, aad: string): Buffer {
  if (key.length !== 32) throw new Error('seal key must be 32 bytes');
  const iv = randomBytes(12);
  const c = createCipheriv('aes-256-gcm', key, iv);
  c.setAAD(Buffer.from(aad));
  const ct = Buffer.concat([c.update(plaintext, 'utf8'), c.final()]);
  return Buffer.concat([Buffer.from([1]), iv, c.getAuthTag(), ct]);
}

export function open(key: Buffer, box: Buffer, aad: string): string {
  if (box[0] !== 1) throw new Error('unknown box version');
  const d = createDecipheriv('aes-256-gcm', key, box.subarray(1, 13));
  d.setAAD(Buffer.from(aad));
  d.setAuthTag(box.subarray(13, 29));
  return Buffer.concat([d.update(box.subarray(29)), d.final()]).toString('utf8');
}
