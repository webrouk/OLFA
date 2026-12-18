import { Inject, Injectable, Logger } from '@nestjs/common';
import Redis from 'ioredis';
import { connect as tlsConnect } from 'node:tls';
import { ENV, Env } from '../../config/env';
import { PrismaService, REDIS } from '../../common/infra';
import { METRIC_PREFIX } from '../../common/metrics';
import { p95 } from '../../domain/health';
import { CheckResult, MonitorTarget, parseTargets, percentile, reportText, targetState, uptimePct, Vital, VITALS } from '../../domain/monitoring';
import { AlertsService } from './alerts.service';

/**
 * Continuous monitoring from the outside: the site and the API are fetched
 * every 5 minutes like a visitor would (status, time, expected text,
 * certificate), the API's own figures are kept per hour, and the developer
 * gets a daily and a weekly report — the same text is kept on the dashboard.
 */
@Injectable()
export class MonitorService {
  private readonly log = new Logger('Monitor');
  readonly targets: MonitorTarget[];

  constructor(
    private readonly prisma: PrismaService,
    @Inject(REDIS) private readonly redis: Redis,
    private readonly alerts: AlertsService,
    @Inject(ENV) private readonly env: Env,
  ) {
    this.targets = parseTargets(env.MONITOR_TARGETS);
  }

  private async fetchOnce(t: MonitorTarget): Promise<CheckResult> {
    const start = Date.now();
    try {
      const r = await fetch(t.url, { redirect: 'follow', headers: { 'user-agent': 'Meetedia-Monitor/1.0 (+uptime)', 'accept-language': 'ar,en' }, signal: AbortSignal.timeout(15_000) });
      const body = t.expect ? await r.text() : (await r.arrayBuffer(), '');
      const ms = Date.now() - start;
      if (!r.ok) return { ok: false, status: r.status, ms, error: `HTTP ${r.status}` };
      if (t.expect && !body.includes(t.expect)) return { ok: false, status: r.status, ms, error: 'expected text missing' };
      return { ok: true, status: r.status, ms };
    } catch (e) {
      return { ok: false, status: null, ms: Date.now() - start, error: String((e as Error).message ?? e).slice(0, 180) };
    }
  }

  /** Days until the certificate of an https target expires (null when it cannot be read). */
  private certDays(url: string): Promise<number | null> {
    return new Promise((resolve) => {
      try {
        const u = new URL(url);
        if (u.protocol !== 'https:') return resolve(null);
        const s = tlsConnect({ host: u.hostname, port: Number(u.port || 443), servername: u.hostname, timeout: 8000 }, () => {
          const c = s.getPeerCertificate();
          s.end();
          resolve(c?.valid_to ? Math.floor((new Date(c.valid_to).getTime() - Date.now()) / 86_400_000) : null);
        });
        s.on('error', () => resolve(null));
        s.on('timeout', () => {
          s.destroy();
          resolve(null);
        });
      } catch {
        resolve(null);
      }
    });
  }

  /** Every 5 minutes (worker). Two failures in a row open an incident; one success closes it. */
  async uptime() {
    const out: Record<string, string> = {};
    const hourly = new Date().getUTCMinutes() < 5; // the certificate once an hour is plenty
    for (const t of this.targets) {
      const r = await this.fetchOnce(t);
      const cert = hourly ? await this.certDays(t.url) : null;
      await this.prisma.uptimeCheck.create({ data: { target: t.name, ok: r.ok, status: r.status, ms: r.ms, error: r.error ?? null, certDays: cert } });
      const last = await this.prisma.uptimeCheck.findMany({ where: { target: t.name }, orderBy: { at: 'desc' }, take: 2, select: { ok: true } });
      const state = targetState(last.reverse().map((x) => x.ok));
      out[t.name] = state;
      const check = `uptime:${t.name}`.slice(0, 40);
      const open = await this.prisma.opsEvent.findFirst({ where: { kind: 'INCIDENT', status: 'OPEN', checkName: check } });
      if (state === 'down' && !open) {
        const c = await this.prisma.opsEvent.createMany({ data: [{ kind: 'INCIDENT', checkName: check, severity: 'down', title: `${t.name} unreachable from outside`, details: { url: t.url, error: r.error, status: r.status } }], skipDuplicates: true });
        if (c.count) await this.alerts.send(`🔴 ${t.name} is DOWN from outside — ${r.error ?? r.status} (${t.url})`);
      } else if (state === 'up' && open) {
        await this.prisma.opsEvent.update({ where: { id: open.id }, data: { status: 'RESOLVED', resolvedAt: new Date() } });
        await this.alerts.send(`🟢 ${t.name} reachable again after ${Math.max(1, Math.round((Date.now() - open.startedAt.getTime()) / 60000))} min`);
      }
      if (cert != null && cert < 14 && (await this.redis.set(`monitor:cert:${t.name}:${cert}`, '1', 'EX', 86_400 * 2, 'NX'))) {
        await this.alerts.send(`🟠 the certificate of ${t.name} expires in ${cert} days`);
      }
    }
    return out;
  }

  /** At :02 every hour: the previous hour's requests, server errors and p95 from the minute counters. */
  async rollup() {
    const hourStart = Math.floor(Date.now() / 3_600_000) * 60 - 60; // minute index
    let req = 0;
    let err = 0;
    const buckets: Record<number, number> = {};
    for (let m = hourStart; m < hourStart + 60; m++) {
      const h = await this.redis.hgetall(`${METRIC_PREFIX}${m}`).catch(() => ({}) as Record<string, string>);
      req += Number(h.req ?? 0);
      err += Number(h.err ?? 0);
      for (const [k, v] of Object.entries(h)) if (k.startsWith('b')) buckets[Number(k.slice(1))] = (buckets[Number(k.slice(1))] ?? 0) + Number(v);
    }
    const hour = new Date(hourStart * 60_000);
    await this.prisma.apiHourly.upsert({ where: { hour }, create: { hour, requests: req, errors: Math.min(err, req), p95Ms: p95(buckets) }, update: { requests: req, errors: Math.min(err, req), p95Ms: p95(buckets) } });
    return { hour, req, err };
  }

  /** Everything the dashboard's Monitoring page shows, for a period. */
  async summary(days: number) {
    const since = new Date(Date.now() - days * 86_400_000);
    const checks = await this.prisma.uptimeCheck.findMany({ where: { at: { gte: since } }, select: { target: true, ok: true, ms: true, certDays: true, at: true, status: true, error: true }, orderBy: { at: 'asc' } });
    const uptime = this.targets.map((t) => {
      const rows = checks.filter((c) => c.target === t.name);
      const last = rows[rows.length - 1];
      return {
        name: t.name,
        url: t.url,
        pct: uptimePct(rows.map((r) => r.ok)),
        p95: percentile(rows.filter((r) => r.ok).map((r) => r.ms), 95),
        certDays: [...rows].reverse().find((r) => r.certDays != null)?.certDays ?? null,
        state: targetState(rows.slice(-2).map((r) => r.ok)),
        last: last ? { at: last.at, ok: last.ok, ms: last.ms, status: last.status, error: last.error } : null,
        // a compact strip: one cell per hour, worst result of the hour
        hours: Array.from({ length: Math.min(days * 24, 48) }, (_, i) => {
          const from = Date.now() - (Math.min(days * 24, 48) - i) * 3_600_000;
          const h = rows.filter((r) => r.at.getTime() >= from && r.at.getTime() < from + 3_600_000);
          return h.length ? (h.every((r) => r.ok) ? 1 : h.some((r) => r.ok) ? 0.5 : 0) : null;
        }),
      };
    });
    const [api, samples, serverErrors, appErrors, net, incidents] = await Promise.all([
      this.prisma.apiHourly.findMany({ where: { hour: { gte: since } }, orderBy: { hour: 'asc' } }),
      this.prisma.rumSample.findMany({ where: { at: { gte: since } }, select: { metric: true, value: true, page: true, device: true } }),
      this.prisma.errorEvent.groupBy({ by: ['route', 'message'], where: { hour: { gte: since }, NOT: { route: { startsWith: 'app:' } } }, _sum: { count: true }, orderBy: { _sum: { count: 'desc' } }, take: 10 }),
      this.prisma.errorEvent.groupBy({ by: ['route', 'message'], where: { hour: { gte: since }, route: { startsWith: 'app:' } }, _sum: { count: true }, orderBy: { _sum: { count: 'desc' } }, take: 10 }),
      this.prisma.$queryRaw<{ action: string; kind: string; n: number }[]>`
        SELECT action, k AS kind, count(*)::int AS n FROM net_events, unnest(kinds) AS k WHERE at >= ${since} GROUP BY action, k`,
      this.prisma.opsEvent.count({ where: { kind: 'INCIDENT', startedAt: { gte: since } } }),
    ]);
    const requests = api.reduce((a, h) => a + h.requests, 0);
    const errors = api.reduce((a, h) => a + h.errors, 0);
    const vitals = VITALS.map((m: Vital) => {
      const v = samples.filter((s) => s.metric === m).map((s) => s.value);
      return { metric: m, p75: percentile(v, 75), samples: v.length };
    });
    const pages = [...new Set(samples.map((s) => s.page))].map((page) => {
      const lcp = samples.filter((s) => s.page === page && s.metric === 'LCP').map((s) => s.value);
      return { page, lcpP75: percentile(lcp, 75), samples: lcp.length };
    }).sort((a, b) => b.samples - a.samples).slice(0, 10);
    const byKind: Record<string, number> = {};
    for (const r of net) byKind[r.kind] = (byKind[r.kind] ?? 0) + r.n;
    return {
      days,
      uptime,
      incidents,
      api: { requests, errors, p95: percentile(api.map((h) => h.p95Ms), 95), hours: api.map((h) => ({ hour: h.hour, requests: h.requests, errors: h.errors, p95: h.p95Ms })) },
      vitals,
      pages,
      serverErrors: serverErrors.map((e) => ({ route: e.route, message: e.message, count: e._sum.count ?? 0 })),
      appErrors: appErrors.map((e) => ({ route: e.route, message: e.message, count: e._sum.count ?? 0 })),
      network: { blocked: net.filter((r) => r.action !== 'FLAG').reduce((a, r) => a + r.n, 0), flagged: net.filter((r) => r.action === 'FLAG').reduce((a, r) => a + r.n, 0), byKind },
    };
  }

  /** The developer's report: kept on the dashboard and sent to REPORT_WEBHOOK_URL (or the alerts channel). */
  async report(period: 'day' | 'week') {
    const s = await this.summary(period === 'day' ? 1 : 7);
    const r = reportText({ period, uptime: s.uptime.map((u) => ({ name: u.name, pct: u.pct, p95: u.p95, certDays: u.certDays })), incidents: s.incidents, api: s.api, serverErrors: s.serverErrors, appErrors: s.appErrors, vitals: s.vitals, network: s.network });
    await this.prisma.opsEvent.create({ data: { kind: 'REPORT', status: 'DONE', title: r.title.slice(0, 200), details: { period, worst: r.worst, text: r.text } } });
    const hook = this.env.REPORT_WEBHOOK_URL;
    if (hook) {
      const line = `Meetedia · ${this.env.NODE_ENV} · ${r.title}\n${r.text}`;
      try {
        await fetch(hook, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ text: line, content: line.slice(0, 1900) }), signal: AbortSignal.timeout(8000) });
      } catch (e) {
        this.log.warn(`report not delivered: ${String(e)}`);
      }
    } else await this.alerts.send(`${r.title}\n${r.text}`);
    return { title: r.title, worst: r.worst };
  }
}
