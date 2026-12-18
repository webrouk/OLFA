import { Global, Inject, Injectable, Logger, Module, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { Prisma, PrismaClient } from '@prisma/client';
import Redis from 'ioredis';
import { errorFingerprint } from '../domain/health';
import { ENV, Env, loadEnv } from '../config/env';
import { AppError, ErrorCode } from './errors';
import { isSealed, MasterKeys, openBody, parseMasterKeys, sealBody } from '../domain/message-crypto';

@Injectable()
export class PrismaService extends PrismaClient implements OnModuleInit, OnModuleDestroy {
  async onModuleInit() {
    await this.$connect();
  }
  async onModuleDestroy() {
    await this.$disconnect();
  }
}

export const REDIS = Symbol('REDIS');

/**
 * Fixed-window counter in Redis, atomic via Lua. Used for OTP abuse limits and
 * per-route API rate limits. Returns the remaining budget or throws.
 */
const RATE_LUA = `
local n = redis.call('INCR', KEYS[1])
if n == 1 then redis.call('EXPIRE', KEYS[1], ARGV[1]) end
local ttl = redis.call('TTL', KEYS[1])
return {n, ttl}
`;

@Injectable()
export class RateLimiter {
  constructor(@Inject(REDIS) private readonly redis: Redis) {}

  async hit(key: string, limit: number, windowSeconds: number): Promise<{ remaining: number; retryAfter: number }> {
    const [count, ttl] = (await this.redis.eval(RATE_LUA, 1, `rl:${key}`, String(windowSeconds))) as [number, number];
    if (count > limit) {
      throw new AppError(ErrorCode.RATE_LIMITED, 'Too many requests', { retryAfter: Math.max(ttl, 1) });
    }
    return { remaining: limit - count, retryAfter: ttl };
  }

  /** Distinct members seen under a key within the window (e.g. chats that got the same text). */
  async distinct(key: string, member: string, windowSeconds: number): Promise<number> {
    const k = `ds:${key}`;
    const r = await this.redis.multi().sadd(k, member).expire(k, windowSeconds, 'NX').scard(k).exec();
    return Number(r?.[2]?.[1] ?? 0);
  }

  /** Counts without refusing (monitoring). */
  async count(key: string, windowSeconds: number): Promise<number> {
    const [n] = (await this.redis.eval(RATE_LUA, 1, `rl:${key}`, String(windowSeconds))) as [number, number];
    return n;
  }
}

/** system_settings with a short in-memory cache (admin edits apply within 30 s). */
@Injectable()
export class SettingsService {
  private cache = new Map<string, { value: unknown; at: number }>();
  private readonly ttlMs = 30_000;
  constructor(private readonly prisma: PrismaService) {}

  async get<T>(key: string, fallback: T): Promise<T> {
    const hit = this.cache.get(key);
    if (hit && Date.now() - hit.at < this.ttlMs) return hit.value as T;
    const row = await this.prisma.systemSetting.findUnique({ where: { key } });
    const value = (row?.value as T | undefined) ?? fallback;
    this.cache.set(key, { value, at: Date.now() });
    return value;
  }

  async set(key: string, value: Prisma.InputJsonValue, adminId: string) {
    await this.prisma.systemSetting.upsert({
      where: { key },
      create: { key, value, updatedBy: adminId },
      update: { value, updatedBy: adminId },
    });
    this.cache.delete(key);
  }
}

export interface AuditEntry {
  actorType: 'ADMIN' | 'USER' | 'SYSTEM';
  actorId?: string | null;
  action: string;
  entityType: string;
  entityId: string;
  before?: unknown;
  after?: unknown;
  reason?: string;
  ipHash?: string;
  requestId?: string;
}

@Injectable()
export class AuditService {
  private readonly log = new Logger('Audit');
  constructor(private readonly prisma: PrismaService) {}

  async record(e: AuditEntry, tx?: Prisma.TransactionClient) {
    const db = tx ?? this.prisma;
    await db.auditLog.create({
      data: {
        actorType: e.actorType,
        actorId: e.actorId ?? null,
        action: e.action,
        entityType: e.entityType,
        entityId: e.entityId,
        before: (e.before ?? undefined) as Prisma.InputJsonValue | undefined,
        after: (e.after ?? undefined) as Prisma.InputJsonValue | undefined,
        reason: e.reason,
        ipHash: e.ipHash,
        requestId: e.requestId,
      },
    });
    this.log.log(`${e.actorType}:${e.actorId ?? '-'} ${e.action} ${e.entityType}:${e.entityId}`);
  }
}

/**
 * Seals / opens chat message bodies at rest (see domain/message-crypto.ts).
 * Without MESSAGE_ENC_KEYS (development only — production refuses to start)
 * bodies are stored as written.
 */
@Injectable()
export class MessageCipher {
  private readonly k: { keys: MasterKeys; current: string } | null;
  private readonly log = new Logger('MessageCipher');
  constructor(@Inject(ENV) env: Env) {
    this.k = parseMasterKeys(env.MESSAGE_ENC_KEYS);
    if (!this.k) this.log.warn('MESSAGE_ENC_KEYS not set: chat messages are stored unencrypted (development only)');
  }
  seal(conversationId: string, senderId: string, plain: string): string {
    return this.k ? sealBody(this.k.keys, this.k.current, conversationId, senderId, plain) : plain;
  }
  /** '' when a body cannot be opened (never the sealed text). */
  open(conversationId: string, senderId: string, stored: string): string {
    if (!stored) return '';
    if (!this.k) return isSealed(stored) ? '' : stored;
    const out = openBody(this.k.keys, conversationId, senderId, stored);
    if (out === null) this.log.error(`message body could not be opened (conversation ${conversationId})`);
    return out ?? '';
  }
}

/**
 * Watches for request tampering: refused tokens, wrong account type, another
 * person's id (404 on an owned resource), unknown fields, rate limits, wrong
 * sign-in codes. Every event is logged (no bodies, phones or tokens); the first
 * one and every burst (default 20 in 10 minutes from one account or IP) go to
 * the audit log as `security.*` so the dashboard can review them.
 */
// (paywall and "under review" refusals are ordinary use, not tampering)
export const SECURITY_CODES = new Set(['UNAUTHORIZED', 'FORBIDDEN', 'WRONG_ACCOUNT_TYPE', 'NOT_FOUND', 'VALIDATION', 'RATE_LIMITED', 'OTP_INVALID', 'OTP_LOCKED']);

@Injectable()
/**
 * Server errors (5xx) grouped by place and kind per hour, for the health page
 * and the daily report. Route + message only — never bodies or personal data.
 */
@Injectable()
export class ErrorTracker {
  constructor(private readonly prisma: PrismaService) {}
  async record(route: string, message: string) {
    try {
      const hour = new Date(Math.floor(Date.now() / 3_600_000) * 3_600_000);
      const msg = message.replace(/\s+/g, ' ').slice(0, 300);
      await this.prisma.$executeRaw`
        INSERT INTO error_events (fingerprint, hour, route, message) VALUES (${errorFingerprint(route, msg)}, ${hour}, ${route.slice(0, 160)}, ${msg})
        ON CONFLICT (fingerprint, hour) DO UPDATE SET count = error_events.count + 1, last_seen = now()`;
    } catch {
      /* tracking never breaks a response */
    }
  }
}

@Injectable()
export class SecurityMonitor {
  private readonly log = new Logger('Security');
  constructor(
    private readonly limiter: RateLimiter,
    private readonly audit: AuditService,
  ) {}

  async observe(e: { code: string; method: string; route: string; userId?: string; ipHash?: string; requestId?: string; tampering?: boolean }) {
    if (!SECURITY_CODES.has(e.code)) return;
    // a 404 is only suspicious on a route that takes an id; a validation error only when unknown fields were sent
    if (e.code === 'NOT_FOUND' && !/:[a-zA-Z]+/.test(e.route)) return;
    if (e.code === 'VALIDATION' && !e.tampering) return;
    const who = e.userId ? `u:${e.userId}` : `ip:${e.ipHash ?? '-'}`;
    this.log.warn(JSON.stringify({ sec: e.code, m: e.method, p: e.route, who, rid: e.requestId }));
    try {
      const n = await this.limiter.count(`sec:${who}`, 600);
      if (n === 1 || n % 20 === 0) {
        await this.audit.record({
          actorType: e.userId ? 'USER' : 'SYSTEM',
          actorId: e.userId,
          action: n === 1 ? `security.${e.code.toLowerCase()}` : 'security.suspicious_burst',
          entityType: e.userId ? 'user' : 'ip',
          entityId: e.userId ?? e.ipHash ?? 'unknown',
          after: { code: e.code, route: `${e.method} ${e.route}`, eventsIn10Min: n },
          ipHash: e.ipHash,
          requestId: e.requestId,
        });
      }
    } catch {
      /* monitoring never breaks a response */
    }
  }
}

@Global()
@Module({
  providers: [
    { provide: ENV, useFactory: () => loadEnv() },
    PrismaService,
    {
      provide: REDIS,
      inject: [ENV],
      useFactory: (env: Env) => new Redis(env.REDIS_URL, { maxRetriesPerRequest: 3, enableAutoPipelining: true }),
    },
    RateLimiter,
    SecurityMonitor,
    MessageCipher,
    SettingsService,
    AuditService,
    ErrorTracker,
  ],
  exports: [ENV, PrismaService, REDIS, RateLimiter, SettingsService, AuditService, SecurityMonitor, MessageCipher, ErrorTracker],
})
export class InfraModule {}
