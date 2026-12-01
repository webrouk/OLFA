import { Controller, Get, HttpCode, Injectable, Module, Post } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { AppError, ErrorCode } from '../../common/errors';
import { AuthUser, CurrentUser, MembersOnly, RateLimit } from '../../common/http';
import { AuditService, PrismaService, SettingsService } from '../../common/infra';
import { accrueBoostCredits, maxBoostCredits, rescheduleOnPlanChange } from '../../domain/boosts';
import { privacyOf } from '../../domain/privacy';
import { EntitlementsService } from '../quotas/quotas.module';

const H = 3_600_000;

/**
 * Boosts: credits earned on a schedule per plan (domain/boosts.ts), spent one
 * at a time to put the profile at the top of Explore for a short window, plus
 * the member's own exposure numbers so the effect is visible and measurable.
 */
@Injectable()
export class BoostsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly entitlements: EntitlementsService,
    private readonly audit: AuditService,
  ) {}

  private async config(userId: string) {
    const ent = await this.entitlements.forUser(userId);
    const intervalHours = await this.entitlements.planNumber(ent.plan, 'boost_interval_hours');
    const dailyShare = await this.entitlements.planNumber(ent.plan, 'daily_exposure');
    const expiryHours = Math.max(1, Math.min(24 * 30, await this.settings.get<number>('boost.expiryHours', 72)));
    const durationMinutes = Math.max(5, Math.min(240, await this.settings.get<number>('boost.durationMinutes', 30)));
    return { plan: ent.plan, intervalHours, dailyShare, expiryHours, durationMinutes };
  }

  /**
   * Grants every credit due up to `now` at its exact schedule time. The
   * member's schedule row is locked meanwhile, and (user, granted_at) is
   * unique, so concurrent or repeated calls never add extra credits.
   */
  private async accrue(userId: string, now: Date, intervalHours: number, expiryHours: number) {
    if (intervalHours <= 0) return;
    await this.prisma.$transaction(async (tx) => {
      // first visit: one credit is due right now
      await tx.$executeRaw`INSERT INTO boost_accrual (user_id, next_grant_at, interval_hours) VALUES (${userId}::uuid, ${now}, ${intervalHours}) ON CONFLICT (user_id) DO NOTHING`;
      const [row] = await tx.$queryRaw<{ next_grant_at: Date; interval_hours: number }[]>`SELECT next_grant_at, interval_hours FROM boost_accrual WHERE user_id = ${userId}::uuid FOR UPDATE`;
      let next = row.next_grant_at;
      if (row.interval_hours !== intervalHours) next = rescheduleOnPlanChange(next, now, intervalHours);
      const r = accrueBoostCredits(next, now, intervalHours, expiryHours);
      if (r.grants.length) {
        await tx.boostCredit.createMany({ data: r.grants.map((g) => ({ userId, grantedAt: g, expiresAt: new Date(g.getTime() + expiryHours * H) })), skipDuplicates: true });
      }
      await tx.$executeRaw`UPDATE boost_accrual SET next_grant_at = ${r.nextGrantAt}, interval_hours = ${intervalHours} WHERE user_id = ${userId}::uuid`;
    });
  }

  /** Shown in Explore / liked during a window. */
  private async windowStats(userId: string, from: Date, to: Date) {
    const [shown, likes] = await Promise.all([
      this.prisma.discoveryHistory.count({ where: { candidateId: userId, action: 'SHOWN', createdAt: { gte: from, lt: to } } }),
      this.prisma.like.count({ where: { toUserId: userId, createdAt: { gte: from, lt: to } } }),
    ]);
    return { shown, likes };
  }

  async status(userId: string) {
    const now = new Date();
    const c = await this.config(userId);
    await this.accrue(userId, now, c.intervalHours, c.expiryHours);
    const [credits, accrual, recent] = await Promise.all([
      this.prisma.boostCredit.findMany({ where: { userId, usedAt: null, expiresAt: { gt: now }, grantedAt: { lte: now } }, orderBy: [{ expiresAt: 'asc' }], select: { grantedAt: true, expiresAt: true } }),
      this.prisma.boostAccrual.findUnique({ where: { userId }, select: { nextGrantAt: true } }),
      this.prisma.boost.findMany({ where: { userId }, orderBy: { startsAt: 'desc' }, take: 2, select: { startsAt: true, endsAt: true } }),
    ]);
    const active = recent.find((b) => b.startsAt <= now && b.endsAt > now) ?? null;
    const last = recent.find((b) => b.endsAt <= now) ?? null;
    const shown24h = await this.prisma.discoveryHistory.count({ where: { candidateId: userId, action: 'SHOWN', createdAt: { gt: new Date(now.getTime() - 24 * H) } } });
    return {
      plan: c.plan,
      intervalHours: c.intervalHours,
      expiryHours: c.expiryHours,
      durationMinutes: c.durationMinutes,
      maxHeld: maxBoostCredits(c.intervalHours, c.expiryHours),
      available: credits.length,
      credits: credits.map((x) => ({ grantedAt: x.grantedAt, expiresAt: x.expiresAt })),
      nextGrantAt: c.intervalHours > 0 ? (accrual?.nextGrantAt ?? null) : null,
      active: active ? { startsAt: active.startsAt, endsAt: active.endsAt, ...(await this.windowStats(userId, active.startsAt, now)) } : null,
      last: last ? { startsAt: last.startsAt, endsAt: last.endsAt, ...(await this.windowStats(userId, last.startsAt, last.endsAt)) } : null,
      exposure: { shown24h, dailyShare: c.dailyShare },
    };
  }

  /** Spends the credit that expires first and boosts the profile now. */
  async start(userId: string) {
    const now = new Date();
    const c = await this.config(userId);
    const user = await this.prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { status: true, frozenAt: true, profile: { select: { userId: true } }, privacy: true } });
    if (user.status !== 'ACTIVE' || user.frozenAt || !user.profile) throw new AppError(ErrorCode.ACCOUNT_NOT_ACTIVE, 'Your profile must be approved and visible to boost it');
    if (privacyOf(user.privacy).incognito) throw new AppError(ErrorCode.CONFLICT, 'Turn incognito off to boost your profile', { reason: 'incognito' });
    await this.accrue(userId, now, c.intervalHours, c.expiryHours);
    const endsAt = new Date(now.getTime() + c.durationMinutes * 60_000);
    await this.prisma.$transaction(async (tx) => {
      // one start at a time per member (the schedule row doubles as the lock)
      await tx.$executeRaw`INSERT INTO boost_accrual (user_id, next_grant_at, interval_hours) VALUES (${userId}::uuid, ${now}, ${Math.max(1, c.intervalHours)}) ON CONFLICT (user_id) DO NOTHING`;
      await tx.$queryRaw`SELECT 1 FROM boost_accrual WHERE user_id = ${userId}::uuid FOR UPDATE`;
      const active = await tx.boost.findFirst({ where: { userId, startsAt: { lte: now }, endsAt: { gt: now } }, select: { endsAt: true } });
      if (active) throw new AppError(ErrorCode.CONFLICT, 'A boost is already running', { reason: 'boost_active', endsAt: active.endsAt.toISOString() });
      const [credit] = await tx.$queryRaw<{ id: string }[]>`SELECT id FROM boost_credits
        WHERE user_id = ${userId}::uuid AND used_at IS NULL AND granted_at <= ${now} AND expires_at > ${now}
        ORDER BY expires_at, granted_at LIMIT 1 FOR UPDATE`;
      if (!credit) {
        const a = await tx.boostAccrual.findUnique({ where: { userId }, select: { nextGrantAt: true } });
        throw new AppError(ErrorCode.QUOTA_EXCEEDED, 'No boost available right now', { quota: 'boosts', nextGrantAt: c.intervalHours > 0 ? (a?.nextGrantAt.toISOString() ?? null) : null });
      }
      // the DB trigger marks the credit used, and refuses anyone else's or an expired one
      await tx.boost.create({ data: { userId, creditId: credit.id, startsAt: now, endsAt } });
    });
    await this.audit.record({ actorType: 'USER', actorId: userId, action: 'boost.start', entityType: 'boost', entityId: userId, after: { endsAt: endsAt.toISOString() } });
    return this.status(userId);
  }
}

@ApiTags('boosts')
@ApiBearerAuth()
@MembersOnly()
@Controller('v1/boosts')
export class BoostsController {
  constructor(private readonly boosts: BoostsService) {}

  /** Credits, the next one, the running boost and its numbers, today's exposure. */
  @RateLimit(240, 3600) @Get()
  status(@CurrentUser() u: AuthUser) {
    return this.boosts.status(u.id);
  }

  /** Boost now (spends the credit that expires first). */
  @RateLimit(20, 3600) @Post() @HttpCode(200)
  start(@CurrentUser() u: AuthUser) {
    return this.boosts.start(u.id);
  }
}

@Module({ controllers: [BoostsController], providers: [BoostsService] })
export class BoostsModule {}
