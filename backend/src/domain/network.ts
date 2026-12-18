/**
 * Network risk: is this request coming through a VPN, Tor, a proxy, a data
 * center or a script — and where from? Pure functions (no I/O): the network
 * service feeds them the address, the headers, the lists it keeps and an
 * optional intelligence provider's answer.
 *
 * Nothing here is certain: lists go stale and providers disagree. That is why
 * every decision is driven by a policy the team can change from the dashboard,
 * with an allow list and an admin exemption, and why location mismatches only
 * ever raise a flag for a person to look at.
 */

export type NetKind = 'VPN' | 'TOR' | 'PROXY' | 'DATACENTER' | 'BOT';
export const NET_KINDS: NetKind[] = ['VPN', 'TOR', 'PROXY', 'DATACENTER', 'BOT'];
export type NetAction = 'ALLOW' | 'FLAG' | 'BLOCK';

// ───────────── addresses ─────────────

export interface ParsedIp {
  v: 4 | 6;
  n: bigint;
}

export function parseIp(raw: string | undefined | null): ParsedIp | null {
  if (!raw) return null;
  let s = raw.trim();
  if (s.startsWith('[') && s.includes(']')) s = s.slice(1, s.indexOf(']'));
  const zone = s.indexOf('%');
  if (zone >= 0) s = s.slice(0, zone);
  const mapped = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/i.exec(s);
  if (mapped) s = mapped[1];
  if (/^\d+\.\d+\.\d+\.\d+$/.test(s)) {
    const p = s.split('.').map(Number);
    if (p.some((x) => x > 255)) return null;
    return { v: 4, n: BigInt(((p[0] << 24) >>> 0) + (p[1] << 16) + (p[2] << 8) + p[3]) };
  }
  if (!s.includes(':') || !/^[0-9a-f:.]+$/i.test(s)) return null;
  // an embedded IPv4 tail (e.g. 64:ff9b::1.2.3.4)
  let tail: number[] = [];
  const v4 = /(\d+\.\d+\.\d+\.\d+)$/.exec(s);
  if (v4) {
    const p = v4[1].split('.').map(Number);
    if (p.some((x) => x > 255)) return null;
    tail = [(p[0] << 8) + p[1], (p[2] << 8) + p[3]];
    s = s.slice(0, s.length - v4[1].length) + '0:0';
  }
  const halves = s.split('::');
  if (halves.length > 2) return null;
  const left = halves[0] ? halves[0].split(':') : [];
  const right = halves.length === 2 && halves[1] ? halves[1].split(':') : [];
  const missing = 8 - left.length - right.length;
  if (halves.length === 1 ? left.length !== 8 : missing < 1) return null;
  const groups = [...left, ...Array(halves.length === 2 ? missing : 0).fill('0'), ...right];
  if (groups.length !== 8 || groups.some((g) => !/^[0-9a-f]{1,4}$/i.test(g))) return null;
  const words = groups.map((g) => parseInt(g, 16));
  if (tail.length) words.splice(6, 2, ...tail);
  return { v: 6, n: words.reduce((acc, w) => (acc << 16n) + BigInt(w), 0n) };
}

export function parseCidr(raw: string): { v: 4 | 6; start: bigint; end: bigint } | null {
  const [addr, bitsRaw] = raw.trim().split('/');
  const ip = parseIp(addr);
  if (!ip) return null;
  const width = ip.v === 4 ? 32 : 128;
  const bits = bitsRaw === undefined ? width : Number(bitsRaw);
  if (!Number.isInteger(bits) || bits < 0 || bits > width) return null;
  const host = (1n << BigInt(width - bits)) - 1n;
  const start = ip.n & ~host & ((1n << BigInt(width)) - 1n);
  return { v: ip.v, start, end: start | host };
}

const PRIVATE = ['10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '127.0.0.0/8', '169.254.0.0/16', '100.64.0.0/10', '0.0.0.0/8', '::1/128', 'fc00::/7', 'fe80::/10', '::/128'].map((c) => parseCidr(c)!);

/** Loopback, private, link-local and carrier-grade NAT: never classified (local development, internal probes). */
export function isPrivateIp(raw: string): boolean {
  const ip = parseIp(raw);
  if (!ip) return true;
  return PRIVATE.some((r) => r.v === ip.v && ip.n >= r.start && ip.n <= r.end);
}

/**
 * The client's address behind `hops` proxies of our own (for Socket.IO, which
 * does not use Express's trust-proxy setting): the hops-th address from the
 * right of X-Forwarded-For, else the socket's own peer.
 */
export function clientIp(xff: string | undefined, remote: string, hops: number): string {
  const list = (xff ?? '').split(',').map((x) => x.trim()).filter(Boolean);
  if (!hops || !list.length) return remote;
  return list[Math.max(0, list.length - hops)] ?? remote;
}

/** A readable, non-identifying prefix for the dashboard: /24 for IPv4, /48 for IPv6. */
export function ipPrefix(raw: string): string {
  const ip = parseIp(raw);
  if (!ip) return '?';
  if (ip.v === 4) {
    const n = Number(ip.n);
    return `${(n >>> 24) & 255}.${(n >>> 16) & 255}.${(n >>> 8) & 255}.0/24`;
  }
  const w = (i: number) => Number((ip.n >> BigInt(112 - 16 * i)) & 0xffffn).toString(16);
  return `${w(0)}:${w(1)}:${w(2)}::/48`;
}

/**
 * Ranges (CIDR) with a kind, looked up in O(log n): sorted by start, with the
 * running maximum end so overlapping ranges are still found.
 */
export interface RangeEntry {
  cidr: string;
  kind: NetKind | 'ALLOW';
  label?: string | null;
}
export class RangeSet {
  private readonly lists: Record<4 | 6, { start: bigint; end: bigint; maxEnd: bigint; e: RangeEntry }[]> = { 4: [], 6: [] };
  readonly size: number;

  constructor(entries: RangeEntry[]) {
    for (const e of entries) {
      const c = parseCidr(e.cidr);
      if (c) this.lists[c.v].push({ start: c.start, end: c.end, maxEnd: c.end, e });
    }
    for (const v of [4, 6] as const) {
      const l = this.lists[v].sort((a, b) => (a.start < b.start ? -1 : a.start > b.start ? 1 : 0));
      let m = -1n;
      for (const x of l) {
        if (x.end > m) m = x.end;
        x.maxEnd = m;
      }
    }
    this.size = this.lists[4].length + this.lists[6].length;
  }

  /** Every entry containing the address (most specific first). */
  match(raw: string): RangeEntry[] {
    const ip = parseIp(raw);
    if (!ip) return [];
    const l = this.lists[ip.v];
    let lo = 0;
    let hi = l.length - 1;
    let idx = -1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (l[mid].start <= ip.n) {
        idx = mid;
        lo = mid + 1;
      } else hi = mid - 1;
    }
    const out: { size: bigint; e: RangeEntry }[] = [];
    for (let i = idx; i >= 0 && l[i].maxEnd >= ip.n; i--) if (l[i].end >= ip.n) out.push({ size: l[i].end - l[i].start, e: l[i].e });
    return out.sort((a, b) => (a.size < b.size ? -1 : a.size > b.size ? 1 : 0)).map((x) => x.e);
  }
}

/** One CIDR or address per line; `#` comments and blank lines skipped; invalid lines dropped. */
export function parseRangeList(text: string, max = 200_000): string[] {
  const out: string[] = [];
  for (const line of text.split(/\r?\n/)) {
    const s = line.replace(/#.*/, '').trim().split(/[\s,;]/)[0];
    if (s && parseCidr(s)) out.push(s.includes('/') ? s : `${s}/${s.includes(':') ? 128 : 32}`);
    if (out.length >= max) break;
  }
  return out;
}

// ───────────── signals ─────────────

type Headers = Record<string, string | string[] | undefined>;
const h1 = (h: Headers, k: string) => {
  const v = h[k];
  return (Array.isArray(v) ? v[0] : v)?.trim() || undefined;
};

/**
 * Proxy traces in the request itself. `trustedHops` is how many proxies of
 * our own sit in front of the API (load balancer, CDN): more addresses than
 * that in X-Forwarded-For means the client came through another proxy.
 */
export function headerSignals(h: Headers, trustedHops: number): string[] {
  const out: string[] = [];
  if (h1(h, 'via')) out.push('header:via');
  const xff = h1(h, 'x-forwarded-for');
  if (xff && xff.split(',').filter((x) => x.trim()).length > Math.max(1, trustedHops)) out.push('header:forwarded-chain');
  for (const k of ['x-proxy-id', 'proxy-connection', 'x-proxyuser-ip', 'forwarded-for', 'x-bluecoat-via', 'client-ip']) if (h1(h, k)) out.push(`header:${k}`);
  return out;
}

const BOT_UA = /(curl|wget|python-requests|python-urllib|aiohttp|httpx|go-http-client|okhttp\/[0-3]\.|java\/|libwww|scrapy|headlesschrome|phantomjs|puppeteer|playwright|selenium|node-fetch|axios\/|postmanruntime|insomnia)/i;

/** Scripted clients. The app and browsers always send a user agent and a language. */
export function botSignals(h: Headers): string[] {
  const ua = h1(h, 'user-agent');
  const out: string[] = [];
  if (!ua) out.push('bot:no-user-agent');
  else if (BOT_UA.test(ua)) out.push('bot:automation-user-agent');
  if (!h1(h, 'accept-language')) out.push('bot:no-language');
  return out;
}

/** What an intelligence provider said about an address (any provider is mapped to this). */
export interface IntelAnswer {
  vpn?: boolean;
  tor?: boolean;
  proxy?: boolean;
  hosting?: boolean;
  country?: string | null;
  asn?: number | null;
  org?: string | null;
  lat?: number | null;
  lon?: number | null;
}

export interface NetInput {
  ip: string;
  headers: Headers;
  trustedHops: number;
  /** Matches from our lists (RangeSet.match). */
  ranges: RangeEntry[];
  intel?: IntelAnswer | null;
  /** The app's own check of the device (a VPN interface is up). */
  deviceVpn?: boolean;
  /** Country from the edge (e.g. CF-IPCountry). */
  edgeCountry?: string | null;
}

export interface NetClass {
  kinds: NetKind[];
  signals: string[];
  /** 0 (clean) – 100 (certainly not a direct connection). */
  score: number;
  country: string | null;
  allowListed: boolean;
}

const WEIGHT: Record<NetKind, number> = { TOR: 100, VPN: 90, PROXY: 85, BOT: 80, DATACENTER: 70 };

export function classify(i: NetInput): NetClass {
  const kinds = new Set<NetKind>();
  const signals: string[] = [];
  const allowListed = i.ranges.some((r) => r.kind === 'ALLOW');
  for (const r of i.ranges) {
    if (r.kind === 'ALLOW') continue;
    kinds.add(r.kind);
    signals.push(`list:${r.kind.toLowerCase()}${r.label ? `:${r.label}` : ''}`);
  }
  if (i.intel) {
    if (i.intel.tor) kinds.add('TOR');
    if (i.intel.vpn) kinds.add('VPN');
    if (i.intel.proxy) kinds.add('PROXY');
    if (i.intel.hosting) kinds.add('DATACENTER');
    for (const k of ['tor', 'vpn', 'proxy', 'hosting'] as const) if (i.intel[k]) signals.push(`intel:${k}`);
  }
  if (i.deviceVpn) {
    kinds.add('VPN');
    signals.push('device:vpn-interface');
  }
  const hs = headerSignals(i.headers, i.trustedHops);
  signals.push(...hs);
  if (hs.length) kinds.add('PROXY');
  const bs = botSignals(i.headers);
  signals.push(...bs);
  if (bs.includes('bot:automation-user-agent') || bs.length >= 2) kinds.add('BOT');
  let score = Math.max(0, ...[...kinds].map((k) => WEIGHT[k]));
  if (!kinds.size && bs.length) score = 30; // one soft sign alone: noted, never acted on
  score = Math.min(100, score + Math.max(0, kinds.size - 1) * 5);
  const country = (i.edgeCountry && /^[A-Z]{2}$/i.test(i.edgeCountry) && !/^(XX|T1)$/i.test(i.edgeCountry) ? i.edgeCountry.toUpperCase() : null) ?? i.intel?.country?.toUpperCase() ?? null;
  return { kinds: [...kinds], signals, score: allowListed ? 0 : score, country, allowListed };
}

// ───────────── policy ─────────────

export interface NetPolicy {
  /** off: nothing is checked · flag: recorded only · block: refused. */
  mode: 'off' | 'flag' | 'block';
  /** Which kinds are refused in block mode (the others are only recorded). */
  block: Record<NetKind, boolean>;
  /** The team's dashboard is recorded, never refused (admins often work over a company VPN). */
  exemptAdmins: boolean;
  /** Members (user ids) who may connect from anywhere — e.g. someone abroad on a work VPN. */
  allowUsers: string[];
  /** Requests from one address per minute before it is paused (generous: whole offices and mobile carriers share addresses). */
  burstPerMinute: number;
  /** First pause in minutes; doubles on every repeat within a day, up to 24 h. */
  banMinutes: number;
  /** Flag a member whose connection country differs from the device location. */
  locationCheck: boolean;
}

export const DEFAULT_NET_POLICY: NetPolicy = {
  mode: 'block',
  block: { VPN: true, TOR: true, PROXY: true, DATACENTER: true, BOT: true },
  exemptAdmins: true,
  allowUsers: [],
  burstPerMinute: 600,
  banMinutes: 15,
  locationCheck: true,
};

export function normalizePolicy(raw: unknown): NetPolicy {
  const p = (raw && typeof raw === 'object' ? raw : {}) as Partial<NetPolicy>;
  const mode = p.mode === 'off' || p.mode === 'flag' || p.mode === 'block' ? p.mode : DEFAULT_NET_POLICY.mode;
  const block = { ...DEFAULT_NET_POLICY.block };
  for (const k of NET_KINDS) if (typeof p.block?.[k] === 'boolean') block[k] = p.block[k];
  const int = (v: unknown, d: number, lo: number, hi: number) => (Number.isInteger(v) ? Math.min(hi, Math.max(lo, v as number)) : d);
  return {
    mode,
    block,
    exemptAdmins: typeof p.exemptAdmins === 'boolean' ? p.exemptAdmins : DEFAULT_NET_POLICY.exemptAdmins,
    allowUsers: Array.isArray(p.allowUsers) ? p.allowUsers.filter((x): x is string => typeof x === 'string').slice(0, 500) : [],
    burstPerMinute: int(p.burstPerMinute, DEFAULT_NET_POLICY.burstPerMinute, 60, 100_000),
    banMinutes: int(p.banMinutes, DEFAULT_NET_POLICY.banMinutes, 1, 1440),
    locationCheck: typeof p.locationCheck === 'boolean' ? p.locationCheck : DEFAULT_NET_POLICY.locationCheck,
  };
}

/** The order in which a refusal names its reason (the message the person sees). */
const REASON_ORDER: NetKind[] = ['TOR', 'VPN', 'PROXY', 'DATACENTER', 'BOT'];

export function decide(c: NetClass, p: NetPolicy, ctx: { isAdmin: boolean; userId?: string | null }): { action: NetAction; reason: NetKind | null } {
  if (p.mode === 'off' || c.allowListed || !c.kinds.length) return { action: 'ALLOW', reason: null };
  const reason = REASON_ORDER.find((k) => c.kinds.includes(k)) ?? null;
  const exempt = (ctx.isAdmin && p.exemptAdmins) || (!!ctx.userId && p.allowUsers.includes(ctx.userId));
  const blocking = REASON_ORDER.find((k) => c.kinds.includes(k) && p.block[k]) ?? null;
  if (p.mode === 'block' && blocking && !exempt) return { action: 'BLOCK', reason: blocking };
  return { action: 'FLAG', reason };
}

/** How long an address is paused after its n-th burst within a day (1-based). */
export const pauseMinutes = (base: number, strike: number) => Math.min(1440, base * 2 ** Math.max(0, strike - 1));

// ───────────── location ─────────────

export function haversineKm(a: { lat: number; lon: number }, b: { lat: number; lon: number }): number {
  const r = (d: number) => (d * Math.PI) / 180;
  const dLat = r(b.lat - a.lat);
  const dLon = r(b.lon - a.lon);
  const x = Math.sin(dLat / 2) ** 2 + Math.cos(r(a.lat)) * Math.cos(r(b.lat)) * Math.sin(dLon / 2) ** 2;
  return 2 * 6371 * Math.asin(Math.min(1, Math.sqrt(x)));
}

/**
 * Two sign-ins too far apart for the time between them (faster than an
 * airliner, over a distance no nearby-city noise explains).
 */
export function impossibleTravel(prev: { lat: number; lon: number; at: Date }, cur: { lat: number; lon: number; at: Date }, maxKmh = 900, minKm = 500): { km: number; kmh: number } | null {
  const km = haversineKm(prev, cur);
  const hours = Math.max((cur.at.getTime() - prev.at.getTime()) / 3_600_000, 1 / 60);
  const kmh = km / hours;
  return km >= minKm && kmh > maxKmh ? { km: Math.round(km), kmh: Math.round(kmh) } : null;
}

/**
 * The connection's country against what the person and their device say.
 * The phone number's country alone is never a signal (many members live
 * away from the country of their number); the device's own location is.
 */
export function locationMismatch(x: { ipCountry: string | null; deviceCountry: string | null; deviceFresh: boolean }): boolean {
  return !!x.ipCountry && !!x.deviceCountry && x.deviceFresh && x.ipCountry.toUpperCase() !== x.deviceCountry.toUpperCase();
}
