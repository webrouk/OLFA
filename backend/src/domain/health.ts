/**
 * System health: what each check measured → ok / degraded / down, the worst
 * of them as the overall status, and which incidents open or close between two
 * runs. Pure, so the thresholds are tested and the same everywhere.
 */
export type Status = 'ok' | 'degraded' | 'down';
export const STATUS_RANK: Record<Status, number> = { ok: 0, degraded: 1, down: 2 };

export interface Check {
  name: string;
  status: Status;
  detail: string;
  latencyMs?: number;
}

export interface Thresholds {
  dbLatencyMs: number;
  dbConnectionsPct: number;
  redisLatencyMs: number;
  redisMemoryPct: number;
  queueWaiting: number;
  queueOldestWaitSec: number;
  queueFailed15m: number;
  workerHeartbeatSec: number;
  apiErrorPctDegraded: number;
  apiErrorPctDown: number;
  apiMinRequests: number;
  apiP95Ms: number;
}
export const DEFAULT_THRESHOLDS: Thresholds = {
  dbLatencyMs: 200, dbConnectionsPct: 80, redisLatencyMs: 50, redisMemoryPct: 85,
  queueWaiting: 500, queueOldestWaitSec: 300, queueFailed15m: 25, workerHeartbeatSec: 120,
  apiErrorPctDegraded: 2, apiErrorPctDown: 10, apiMinRequests: 50, apiP95Ms: 1500,
};

const worst = (...s: Status[]): Status => s.reduce((a, b) => (STATUS_RANK[b] > STATUS_RANK[a] ? b : a), 'ok');

export function dbCheck(m: { ok: boolean; latencyMs: number; connections: number; maxConnections: number; error?: string }, t = DEFAULT_THRESHOLDS): Check {
  if (!m.ok) return { name: 'database', status: 'down', detail: m.error ?? 'unreachable' };
  const pct = m.maxConnections ? Math.round((m.connections / m.maxConnections) * 100) : 0;
  const s = worst(m.latencyMs > t.dbLatencyMs ? 'degraded' : 'ok', pct > t.dbConnectionsPct ? 'degraded' : 'ok');
  return { name: 'database', status: s, latencyMs: m.latencyMs, detail: `${m.latencyMs} ms · ${m.connections}/${m.maxConnections} connections` };
}

export function redisCheck(m: { ok: boolean; latencyMs: number; usedMemory: number; maxMemory: number; error?: string }, t = DEFAULT_THRESHOLDS): Check {
  if (!m.ok) return { name: 'redis', status: 'down', detail: m.error ?? 'unreachable' };
  const pct = m.maxMemory ? Math.round((m.usedMemory / m.maxMemory) * 100) : 0;
  const s = worst(m.latencyMs > t.redisLatencyMs ? 'degraded' : 'ok', m.maxMemory && pct > t.redisMemoryPct ? 'degraded' : 'ok');
  return { name: 'redis', status: s, latencyMs: m.latencyMs, detail: `${m.latencyMs} ms${m.maxMemory ? ` · memory ${pct}%` : ''}` };
}

export function queueCheck(name: string, m: { waiting: number; oldestWaitSec: number; failed15m: number }, t = DEFAULT_THRESHOLDS): Check {
  const s = worst(
    m.waiting > t.queueWaiting || m.oldestWaitSec > t.queueOldestWaitSec ? 'degraded' : 'ok',
    m.failed15m > t.queueFailed15m ? 'degraded' : 'ok',
    m.oldestWaitSec > t.queueOldestWaitSec * 6 ? 'down' : 'ok', // nothing processed for 30 min: the worker is gone
  );
  return { name: `queue:${name}`, status: s, detail: `${m.waiting} waiting · oldest ${m.oldestWaitSec}s · ${m.failed15m} failed (15 min)` };
}

export function workerCheck(heartbeatAgeSec: number | null, t = DEFAULT_THRESHOLDS): Check {
  if (heartbeatAgeSec == null) return { name: 'worker', status: 'down', detail: 'no heartbeat' };
  return { name: 'worker', status: heartbeatAgeSec > t.workerHeartbeatSec ? 'down' : 'ok', detail: `last heartbeat ${heartbeatAgeSec}s ago` };
}

export function apiCheck(m: { requests: number; errors5xx: number; p95Ms: number }, t = DEFAULT_THRESHOLDS): Check {
  const pct = m.requests ? (m.errors5xx / m.requests) * 100 : 0;
  const enough = m.requests >= t.apiMinRequests;
  const s = worst(
    enough && pct > t.apiErrorPctDown ? 'down' : enough && pct > t.apiErrorPctDegraded ? 'degraded' : 'ok',
    enough && m.p95Ms > t.apiP95Ms ? 'degraded' : 'ok',
  );
  return { name: 'api', status: s, latencyMs: m.p95Ms, detail: `${m.requests} requests (5 min) · ${pct.toFixed(1)}% errors · p95 ${m.p95Ms} ms` };
}

export function overall(checks: Check[]): Status {
  return worst(...checks.map((c) => c.status));
}

/** Incidents to open (a check went bad) and to close (it is ok again). Degraded→down keeps the same incident. */
export function transitions(open: ReadonlySet<string>, checks: Check[]): { opened: Check[]; resolved: string[] } {
  const bad = checks.filter((c) => c.status !== 'ok');
  return { opened: bad.filter((c) => !open.has(c.name)), resolved: [...open].filter((n) => checks.some((c) => c.name === n && c.status === 'ok')) };
}

/** p95 from latency bucket counts ({ upper bound ms → count }). */
export function p95(buckets: Record<number, number>): number {
  const total = Object.values(buckets).reduce((a, b) => a + b, 0);
  if (!total) return 0;
  let seen = 0;
  for (const ub of Object.keys(buckets).map(Number).sort((a, b) => a - b)) {
    seen += buckets[ub];
    if (seen / total >= 0.95) return ub;
  }
  return Math.max(...Object.keys(buckets).map(Number));
}
export { bucketOf, LATENCY_BUCKETS } from '../common/metrics';

/** A stable fingerprint for an error (same place, same kind → one row): numbers and ids removed. */
export function errorFingerprint(route: string, message: string): string {
  const norm = `${route}|${message}`.replace(/[0-9a-f]{8}-[0-9a-f-]{27}/gi, ':id').replace(/\d+/g, 'N').slice(0, 300);
  let h = 2166136261;
  for (let i = 0; i < norm.length; i++) h = Math.imul(h ^ norm.charCodeAt(i), 16777619) >>> 0;
  return h.toString(16).padStart(8, '0');
}
