/**
 * Shared items in a chat (v0.66): a location, a contact card or bank account
 * details, sent from the attach menu. Each travels as its own message type
 * with a small JSON body that is sealed at rest like any message body.
 * This module only checks and normalises what the app sent — the server never
 * looks the data up, calls anyone or moves money.
 */
export type ShareKind = 'LOCATION' | 'CONTACT' | 'BANK';
export const SHARE_KINDS: readonly ShareKind[] = ['LOCATION', 'CONTACT', 'BANK'];

export class ShareError extends Error {
  constructor(readonly field: string) {
    super(`Invalid shared ${field}`);
  }
}

// eslint-disable-next-line no-control-regex
const clean = (v: unknown) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim() : '');

function text(v: unknown, field: string, min: number, max: number, optional = false): string {
  const s = clean(v);
  if (!s && optional) return '';
  if ([...s].length < min || [...s].length > max) throw new ShareError(field);
  return s;
}

function coord(v: unknown, field: string, lim: number): number {
  const n = typeof v === 'number' ? v : typeof v === 'string' ? Number(v) : NaN;
  if (!Number.isFinite(n) || Math.abs(n) > lim) throw new ShareError(field);
  return Math.round(n * 1e5) / 1e5; // ~1 m: enough for a meeting place
}

/** Checks a share from the app and returns its message type and canonical body. */
export function normalizeShare(input: unknown): { type: ShareKind; body: string } {
  if (!input || typeof input !== 'object') throw new ShareError('share');
  const s = input as Record<string, unknown>;
  const kind = String(s.kind ?? '').toUpperCase();
  switch (kind) {
    case 'LOCATION': {
      const out = { v: 1, lat: coord(s.lat, 'lat', 90), lng: coord(s.lng, 'lng', 180), label: text(s.label, 'label', 1, 120, true) };
      return { type: 'LOCATION', body: JSON.stringify(out) };
    }
    case 'CONTACT': {
      const name = text(s.name, 'name', 1, 80);
      const phone = clean(s.phone).replace(/[\s\-().]/g, '');
      if (!/^\+?\d{6,20}$/.test(phone)) throw new ShareError('phone');
      return { type: 'CONTACT', body: JSON.stringify({ v: 1, name, phone }) };
    }
    case 'BANK': {
      const holder = text(s.holder, 'holder', 2, 80);
      const bank = text(s.bank, 'bank', 2, 80);
      const account = clean(s.account).replace(/[\s-]/g, '').toUpperCase();
      if (!/^[A-Z0-9]{4,34}$/.test(account)) throw new ShareError('account');
      const swift = clean(s.swift).replace(/\s/g, '').toUpperCase();
      if (swift && !/^[A-Z0-9]{8}([A-Z0-9]{3})?$/.test(swift)) throw new ShareError('swift');
      return { type: 'BANK', body: JSON.stringify({ v: 1, holder, bank, account, ...(swift ? { swift } : {}) }) };
    }
    default:
      throw new ShareError('kind');
  }
}
