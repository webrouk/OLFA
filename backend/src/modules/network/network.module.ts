import { Body, CanActivate, Controller, Delete, ExecutionContext, Get, Global, HttpCode, Inject, Injectable, Module, Param, ParseIntPipe, Post, Put, Query } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { ApiBearerAuth, ApiProperty, ApiPropertyOptional, ApiTags } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import { ArrayMaxSize, IsArray, IsBoolean, IsIn, IsInt, IsObject, IsOptional, IsString, IsUUID, Length, Max, Min, ValidateNested } from 'class-validator';
import { createHash } from 'node:crypto';
import { BullModule, InjectQueue } from '@nestjs/bullmq';
import { Queue } from 'bullmq';
import Redis from 'ioredis';
import { AuditService, ErrorTracker, PrismaService, RateLimiter, REDIS, SettingsService } from '../../common/infra';
import { AuthAdmin, CurrentAdmin, NET_EXEMPT, NetworkExempt, OlfaRequest, Public, Req, RequirePermissions } from '../../common/http';
import { AppError, ErrorCode } from '../../common/errors';
import { cleanBeacon } from '../../domain/monitoring';
import { normalizePolicy, parseCidr } from '../../domain/network';
import { QUEUES } from '../ops/schedules';
import { NetworkService } from './network.service';

/** The message the person sees (the app and the site show their own translated text from `reason`). */
const MESSAGE: Record<string, string> = {
  VPN: 'Please turn off your VPN to continue.',
  TOR: 'Tor connections are not supported. Please connect directly to continue.',
  PROXY: 'Please turn off your proxy to continue.',
  DATACENTER: 'This connection comes from a server, not a phone or home network. Please turn off any VPN or proxy to continue.',
  BOT: 'Too many requests from this connection. Please wait a moment and try again.',
};

/**
 * Global guard, after authentication (so the team's exemption and members
 * allowed from anywhere are known). Health probes, store / payment callbacks
 * and @NetworkExempt routes are never checked.
 */
@Injectable()
export class NetworkGuard implements CanActivate {
  constructor(private readonly reflector: Reflector, private readonly net: NetworkService, private readonly prisma: PrismaService) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    if (ctx.getType() !== 'http') return true;
    if (this.reflector.getAllAndOverride<boolean>(NET_EXEMPT, [ctx.getHandler(), ctx.getClass()])) return true;
    const req = ctx.switchToHttp().getRequest<OlfaRequest>();
    if (req.path.startsWith('/health')) return true;
    let userId = req.user?.id ?? null;
    // a token refresh carries no access token: the session tells who it is (for members allowed from anywhere)
    if (!userId && req.path === '/v1/auth/refresh' && typeof req.body?.refreshToken === 'string') {
      const s = await this.prisma.userSession.findUnique({ where: { refreshTokenHash: createHash('sha256').update(req.body.refreshToken).digest('hex') }, select: { userId: true } }).catch(() => null);
      userId = s?.userId ?? null;
    }
    const a = await this.net.assess({ ip: req.ip ?? '', headers: req.headers, route: `${req.method} ${req.route?.path ?? req.path}`, userId, isAdmin: !!req.admin });
    req.net = a;
    if (a.action === 'BLOCK' || a.action === 'PAUSE') {
      throw new AppError(a.action === 'PAUSE' ? ErrorCode.RATE_LIMITED : ErrorCode.NETWORK_BLOCKED, MESSAGE[a.reason ?? 'VPN'], { reason: a.reason, ...(a.retryAfter ? { retryAfter: a.retryAfter } : {}) });
    }
    if (req.user) this.net.checkLocation(req.user.id, a);
    return true;
  }
}

// ───────────── public: the check, page speed, app errors ─────────────

class BeaconDto {
  @ApiProperty() @IsString() @Length(1, 200) page: string;
  @ApiPropertyOptional({ enum: ['mobile', 'desktop'] }) @IsOptional() @IsIn(['mobile', 'desktop']) device?: string;
  @ApiProperty({ description: '{ LCP, INP, CLS, FCP, TTFB }' }) @IsObject() metrics: Record<string, number>;
}

class AppErrorDto {
  @ApiProperty({ enum: ['crash', 'error', 'network', 'slow'] }) @IsIn(['crash', 'error', 'network', 'slow']) kind: string;
  @ApiProperty() @IsString() @Length(1, 300) message: string;
  @ApiPropertyOptional() @IsOptional() @IsString() @Length(1, 60) screen?: string;
  @ApiProperty({ enum: ['ios', 'android', 'web'] }) @IsIn(['ios', 'android', 'web']) platform: string;
  @ApiPropertyOptional() @IsOptional() @IsString() @Length(1, 20) appVersion?: string;
}

@ApiTags('network')
@Controller('v1')
export class NetworkController {
  constructor(private readonly prisma: PrismaService, private readonly limiter: RateLimiter, private readonly errors: ErrorTracker, private readonly net: NetworkService) {}

  /**
   * Is this connection allowed? The site calls it on load, the app before
   * signing in and from its "Try again" button. Never refused itself.
   */
  @Public() @NetworkExempt() @Get('net/check')
  async check(@Req() req: OlfaRequest) {
    await this.limiter.hit(`netcheck:${req.ipHash}`, 30, 60);
    const a = await this.net.assess({ ip: req.ip ?? '', headers: req.headers, route: 'GET /v1/net/check' });
    const blocked = a.action === 'BLOCK' || a.action === 'PAUSE';
    return { allowed: !blocked, reason: blocked ? a.reason : null, retryAfter: a.retryAfter ?? null, country: a.cls.country };
  }

  /** Page speed from the website (a sample of visits). No address or identifier is kept. */
  @Public() @NetworkExempt() @Post('rum') @HttpCode(204)
  async rum(@Body() dto: BeaconDto, @Req() req: OlfaRequest) {
    await this.limiter.hit(`rum:${req.ipHash}`, 20, 60);
    const b = cleanBeacon(dto);
    if (!b) return;
    await this.prisma.rumSample.createMany({ data: b.metrics.map(([metric, value]) => ({ page: b.page, metric, value, device: b.device })) });
  }

  /** Errors seen in the app (no personal data: kind, message, screen, version) — grouped with the server's own. */
  @Public() @NetworkExempt() @Post('telemetry/app-error') @HttpCode(204)
  async appError(@Body() dto: AppErrorDto, @Req() req: OlfaRequest) {
    await this.limiter.hit(`apperr:${req.ipHash}`, 30, 600);
    const msg = dto.message.replace(/\+?\d[\d\s-]{6,}\d/g, '<number>').replace(/[\w.+-]+@[\w-]+\.[\w.]+/g, '<email>');
    await this.errors.record(`app:${dto.platform}:${dto.screen ?? '-'}${dto.appVersion ? `@${dto.appVersion}` : ''}`, `${dto.kind}: ${msg}`);
  }
}

// ───────────── dashboard ─────────────

class KindsDto {
  @IsBoolean() VPN: boolean;
  @IsBoolean() TOR: boolean;
  @IsBoolean() PROXY: boolean;
  @IsBoolean() DATACENTER: boolean;
  @IsBoolean() BOT: boolean;
}
class PolicyDto {
  @ApiProperty({ enum: ['off', 'flag', 'block'] }) @IsIn(['off', 'flag', 'block']) mode: 'off' | 'flag' | 'block';
  @ApiProperty() @IsObject() @ValidateNested() @Type(() => KindsDto) block: KindsDto;
  @ApiProperty() @IsBoolean() exemptAdmins: boolean;
  @ApiProperty({ type: [String] }) @IsArray() @ArrayMaxSize(500) @IsUUID('4', { each: true }) allowUsers: string[];
  @ApiProperty() @IsInt() @Min(60) @Max(100_000) burstPerMinute: number;
  @ApiProperty() @IsInt() @Min(1) @Max(1440) banMinutes: number;
  @ApiProperty() @IsBoolean() locationCheck: boolean;
}
class RangeDto {
  @ApiProperty({ example: '203.0.113.0/24' }) @IsString() @Length(3, 50) cidr: string;
  @ApiProperty({ enum: ['VPN', 'TOR', 'PROXY', 'DATACENTER', 'ALLOW'] }) @IsIn(['VPN', 'TOR', 'PROXY', 'DATACENTER', 'ALLOW']) kind: string;
  @ApiPropertyOptional() @IsOptional() @IsString() @Length(1, 80) label?: string;
  @ApiPropertyOptional({ description: 'Days until it lapses (empty = never)' }) @IsOptional() @IsInt() @Min(1) @Max(3650) days?: number;
}
class TestDto {
  @ApiProperty() @IsString() @Length(3, 50) ip: string;
}
class EventsQuery {
  @ApiPropertyOptional({ enum: ['FLAG', 'BLOCK', 'PAUSE'] }) @IsOptional() @IsIn(['FLAG', 'BLOCK', 'PAUSE']) action?: string;
}

@ApiTags('admin')
@ApiBearerAuth()
@Controller('v1/admin/network')
export class NetworkAdminController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly audit: AuditService,
    private readonly net: NetworkService,
    @Inject(REDIS) private readonly redis: Redis,
    @InjectQueue(QUEUES.ops) private readonly ops: Queue,
  ) {}

  /** Policy, list sizes, the last 24 h and 7 days by action / kind / country, recent events, open network flags. */
  @RequirePermissions('settings.manage') @Get()
  async overview() {
    const day = new Date(Date.now() - 86_400_000);
    const week = new Date(Date.now() - 7 * 86_400_000);
    const [policy, lists, byKind, byCountry, daily, recent, flags, listsAt] = await Promise.all([
      this.net.policy(),
      this.prisma.netRange.groupBy({ by: ['source', 'kind'], _count: { _all: true } }),
      this.prisma.$queryRaw<{ action: string; kind: string; n: number }[]>`
        SELECT action, k AS kind, count(*)::int AS n FROM net_events, unnest(CASE WHEN cardinality(kinds) = 0 THEN ARRAY['-'] ELSE kinds END) AS k
        WHERE at >= ${day} GROUP BY action, k ORDER BY n DESC`,
      this.prisma.$queryRaw<{ country: string | null; n: number }[]>`
        SELECT country, count(*)::int AS n FROM net_events WHERE at >= ${day} AND action IN ('BLOCK', 'PAUSE') GROUP BY country ORDER BY n DESC LIMIT 8`,
      this.prisma.$queryRaw<{ day: Date; blocked: number; flagged: number }[]>`
        SELECT date_trunc('day', at) AS day, count(*) FILTER (WHERE action IN ('BLOCK', 'PAUSE'))::int AS blocked, count(*) FILTER (WHERE action = 'FLAG')::int AS flagged
        FROM net_events WHERE at >= ${week} GROUP BY 1 ORDER BY 1`,
      this.prisma.netEvent.findMany({ orderBy: { at: 'desc' }, take: 40, select: { id: true, at: true, action: true, kinds: true, signals: true, score: true, country: true, ipPrefix: true, route: true, userId: true, isAdmin: true } }),
      this.prisma.accountFlag.findMany({ where: { status: 'OPEN', kind: { in: ['NETWORK_MISMATCH', 'IMPOSSIBLE_TRAVEL', 'RISKY_NETWORK'] } }, orderBy: { createdAt: 'desc' }, take: 30, select: { id: true, userId: true, kind: true, details: true, createdAt: true } }),
      this.redis.get('net:lists:at').catch(() => null),
    ]);
    return {
      policy,
      lists: lists.map((l) => ({ source: l.source, kind: l.kind, count: l._count._all })),
      listsRefreshed: listsAt ? JSON.parse(listsAt) : null,
      last24h: byKind,
      countries: byCountry,
      daily,
      recent: recent.map((r) => ({ ...r, id: String(r.id) })),
      flags,
    };
  }

  @RequirePermissions('settings.manage') @Put('policy')
  async setPolicy(@Body() dto: PolicyDto, @CurrentAdmin() a: AuthAdmin) {
    const before = await this.net.policy();
    const after = normalizePolicy(dto);
    await this.settings.set('network.policy', after as never, a.id);
    await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: 'network.policy', entityType: 'setting', entityId: 'network.policy', before, after });
    return after;
  }

  /** The team's own ranges (allow list first); list ranges are only counted. */
  @RequirePermissions('settings.manage') @Get('ranges')
  async ranges() {
    const rows = await this.prisma.$queryRaw<{ id: bigint; cidr: string; kind: string; label: string | null; created_at: Date; expires_at: Date | null }[]>`
      SELECT id, host(cidr) || '/' || masklen(cidr) AS cidr, kind, label, created_at, expires_at FROM net_ranges WHERE source = 'MANUAL' ORDER BY (kind = 'ALLOW') DESC, created_at DESC LIMIT 500`;
    return rows.map((r) => ({ ...r, id: String(r.id) }));
  }

  @RequirePermissions('settings.manage') @Post('ranges')
  async addRange(@Body() dto: RangeDto, @CurrentAdmin() a: AuthAdmin) {
    const c = parseCidr(dto.cidr);
    if (!c) throw new AppError(ErrorCode.VALIDATION, 'cidr', { field: 'cidr' });
    // a range wider than /8 (IPv4) or /32 (IPv6) would catch whole countries
    const bits = Number(dto.cidr.split('/')[1] ?? (c.v === 4 ? 32 : 128));
    if ((c.v === 4 && bits < 8) || (c.v === 6 && bits < 32)) throw new AppError(ErrorCode.VALIDATION, 'range too wide', { field: 'cidr' });
    const expires = dto.days ? new Date(Date.now() + dto.days * 86_400_000) : null;
    const [row] = await this.prisma.$queryRaw<{ id: bigint }[]>`
      INSERT INTO net_ranges (cidr, kind, source, label, added_by, expires_at) VALUES (${dto.cidr}::inet, ${dto.kind}, 'MANUAL', ${dto.label ?? null}, ${a.id}::uuid, ${expires})
      ON CONFLICT (cidr, kind, source) DO UPDATE SET label = EXCLUDED.label, expires_at = EXCLUDED.expires_at RETURNING id`;
    await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: 'network.range_add', entityType: 'net_range', entityId: String(row.id), after: { ...dto } });
    await this.net.bump();
    return { id: String(row.id) };
  }

  @RequirePermissions('settings.manage') @Delete('ranges/:id') @HttpCode(204)
  async removeRange(@Param('id', ParseIntPipe) id: number, @CurrentAdmin() a: AuthAdmin) {
    const r = await this.prisma.netRange.deleteMany({ where: { id: BigInt(id), source: 'MANUAL' } });
    if (!r.count) throw new AppError(ErrorCode.NOT_FOUND);
    await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: 'network.range_remove', entityType: 'net_range', entityId: String(id) });
    await this.net.bump();
  }

  /** What would happen to an address now (nothing recorded). */
  @RequirePermissions('settings.manage') @Post('test') @HttpCode(200)
  test(@Body() dto: TestDto) {
    if (!parseCidr(dto.ip)) throw new AppError(ErrorCode.VALIDATION, 'ip', { field: 'ip' });
    return this.net.test(dto.ip.split('/')[0]);
  }

  /** Reload the public lists now (otherwise every 6 hours). */
  @RequirePermissions('settings.manage') @Post('lists/refresh') @HttpCode(202)
  async refresh() {
    await this.ops.add('net-lists', {}, { jobId: `net-lists-manual-${Math.floor(Date.now() / 300_000)}`, removeOnComplete: 10 });
    return { queued: true };
  }

  @RequirePermissions('settings.manage') @Get('events')
  events(@Query() q: EventsQuery) {
    return this.prisma.netEvent
      .findMany({ where: q.action ? { action: q.action } : {}, orderBy: { at: 'desc' }, take: 200 })
      .then((rows) => rows.map((r) => ({ ...r, id: String(r.id) })));
  }
}

@Global()
@Module({
  imports: [BullModule.registerQueue({ name: QUEUES.ops })],
  controllers: [NetworkController, NetworkAdminController],
  providers: [NetworkService, NetworkGuard],
  exports: [NetworkService, NetworkGuard],
})
export class NetworkModule {}
