import { Logger } from '@nestjs/common';
import { utimes, writeFile } from 'node:fs/promises';
import Redis from 'ioredis';
import { PrismaService } from '../../common/infra';
import { HEARTBEAT_KEY } from './health.service';

/**
 * Keeps a process honest so the platform can restart it:
 *  · every 30 s it checks the database and Redis; after `maxFailures` checks
 *    in a row fail (3 min by default) it exits with code 1 — Docker
 *    (`restart: unless-stopped`), systemd or Kubernetes then starts it again;
 *  · the worker also writes a heartbeat (Redis, read by the health monitor and
 *    the API) and touches a file the container healthcheck reads.
 * A healthy process is never touched.
 */
export function startWatchdog(opts: { label: string; prisma: PrismaService; redis: Redis; aliveFile?: string; maxFailures?: number; intervalMs?: number }) {
  const log = new Logger(`Watchdog:${opts.label}`);
  const max = opts.maxFailures ?? 6;
  let failures = 0;
  const tick = async () => {
    try {
      await Promise.race([
        Promise.all([opts.prisma.$queryRaw`SELECT 1`, opts.redis.ping()]),
        new Promise((_, rej) => setTimeout(() => rej(new Error('timeout')), 10_000)),
      ]);
      failures = 0;
      if (opts.aliveFile) {
        await opts.redis.set(HEARTBEAT_KEY, String(Date.now()), 'EX', 600);
        const now = new Date();
        await utimes(opts.aliveFile, now, now).catch(() => writeFile(opts.aliveFile!, String(now.getTime())));
      }
    } catch (e) {
      failures++;
      log.warn(`dependency check failed (${failures}/${max}): ${String(e)}`);
      if (failures >= max) {
        log.error(`database or Redis unreachable for ${(failures * (opts.intervalMs ?? 30_000)) / 1000}s — exiting so the platform restarts this process`);
        process.exit(1);
      }
    }
  };
  void tick();
  return setInterval(() => void tick(), opts.intervalMs ?? 30_000).unref();
}
