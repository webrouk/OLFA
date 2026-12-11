
/** API request metrics: one Redis hash per minute (kept 2 h; the hourly roll-up reads them) — req · err (5xx) · b<ms> latency buckets. */
export const METRIC_PREFIX = 'metrics:api:';
export const LATENCY_BUCKETS = [25, 50, 100, 250, 500, 1000, 2000, 5000, 10000];
export const bucketOf = (ms: number) => LATENCY_BUCKETS.find((b) => ms <= b) ?? 30000;

/** The few Redis calls this needs (ioredis satisfies it). */
interface Pipeline {
  hincrby(key: string, field: string, n: number): Pipeline;
  expire(key: string, s: number): Pipeline;
  exec(): Promise<unknown>;
}
export interface MetricsRedis {
  multi(): Pipeline;
}

export async function recordRequest(redis: MetricsRedis, status: number, ms: number) {
  const key = `${METRIC_PREFIX}${Math.floor(Date.now() / 60000)}`;
  const m = redis.multi().hincrby(key, 'req', 1).hincrby(key, `b${bucketOf(ms)}`, 1);
  if (status >= 500) m.hincrby(key, 'err', 1);
  await m.expire(key, 7200).exec();
}
