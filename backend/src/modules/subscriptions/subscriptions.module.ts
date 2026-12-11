import { Body, Controller, Get, HttpCode, Inject, Injectable, Logger, Module, Param, ParseEnumPipe, ParseUUIDPipe, Patch, Post, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiProperty, ApiPropertyOptional, ApiTags } from '@nestjs/swagger';
import { PaymentProvider, PlanCode, Prisma, SubscriptionStatus } from '@prisma/client';
import { Type } from 'class-transformer';
import { ArrayMaxSize, IsArray, IsBoolean, IsIn, IsInt, IsOptional, IsString, IsUUID, Length, Max, MaxLength, Min, MinLength, ValidateNested } from 'class-validator';
import { timingSafeEqual } from 'node:crypto';
import { ENV, Env } from '../../config/env';
import { AppError, ErrorCode } from '../../common/errors';
import { AllowPending, AuthAdmin, AuthUser, CurrentAdmin, CurrentUser, Public, RateLimit, RequirePermissions, NetworkExempt } from '../../common/http';
import { DURATIONS, ENTITLED, validPrice, validProductId } from '../../domain/subscription-admin';
import { AccountKind, Audience, audienceOf, planFitsAccount } from '../../domain/pro-plans';
import { AuditService, PrismaService } from '../../common/infra';
import { currencyExponent } from '../../domain/payments';
import { appleSnapshot, classifyChange, deriveStatus, googleSnapshot, manageUrl, PlanLevel, resolveOwner, StoreSnapshot } from '../../domain/store-subscriptions';
import { NotificationsService } from '../notifications/notifications.module';
import { EntitlementsService } from '../quotas/quotas.module';
import { StorePricesService } from './store-prices.service';
import { StoreGateway } from './store.gateway';

class AppleVerifyDto {
  @ApiProperty({ description: 'StoreKit 2 signed transaction (JWS)' }) @IsString() @MaxLength(20_000) signedTransaction: string;
  @ApiPropertyOptional({ description: 'Signed renewal info (JWS) from Product.SubscriptionInfo.Status' }) @IsOptional() @IsString() @MaxLength(20_000) signedRenewalInfo?: string;
}
class GoogleVerifyDto {
  @ApiProperty() @IsString() @MaxLength(120) productId: string;
  @ApiProperty() @IsString() @MaxLength(4096) purchaseToken: string;
}
class RestoreDto {
  @ApiPropertyOptional({ type: [String] }) @IsOptional() @IsArray() @ArrayMaxSize(20) @IsString({ each: true }) @MaxLength(20_000, { each: true }) apple?: string[];
  @ApiPropertyOptional({ type: [GoogleVerifyDto] }) @IsOptional() @IsArray() @ArrayMaxSize(20) @ValidateNested({ each: true }) @Type(() => GoogleVerifyDto) google?: GoogleVerifyDto[];
}
class AppleNotificationDto {
  @ApiProperty() @IsString() @MaxLength(100_000) signedPayload: string;
}

class UpdatePlanDto {
  @ApiPropertyOptional() @IsOptional() @IsString() @MinLength(1) @MaxLength(40) nameAr?: string;
  @ApiPropertyOptional() @IsOptional() @IsString() @MinLength(1) @MaxLength(40) nameEn?: string;
  @ApiPropertyOptional() @IsOptional() @IsString() @MaxLength(40) nameFr?: string | null;
  @ApiPropertyOptional() @IsOptional() @IsString() @MaxLength(120) taglineAr?: string | null;
  @ApiPropertyOptional() @IsOptional() @IsString() @MaxLength(120) taglineEn?: string | null;
  @ApiPropertyOptional() @IsOptional() @IsString() @MaxLength(120) taglineFr?: string | null;
  @ApiPropertyOptional() @IsOptional() @IsBoolean() highlight?: boolean;
  @ApiPropertyOptional() @IsOptional() @IsBoolean() isActive?: boolean;
  @ApiPropertyOptional() @IsOptional() @IsInt() @Min(0) @Max(99) sortOrder?: number;
}

class CreateProductDto {
  @ApiProperty({ enum: ['APPLE', 'GOOGLE'] }) @IsIn(['APPLE', 'GOOGLE']) provider: 'APPLE' | 'GOOGLE';
  @ApiProperty() @IsString() @MaxLength(100) productId: string;
  @ApiProperty({ enum: DURATIONS }) @IsIn(DURATIONS as unknown as number[]) durationDays: number;
  @ApiPropertyOptional() @IsOptional() @IsInt() @Min(0) @Max(100_000_000) referencePriceMinor?: number | null;
  @ApiPropertyOptional() @IsOptional() @IsString() @Length(3, 3) currency?: string | null;
  @ApiPropertyOptional() @IsOptional() @IsBoolean() isActive?: boolean;
}

class UpdateProductDto {
  @ApiPropertyOptional({ enum: DURATIONS }) @IsOptional() @IsIn(DURATIONS as unknown as number[]) durationDays?: number;
  @ApiPropertyOptional() @IsOptional() @IsBoolean() isActive?: boolean;
  @ApiPropertyOptional() @IsOptional() @IsInt() @Min(0) @Max(100_000_000) referencePriceMinor?: number | null;
  @ApiPropertyOptional() @IsOptional() @IsString() @Length(3, 3) currency?: string | null;
}

class AdminSubscriptionsQuery {
  @ApiPropertyOptional() @IsOptional() @IsIn(['ACTIVE', 'GRACE_PERIOD', 'BILLING_RETRY', 'ON_HOLD', 'PAUSED', 'CANCELLED', 'EXPIRED', 'REFUNDED', 'REVOKED', 'PENDING']) status?: string;
  @ApiPropertyOptional() @IsOptional() @IsIn(['APPLE', 'GOOGLE']) provider?: string;
  @ApiPropertyOptional() @IsOptional() @IsIn(['PLUS', 'PREMIUM', 'PRO_PLUS', 'PRO_PREMIUM']) plan?: string;
  @ApiPropertyOptional() @IsOptional() @IsString() @MaxLength(40) q?: string;
  @ApiPropertyOptional() @IsOptional() @IsUUID() cursor?: string;
}

type Source = 'purchase' | 'restore' | 'notification';

/**
 * In-app subscriptions (Plus / Premium) on the App Store and Google Play.
 * The store is the source of truth: every purchase, renewal, upgrade,
 * downgrade, cancellation, billing problem, refund and restore is verified
 * with the store and applied from its CURRENT state (domain/store-subscriptions).
 */
@Injectable()
export class SubscriptionsService {
  private readonly log = new Logger('Subscriptions');
  constructor(
    private readonly prisma: PrismaService,
    private readonly store: StoreGateway,
    private readonly audit: AuditService,
    private readonly notifications: NotificationsService,
    private readonly entitlements: EntitlementsService,
    @Inject(ENV) private readonly env: Env,
  ) {}

  /** Store products the signed-in account can buy: member plans for members, counselor plans for professionals. */
  async products(accountType?: AccountKind | null) {
    const rows = await this.prisma.planProduct.findMany({
      where: { isActive: true, plan: { isActive: true, ...(accountType ? { audience: audienceOf(accountType) } : {}) } },
      select: { provider: true, productId: true, durationDays: true, plan: { select: { code: true, sortOrder: true, audience: true } } },
    });
    return rows.map((r) => ({ plan: r.plan.code, audience: r.plan.audience, provider: r.provider, productId: r.productId, durationDays: r.durationDays }));
  }

  private async planOf(provider: PaymentProvider, productId: string) {
    const p = await this.prisma.planProduct.findUnique({ where: { provider_productId: { provider, productId } }, select: { planId: true, plan: { select: { code: true, audience: true } } } });
    if (!p) throw new AppError(ErrorCode.STORE_VERIFICATION_FAILED, `unknown product ${productId}`);
    return { planId: p.planId, code: p.plan.code as PlanLevel, audience: p.plan.audience as Audience };
  }

  /** The heart of it: write the store's current state for one subscription. */
  async apply(s: StoreSnapshot, requester: string | null, source: Source) {
    const now = new Date();
    const provider = s.provider as PaymentProvider;
    const plan = await this.planOf(provider, s.productId);
    const pendingPlan = s.pendingProductId ? (await this.planOf(provider, s.pendingProductId).catch(() => null))?.code ?? null : null;
    const existing = await this.prisma.userSubscription.findUnique({
      where: { provider_originalTransactionId: { provider, originalTransactionId: s.originalId } },
      include: { plan: { select: { code: true } } },
    });

    // Who owns it
    let owner: string | null;
    if (requester) {
      const r = resolveOwner({ accountToken: s.accountToken, currentOwner: existing?.userId ?? null, requester, isRestore: source === 'restore' });
      if ('error' in r) throw new AppError(ErrorCode.CONFLICT, 'This purchase belongs to another Meetedia account — use Restore purchases while signed in to it');
      owner = r.owner;
      if (r.transferred) await this.audit.record({ actorType: 'USER', actorId: requester, action: 'subscription.transfer', entityType: 'subscription', entityId: existing!.id, before: { userId: existing!.userId } });
    } else {
      owner = existing?.userId ?? (s.accountToken && (await this.prisma.user.findUnique({ where: { id: s.accountToken }, select: { id: true } }))?.id) ?? null;
    }
    if (!owner) {
      this.log.warn(`store event for an unknown subscription ${provider}:${s.originalId.slice(0, 12)}…`);
      return null;
    }

    // Member plans for members, counselor plans for professionals (also a DB trigger).
    const acct = await this.prisma.user.findUnique({ where: { id: owner }, select: { accountType: true } });
    if (!planFitsAccount(plan.audience, acct?.accountType as AccountKind | null)) {
      if (requester) throw new AppError(ErrorCode.WRONG_ACCOUNT_TYPE, 'This plan is for another account type');
      this.log.warn(`store event for a plan that does not fit the account ${provider}:${s.originalId.slice(0, 12)}…`);
      return null;
    }

    const d = deriveStatus(s, now, existing?.autoRenew ?? true);
    const change = classifyChange(existing ? { plan: existing.plan.code as PlanLevel, expiresAt: existing.expiresAt, pendingPlan: null } : null, { plan: plan.code, expiresAt: d.expiresAt, pendingPlan });
    const data = {
      userId: owner,
      planId: plan.planId,
      status: d.status as SubscriptionStatus,
      productId: s.productId,
      expiresAt: d.expiresAt,
      autoRenew: d.autoRenew,
      pendingProductId: s.pendingProductId,
      graceUntil: s.graceUntil,
      sandbox: s.sandbox,
      lastVerifiedAt: now,
      latestTransactionId: s.latestTransactionId,
      cancelledAt: d.status === 'CANCELLED' ? existing?.cancelledAt ?? now : null,
    };

    const sub = await this.prisma.$transaction(async (tx) => {
      // Idempotency: the app's verify, a restore and a store notice for the same
      // subscription can arrive together. One at a time per store subscription;
      // the next one finds the row (and the payment) already there and updates it.
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtextextended(${`sub:${provider}:${s.originalId}`}, 0))`;
      const cur = await tx.userSubscription.findUnique({ where: { provider_originalTransactionId: { provider, originalTransactionId: s.originalId } }, select: { id: true } });
      const row = cur
        ? await tx.userSubscription.update({ where: { id: cur.id }, data })
        : await tx.userSubscription.create({ data: { ...data, provider, originalTransactionId: s.originalId, startsAt: now } });
      // Google: an upgrade/downgrade issues a new token; the old one stops now.
      if (s.replacesOriginalId) {
        await tx.userSubscription.updateMany({
          where: { provider, originalTransactionId: s.replacesOriginalId, replacedBy: null },
          data: { status: 'EXPIRED', expiresAt: now, replacedBy: row.id, autoRenew: false },
        });
      }
      await this.recordPayment(tx, row.id, owner!, provider, s, d.status);
      return row;
    });

    if (s.needsAcknowledge && provider === 'GOOGLE') await this.store.googleAcknowledge(s.productId, s.originalId);
    this.entitlements.invalidate();
    if (change !== 'none' || existing?.status !== d.status) {
      await this.audit.record({ actorType: source === 'notification' ? 'SYSTEM' : 'USER', actorId: requester ?? undefined, action: `subscription.${change === 'none' ? d.status.toLowerCase() : change}`, entityType: 'subscription', entityId: sub.id, before: existing ? { plan: existing.plan.code, status: existing.status } : undefined, after: { plan: plan.code, status: d.status, pending: pendingPlan, expiresAt: d.expiresAt } });
    }
    if (source === 'notification' && existing?.status !== d.status) {
      if (d.status === 'BILLING_RETRY' || d.status === 'ON_HOLD' || d.status === 'GRACE_PERIOD') await this.notifications.notify(owner, 'SUBSCRIPTION', 'push.subscription_billing_issue', { provider });
      if (d.status === 'EXPIRED') await this.notifications.notify(owner, 'SUBSCRIPTION', 'push.subscription_expired', { provider });
    }
    return { id: sub.id, plan: plan.code, status: d.status, entitled: d.entitled, expiresAt: d.expiresAt, autoRenew: d.autoRenew, pendingPlan, change };
  }

  /** One payment row per store transaction/order; refunds update it. */
  private async recordPayment(tx: Prisma.TransactionClient, subscriptionId: string, userId: string, provider: PaymentProvider, s: StoreSnapshot, status: string) {
    if (!s.latestTransactionId) return;
    const key = { provider_providerPaymentId: { provider, providerPaymentId: s.latestTransactionId } };
    const existing = await tx.payment.findUnique({ where: key, select: { id: true, status: true } });
    if (status === 'REFUNDED') {
      if (existing && existing.status !== 'REFUNDED') {
        await tx.payment.update({ where: { id: existing.id }, data: { status: 'REFUNDED', refundedAt: new Date() } });
        await tx.transaction.create({ data: { paymentId: existing.id, type: 'REFUND', amountMinor: -(s.priceMinor ?? 0), currency: s.currency ?? 'USD' } });
      }
      return;
    }
    if (existing || s.state === 'PENDING') return;
    const p = await tx.payment.create({ data: { userId, subscriptionId, provider, providerPaymentId: s.latestTransactionId, amountMinor: s.priceMinor, currency: s.currency, status: 'SUCCEEDED' } });
    if (s.priceMinor != null && s.currency) await tx.transaction.create({ data: { paymentId: p.id, type: 'CHARGE', amountMinor: s.priceMinor, currency: s.currency } });
  }

  // ── dashboard: subscription management ──

  /** Plans with their features, store products and how many accounts hold each. */
  async catalog() {
    const now = new Date();
    const [plans, counts] = await Promise.all([
      this.prisma.subscriptionPlan.findMany({ orderBy: { sortOrder: 'asc' }, include: { entitlements: { select: { featureKey: true, value: true } }, products: { orderBy: [{ provider: 'asc' }, { durationDays: 'asc' }] } } }),
      this.prisma.userSubscription.groupBy({ by: ['planId'], where: { replacedBy: null, status: { in: ENTITLED as SubscriptionStatus[] }, expiresAt: { gt: now } }, _count: { _all: true } }),
    ]);
    const n = new Map(counts.map((c) => [c.planId, c._count._all]));
    return plans.map((p) => ({ ...p, entitlements: Object.fromEntries(p.entitlements.map((e) => [e.featureKey, e.value])), entitledCount: n.get(p.id) ?? 0 }));
  }

  async updatePlan(code: string, dto: UpdatePlanDto, adminId: string) {
    const before = await this.prisma.subscriptionPlan.findUnique({ where: { code: code as PlanLevel } });
    if (!before) throw new AppError(ErrorCode.NOT_FOUND);
    if (code === 'FREE' && dto.isActive === false) throw new AppError(ErrorCode.VALIDATION, 'The free plan is always available', { field: 'isActive' });
    const clean = (v: string | null | undefined) => (v === undefined ? undefined : v === null || v.trim() === '' ? null : v.trim());
    const after = await this.prisma.subscriptionPlan.update({
      where: { code: code as PlanLevel },
      data: { nameAr: dto.nameAr?.trim(), nameEn: dto.nameEn?.trim(), nameFr: clean(dto.nameFr), taglineAr: clean(dto.taglineAr), taglineEn: clean(dto.taglineEn), taglineFr: clean(dto.taglineFr), highlight: dto.highlight, isActive: dto.isActive, sortOrder: dto.sortOrder },
    });
    this.entitlements.invalidate();
    await this.audit.record({ actorType: 'ADMIN', actorId: adminId, action: 'plan.update', entityType: 'plan', entityId: before.id, before: { isActive: before.isActive, highlight: before.highlight, nameAr: before.nameAr, nameEn: before.nameEn }, after: { isActive: after.isActive, highlight: after.highlight, nameAr: after.nameAr, nameEn: after.nameEn } });
    return after;
  }

  async addProduct(code: string, dto: CreateProductDto, adminId: string) {
    const plan = await this.prisma.subscriptionPlan.findUnique({ where: { code: code as PlanLevel }, select: { id: true } });
    if (!plan) throw new AppError(ErrorCode.NOT_FOUND);
    if (code === 'FREE') throw new AppError(ErrorCode.VALIDATION, 'The free plan has no store products');
    if (!validProductId(dto.provider, dto.productId)) throw new AppError(ErrorCode.VALIDATION, 'Invalid store product id', { field: 'productId' });
    const price = { referencePriceMinor: dto.referencePriceMinor ?? null, currency: dto.currency?.toUpperCase() ?? null };
    if (!validPrice(price)) throw new AppError(ErrorCode.VALIDATION, 'Reference price and currency go together', { field: 'referencePriceMinor' });
    const row = await this.prisma.planProduct.create({ data: { planId: plan.id, provider: dto.provider, productId: dto.productId, durationDays: dto.durationDays, isActive: dto.isActive ?? true, ...price } }).catch((e) => {
      if (e?.code === 'P2002') throw new AppError(ErrorCode.CONFLICT, 'This store product is already linked to a plan');
      throw e;
    });
    await this.audit.record({ actorType: 'ADMIN', actorId: adminId, action: 'plan.product_add', entityType: 'plan_product', entityId: row.id, after: { plan: code, provider: row.provider, productId: row.productId, durationDays: row.durationDays } });
    return row;
  }

  async updateProduct(id: string, dto: UpdateProductDto, adminId: string) {
    const before = await this.prisma.planProduct.findUnique({ where: { id } });
    if (!before) throw new AppError(ErrorCode.NOT_FOUND);
    const price = {
      referencePriceMinor: dto.referencePriceMinor !== undefined ? dto.referencePriceMinor : before.referencePriceMinor,
      currency: dto.currency !== undefined ? (dto.currency?.toUpperCase() ?? null) : before.currency,
    };
    if (!validPrice(price)) throw new AppError(ErrorCode.VALIDATION, 'Reference price and currency go together', { field: 'referencePriceMinor' });
    const after = await this.prisma.planProduct.update({ where: { id }, data: { durationDays: dto.durationDays, isActive: dto.isActive, ...price } });
    await this.audit.record({ actorType: 'ADMIN', actorId: adminId, action: 'plan.product_update', entityType: 'plan_product', entityId: id, before: { durationDays: before.durationDays, isActive: before.isActive, price: before.referencePriceMinor, currency: before.currency }, after: { durationDays: after.durationDays, isActive: after.isActive, price: after.referencePriceMinor, currency: after.currency } });
    return after;
  }

  /** Subscriptions for the dashboard: newest first, filterable; the latest per store subscription. */
  async adminList(q: AdminSubscriptionsQuery) {
    const where: Prisma.UserSubscriptionWhereInput = {
      replacedBy: null,
      status: q.status as SubscriptionStatus | undefined,
      provider: q.provider as PaymentProvider | undefined,
      plan: q.plan ? { code: q.plan as PlanLevel } : undefined,
      ...(q.q ? { user: { OR: [{ phoneE164: { contains: q.q.replace(/\s/g, '') } }, ...(/^[0-9a-f-]{36}$/i.test(q.q) ? [{ id: q.q }] : [])] } } : {}),
    };
    const rows = await this.prisma.userSubscription.findMany({
      where,
      orderBy: [{ updatedAt: 'desc' }, { id: 'asc' }],
      take: 51,
      ...(q.cursor ? { cursor: { id: q.cursor }, skip: 1 } : {}),
      select: {
        id: true, provider: true, status: true, autoRenew: true, startsAt: true, expiresAt: true, graceUntil: true, sandbox: true, lastVerifiedAt: true, productId: true, pendingProductId: true, updatedAt: true,
        plan: { select: { code: true } },
        user: { select: { id: true, phoneE164: true, accountType: true, profile: { select: { displayName: true } } } },
        _count: { select: { payments: true } },
      },
    });
    const more = rows.length > 50;
    return { items: rows.slice(0, 50), nextCursor: more ? rows[49].id : null };
  }

  async adminSummary() {
    const now = new Date();
    const week = new Date(now.getTime() + 7 * 86_400_000);
    const [byStatus, renewingSoon, endingSoon, billing] = await Promise.all([
      this.prisma.userSubscription.groupBy({ by: ['status'], where: { replacedBy: null }, _count: { _all: true } }),
      this.prisma.userSubscription.count({ where: { replacedBy: null, status: 'ACTIVE', autoRenew: true, expiresAt: { gt: now, lt: week } } }),
      this.prisma.userSubscription.count({ where: { replacedBy: null, status: 'CANCELLED', expiresAt: { gt: now, lt: week } } }),
      this.prisma.userSubscription.count({ where: { replacedBy: null, status: { in: ['GRACE_PERIOD', 'BILLING_RETRY', 'ON_HOLD'] } } }),
    ]);
    return { byStatus: Object.fromEntries(byStatus.map((b) => [b.status, b._count._all])), renewingIn7Days: renewingSoon, endingIn7Days: endingSoon, billingIssues: billing };
  }

  /** Re-reads one subscription from the store (App Store Server API / Play Developer API) and applies it. */
  async resync(id: string, adminId: string) {
    const sub = await this.prisma.userSubscription.findUnique({ where: { id }, select: { provider: true, originalTransactionId: true, sandbox: true } });
    if (!sub || !sub.originalTransactionId) throw new AppError(ErrorCode.NOT_FOUND);
    let snap: StoreSnapshot;
    if (sub.provider === 'APPLE') {
      const fresh = await this.store.appleStatus(sub.originalTransactionId, sub.sandbox);
      if (!fresh) throw new AppError(ErrorCode.STORE_VERIFICATION_FAILED, 'App Store Server API not configured or subscription not found');
      snap = appleSnapshot(fresh.transaction, fresh.renewal, new Date(), currencyExponent);
    } else if (sub.provider === 'GOOGLE') {
      snap = googleSnapshot(sub.originalTransactionId, await this.store.googleSubscription(sub.originalTransactionId), new Date());
    } else throw new AppError(ErrorCode.VALIDATION, 'Not a store subscription');
    const r = await this.apply(snap, null, 'notification');
    await this.audit.record({ actorType: 'ADMIN', actorId: adminId, action: 'subscription.resync', entityType: 'subscription', entityId: id, after: r ? { status: r.status, plan: r.plan, expiresAt: r.expiresAt } : undefined });
    return r;
  }

  // ── client calls ──

  async verifyApple(userId: string, dto: AppleVerifyDto, source: Source = 'purchase') {
    const tx = this.store.appleTransaction(dto.signedTransaction);
    let renewal = dto.signedRenewalInfo ? this.store.appleRenewal(dto.signedRenewalInfo) : null;
    if (renewal && renewal.originalTransactionId !== tx.originalTransactionId) renewal = null;
    // Prefer the server's fresh copy when the App Store Server API is configured.
    const fresh = await this.store.appleStatus(tx.originalTransactionId, tx.environment !== 'Production').catch(() => null);
    const snap = fresh ? appleSnapshot(fresh.transaction, fresh.renewal, new Date(), currencyExponent) : appleSnapshot(tx, renewal, new Date(), currencyExponent);
    return this.apply(snap, userId, source);
  }

  async verifyGoogle(userId: string, dto: GoogleVerifyDto, source: Source = 'purchase') {
    const r = await this.store.googleSubscription(dto.purchaseToken);
    const snap = googleSnapshot(dto.purchaseToken, r, new Date());
    if (!r.lineItems.some((l) => l.productId === dto.productId)) throw new AppError(ErrorCode.STORE_VERIFICATION_FAILED, 'product mismatch');
    return this.apply(snap, userId, source);
  }

  /** "Restore purchases": re-verifies everything the device's store account owns. */
  async restore(userId: string, dto: RestoreDto) {
    const results: unknown[] = [];
    const errors: string[] = [];
    for (const jws of dto.apple ?? []) {
      try {
        results.push(await this.verifyApple(userId, { signedTransaction: jws }, 'restore'));
      } catch (e) {
        errors.push(e instanceof AppError ? e.code : 'ERROR');
      }
    }
    for (const g of dto.google ?? []) {
      try {
        results.push(await this.verifyGoogle(userId, g, 'restore'));
      } catch (e) {
        errors.push(e instanceof AppError ? e.code : 'ERROR');
      }
    }
    return { restored: results.length, errors, current: await this.current(userId) };
  }

  async current(userId: string) {
    const ent = await this.entitlements.forUser(userId);
    const sub = await this.prisma.userSubscription.findFirst({
      where: { userId, replacedBy: null, provider: { in: ['APPLE', 'GOOGLE'] } },
      orderBy: [{ expiresAt: 'desc' }],
      include: { plan: { select: { code: true } } },
    });
    const pendingPlan = sub?.pendingProductId ? (await this.planOf(sub.provider, sub.pendingProductId).catch(() => null))?.code ?? null : null;
    const billingIssue = !!sub && ['GRACE_PERIOD', 'BILLING_RETRY', 'ON_HOLD'].includes(sub.status);
    return {
      plan: ent.plan,
      expiresAt: ent.planExpiresAt,
      /** Passed to the store at purchase (appAccountToken / obfuscatedAccountId) so receipts map back to this account. */
      accountToken: userId,
      store: sub
        ? {
            provider: sub.provider,
            productId: sub.productId,
            plan: sub.plan.code,
            status: sub.status,
            autoRenew: sub.autoRenew,
            expiresAt: sub.expiresAt,
            graceUntil: sub.graceUntil,
            pendingPlan,
            billingIssue,
            manageUrl: manageUrl(sub.provider === 'APPLE' ? 'APPLE' : 'GOOGLE', { packageName: this.env.GOOGLE_PACKAGE_NAME, productId: sub.productId ?? undefined }),
          }
        : null,
    };
  }

  // ── store → server ──

  async appleNotification(dto: AppleNotificationDto) {
    const n = this.store.appleNotification(dto.signedPayload);
    const fresh = await this.prisma.purchaseEvent
      .create({ data: { provider: 'APPLE', eventId: n.notificationUUID, eventType: `${n.notificationType}${n.subtype ? ':' + n.subtype : ''}`, payload: { type: n.notificationType, subtype: n.subtype ?? null } } })
      .catch(() => null);
    if (!fresh) return { duplicate: true }; // Apple retries; process once
    try {
      if (n.data?.signedTransactionInfo) {
        const tx = this.store.appleTransaction(n.data.signedTransactionInfo);
        if (tx.expiresDate) {
          const renewal = n.data.signedRenewalInfo ? this.store.appleRenewal(n.data.signedRenewalInfo) : null;
          const r = await this.apply(appleSnapshot(tx, renewal, new Date(), currencyExponent), null, 'notification');
          await this.prisma.purchaseEvent.update({ where: { id: fresh.id }, data: { processedAt: new Date(), userId: r ? (await this.prisma.userSubscription.findUnique({ where: { id: r.id }, select: { userId: true } }))?.userId : null } });
          return { ok: true };
        }
      }
      await this.prisma.purchaseEvent.update({ where: { id: fresh.id }, data: { processedAt: new Date() } });
      return { ok: true };
    } catch (e) {
      await this.prisma.purchaseEvent.update({ where: { id: fresh.id }, data: { error: String(e).slice(0, 500) } });
      throw e;
    }
  }

  /** Google Real-time developer notifications (Pub/Sub push). */
  async googleRtdn(token: string | undefined, body: { message?: { data?: string; messageId?: string } }) {
    const expected = this.env.GOOGLE_RTDN_TOKEN;
    if (!expected || !token || token.length !== expected.length || !timingSafeEqual(Buffer.from(token), Buffer.from(expected))) throw new AppError(ErrorCode.UNAUTHORIZED);
    const raw = body.message?.data ? Buffer.from(body.message.data, 'base64').toString('utf8') : '{}';
    const n = JSON.parse(raw) as {
      packageName?: string;
      subscriptionNotification?: { notificationType: number; purchaseToken: string; subscriptionId: string };
      voidedPurchaseNotification?: { purchaseToken: string; orderId: string; productType: number };
    };
    if (n.packageName && n.packageName !== this.env.GOOGLE_PACKAGE_NAME) return { ignored: true };
    const eventId = body.message?.messageId ?? `${n.subscriptionNotification?.purchaseToken ?? n.voidedPurchaseNotification?.orderId}:${n.subscriptionNotification?.notificationType ?? 'void'}`;
    const fresh = await this.prisma.purchaseEvent
      .create({ data: { provider: 'GOOGLE', eventId: eventId.slice(0, 200), eventType: n.subscriptionNotification ? `SUB:${n.subscriptionNotification.notificationType}` : n.voidedPurchaseNotification ? 'VOIDED' : 'TEST', payload: { type: n.subscriptionNotification?.notificationType ?? null } } })
      .catch(() => null);
    if (!fresh) return { duplicate: true };
    if (n.subscriptionNotification) {
      const t = n.subscriptionNotification.purchaseToken;
      const r = await this.store.googleSubscription(t);
      await this.apply(googleSnapshot(t, r, new Date()), null, 'notification');
    } else if (n.voidedPurchaseNotification) {
      // Refund / chargeback: access ends now.
      const sub = await this.prisma.userSubscription.findUnique({ where: { provider_originalTransactionId: { provider: 'GOOGLE', originalTransactionId: n.voidedPurchaseNotification.purchaseToken } } });
      if (sub) {
        await this.prisma.$transaction([
          this.prisma.userSubscription.update({ where: { id: sub.id }, data: { status: 'REFUNDED', expiresAt: new Date(), autoRenew: false } }),
          this.prisma.payment.updateMany({ where: { provider: 'GOOGLE', providerPaymentId: n.voidedPurchaseNotification.orderId }, data: { status: 'REFUNDED', refundedAt: new Date() } }),
        ]);
        this.entitlements.invalidate();
      }
    }
    await this.prisma.purchaseEvent.update({ where: { id: fresh.id }, data: { processedAt: new Date() } });
    return { ok: true };
  }
}

@ApiTags('subscriptions')
@ApiBearerAuth()
@Controller('v1/subscriptions')
export class SubscriptionsController {
  constructor(private readonly subs: SubscriptionsService) {}

  @AllowPending() @Get('products')
  products(@CurrentUser() u: AuthUser) {
    return this.subs.products(u.accountType as AccountKind | null);
  }

  // members and counselors alike: each can only buy the plans of their audience (checked in apply)
  @AllowPending() @Get('me')
  me(@CurrentUser() u: AuthUser) {
    return this.subs.current(u.id);
  }

  @AllowPending() @RateLimit(30, 3600) @Post('apple') @HttpCode(200)
  apple(@CurrentUser() u: AuthUser, @Body() dto: AppleVerifyDto) {
    return this.subs.verifyApple(u.id, dto);
  }

  @AllowPending() @RateLimit(30, 3600) @Post('google') @HttpCode(200)
  google(@CurrentUser() u: AuthUser, @Body() dto: GoogleVerifyDto) {
    return this.subs.verifyGoogle(u.id, dto);
  }

  @AllowPending() @RateLimit(10, 3600) @Post('restore') @HttpCode(200)
  restore(@CurrentUser() u: AuthUser, @Body() dto: RestoreDto) {
    return this.subs.restore(u.id, dto);
  }

  /** App Store Server Notifications V2 (URL configured in App Store Connect). */
  @Public() @NetworkExempt() @RateLimit(600, 60) @Post('apple/notifications') @HttpCode(200)
  appleNotification(@Body() dto: AppleNotificationDto) {
    return this.subs.appleNotification(dto);
  }

  /** Google Play RTDN through a Pub/Sub push subscription: …/google/rtdn?token=<GOOGLE_RTDN_TOKEN>. */
  @Public() @NetworkExempt() @RateLimit(600, 60) @Post('google/rtdn') @HttpCode(200)
  googleRtdn(@Query('token') token: string | undefined, @Body() body: { message?: { data?: string; messageId?: string } }) {
    return this.subs.googleRtdn(token, body);
  }
}

/** Dashboard: Subscription management (plans, store products, prices, durations, subscribers). */
@ApiTags('admin')
@Controller('v1/admin')
export class AdminSubscriptionsController {
  constructor(
    private readonly subs: SubscriptionsService,
    private readonly prices: StorePricesService,
    private readonly audit: AuditService,
  ) {}

  /** Each storefront's price as published by App Store Connect / Google Play (read-only). */
  @ApiBearerAuth() @RequirePermissions('plans.manage') @Get('store-prices')
  storePrices() {
    return this.prices.list();
  }

  /** Re-read the prices from the stores now (also runs daily in the worker). */
  @ApiBearerAuth() @RequirePermissions('plans.manage') @RateLimit(10, 3600) @Post('store-prices/sync') @HttpCode(200)
  async syncStorePrices(@CurrentAdmin() a: AuthAdmin) {
    const r = await this.prices.sync();
    await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: 'plan.store_prices_sync', entityType: 'plan_product', entityId: 'all', after: { synced: r.synced.length, skipped: r.skipped.length } });
    return r;
  }

  @ApiBearerAuth() @RequirePermissions('plans.manage') @Get('catalog')
  catalog() {
    return this.subs.catalog();
  }

  @ApiBearerAuth() @RequirePermissions('plans.manage') @Patch('plans/:code')
  updatePlan(@Param('code', new ParseEnumPipe(PlanCode)) code: PlanCode, @Body() dto: UpdatePlanDto, @CurrentAdmin() a: AuthAdmin) {
    return this.subs.updatePlan(code, dto, a.id);
  }

  @ApiBearerAuth() @RequirePermissions('plans.manage') @Post('plans/:code/products')
  addProduct(@Param('code', new ParseEnumPipe(PlanCode)) code: PlanCode, @Body() dto: CreateProductDto, @CurrentAdmin() a: AuthAdmin) {
    return this.subs.addProduct(code, dto, a.id);
  }

  @ApiBearerAuth() @RequirePermissions('plans.manage') @Patch('plan-products/:id')
  updateProduct(@Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateProductDto, @CurrentAdmin() a: AuthAdmin) {
    return this.subs.updateProduct(id, dto, a.id);
  }

  @ApiBearerAuth() @RequirePermissions('payments.read') @Get('subscriptions')
  list(@Query() q: AdminSubscriptionsQuery) {
    return this.subs.adminList(q);
  }

  @ApiBearerAuth() @RequirePermissions('payments.read') @Get('subscriptions/summary')
  summary() {
    return this.subs.adminSummary();
  }

  @ApiBearerAuth() @RequirePermissions('plans.manage') @Post('subscriptions/:id/resync') @HttpCode(200)
  resync(@Param('id', ParseUUIDPipe) id: string, @CurrentAdmin() a: AuthAdmin) {
    return this.subs.resync(id, a.id);
  }
}

@Module({ controllers: [SubscriptionsController, AdminSubscriptionsController], providers: [SubscriptionsService, StoreGateway, StorePricesService] })
export class SubscriptionsModule {}
