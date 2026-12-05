import { Controller, Get, Global, Injectable, Module, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { Prisma, PlanCode } from '@prisma/client';
import { fromPgError } from '../../common/errors';
import { AllowPending, AuthUser, CurrentUser, Public } from '../../common/http';
import { PrismaService, SettingsService } from '../../common/infra';
import { adsForMember, parseAdsSettings } from '../../domain/ads';
import { referencePriceFor } from '../../domain/store-prices';
import { dayWindow, DayWindow, monthWindow } from '../../domain/quota-period';
import { DEFAULT_WELCOME, parseWelcome, withWelcome } from '../../domain/plan-tiers';

export interface Entitlements {
  plan: PlanCode;
  planExpiresAt: Date | null;
  dailyLikes: number;
  dailyMessages: number;
  dailyUndos: number;
  advancedFilters: boolean;
  seeWhoLikedYou: boolean;
  /** Premium: the last 30 members who opened your profile. */
  seeProfileViewers: boolean;
  incognito: boolean;
  priorityVisibility: boolean;
  /** Discovery outside the country the user is in (Free: own country only). */
  searchOutsideCountry: boolean;
  /** Conversations visible in Messages + Archive; -1 = unlimited. */
  visibleConversations: number;
  /** Compliments (a message sent with a like) per calendar month. */
  monthlyCompliments: number;
  /** Voice notes a member may send in one conversation; -1 = unlimited. */
  voiceNotesPerConversation: number;
  /** Native ads in Discovery: only ever true on the Free plan. */
  showAds: boolean;
  /** Counselor plans: directory placement 0–2, "Featured counselor", profile insights. */
  directoryBoost: number;
  featuredBadge: boolean;
  profileInsights: boolean;
  /** Free accounts in their first days: when the raised welcome limits end (else null). */
  welcomeUntil: Date | null;
}

/** Resolves the user's effective plan and its feature values from the DB. */
@Injectable()
export class EntitlementsService {
  private planCache = new Map<PlanCode, { values: Record<string, unknown>; at: number }>();
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
  ) {}

  async forUser(userId: string): Promise<Entitlements> {
    const base = await this.planEntitlements(userId);
    if (base.plan !== 'FREE') return { ...base, welcomeUntil: null };
    // New Free accounts: a welcome period with higher daily limits (plans.freeWelcome).
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { createdAt: true, accountType: true } });
    if (!u || u.accountType !== 'MEMBER') return { ...base, welcomeUntil: null };
    return withWelcome(base, parseWelcome(await this.settings.get('plans.freeWelcome', DEFAULT_WELCOME)), u.createdAt, new Date());
  }

  private async planEntitlements(userId: string): Promise<Omit<Entitlements, 'welcomeUntil'>> {
    const sub = await this.prisma.userSubscription.findFirst({
      where: { userId, status: { in: ['ACTIVE', 'GRACE_PERIOD', 'CANCELLED'] }, expiresAt: { gt: new Date() } },
      orderBy: { expiresAt: 'desc' },
      select: { expiresAt: true, plan: { select: { code: true } } },
    });
    const plan = sub?.plan.code ?? 'FREE';
    const v = await this.planValues(plan);
    const num = (k: string) => (typeof v[k] === 'number' ? (v[k] as number) : 0);
    const bool = (k: string) => v[k] === true;
    return {
      plan,
      planExpiresAt: sub?.expiresAt ?? null,
      dailyLikes: num('daily_likes'),
      dailyMessages: num('daily_messages'),
      dailyUndos: num('daily_undos'),
      advancedFilters: bool('advanced_filters'),
      seeWhoLikedYou: bool('see_who_liked_you'),
      seeProfileViewers: bool('see_profile_viewers'),
      incognito: bool('incognito'),
      priorityVisibility: bool('priority_visibility'),
      searchOutsideCountry: bool('search_outside_country'),
      visibleConversations: typeof v['visible_conversations'] === 'number' ? (v['visible_conversations'] as number) : 5,
      monthlyCompliments: num('monthly_compliments'),
      voiceNotesPerConversation: typeof v['voice_notes_per_conversation'] === 'number' ? (v['voice_notes_per_conversation'] as number) : 10,
      showAds: plan === 'FREE' && bool('show_ads'),
      directoryBoost: Math.max(0, Math.min(2, num('directory_boost'))),
      featuredBadge: bool('featured_badge'),
      profileInsights: bool('profile_insights'),
    };
  }

  invalidate() {
    this.planCache.clear();
  }

  /** Plan of each member (active store subscription, else Free). */
  async planCodes(userIds: string[]): Promise<Map<string, PlanCode>> {
    const out = new Map<string, PlanCode>(userIds.map((id) => [id, 'FREE' as PlanCode]));
    if (userIds.length === 0) return out;
    const subs = await this.prisma.userSubscription.findMany({
      where: { userId: { in: userIds }, status: { in: ['ACTIVE', 'GRACE_PERIOD', 'CANCELLED'] }, expiresAt: { gt: new Date() } },
      orderBy: { expiresAt: 'asc' },
      select: { userId: true, plan: { select: { code: true } } },
    });
    for (const s of subs) out.set(s.userId, s.plan.code as PlanCode); // latest expiry wins
    return out;
  }

  /** A plan's numeric feature (0 when missing). */
  async planNumber(code: PlanCode, key: string): Promise<number> {
    const v = (await this.planValues(code))[key];
    return typeof v === 'number' ? v : 0;
  }

  /** Daily exposure share of each member (times shown per rolling 24 h at normal priority). */
  async dailyExposure(userIds: string[]): Promise<Map<string, number>> {
    const plans = await this.planCodes(userIds);
    const out = new Map<string, number>();
    for (const [id, code] of plans) {
      const n = await this.planNumber(code, 'daily_exposure');
      if (n > 0) out.set(id, n);
    }
    return out;
  }

  private async planValues(code: PlanCode): Promise<Record<string, unknown>> {
    const hit = this.planCache.get(code);
    if (hit && Date.now() - hit.at < 30_000) return hit.values;
    const rows = await this.prisma.featureEntitlement.findMany({ where: { plan: { code } }, select: { featureKey: true, value: true } });
    const values = Object.fromEntries(rows.map((r) => [r.featureKey, r.value]));
    this.planCache.set(code, { values, at: Date.now() });
    return values;
  }
}

export type CounterKey = 'likes' | 'messages' | 'undos' | 'compliments' | `msg:${string}`;

/** Server-side daily quotas. UTC storage, user-local reset. */
@Injectable()
export class QuotaService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly entitlements: EntitlementsService,
    private readonly settings: SettingsService,
  ) {}

  async window(userId: string, now = new Date()): Promise<DayWindow> {
    const u = await this.prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { timezone: true } });
    return dayWindow(now, u.timezone);
  }

  /** Atomically consume one unit (throws QUOTA_EXCEEDED). Returns remaining. */
  async consume(userId: string, key: CounterKey, limit: number, ref?: { type: string; id: string }, tx?: Prisma.TransactionClient, period?: DayWindow): Promise<number> {
    const w = period ?? (await this.window(userId));
    const db = tx ?? this.prisma;
    try {
      const rows = await db.$queryRaw<{ remaining: number }[]>`
        SELECT olfa_consume_quota(${userId}::uuid, ${key}, ${w.start}, ${w.end}, ${limit}, ${ref?.type ?? null}, ${ref?.id ?? null}) AS remaining`;
      return rows[0].remaining;
    } catch (e) {
      throw fromPgError(e) ?? e;
    }
  }

  async used(userId: string, key: CounterKey, w: DayWindow): Promise<number> {
    const row = await this.prisma.usageCounter.findUnique({
      where: { userId_counterKey_periodStart: { userId, counterKey: key, periodStart: w.start } },
      select: { used: true },
    });
    return row?.used ?? 0;
  }

  async status(userId: string) {
    const [e, w] = await Promise.all([this.entitlements.forUser(userId), this.window(userId)]);
    const acct = await this.prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { timezone: true, status: true } });
    const tz = acct.timezone;
    const mw = monthWindow(new Date(), tz);
    const [likes, messages, undos, compliments] = await Promise.all([
      this.used(userId, 'likes', w),
      this.used(userId, 'messages', w),
      this.used(userId, 'undos', w),
      this.used(userId, 'compliments', mw),
    ]);
    const c = (used: number, limit: number) => ({ used, limit, remaining: Math.max(0, limit - used) });
    const ads = adsForMember(e.plan, e.showAds, parseAdsSettings(await this.settings.get('ads.discovery', {})));
    return {
      plan: e.plan,
      planExpiresAt: e.planExpiresAt,
      // Free welcome period: the raised limits end at this moment (null = none)
      welcomeUntil: e.welcomeUntil,
      // PENDING_VERIFICATION: discovery is read-only until the profile is approved
      accountStatus: acct.status,
      resetsAt: w.end, // client renders in local time
      likes: c(likes, e.dailyLikes),
      messages: c(messages, e.dailyMessages),
      undos: c(undos, e.dailyUndos),
      compliments: { ...c(compliments, e.monthlyCompliments), resetsAt: mw.end, period: 'month' },
      features: {
        advancedFilters: e.advancedFilters,
        seeWhoLikedYou: e.seeWhoLikedYou,
        seeProfileViewers: e.seeProfileViewers,
        incognito: e.incognito,
        priorityVisibility: e.priorityVisibility,
        searchOutsideCountry: e.searchOutsideCountry,
        visibleConversations: e.visibleConversations,
        voiceNotesPerConversation: e.voiceNotesPerConversation,
        monthlyCompliments: e.monthlyCompliments,
      },
      // Discovery native ads (Free plan only); the app re-reads this after any plan change.
      ads,
    };
  }
}

@ApiTags('entitlements')
@ApiBearerAuth()
@Controller('v1/me/entitlements')
export class EntitlementsController {
  constructor(private readonly quotas: QuotaService) {}

  /** Plan, feature flags and today's quotas — the app's single source of truth. */
  @AllowPending()
  @Get()
  get(@CurrentUser() u: AuthUser) {
    return this.quotas.status(u.id);
  }
}

@ApiTags('entitlements')
@Controller('v1')
export class PlansController {
  constructor(private readonly prisma: PrismaService) {}

  /**
   * Plans and their (admin-managed) features. The price a member sees and pays
   * is always the one App Store / Google Play return for their storefront; the
   * reference price here is only a fallback label: the storefront's own price
   * (?country= the store's country) when synced, else the base price.
   */
  @Public() @Get('plans')
  async plans(@Query('audience') audience?: string, @Query('country') country?: string) {
    const cc = country && /^[A-Za-z]{2}$/.test(country) ? country.toUpperCase() : null;
    // Member plans unless counselor plans are asked for (older apps never ask).
    const plans = await this.prisma.subscriptionPlan.findMany({
      where: { isActive: true, OR: [{ code: 'FREE' }, { audience: audience === 'PROFESSIONAL' ? 'PROFESSIONAL' : 'MEMBER' }] },
      orderBy: { sortOrder: 'asc' },
      select: {
        code: true, nameAr: true, nameEn: true, nameFr: true, audience: true, highlight: true, taglineAr: true, taglineEn: true, taglineFr: true,
        entitlements: { select: { featureKey: true, value: true } },
        // durations and reference prices come from the dashboard; the store's own price wins in the app
        products: {
          where: { isActive: true },
          orderBy: { durationDays: 'asc' },
          select: { provider: true, productId: true, durationDays: true, referencePriceMinor: true, currency: true, storePrices: { where: cc ? { country: cc } : { country: { in: [] } }, select: { country: true, currency: true, amountMinor: true } } },
        },
      },
    });
    return plans.map((p) => ({
      ...p,
      entitlements: Object.fromEntries(p.entitlements.map((e) => [e.featureKey, e.value])),
      products: p.products.map(({ storePrices, ...x }) => ({ ...x, ...referencePriceFor(cc, x, storePrices) })),
    }));
  }

  @ApiBearerAuth() @AllowPending() @Get('me/payments')
  payments(@CurrentUser() u: AuthUser) {
    return this.prisma.payment.findMany({
      where: { userId: u.id },
      orderBy: { createdAt: 'desc' },
      take: 100,
      select: { id: true, provider: true, amountMinor: true, currency: true, status: true, createdAt: true, subscription: { select: { plan: { select: { code: true } } } } },
    });
  }
}

@Global()
@Module({
  controllers: [EntitlementsController, PlansController],
  providers: [EntitlementsService, QuotaService],
  exports: [EntitlementsService, QuotaService],
})
export class QuotasModule {}
