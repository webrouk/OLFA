import { InjectQueue } from '@nestjs/bullmq';
import { Inject, Injectable, Logger } from '@nestjs/common';
import { Queue } from 'bullmq';
import Redis from 'ioredis';
import { PrismaService, REDIS } from '../../common/infra';
import { apiCheck, Check, dbCheck, overall, p95, queueCheck, redisCheck, Status, transitions, workerCheck } from '../../domain/health';
import { StorageService } from '../media/storage.service';
import { AlertsService } from './alerts.service';
import { QUEUES, SCHEDULES } from './schedules';

import { METRIC_PREFIX } from '../../common/metrics';

export const HEARTBEAT_KEY = 'health:worker:heartbeat';

/**
 * System health: database, Redis, storage, the worker's heartbeat, every queue,
 * and the API's own error rate / latency over the last 5 minutes. `monitor()`
 * (every minute, in the worker) opens an incident when a check goes bad,
 * alerts the team once, closes it when it recovers, and puts back any
 * repeating job that went missing.
 */
@Injectable()
export class HealthService {
  private readonly log = new Logger('Health');
  private readonly queues: Record<string, Queue>;
  constructor(
    private readonly prisma: PrismaService,
    @Inject(REDIS) private readonly redis: Redis,
    private readonly storage: StorageService,
    private readonly alerts: AlertsService,
    @InjectQueue(QUEUES.media) media: Queue,
    @InjectQueue(QUEUES.retention) retention: Queue,
    @InjectQueue(QUEUES.automation) automation: Queue,
    @InjectQueue(QUEUES.ops) ops: Queue,
  ) {
    this.queues = { media, retention, automation, ops };
  }

  private async timed<T>(fn: () => Promise<T>): Promise<{ ok: boolean; ms: number; value?: T; error?: string }> {
    const t = Date.now();
    try {
      const value = await Promise.race([fn(), new Promise<never>((_, rej) => setTimeout(() => rej(new Error('timeout after 5 s')), 5000))]);
      return { ok: true, ms: Date.now() - t, value };
    } catch (e) {
      return { ok: false, ms: Date.now() - t, error: (e as Error).message.slice(0, 160) };
    }
  }

  async collect(): Promise<{ overall: Status; checks: Check[]; at: string }> {
    const checks: Check[] = [];
    const db = await this.timed(() => this.prisma.$queryRaw<{ n: number; max: number }[]>`SELECT (SELECT count(*)::int FROM pg_stat_activity) AS n, current_setting('max_connections')::int AS max`);
    checks.push(dbCheck({ ok: db.ok, latencyMs: db.ms, connections: db.value?.[0]?.n ?? 0, maxConnections: db.value?.[0]?.max ?? 0, error: db.error }));
    const rd = await this.timed(async () => {
      await this.redis.ping();
      return this.redis.info('memory');
    });
    const mem = (k: string) => Number(new RegExp(`${k}:(\\d+)`).exec(rd.value ?? '')?.[1] ?? 0);
    checks.push(redisCheck({ ok: rd.ok, latencyMs: rd.ms, usedMemory: mem('used_memory'), maxMemory: mem('maxmemory'), error: rd.error }));
    const st = await this.timed(() => this.storage.ping());
    checks.push({ name: 'storage', status: st.ok ? (st.ms > 1500 ? 'degraded' : 'ok') : 'down', latencyMs: st.ms, detail: st.ok ? `${st.ms} ms` : st.error ?? 'unreachable' });
    if (rd.ok) {
      const hb = await this.redis.get(HEARTBEAT_KEY).catch(() => null);
      checks.push(workerCheck(hb ? Math.round((Date.now() - Number(hb)) / 1000) : null));
      for (const [name, q] of Object.entries(this.queues)) {
        const r = await this.timed(async () => {
          const [counts, oldest, failed] = await Promise.all([q.getJobCounts('waiting', 'delayed'), q.getWaiting(0, 0), q.getFailed(0, 49)]);
          const since = Date.now() - 15 * 60_000;
          return { waiting: counts.waiting ?? 0, oldestWaitSec: oldest[0] ? Math.round((Date.now() - oldest[0].timestamp) / 1000) : 0, failed15m: failed.filter((j) => (j.finishedOn ?? 0) > since).length };
        });
        if (r.ok && r.value) checks.push(queueCheck(name, r.value));
      }
      // API: last 5 complete minutes, from every API instance
      const now = Math.floor(Date.now() / 60000);
      const hashes = await Promise.all([1, 2, 3, 4, 5].map((i) => this.redis.hgetall(`${METRIC_PREFIX}${now - i}`).catch(() => ({}) as Record<string, string>)));
      let req = 0;
      let err = 0;
      const buckets: Record<number, number> = {};
      for (const h of hashes) {
        req += Number(h.req ?? 0);
        err += Number(h.err ?? 0);
        for (const [k, v] of Object.entries(h)) if (k.startsWith('b')) buckets[Number(k.slice(1))] = (buckets[Number(k.slice(1))] ?? 0) + Number(v);
      }
      checks.push(apiCheck({ requests: req, errors5xx: err, p95Ms: p95(buckets) }));
    }
    return { overall: overall(checks), checks, at: new Date().toISOString() };
  }

  /** Every minute (worker). Returns what changed. */
  async monitor(): Promise<{ overall: Status; opened: string[]; resolved: string[]; restored: string[] }> {
    const h = await this.collect();
    await this.redis.set('health:last', JSON.stringify(h), 'EX', 600).catch(() => undefined);
    const open = await this.prisma.opsEvent.findMany({ where: { kind: 'INCIDENT', status: 'OPEN' }, select: { id: true, checkName: true, startedAt: true } });
    const t = transitions(new Set(open.map((o) => o.checkName!)), h.checks);
    for (const c of t.opened) {
      const created = await this.prisma.opsEvent.createMany({ data: [{ kind: 'INCIDENT', checkName: c.name, severity: c.status === 'down' ? 'down' : 'degraded', title: `${c.name} ${c.status}`, details: { detail: c.detail } }], skipDuplicates: true });
      if (created.count) await this.alerts.send(`🔴 ${c.name} is ${c.status.toUpperCase()} — ${c.detail}`);
    }
    // a degraded incident that became "down" is raised once
    for (const c of h.checks.filter((x) => x.status === 'down')) {
      const { count } = await this.prisma.opsEvent.updateMany({ where: { kind: 'INCIDENT', status: 'OPEN', checkName: c.name, severity: 'degraded' }, data: { severity: 'down', details: { detail: c.detail } } });
      if (count) await this.alerts.send(`🔴 ${c.name} is now DOWN — ${c.detail}`);
    }
    for (const name of t.resolved) {
      const o = open.find((x) => x.checkName === name)!;
      await this.prisma.opsEvent.update({ where: { id: o.id }, data: { status: 'RESOLVED', resolvedAt: new Date() } });
      await this.alerts.send(`🟢 ${name} recovered after ${Math.max(1, Math.round((Date.now() - o.startedAt.getTime()) / 60000))} min`);
    }
    // self-healing: repeating jobs that disappeared (e.g. Redis was flushed) are registered again
    const restored: string[] = [];
    if (h.checks.find((c) => c.name === 'redis')?.status !== 'down') {
      for (const s of SCHEDULES) {
        const q = this.queues[Object.entries(QUEUES).find(([, v]) => v === s.queue)![0]];
        const has = await q.getJobScheduler(s.id).catch(() => undefined);
        if (!has) {
          await q.upsertJobScheduler(s.id, { pattern: s.pattern }, { name: s.id });
          restored.push(`${s.queue}:${s.id}`);
        }
      }
      if (restored.length) {
        await this.prisma.opsEvent.create({ data: { kind: 'RESTART', status: 'DONE', title: 'Scheduled jobs restored', details: { restored } } });
        await this.alerts.send(`🛠 repeating jobs restored: ${restored.join(', ')}`);
      }
    }
    if (t.opened.length || t.resolved.length) this.log.log(`health ${h.overall}: opened=${t.opened.map((c) => c.name)} resolved=${t.resolved}`);
    return { overall: h.overall, opened: t.opened.map((c) => c.name), resolved: t.resolved, restored };
  }

  /** Daily: what failed in the last 24 h, grouped, to the team's channel and the dashboard. */
  async errorReport() {
    const since = new Date(Date.now() - 86_400_000);
    const rows = await this.prisma.errorEvent.groupBy({ by: ['fingerprint', 'route', 'message'], where: { hour: { gte: since } }, _sum: { count: true }, orderBy: { _sum: { count: 'desc' } }, take: 10 });
    const incidents = await this.prisma.opsEvent.count({ where: { kind: 'INCIDENT', startedAt: { gte: since } } });
    const total = rows.reduce((a, r) => a + (r._sum.count ?? 0), 0);
    const top = rows.map((r) => ({ route: r.route, message: r.message, count: r._sum.count ?? 0 }));
    await this.prisma.opsEvent.create({ data: { kind: 'REPORT', status: 'DONE', title: `Daily report: ${total} server errors, ${incidents} incidents`, details: { total, incidents, top } } });
    await this.alerts.send(total || incidents ? `📋 last 24 h: ${total} server errors (${rows.length} kinds), ${incidents} incidents. Top: ${top.slice(0, 3).map((r) => `${r.route} ×${r.count}`).join(' · ')}` : '📋 last 24 h: no server errors, no incidents');
    return { total, incidents };
  }
}
