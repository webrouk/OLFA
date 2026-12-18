/**
 * Nearby people, message requests, QR / bump connect. Pure functions — unit-tested.
 *
 * Privacy rules enforced here:
 *  - only coarse distance bands ever leave the server (never a number of metres);
 *  - people are referred to by opaque, expiring, encrypted handles (never user ids);
 *  - request texts cannot carry contact details (links, @handles, phone numbers).
 */
import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'node:crypto';

export const NEARBY_MAX_RADIUS_M = 500;
export const NEARBY_MIN_RADIUS_M = 50;
export const BUMP_WINDOW_MS = 4000;
export const BUMP_MAX_DISTANCE_M = 150;

export type DistanceBand = 100 | 250 | 500;

/** Coarse distance shown to users: "< 100 m", "< 250 m" or "< 500 m". */
export function distanceBand(metres: number): DistanceBand | null {
  if (!Number.isFinite(metres) || metres < 0 || metres > NEARBY_MAX_RADIUS_M) return null;
  return metres <= 100 ? 100 : metres <= 250 ? 250 : 500;
}

/** Search radius, always inside 50–500 m. */
export function clampRadius(v: unknown, def = NEARBY_MAX_RADIUS_M): number {
  const n = typeof v === 'number' ? v : Number(v);
  if (!Number.isFinite(n)) return def;
  return Math.min(NEARBY_MAX_RADIUS_M, Math.max(NEARBY_MIN_RADIUS_M, Math.round(n)));
}

/** Great-circle distance in metres. */
export function metres(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const r = (d: number) => (d * Math.PI) / 180;
  const a = Math.sin(r(lat2 - lat1) / 2) ** 2 + Math.cos(r(lat1)) * Math.cos(r(lat2)) * Math.sin(r(lng2 - lng1) / 2) ** 2;
  return 2 * 6371000 * Math.asin(Math.sqrt(a));
}

/** Message request text: 2–300 characters, no links, @handles or phone numbers. */
export function requestBodyOk(text: unknown): text is string {
  if (typeof text !== 'string') return false;
  const t = text.trim();
  if (t.length < 2 || t.length > 300) return false;
  return !/(\+?\d[\d\s().-]{7,}|@|https?:\/\/|www\.)/i.test(t);
}

export type TokenPurpose = 'n' | 'c'; // n = a person found nearby, c = connect code (QR / link)

const b64u = (b: Buffer) => b.toString('base64url');
const fromB64u = (s: string) => Buffer.from(s, 'base64url');
export const tokenKey = (secret: string): Buffer => createHash('sha256').update(`olfa-nearby-v1:${secret}`).digest();

/**
 * Opaque handle for a user: AES-256-GCM over `<userId>|<expiresAtMs>`, bound to a
 * purpose and (for 'n') to the viewer so a handle cannot be passed around.
 */
export function sealToken(key: Buffer, purpose: TokenPurpose, userId: string, expiresAt: number, bindTo = ''): string {
  const iv = randomBytes(12);
  const c = createCipheriv('aes-256-gcm', key, iv);
  c.setAAD(Buffer.from(`${purpose}|${bindTo}`));
  const ct = Buffer.concat([c.update(`${userId}|${expiresAt}`, 'utf8'), c.final()]);
  return b64u(Buffer.concat([iv, c.getAuthTag(), ct]));
}

/** Returns the user id, or null when forged, expired, for another purpose or another viewer. */
export function openToken(key: Buffer, purpose: TokenPurpose, token: string, now: number, bindTo = ''): string | null {
  try {
    const raw = fromB64u(token);
    if (raw.length < 12 + 16 + 3) return null;
    const d = createDecipheriv('aes-256-gcm', key, raw.subarray(0, 12));
    d.setAAD(Buffer.from(`${purpose}|${bindTo}`));
    d.setAuthTag(raw.subarray(12, 28));
    const plain = Buffer.concat([d.update(raw.subarray(28)), d.final()]).toString('utf8');
    const [uid, exp] = plain.split('|');
    if (!uid || !(Number(exp) > now)) return null;
    return uid;
  } catch {
    return null;
  }
}

/** Link encoded in a person's QR code (opens the app, or the website when it is not installed). */
export const connectLink = (token: string) => `https://meetedia.com/c/${token}`;

/** Token out of a scanned link or a pasted code. */
export function tokenFromLink(s: string): string | null {
  const m = /^(?:https:\/\/meetedia\.com\/c\/)?([A-Za-z0-9_-]{20,400})$/.exec(s.trim());
  return m ? m[1] : null;
}

export interface BumpCandidate { userId: string; lat: number; lng: number; at: number }

/**
 * Two phones bumped together: pair only when exactly one other person bumped
 * within ±4 s and ≤150 m. Two or more candidates is ambiguous — nobody is paired.
 */
export function pickBumpPartner(me: BumpCandidate, others: BumpCandidate[]): string | null {
  const near = others.filter(
    (o) => o.userId !== me.userId && Math.abs(o.at - me.at) <= BUMP_WINDOW_MS && metres(me.lat, me.lng, o.lat, o.lng) <= BUMP_MAX_DISTANCE_M,
  );
  const ids = new Set(near.map((o) => o.userId));
  return ids.size === 1 ? [...ids][0] : null;
}
