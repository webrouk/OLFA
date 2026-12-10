import { Inject, Injectable, Logger } from '@nestjs/common';
import Redis from 'ioredis';
import { ENV, Env } from '../../config/env';
import { PrismaService, REDIS, SettingsService } from '../../common/infra';
import { hashIp } from '../../domain/security';
import {
  classify,
  decide,
  DEFAULT_NET_POLICY,
  impossibleTravel,
  IntelAnswer,
  ipPrefix,
  isPrivateIp,
  locationMismatch,
  NetAction,
  NetClass,
  NetKind,
  NetPolicy,
  normalizePolicy,
  parseRangeList,
  pauseMinutes,
  RangeSet,
} from '../../domain/network';

type Headers = Record<string, string | string[] | undefined>;

export interface NetAssessment {
  ipHash: string;
  prefix: string;
  cls: NetClass;
  action: NetAction | 'PAUSE';
  reason: NetKind | null;
  /** Seconds until a paused address may try again. */
  retryAfter?: number;
  lat?: number;
  lon?: number;
}

const CLEAN: NetClass = { kinds: [], signals: [], score: 0, country: null, allowListed: false };
export const RANGES_VERSION_KEY = 'net:ranges:ver';
const LIST_SOURCES = { TOR_LIST: 'TOR', VPN_LIST: 'VPN', DC_LIST: 'DATACENTER' } as const;

/**
 * Decides, per request, whether a connection is direct or goes through a VPN,
 * Tor, a proxy, a data center or a script — from our address lists, the
 * request's own headers, the app's device check and (optionally) an
 * intelligence provider — and applies the team's policy. Fails open: if a
 * list or the provider cannot be read, the request goes through.
 */
@Injectable()
export class NetworkService {
  private readonly log = new Logger('Network');
  private ranges = new RangeSet([]);
  private rangesVersion = '';
  private rangesCheckedAt = 0;
  private loading: Promise<void> | null = null;

  constructor(
    private readonly prisma: PrismaService,
    @Inject(REDIS) private readonly redis: Redis,
    private readonly settings: SettingsService,
    @Inject(ENV) private readonly env: Env,
  ) {}

  async policy(): Promise<NetPolicy> {
    return normalizePolicy(await this.settings.get<unknown>('network.policy', DEFAULT_NET_POLICY));
  }

  /** The in-memory lists, reloaded when the worker or the dashboard changed them (checked once a minute). */
  private async lists(): Promise<RangeSet> {
    if (Date.now() - this.rangesCheckedAt < 60_000) return this.ranges;
    this.loading ??= (async () => {
      try {
        const ver = (await this.redis.get(RANGES_VERSION_KEY)) ?? '0';
        if (ver !== this.rangesVersion || !this.ranges.size) {
          const rows = await this.prisma.$queryRaw<{ cidr: string; kind: string; label: string | null }[]>`
            SELECT host(cidr) || '/' || masklen(cidr) AS cidr, kind, label FROM net_ranges WHERE expires_at IS NULL OR expires_at > now()`;
          this.ranges = new RangeSet(rows.map((r) => ({ cidr: r.cidr, kind: r.kind as NetKind | 'ALLOW', label: r.label })));
          this.rangesVersion = ver;
        }
        this.rangesCheckedAt = Date.now();
      } catch (e) {
        this.log.warn(`address lists not loaded: ${String(e)}`);
        this.rangesCheckedAt = Date.now() - 50_000; // retry in ~10 s
      } finally {
        this.loading = null;
      }
    })();
    await this.loading;
    return this.ranges;
  }

  /** Optional provider, cached a day per address; never slows a request by more than ~1 s, never fails one. */
  private async intel(ip: string, ipHash: string): Promise<IntelAnswer | null> {
    if (this.env.NET_INTEL_PROVIDER === 'none' || !this.env.NET_INTEL_KEY) return null;
    const key = `net:intel:${ipHash}`;
    const cached = await this.redis.get(key).catch(() => null);
    if (cached) return cached === '-' ? null : (JSON.parse(cached) as IntelAnswer);
    try {
      const r = await fetch(`https://proxycheck.io/v2/${encodeURIComponent(ip)}?key=${encodeURIComponent(this.env.NET_INTEL_KEY)}&vpn=3&asn=1`, { signal: AbortSignal.timeout(1000) });
      const j = (await r.json()) as Record<string, unknown>;
      const d = j[ip] as Record<string, unknown> | undefined;
      if (j.status !== 'ok' && j.status !== 'warning') throw new Error(String(j.message ?? j.status));
      const type = String(d?.type ?? '').toUpperCase();
      const a: IntelAnswer = {
        vpn: d?.vpn === 'yes' || type === 'VPN',
        proxy: d?.proxy === 'yes' && type !== 'VPN' && type !== 'TOR',
        tor: type === 'TOR',
        hosting: type === 'HOSTING',
        country: typeof d?.isocode === 'string' ? d.isocode : null,
        asn: typeof d?.asn === 'string' ? Number(d.asn.replace(/\D/g, '')) || null : null,
        org: typeof d?.provider === 'string' ? d.provider.slice(0, 80) : null,
        lat: typeof d?.latitude === 'number' ? d.latitude : null,
        lon: typeof d?.longitude === 'number' ? d.longitude : null,
      };
      await this.redis.set(key, JSON.stringify(a), 'EX', 86_400).catch(() => undefined);
      return a;
    } catch (e) {
      await this.redis.set(key, '-', 'EX', 300).catch(() => undefined);
      this.log.warn(`address intelligence unavailable: ${String(e).slice(0, 120)}`);
      return null;
    }
  }

  private header(h: Headers, name: string): string | undefined {
    const v = h[name.toLowerCase()];
    return (Array.isArray(v) ? v[0] : v)?.trim() || undefined;
  }

  /**
   * One request. `route` is for the record; `userId` / `isAdmin` decide the
   * exemptions. Paused addresses (too many requests) are refused before anything else.
   */
  async assess(x: { ip: string; headers: Headers; route: string; userId?: string | null; isAdmin?: boolean }): Promise<NetAssessment> {
    const ipHash = hashIp(this.env.IP_HASH_PEPPER, x.ip ?? '');
    const prefix = ipPrefix(x.ip);
    if (isPrivateIp(x.ip)) return { ipHash, prefix, cls: CLEAN, action: 'ALLOW', reason: null };
    const policy = await this.policy();
    if (policy.mode === 'off') return { ipHash, prefix, cls: CLEAN, action: 'ALLOW', reason: null };
    const lists = await this.lists();
    const ranges = lists.match(x.ip);
    const allowListed = ranges.some((r) => r.kind === 'ALLOW');
    const exempt = allowListed || (!!x.isAdmin && policy.exemptAdmins) || (!!x.userId && policy.allowUsers.includes(x.userId));

    // ── bursts: a pause that grows on repeats (never for allow-listed addresses or the team)
    if (!exempt) {
      try {
        const ttl = await this.redis.ttl(`net:pause:${ipHash}`);
        if (ttl > 0) return { ipHash, prefix, cls: CLEAN, action: 'PAUSE', reason: 'BOT', retryAfter: ttl };
        const k = `net:rpm:${ipHash}:${Math.floor(Date.now() / 60000)}`;
        const [[, n]] = (await this.redis.multi().incr(k).expire(k, 120).exec()) as [[null, number], unknown];
        if (n === policy.burstPerMinute + 1) {
          const strike = await this.redis.incr(`net:strikes:${ipHash}`);
          await this.redis.expire(`net:strikes:${ipHash}`, 86_400);
          const minutes = pauseMinutes(policy.banMinutes, strike);
          await this.redis.set(`net:pause:${ipHash}`, String(strike), 'EX', minutes * 60);
          const a: NetAssessment = { ipHash, prefix, cls: { ...CLEAN, kinds: ['BOT'], signals: [`burst:${n}/min`, `pause:${minutes}m`], score: 80 }, action: 'PAUSE', reason: 'BOT', retryAfter: minutes * 60 };
          this.record(a, x);
          return a;
        }
      } catch {
        /* Redis down: no burst check */
      }
    }

    const intel = !ranges.length && !allowListed ? await this.intel(x.ip, ipHash) : null;
    const cls = classify({
      ip: x.ip,
      headers: x.headers,
      trustedHops: this.env.NET_TRUSTED_HOPS,
      ranges,
      intel,
      deviceVpn: this.header(x.headers, 'x-olfa-net') === 'vpn',
      edgeCountry: this.header(x.headers, this.env.NET_COUNTRY_HEADER),
    });
    const d = decide(cls, policy, { isAdmin: !!x.isAdmin, userId: x.userId });
    const lat = Number(this.header(x.headers, this.env.NET_LAT_HEADER) ?? intel?.lat);
    const lon = Number(this.header(x.headers, this.env.NET_LON_HEADER) ?? intel?.lon);
    const a: NetAssessment = { ipHash, prefix, cls, action: d.action, reason: d.reason, ...(Number.isFinite(lat) && Number.isFinite(lon) && (lat || lon) ? { lat, lon } : {}) };
    if (d.action !== 'ALLOW') this.record(a, x);
    return a;
  }

  /** Refused / recorded connections, at most one row per address, action and reason every 10 minutes. */
  private record(a: NetAssessment, x: { route: string; userId?: string | null; isAdmin?: boolean }) {
    void (async () => {
      const first = await this.redis.set(`net:ev:${a.ipHash}:${a.action}:${a.reason ?? '-'}`, '1', 'EX', 600, 'NX');
      if (!first) return;
      await this.prisma.netEvent.create({
        data: {
          userId: x.userId ?? null,
          isAdmin: !!x.isAdmin,
          ipHash: a.ipHash,
          ipPrefix: a.prefix,
          country: a.cls.country,
          kinds: a.cls.kinds,
          signals: a.cls.signals.slice(0, 12).map((s) => s.slice(0, 60)),
          score: a.cls.score,
          action: a.action,
          route: x.route.slice(0, 120),
        },
      });
    })().catch((e) => this.log.warn(`network event not recorded: ${String(e)}`));
  }

  /**
   * Members only, at most every 30 minutes each: where they connect from,
   * against the device's own location and their previous connection. Raises
   * a flag for the team — never blocks (people travel, roam and move).
   */
  checkLocation(userId: string, a: NetAssessment) {
    void (async () => {
      const policy = await this.policy();
      if (!policy.locationCheck || !a.cls.country) return;
      const fresh = await this.redis.set(`net:geo:${userId}`, '1', 'EX', 1800, 'NX');
      if (!fresh) return;
      const now = new Date();
      const [prev, profile] = await Promise.all([
        this.prisma.loginGeo.findFirst({ where: { userId, lat: { not: null } }, orderBy: { at: 'desc' }, select: { lat: true, lon: true, at: true, country: true } }),
        this.prisma.userProfile.findUnique({ where: { userId }, select: { locationCountry: true, locationUpdatedAt: true } }),
      ]);
      await this.prisma.loginGeo.create({ data: { userId, ipHash: a.ipHash, ipPrefix: a.prefix, country: a.cls.country, lat: a.lat ?? null, lon: a.lon ?? null } });
      if (prev?.lat != null && prev.lon != null && a.lat != null && a.lon != null) {
        const t = impossibleTravel({ lat: prev.lat, lon: prev.lon, at: prev.at }, { lat: a.lat, lon: a.lon, at: now });
        if (t) await this.flag(userId, 'IMPOSSIBLE_TRAVEL', { from: prev.country, to: a.cls.country, km: t.km, kmh: t.kmh });
      }
      const deviceFresh = !!profile?.locationUpdatedAt && now.getTime() - profile.locationUpdatedAt.getTime() < 3 * 86_400_000;
      if (locationMismatch({ ipCountry: a.cls.country, deviceCountry: profile?.locationCountry ?? null, deviceFresh })) {
        // twice within a week before it is worth a person's time (a single roaming session is normal)
        const seen = await this.prisma.loginGeo.count({ where: { userId, at: { gte: new Date(now.getTime() - 7 * 86_400_000) }, country: a.cls.country } });
        if (seen >= 2) await this.flag(userId, 'NETWORK_MISMATCH', { connection: a.cls.country, device: profile?.locationCountry });
      }
      if (a.action === 'FLAG' && a.cls.score >= 85) await this.flag(userId, 'RISKY_NETWORK', { kinds: a.cls.kinds, prefix: a.prefix });
    })().catch((e) => this.log.warn(`location check skipped: ${String(e)}`));
  }

  private async flag(userId: string, kind: 'NETWORK_MISMATCH' | 'IMPOSSIBLE_TRAVEL' | 'RISKY_NETWORK', details: Record<string, unknown>) {
    await this.prisma.$executeRaw`
      INSERT INTO account_flags (user_id, kind, details) VALUES (${userId}::uuid, ${kind}, ${JSON.stringify(details)}::jsonb)
      ON CONFLICT (user_id, kind) WHERE status = 'OPEN' DO NOTHING`;
  }

  // ───────────── lists (worker) ─────────────

  /** Replaces the Tor / VPN / data-center lists from their URLs (every 6 h, or from the dashboard). */
  async refreshLists(): Promise<Record<string, number | string>> {
    const out: Record<string, number | string> = {};
    const urls: Record<keyof typeof LIST_SOURCES, string[]> = {
      TOR_LIST: this.env.NET_TOR_LIST_URL ? [this.env.NET_TOR_LIST_URL] : [],
      VPN_LIST: this.env.NET_VPN_LIST_URLS.split(',').map((u) => u.trim()).filter(Boolean),
      DC_LIST: this.env.NET_DC_LIST_URLS.split(',').map((u) => u.trim()).filter(Boolean),
    };
    for (const [source, list] of Object.entries(urls) as [keyof typeof LIST_SOURCES, string[]][]) {
      if (!list.length) continue;
      try {
        const cidrs = new Set<string>();
        for (const u of list) {
          const r = await fetch(u, { signal: AbortSignal.timeout(30_000) });
          if (!r.ok) throw new Error(`${u}: HTTP ${r.status}`);
          for (const c of parseRangeList(await r.text())) cidrs.add(c);
        }
        // an empty or tiny download is a broken list, not an internet without VPNs: keep the old one
        if (cidrs.size < 10) throw new Error(`only ${cidrs.size} entries`);
        const rows = [...cidrs];
        await this.prisma.$transaction(async (tx) => {
          await tx.$executeRaw`DELETE FROM net_ranges WHERE source = ${source}`;
          for (let i = 0; i < rows.length; i += 5000) {
            const chunk = rows.slice(i, i + 5000);
            await tx.$executeRaw`INSERT INTO net_ranges (cidr, kind, source) SELECT c::inet, ${LIST_SOURCES[source]}, ${source} FROM unnest(${chunk}::text[]) AS c ON CONFLICT DO NOTHING`;
          }
        }, { timeout: 120_000 });
        out[source] = rows.length;
      } catch (e) {
        out[source] = `failed: ${String(e).slice(0, 120)}`;
        this.log.warn(`${source} not refreshed: ${String(e)}`);
      }
    }
    await this.redis.set('net:lists:at', JSON.stringify({ at: new Date().toISOString(), out }));
    await this.bump();
    return out;
  }

  /** Every API instance reloads its lists within a minute. */
  async bump() {
    await this.redis.incr(RANGES_VERSION_KEY).catch(() => undefined);
    this.rangesCheckedAt = 0;
  }

  /** What would happen to an address now (dashboard test; nothing recorded). */
  async test(ip: string) {
    const ranges = (await this.lists()).match(ip);
    const ipHash = hashIp(this.env.IP_HASH_PEPPER, ip);
    const intel = await this.intel(ip, ipHash);
    const cls = classify({ ip, headers: { 'user-agent': 'Mozilla/5.0', 'accept-language': 'ar' }, trustedHops: this.env.NET_TRUSTED_HOPS, ranges, intel });
    const policy = await this.policy();
    return { ip, prefix: ipPrefix(ip), private: isPrivateIp(ip), matches: ranges, intel, classification: cls, member: decide(cls, policy, { isAdmin: false }), admin: decide(cls, policy, { isAdmin: true }) };
  }
}
