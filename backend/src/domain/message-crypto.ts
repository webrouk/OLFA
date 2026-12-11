import { createCipheriv, createDecipheriv, hkdfSync, randomBytes } from 'node:crypto';

/**
 * Chat messages are sealed at rest with AES-256-GCM.
 *
 *  - Each conversation has its own key, derived with HKDF-SHA256 from the
 *    server's master key and the conversation id: one conversation's key opens
 *    nothing else.
 *  - The conversation id and the sender id are bound as associated data, so a
 *    sealed body copied into another conversation, or attributed to someone
 *    else, fails to open instead of being shown.
 *  - Stored form: `e1.<iv>.<tag>.<ciphertext>` (base64url). `e1` is the key
 *    version; rotating the master key adds `e2` and old bodies keep opening.
 *  - Text written before sealing existed stays readable as-is (no prefix).
 *
 * This is encryption at rest on the server (the server can still read messages
 * to deliver them, moderate reports and answer data-export requests). It is not
 * end-to-end encryption.
 */
export type MasterKeys = Record<string, Buffer>; // version → 32-byte key

const PREFIX = /^e(\d+)\.([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]*)$/;

export function conversationKey(master: Buffer, conversationId: string): Buffer {
  return Buffer.from(hkdfSync('sha256', master, Buffer.from(conversationId), Buffer.from('olfa/message/v1'), 32));
}

const aad = (conversationId: string, senderId: string) => Buffer.from(`${conversationId}|${senderId}`);

export function sealBody(keys: MasterKeys, current: string, conversationId: string, senderId: string, plain: string): string {
  if (plain === '') return '';
  const master = keys[current];
  if (!master) throw new Error(`message key ${current} missing`);
  const iv = randomBytes(12);
  const c = createCipheriv('aes-256-gcm', conversationKey(master, conversationId), iv);
  c.setAAD(aad(conversationId, senderId));
  const ct = Buffer.concat([c.update(plain, 'utf8'), c.final()]);
  return `e${current}.${iv.toString('base64url')}.${c.getAuthTag().toString('base64url')}.${ct.toString('base64url')}`;
}

/** Opens a stored body. Returns null when it cannot be opened (wrong conversation / sender / key / tampered). */
export function openBody(keys: MasterKeys, conversationId: string, senderId: string, stored: string): string | null {
  const m = PREFIX.exec(stored);
  if (!m) return stored; // written before sealing existed
  const master = keys[m[1]];
  if (!master) return null;
  try {
    const d = createDecipheriv('aes-256-gcm', conversationKey(master, conversationId), Buffer.from(m[2], 'base64url'));
    d.setAAD(aad(conversationId, senderId));
    d.setAuthTag(Buffer.from(m[3], 'base64url'));
    return Buffer.concat([d.update(Buffer.from(m[4], 'base64url')), d.final()]).toString('utf8');
  } catch {
    return null;
  }
}

export const isSealed = (stored: string) => PREFIX.test(stored);

/** MESSAGE_ENC_KEYS = "1:<base64 32 bytes>,2:<base64 32 bytes>" — the highest version seals. */
export function parseMasterKeys(spec: string | undefined): { keys: MasterKeys; current: string } | null {
  if (!spec) return null;
  const keys: MasterKeys = {};
  for (const part of spec.split(',').map((s) => s.trim()).filter(Boolean)) {
    const [v, b64] = part.split(':');
    const k = Buffer.from(b64 ?? '', 'base64');
    if (!/^\d+$/.test(v ?? '') || k.length !== 32) throw new Error('MESSAGE_ENC_KEYS: expected "<version>:<base64 of 32 bytes>"');
    keys[v] = k;
  }
  const versions = Object.keys(keys).map(Number);
  if (!versions.length) return null;
  return { keys, current: String(Math.max(...versions)) };
}
