/**
 * Continuous monitoring: outside checks of the site and the API (up, how fast,
 * certificate), page speed measured in visitors' browsers (Core Web Vitals),
 * and the periodic report for the developer. Pure helpers; the ops service
 * does the I/O.
 */

export interface MonitorTarget {
  name: string;
  url: string;
  /** Text the page must contain (a 200 with a hosting placeholder is not "up"). */
  expect?: string;
}

/**
 * MONITOR_TARGETS: "name=url" or "name=url|text that must appear", comma
 * separated. Names: letters, digits, dash. Only https (http for local tests).
 */
export function parseTargets(raw: string | undefined): MonitorTarget[] {
  if (!raw) return [];
  const out: MonitorTarget[] = [];
  for (const part of raw.split(',')) {
    const m = /^\s*([a-z0-9-]{1,32})=(https?:\/\/[^|\s]+)(?:\|(.+))?\s*$/i.exec(part);
    if (m) out.push({ name: m[1].toLowerCase(), url: m[2], ...(m[3] ? { expect: m[3].trim() } : {}) });
  }
  return out;
}

export interface CheckResult {
  ok: boolean;
  status: number | null;
  ms: number;
  error?: string;
}

/** A target is down after two failed checks in a row (one blip is not an incident); up again after one success. */
export function targetState(recentOldestFirst: boolean[]): 'up' | 'down' | 'unknown' {
  if (!recentOldestFirst.length) return 'unknown';
  const last = recentOldestFirst[recentOldestFirst.length - 1];
  if (last) return 'up';
  return recentOldestFirst.length >= 2 && !recentOldestFirst[recentOldestFirst.length - 2] ? 'down' : 'up';
}

export const uptimePct = (oks: boolean[]) => (oks.length ? Math.round((1000 * oks.filter(Boolean).length) / oks.length) / 10 : null);

/** Nearest-rank percentile of numbers (unsorted input). */
export function percentile(values: number[], p: number): number | null {
  if (!values.length) return null;
  const s = [...values].sort((a, b) => a - b);
  return s[Math.min(s.length - 1, Math.max(0, Math.ceil((p / 100) * s.length) - 1))];
}

// ───────────── page speed in the field ─────────────

export type Vital = 'LCP' | 'CLS' | 'INP' | 'FCP' | 'TTFB';
export const VITALS: Vital[] = ['LCP', 'INP', 'CLS', 'FCP', 'TTFB'];
/** Google's "good" and "poor" thresholds (ms; CLS unitless). */
const LIMITS: Record<Vital, [number, number]> = { LCP: [2500, 4000], INP: [200, 500], CLS: [0.1, 0.25], FCP: [1800, 3000], TTFB: [800, 1800] };
/** Values beyond these are measurement noise (a tab left open in the background). */
const CAP: Record<Vital, number> = { LCP: 60_000, INP: 20_000, CLS: 10, FCP: 60_000, TTFB: 60_000 };

export const rateVital = (m: Vital, v: number): 'good' | 'needs-improvement' | 'poor' => (v <= LIMITS[m][0] ? 'good' : v <= LIMITS[m][1] ? 'needs-improvement' : 'poor');

/** Cleans one beacon: known metrics only, finite, within range; page path trimmed. */
export function cleanBeacon(b: { page?: unknown; device?: unknown; metrics?: unknown }): { page: string; device: 'mobile' | 'desktop'; metrics: [Vital, number][] } | null {
  const page = typeof b.page === 'string' ? b.page.split(/[?#]/)[0].slice(0, 64) || '/' : null;
  if (!page || !page.startsWith('/')) return null;
  const metrics: [Vital, number][] = [];
  if (b.metrics && typeof b.metrics === 'object') {
    for (const m of VITALS) {
      const v = (b.metrics as Record<string, unknown>)[m];
      if (typeof v === 'number' && Number.isFinite(v) && v >= 0 && v <= CAP[m]) metrics.push([m, m === 'CLS' ? Math.round(v * 1000) / 1000 : Math.round(v)]);
    }
  }
  return metrics.length ? { page, device: b.device === 'desktop' ? 'desktop' : 'mobile', metrics } : null;
}

// ───────────── the developer's report ─────────────

export interface ReportInput {
  period: 'day' | 'week';
  uptime: { name: string; pct: number | null; p95: number | null; certDays: number | null }[];
  incidents: number;
  api: { requests: number; errors: number; p95: number | null };
  serverErrors: { route: string; count: number }[];
  appErrors: { route: string; count: number }[];
  vitals: { metric: Vital; p75: number | null; samples: number }[];
  network: { blocked: number; flagged: number; byKind: Record<string, number> };
}

/** One message (chat webhooks render plain text with line breaks). Worst news first. */
export function reportText(r: ReportInput): { title: string; text: string; worst: 'ok' | 'warn' | 'bad' } {
  const lines: string[] = [];
  const level = { v: 0 }; // 0 ok · 1 warn · 2 bad
  const raise = (w: 'warn' | 'bad') => (level.v = Math.max(level.v, w === 'bad' ? 2 : 1));
  const lowUp = r.uptime.filter((u) => u.pct != null && u.pct < 99.5);
  if (lowUp.length) raise(lowUp.some((u) => (u.pct ?? 100) < 98) ? 'bad' : 'warn');
  const cert = r.uptime.filter((u) => u.certDays != null && u.certDays < 14);
  if (cert.length) raise(cert.some((u) => (u.certDays ?? 99) < 5) ? 'bad' : 'warn');
  const errRate = r.api.requests ? r.api.errors / r.api.requests : 0;
  if (errRate > 0.01) raise(errRate > 0.05 ? 'bad' : 'warn');
  if (r.incidents) raise('warn');
  const poor = r.vitals.filter((v) => v.p75 != null && rateVital(v.metric, v.p75) !== 'good');
  if (poor.length) raise('warn');

  const span = r.period === 'day' ? '24 h' : '7 days';
  lines.push(`Uptime (${span}): ${r.uptime.map((u) => `${u.name} ${u.pct ?? '—'}%${u.p95 != null ? ` · p95 ${u.p95} ms` : ''}`).join(' | ') || 'no checks configured'}`);
  if (cert.length) lines.push(`Certificates expiring: ${cert.map((u) => `${u.name} in ${u.certDays} d`).join(', ')}`);
  lines.push(`Incidents: ${r.incidents}`);
  lines.push(`API: ${r.api.requests} requests, ${r.api.errors} server errors (${(errRate * 100).toFixed(2)}%), p95 ${r.api.p95 ?? '—'} ms`);
  if (r.serverErrors.length) lines.push(`Top server errors: ${r.serverErrors.slice(0, 3).map((e) => `${e.route} ×${e.count}`).join(' · ')}`);
  if (r.appErrors.length) lines.push(`App errors: ${r.appErrors.slice(0, 3).map((e) => `${e.route} ×${e.count}`).join(' · ')}`);
  const v = r.vitals.filter((x) => x.p75 != null);
  lines.push(`Page speed p75: ${v.length ? v.map((x) => `${x.metric} ${x.metric === 'CLS' ? x.p75 : `${x.p75} ms`} (${rateVital(x.metric, x.p75!)})`).join(' · ') : 'no visits measured'}`);
  lines.push(`Network: ${r.network.blocked} refused, ${r.network.flagged} recorded${Object.keys(r.network.byKind).length ? ` (${Object.entries(r.network.byKind).map(([k, n]) => `${k} ${n}`).join(', ')})` : ''}`);
  const worst = (['ok', 'warn', 'bad'] as const)[level.v];
  const icon = worst === 'bad' ? '🔴' : worst === 'warn' ? '🟠' : '🟢';
  return { title: `${icon} ${r.period === 'day' ? 'Daily' : 'Weekly'} report`, text: lines.join('\n'), worst };
}
