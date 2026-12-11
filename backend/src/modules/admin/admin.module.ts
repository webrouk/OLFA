import { Body, Controller, Get, HttpCode, Inject, Injectable, Module, Param, ParseEnumPipe, ParseUUIDPipe, Post, Put, Query } from '@nestjs/common';
import { JwtModule, JwtService } from '@nestjs/jwt';
import { ApiBearerAuth, ApiProperty, ApiPropertyOptional, ApiTags } from '@nestjs/swagger';
import { PlanCode, Prisma } from '@prisma/client';
import { APP_PLATFORMS, AppPlatform, AppRelease, DEFAULT_RELEASE, releaseProblems, releaseRegression, settingKey as releaseKey, STORE_URLS } from '../../domain/app-release';
import { OTP_SETTINGS, otpCombinationProblem, otpSettingProblem } from '../../domain/otp-settings';
import { DEFAULT_WELCOME, parseWelcome, UNLIMITED_OK, welcomeProblems } from '../../domain/plan-tiers';
import * as argon2 from 'argon2';
import { Type } from 'class-transformer';
import { ArrayMaxSize, IsArray, IsBoolean, IsDateString, IsEmail, IsIn, IsInt, IsObject, IsOptional, IsString, Length, Max, Min, ValidateNested } from 'class-validator';
import { ENV, Env } from '../../config/env';
import { AppError, ErrorCode } from '../../common/errors';
import { AdminMfaSetup, AuthAdmin, CurrentAdmin, OlfaRequest, Public, RateLimit, Req, RequirePermissions } from '../../common/http';
import * as box from '../../domain/payout';
import { newTotpSecret, otpauthUrl, verifyTotp } from '../../domain/totp';
import { AuditService, PrismaService, SettingsService } from '../../common/infra';
import { parseWeights } from '../../domain/matching';
import { checkTeamChange, isRoleKey, passwordProblem, permissionsOf, ROLE_KEYS, temporaryPassword } from '../../domain/rbac';
import { adsForMember, ADS_LIMITS, AdContentRating, invalidAdsFields, parseAdsSettings } from '../../domain/ads';
import { EntitlementsService } from '../quotas/quotas.module';
import ref from '../../reference/reference.json';
import { IntegrityModule, IntegrityService } from '../integrity/integrity.module';

class AdminLoginDto {
  @ApiProperty() @IsEmail() email: string;
  @ApiProperty() @IsString() @Length(12, 200) password: string;
  @ApiPropertyOptional() @IsOptional() @IsString() @Length(6, 6) totp?: string;
}

/** Admin panel: close an account permanently, or for a period (until a date). */
class TotpCodeDto {
  @ApiProperty() @IsString() @Length(6, 6) code!: string;
}

class UsersQuery {
  @ApiPropertyOptional({ description: 'name, phone or user id' }) @IsOptional() @IsString() @Length(1, 80) q?: string;
  @ApiPropertyOptional() @IsOptional() @IsIn(['PENDING_VERIFICATION', 'ACTIVE', 'REJECTED', 'SUSPENDED', 'RESTRICTED', 'BANNED', 'DELETED']) status?: string;
  @ApiPropertyOptional() @IsOptional() @IsIn(['MEMBER', 'PSYCHOLOGIST', 'FAMILY_COUNSELOR']) accountType?: string;
  @ApiPropertyOptional({ description: 'ISO 3166-1 country of residence' }) @IsOptional() @IsIn(ref.countries) country?: string;
  @ApiPropertyOptional({ description: 'ar | en | fr — Arabic-, English- or French-speaking countries' }) @IsOptional() @IsIn(Object.keys(ref.countryGroups)) countryGroup?: string;
  @ApiPropertyOptional() @IsOptional() @IsIn(['MALE', 'FEMALE']) gender?: string;
  @ApiPropertyOptional({ default: 1 }) @IsOptional() @Type(() => Number) @IsInt() @Min(1) page = 1;
}

class ReportsQuery {
  @ApiPropertyOptional() @IsOptional() @IsIn(['OPEN', 'IN_REVIEW', 'ACTION_TAKEN', 'DISMISSED']) status?: string;
}

class ResolveReportDto {
  @ApiProperty({ enum: ['ACTION_TAKEN', 'DISMISSED'] }) @IsIn(['ACTION_TAKEN', 'DISMISSED']) status!: 'ACTION_TAKEN' | 'DISMISSED';
  @ApiProperty() @IsString() @Length(3, 300) resolution!: string;
}

class HoldDto {
  @ApiProperty() @IsBoolean() on!: boolean;
  @ApiProperty() @IsString() @Length(3, 300) reason!: string;
}

class RestrictDto {
  @ApiProperty({ enum: ['ban', 'suspend'] }) @IsIn(['ban', 'suspend']) action!: 'ban' | 'suspend';
  /** Required for 'suspend' with a period; omitted = until lifted by an admin. */
  @ApiPropertyOptional() @IsOptional() @IsDateString() until?: string;
  /** Shown to the user on the closed-account screen. */
  @ApiProperty() @IsString() @Length(3, 300) reason!: string;
}
class UnrestrictDto {
  @ApiProperty() @IsString() @Length(3, 300) reason!: string;
}

class WeightsDto {
  @ApiProperty() @IsInt() @Min(0) @Max(100) interests: number;
  @ApiProperty() @IsInt() @Min(0) @Max(100) timeline: number;
  @ApiProperty() @IsInt() @Min(0) @Max(100) location: number;
  @ApiProperty() @IsInt() @Min(0) @Max(100) lifestyle: number;
  @ApiProperty() @IsInt() @Min(0) @Max(100) education: number;
  @ApiProperty() @IsInt() @Min(0) @Max(100) preferenceFit: number;
}

class EntitlementsDto {
  @ApiProperty({ example: { daily_likes: 10, daily_messages: 1, advanced_filters: false } }) @IsObject() values: Record<string, number | boolean>;
}

const FEATURE_KEYS: Record<string, 'number' | 'boolean'> = {
  daily_likes: 'number',
  daily_messages: 'number',
  daily_undos: 'number',
  advanced_filters: 'boolean',
  see_who_liked_you: 'boolean',
  see_profile_viewers: 'boolean',
  boost_interval_hours: 'number',
  daily_exposure: 'number',
  monthly_compliments: 'number',
  visible_conversations: 'number', // -1 = unlimited
  voice_notes_per_conversation: 'number', // -1 = unlimited
  search_outside_country: 'boolean',
  incognito: 'boolean',
  priority_visibility: 'boolean',
  show_ads: 'boolean', // Free plan only — refused for paid plans here and by a DB trigger
  // counselor plans (DB trigger P0077: only on FREE = off, and PRO_* plans)
  directory_boost: 'number',
  featured_badge: 'boolean',
  profile_insights: 'boolean',
  commission_percent: 'number', // platform share of each paid consultation, 0–30 (DB trigger too)
};
const PRO_KEYS = new Set(['directory_boost', 'featured_badge', 'profile_insights', 'commission_percent']);

class AdUnitsDto {
  @ApiProperty({ description: 'AdMob native ad unit id for Android, or empty' }) @IsString() @Length(0, 60) android!: string;
  @ApiProperty({ description: 'AdMob native ad unit id for iOS, or empty' }) @IsString() @Length(0, 60) ios!: string;
}

class AdsDto {
  @ApiProperty() @IsBoolean() enabled!: boolean;
  @ApiProperty({ description: 'Show ads to Free-plan members (paid plans never see ads)' }) @IsBoolean() freePlanShowsAds!: boolean;
  @ApiProperty() @IsInt() @Min(ADS_LIMITS.firstAfter[0]) @Max(ADS_LIMITS.firstAfter[1]) firstAfter!: number;
  @ApiProperty() @IsInt() @Min(ADS_LIMITS.interval[0]) @Max(ADS_LIMITS.interval[1]) interval!: number;
  @ApiProperty() @IsInt() @Min(ADS_LIMITS.maxPerSession[0]) @Max(ADS_LIMITS.maxPerSession[1]) maxPerSession!: number;
  @ApiProperty() @IsInt() @Min(ADS_LIMITS.preloadAhead[0]) @Max(ADS_LIMITS.preloadAhead[1]) preloadAhead!: number;
  @ApiProperty() @IsBoolean() personalized!: boolean;
  @ApiProperty({ enum: ['G', 'PG', 'T', 'MA'] }) @IsIn(['G', 'PG', 'T', 'MA']) maxAdContentRating!: AdContentRating;
  @ApiProperty({ type: AdUnitsDto }) @ValidateNested() @Type(() => AdUnitsDto) units!: AdUnitsDto;
}

class TeamMemberDto {
  @ApiProperty() @IsEmail() @Length(5, 160) email: string;
  @ApiProperty() @IsString() @Length(2, 80) name: string;
  @ApiProperty({ enum: ROLE_KEYS, isArray: true }) @IsArray() @ArrayMaxSize(6) @IsIn(ROLE_KEYS as unknown as string[], { each: true }) roles: string[];
}

class TeamRolesDto {
  @ApiProperty({ enum: ROLE_KEYS, isArray: true }) @IsArray() @ArrayMaxSize(6) @IsIn(ROLE_KEYS as unknown as string[], { each: true }) roles: string[];
}

class TeamActiveDto {
  @ApiProperty() @IsBoolean() active: boolean;
}

class PasswordChangeDto {
  @ApiProperty() @IsString() @Length(1, 200) current: string;
  @ApiProperty() @IsString() @Length(12, 200) next: string;
}

class AuditQuery {
  @ApiPropertyOptional() @IsOptional() @IsString() @Length(1, 80) action?: string;
  @ApiPropertyOptional() @IsOptional() @IsString() @Length(1, 80) entityId?: string;
  @ApiPropertyOptional() @IsOptional() @IsString() @Length(1, 40) before?: string; // cursor: id
}

@Injectable()
export class AdminService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly jwt: JwtService,
    private readonly settings: SettingsService,
    private readonly entitlements: EntitlementsService,
    private readonly audit: AuditService,
    @Inject(ENV) private readonly env: Env,
    private readonly integrity: IntegrityService,
  ) {}

  async login(dto: AdminLoginDto, ipHash: string) {
    const admin = await this.prisma.adminUser.findUnique({ where: { email: dto.email.toLowerCase() } });
    // Constant-ish work whether or not the account exists.
    const ok = admin?.isActive ? await argon2.verify(admin.passwordHash, dto.password) : (await argon2.hash(dto.password), false);
    if (!admin || !ok) throw new AppError(ErrorCode.UNAUTHORIZED);
    // Two-factor: once set up, every sign-in needs the current authenticator code (used once).
    let mfa = false;
    if (admin.totpConfirmedAt && admin.totpSecretEnc) {
      if (!dto.totp) throw new AppError(ErrorCode.UNAUTHORIZED, 'Authenticator code required', { totpRequired: true });
      const step = verifyTotp(this.totpSecret(admin.totpSecretEnc), dto.totp);
      if (step === null || (admin.totpLastStep !== null && BigInt(step) <= admin.totpLastStep)) {
        await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'admin.login_totp_failed', entityType: 'admin', entityId: admin.id, ipHash });
        throw new AppError(ErrorCode.UNAUTHORIZED, 'Invalid authenticator code', { totpRequired: true });
      }
      await this.prisma.adminUser.update({ where: { id: admin.id }, data: { totpLastStep: BigInt(step) } });
      mfa = true;
    }
    await this.prisma.adminUser.update({ where: { id: admin.id }, data: { lastLoginAt: new Date() } });
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'admin.login', entityType: 'admin', entityId: admin.id, ipHash });
    return { accessToken: await this.token(admin.id, mfa), mfa, totpSetupRequired: !mfa && this.env.ADMIN_REQUIRE_TOTP, passwordChangeRequired: admin.passwordChangeRequired };
  }

  private token(id: string, mfa: boolean) {
    return this.jwt.signAsync({ sub: id, typ: 'admin', mfa }, { secret: this.env.ADMIN_JWT_SECRET, expiresIn: '8h' });
  }

  private totpKey() {
    if (!this.env.ADMIN_TOTP_KEY) throw new AppError(ErrorCode.INVALID_STATE, 'ADMIN_TOTP_KEY is not configured on the server');
    return Buffer.from(this.env.ADMIN_TOTP_KEY, 'base64');
  }

  private totpSecret(enc: string) {
    return box.open(this.totpKey(), Buffer.from(enc, 'base64'), 'olfa:admin-totp');
  }

  async me(a: AuthAdmin) {
    const x = await this.prisma.adminUser.findUniqueOrThrow({ where: { id: a.id }, select: { id: true, email: true, name: true, totpConfirmedAt: true, lastLoginAt: true, passwordChangeRequired: true } });
    return { ...x, totpEnrolled: !!x.totpConfirmedAt, permissions: a.permissions, roles: a.roles ?? [] };
  }

  /** Step 1 of two-factor set-up: a new secret for the authenticator app (QR / key). */
  async totpSetup(a: AuthAdmin) {
    const x = await this.prisma.adminUser.findUniqueOrThrow({ where: { id: a.id }, select: { email: true, totpConfirmedAt: true } });
    if (x.totpConfirmedAt) throw new AppError(ErrorCode.CONFLICT, 'Two-factor sign-in is already set up');
    const secret = newTotpSecret();
    await this.prisma.adminUser.update({ where: { id: a.id }, data: { totpSecretEnc: box.seal(this.totpKey(), secret, 'olfa:admin-totp').toString('base64'), totpLastStep: null } });
    return { secret, otpauthUrl: otpauthUrl(secret, x.email) };
  }

  /** Step 2: the first valid code confirms it; returns a full (two-factor) session. */
  async totpConfirm(a: AuthAdmin, dto: TotpCodeDto) {
    const x = await this.prisma.adminUser.findUniqueOrThrow({ where: { id: a.id }, select: { totpSecretEnc: true, totpConfirmedAt: true } });
    if (x.totpConfirmedAt || !x.totpSecretEnc) throw new AppError(ErrorCode.INVALID_STATE);
    const step = verifyTotp(this.totpSecret(x.totpSecretEnc), dto.code);
    if (step === null) throw new AppError(ErrorCode.VALIDATION, 'Invalid authenticator code', { field: 'code' });
    await this.prisma.adminUser.update({ where: { id: a.id }, data: { totpConfirmedAt: new Date(), totpLastStep: BigInt(step) } });
    await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: 'admin.totp_enabled', entityType: 'admin', entityId: a.id });
    return { accessToken: await this.token(a.id, true), mfa: true };
  }

  /** Overview counters for the dashboard home. */
  async stats() {
    const day = 86_400_000;
    const n = (q: Promise<number>) => q;
    const [users, active, pendingProfiles, pendingSelfies, newUsers7d, reports, tickets, disputes, withdrawals, counselors, banned, suspended] = await Promise.all([
      n(this.prisma.user.count({ where: { deletedAt: null } })),
      n(this.prisma.user.count({ where: { deletedAt: null, status: 'ACTIVE', lastActiveAt: { gt: new Date(Date.now() - 7 * day) } } })),
      n(this.prisma.verificationRequest.count({ where: { status: 'PENDING', type: 'PROFILE_REVIEW' } })),
      n(this.prisma.verificationRequest.count({ where: { status: 'PENDING', type: 'LIVENESS' } })),
      n(this.prisma.user.count({ where: { createdAt: { gt: new Date(Date.now() - 7 * day) } } })),
      n(this.prisma.report.count({ where: { status: { in: ['OPEN', 'IN_REVIEW'] } } })),
      n(this.prisma.supportTicket.count({ where: { status: 'OPEN' } })),
      n(this.prisma.consultation.count({ where: { escrowStatus: 'DISPUTED' } })),
      n(this.prisma.withdrawal.count({ where: { status: { in: ['REQUESTED', 'PROCESSING'] } } })),
      n(this.prisma.counselorProfile.count({ where: { status: 'PENDING' } })),
      n(this.prisma.user.count({ where: { status: 'BANNED' } })),
      n(this.prisma.user.count({ where: { status: 'SUSPENDED' } })),
    ]);
    // plans (paying members by plan; the rest of the members are Free) and the welcome period
    const now = new Date();
    const welcome = await this.freeWelcome();
    const since = new Date(now.getTime() - day);
    const [subs, members, inWelcome, likes24, matches24, messages24, blocks24, boosts24, otp24] = await Promise.all([
      this.prisma.$queryRaw<{ code: string; n: number }[]>`
        SELECT p.code::text AS code, count(DISTINCT s.user_id)::int AS n FROM user_subscriptions s JOIN subscription_plans p ON p.id = s.plan_id
        WHERE s.status IN ('ACTIVE','GRACE_PERIOD','CANCELLED') AND s.expires_at > now() GROUP BY p.code`,
      this.prisma.user.count({ where: { deletedAt: null, accountType: 'MEMBER' } }),
      welcome.days > 0 ? this.prisma.user.count({ where: { deletedAt: null, accountType: 'MEMBER', createdAt: { gt: new Date(now.getTime() - welcome.days * day) } } }) : Promise.resolve(0),
      this.prisma.like.count({ where: { createdAt: { gt: since } } }),
      this.prisma.match.count({ where: { createdAt: { gt: since } } }),
      this.prisma.message.count({ where: { createdAt: { gt: since } } }),
      this.prisma.blockedUser.count({ where: { createdAt: { gt: since } } }),
      this.prisma.boost.count({ where: { startsAt: { gt: since } } }),
      this.prisma.otpChallenge.count({ where: { createdAt: { gt: since } } }),
    ]);
    const paid = Object.fromEntries(subs.map((r) => [r.code, r.n]));
    const plus = paid.PLUS ?? 0, premium = paid.PREMIUM ?? 0;
    return {
      users, activeLast7Days: active, newUsers7d, banned, suspended,
      queues: { profiles: pendingProfiles, selfies: pendingSelfies, reports, tickets, disputes, withdrawals, counselors },
      plans: { free: Math.max(0, members - plus - premium), plus, premium, inWelcome, welcomeDays: welcome.days },
      last24h: { likes: likes24, matches: matches24, messages: messages24, blocks: blocks24, boosts: boosts24, otp: otp24 },
    };
  }

  /** User search (name, phone or id); phone numbers are masked except the last 4 digits. */
  async users(q: UsersQuery) {
    const take = 25;
    const term = q.q?.trim();
    const where: Prisma.UserWhereInput = {
      ...(q.status ? { status: q.status as Prisma.UserWhereInput['status'] } : { deletedAt: null }),
      ...(q.accountType ? { accountType: q.accountType as Prisma.UserWhereInput['accountType'] } : {}),
      // place and gender (the same country groups members search with)
      ...(q.country || q.countryGroup || q.gender
        ? {
            profile: {
              ...(q.country ? { countryCode: q.country } : q.countryGroup ? { countryCode: { in: (ref.countryGroups as Record<string, string[]>)[q.countryGroup] ?? [] } } : {}),
              ...(q.gender ? { gender: q.gender as 'MALE' | 'FEMALE' } : {}),
            },
          }
        : {}),
      ...(term
        ? {
            OR: [
              ...(/^[0-9a-f-]{36}$/i.test(term) ? [{ id: term }] : []),
              ...(/^\+?[0-9 ]{4,}$/.test(term) ? [{ phoneE164: { contains: term.replace(/\s/g, '') } }] : []),
              { profile: { displayName: { contains: term, mode: 'insensitive' as const } } },
            ],
          }
        : {}),
    };
    const [total, rows] = await Promise.all([
      this.prisma.user.count({ where }),
      this.prisma.user.findMany({
        where,
        orderBy: { createdAt: 'desc' },
        skip: (q.page - 1) * take,
        take,
        select: { id: true, phoneE164: true, status: true, accountType: true, createdAt: true, lastActiveAt: true, suspendedUntil: true, profile: { select: { displayName: true, gender: true, countryCode: true, city: true } } },
      }),
    ]);
    return { total, page: q.page, pageSize: take, items: rows.map(({ phoneE164, ...r }) => ({ ...r, phone: maskPhone(phoneE164) })) };
  }

  async user(id: string) {
    const u = await this.prisma.user.findUnique({
      where: { id },
      select: {
        id: true, phoneE164: true, phoneCountry: true, status: true, accountType: true, locale: true, createdAt: true, lastActiveAt: true, frozenAt: true,
        suspendedUntil: true, restrictionReason: true, restrictedAt: true, deletionRequestedAt: true,
        profile: { select: { displayName: true, gender: true, birthDate: true, countryCode: true, city: true, maritalStatus: true, occupation: true, bio: true, regionCode: true, languages: true, nationality: true, heightCm: true, weightKg: true, completeness: true } },
        verifications: { where: { revokedAt: null }, select: { type: true, verifiedAt: true } },
        // managed on someone's behalf: manager name and relation (admins see the name; the public sees the relation only)
        accountManager: { select: { managerName: true, relation: true, phoneHolder: true, ownerConsentAt: true, createdAt: true, revokedAt: true, revokedBy: true } },
      },
    });
    if (!u) throw new AppError(ErrorCode.NOT_FOUND);
    // activity and safety at a glance (counts only — never messages or who liked whom)
    const now = new Date();
    const [likesToday, boostsHeld, boostActive, blocksMade, blockedBy, devices, matches] = await Promise.all([
      this.prisma.like.count({ where: { fromUserId: id, createdAt: { gt: new Date(now.getTime() - 86_400_000) } } }),
      this.prisma.boostCredit.count({ where: { userId: id, usedAt: null, expiresAt: { gt: now } } }),
      this.prisma.boost.findFirst({ where: { userId: id, startsAt: { lte: now }, endsAt: { gt: now } }, select: { endsAt: true } }),
      this.prisma.blockedUser.count({ where: { blockerId: id } }),
      this.prisma.blockedUser.count({ where: { blockedId: id } }),
      this.prisma.userSession.count({ where: { userId: id, revokedAt: null, expiresAt: { gt: now } } }),
      this.prisma.match.count({ where: { status: 'ACTIVE', OR: [{ userAId: id }, { userBId: id }] } }),
    ]);
    const occCategory = u.profile?.occupation ? ((ref.occupationCategories as Record<string, string>)[u.profile.occupation] ?? null) : null;
    const [reportsAgainst, reportsMade, openTickets, history] = await Promise.all([
      this.prisma.report.count({ where: { reportedUserId: id } }),
      this.prisma.report.count({ where: { reporterId: id } }),
      this.prisma.supportTicket.count({ where: { userId: id, status: { not: 'CLOSED' } } }),
      this.prisma.auditLog.findMany({ where: { entityType: 'user', entityId: id }, orderBy: { createdAt: 'desc' }, take: 20, select: { action: true, actorType: true, reason: true, createdAt: true } }),
    ]);
    const { phoneE164, ...rest } = u;
    return {
      ...rest,
      phone: maskPhone(phoneE164),
      reportsAgainst,
      reportsMade,
      openTickets,
      history,
      occupationCategory: occCategory,
      activity: { likesToday, boostsHeld, boostActiveUntil: boostActive?.endsAt ?? null, blocksMade, blockedBy, devices, matches },
    };
  }

  reports(q: ReportsQuery) {
    return this.prisma.report.findMany({
      where: { status: (q.status ?? { in: ['OPEN', 'IN_REVIEW'] }) as Prisma.ReportWhereInput['status'] },
      orderBy: [{ priority: 'desc' }, { createdAt: 'asc' }],
      take: 100,
      select: {
        id: true, reason: true, details: true, status: true, priority: true, targetType: true, createdAt: true, resolution: true,
        reportedUser: { select: { id: true, status: true, moderationHoldAt: true, moderationHoldReason: true, profile: { select: { displayName: true } }, _count: { select: { violations: true, reportsAgainst: true } } } },
        reporter: { select: { id: true, profile: { select: { displayName: true } } } },
      },
    });
  }

  /** Every recorded violation and signal for one account (moderation history). */
  violations(userId: string) {
    return this.prisma.userViolation.findMany({ where: { userId }, orderBy: { createdAt: 'desc' }, take: 100 });
  }

  /** A moderator lifts or places a review hold by hand. */
  async setHold(userId: string, on: boolean, reason: string, a: AuthAdmin) {
    await this.prisma.user.update({ where: { id: userId }, data: on ? { moderationHoldAt: new Date(), moderationHoldReason: 'moderator' } : { moderationHoldAt: null, moderationHoldReason: null } });
    await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: on ? 'user.hold' : 'user.hold_lifted', entityType: 'user', entityId: userId, reason });
    return { userId, hold: on };
  }

  async resolveReport(id: string, dto: ResolveReportDto, a: AuthAdmin) {
    const r = await this.prisma.report.findUnique({ where: { id }, select: { status: true } });
    if (!r) throw new AppError(ErrorCode.NOT_FOUND);
    if (r.status === 'ACTION_TAKEN' || r.status === 'DISMISSED') throw new AppError(ErrorCode.CONFLICT, 'Already resolved');
    const full = await this.prisma.report.findUniqueOrThrow({ where: { id }, select: { reportedUserId: true, reason: true } });
    const strikesToSuspend = await this.settings.get('safety.strikesToSuspend', 3);
    let suspended = false;
    await this.prisma.$transaction(async (tx) => {
      await tx.report.update({ where: { id }, data: { status: dto.status, resolution: dto.resolution, handledBy: a.id, resolvedAt: new Date() } });
      const uid = full.reportedUserId;
      if (dto.status === 'ACTION_TAKEN') {
        // an upheld report is a violation (weighted by reason); enough of them suspend the account for 7 days
        await tx.userViolation.create({ data: { userId: uid, kind: 'REPORT_UPHELD', severity: violationWeight(full.reason), source: 'REPORT', reportId: id, createdBy: a.id, details: { reason: full.reason } } });
        const since = new Date(Date.now() - 180 * 86_400_000);
        const agg = await tx.userViolation.aggregate({ where: { userId: uid, createdAt: { gt: since } }, _sum: { severity: true } });
        const u = await tx.user.findUniqueOrThrow({ where: { id: uid }, select: { status: true } });
        if ((agg._sum.severity ?? 0) >= strikesToSuspend && (u.status === 'ACTIVE' || u.status === 'RESTRICTED')) {
          const until = new Date(Date.now() + 7 * 86_400_000);
          await tx.user.update({ where: { id: uid }, data: { status: 'SUSPENDED', suspendedUntil: until, restrictionReason: 'violations', restrictedAt: new Date() } });
          await tx.userSession.updateMany({ where: { userId: uid, revokedAt: null }, data: { revokedAt: new Date(), revokedReason: 'admin_suspend' } });
          await this.audit.record({ actorType: 'SYSTEM', action: 'user.auto_suspend', entityType: 'user', entityId: uid, after: { strikes: agg._sum.severity, until: until.toISOString() } }, tx);
          suspended = true;
        }
      }
      // the review is over once no report about this person is still open: lift the hold
      const open = await tx.report.count({ where: { reportedUserId: uid, status: { in: ['OPEN', 'IN_REVIEW'] } } });
      if (open === 0) await tx.user.updateMany({ where: { id: uid, moderationHoldAt: { not: null } }, data: { moderationHoldAt: null, moderationHoldReason: null } });
      await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: 'report.resolve', entityType: 'report', entityId: id, reason: dto.resolution, after: { status: dto.status } }, tx);
    });
    return { id, status: dto.status, suspended };
  }

  /** FAQ with all three languages, for editing. */
  faqAll() {
    return this.prisma.faqEntry.findMany({ orderBy: [{ category: 'asc' }, { sortOrder: 'asc' }] });
  }

  async getWeights() {
    return this.settings.get('matching.weights', {});
  }

  async setWeights(dto: WeightsDto, admin: AuthAdmin) {
    const before = (await this.settings.get<{ version?: number }>('matching.weights', {})) ?? {};
    const next = parseWeights({ ...dto, version: (before.version ?? 0) + 1 });
    await this.settings.set('matching.weights', next as unknown as Prisma.InputJsonValue, admin.id);
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'settings.matching_weights', entityType: 'system_setting', entityId: 'matching.weights', before, after: next });
    return next;
  }

  async plans() {
    return this.prisma.subscriptionPlan.findMany({ orderBy: { sortOrder: 'asc' }, include: { entitlements: { select: { featureKey: true, value: true } } } });
  }

  /** Quota / feature edits apply to all users of the plan within ~30 s, no app update needed. */
  async setEntitlements(code: PlanCode, dto: EntitlementsDto, admin: AuthAdmin) {
    if (code !== 'FREE' && dto.values.show_ads === true) throw new AppError(ErrorCode.VALIDATION, 'Paid plans never show ads', { field: 'show_ads' });
    const pro = code.startsWith('PRO_');
    for (const k of Object.keys(dto.values)) {
      if (PRO_KEYS.has(k) && !pro && code !== 'FREE') throw new AppError(ErrorCode.VALIDATION, 'Counselor features belong to counselor plans', { field: k });
      if (pro && !PRO_KEYS.has(k) && k !== 'show_ads') throw new AppError(ErrorCode.VALIDATION, 'Member features belong to member plans', { field: k });
    }
    if (dto.values.directory_boost !== undefined && ((dto.values.directory_boost as number) > 2 || (code === 'FREE' && dto.values.directory_boost !== 0))) throw new AppError(ErrorCode.VALIDATION, 'Boost is 0–2, and 0 on the free plan', { field: 'directory_boost' });
    const cp = dto.values.commission_percent;
    if (cp !== undefined && (typeof cp !== 'number' || !Number.isInteger(cp) || cp < 0 || cp > 30)) throw new AppError(ErrorCode.VALIDATION, 'Commission is a whole percent 0–30', { field: 'commission_percent' });
    const iv = dto.values.boost_interval_hours;
    if (iv !== undefined && (typeof iv !== 'number' || !Number.isInteger(iv) || iv < 0 || iv > 720)) throw new AppError(ErrorCode.VALIDATION, 'Boost interval is 0 (none) to 720 hours', { field: 'boost_interval_hours' });
    for (const [k, v] of Object.entries(dto.values)) {
      const t = FEATURE_KEYS[k];
      const min = UNLIMITED_OK.has(k) ? -1 : 0; // -1 = unlimited only where the app understands it
      if (!t || typeof v !== t || (t === 'number' && (!Number.isInteger(v) || (v as number) < min || (v as number) > 10000))) {
        throw new AppError(ErrorCode.VALIDATION, `Invalid value for ${k}`);
      }
    }
    const plan = await this.prisma.subscriptionPlan.findUniqueOrThrow({ where: { code }, include: { entitlements: true } });
    const before = Object.fromEntries(plan.entitlements.map((e) => [e.featureKey, e.value]));
    await this.prisma.$transaction(
      Object.entries(dto.values).map(([featureKey, value]) =>
        this.prisma.featureEntitlement.upsert({ where: { planId_featureKey: { planId: plan.id, featureKey } }, create: { planId: plan.id, featureKey, value }, update: { value } }),
      ),
    );
    this.entitlements.invalidate();
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'plan.entitlements', entityType: 'subscription_plan', entityId: code, before, after: dto.values });
    return this.plans();
  }

  /** Welcome period for new Free accounts (days + raised daily limits). */
  async freeWelcome() {
    return parseWelcome(await this.settings.get('plans.freeWelcome', DEFAULT_WELCOME));
  }

  async setFreeWelcome(raw: Record<string, unknown>, admin: AuthAdmin) {
    const bad = welcomeProblems(raw);
    if (bad.length) throw new AppError(ErrorCode.VALIDATION, bad.join('; '));
    const before = await this.freeWelcome();
    const next = parseWelcome(raw);
    await this.settings.set('plans.freeWelcome', next as unknown as Prisma.InputJsonValue, admin.id);
    this.entitlements.invalidate();
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'plan.free_welcome', entityType: 'system_setting', entityId: 'plans.freeWelcome', before, after: next });
    return next;
  }

  /** Discovery ads: settings, the Free-plan switch and what a Free member gets right now. */
  async ads() {
    const settings = parseAdsSettings(await this.settings.get('ads.discovery', {}));
    const row = await this.prisma.featureEntitlement.findFirst({ where: { featureKey: 'show_ads', plan: { code: 'FREE' } }, select: { value: true } });
    const freePlanShowsAds = row?.value === true;
    return { ...settings, freePlanShowsAds, effective: adsForMember('FREE', freePlanShowsAds, settings) };
  }

  async setAds(dto: AdsDto, admin: AuthAdmin) {
    const { freePlanShowsAds, ...rest } = dto;
    const next = { ...rest, units: { android: dto.units.android.trim(), ios: dto.units.ios.trim() } };
    const bad = invalidAdsFields(next);
    if (bad.length) throw new AppError(ErrorCode.VALIDATION, `Invalid: ${bad.join(', ')}`, { fields: bad });
    const before = await this.ads();
    const free = await this.prisma.subscriptionPlan.findUniqueOrThrow({ where: { code: 'FREE' }, select: { id: true } });
    await this.prisma.featureEntitlement.upsert({
      where: { planId_featureKey: { planId: free.id, featureKey: 'show_ads' } },
      create: { planId: free.id, featureKey: 'show_ads', value: freePlanShowsAds },
      update: { value: freePlanShowsAds },
    });
    await this.settings.set('ads.discovery', next as unknown as Prisma.InputJsonValue, admin.id);
    this.entitlements.invalidate();
    const after = await this.ads();
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'settings.ads', entityType: 'system_setting', entityId: 'ads.discovery', before, after });
    return after;
  }

  /** Ban (permanent) or suspend (temporary) — sessions are revoked, the app shows the closed-account screen. */
  /** End a managed-account arrangement (e.g. the owner says they did not agree). */
  async revokeManager(userId: string, reason: string, admin: AuthAdmin) {
    const r = await this.prisma.accountManager.updateMany({ where: { userId, revokedAt: null }, data: { revokedAt: new Date(), revokedBy: 'ADMIN' } });
    if (!r.count) throw new AppError(ErrorCode.NOT_FOUND, 'no active manager');
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'account.manager_revoked', entityType: 'user', entityId: userId, reason });
  }

  async restrict(userId: string, dto: RestrictDto, admin: AuthAdmin) {
    const until = dto.until ? new Date(dto.until) : null;
    if (dto.action === 'suspend' && until && until.getTime() <= Date.now()) throw new AppError(ErrorCode.VALIDATION, 'until must be in the future');
    const before = await this.prisma.user.findUnique({ where: { id: userId }, select: { status: true, suspendedUntil: true } });
    if (!before) throw new AppError(ErrorCode.NOT_FOUND);
    const now = new Date();
    await this.prisma.$transaction(async (tx) => {
      await tx.user.update({
        where: { id: userId },
        data: dto.action === 'ban'
          ? { status: 'BANNED', suspendedUntil: null, restrictionReason: dto.reason, restrictedAt: now }
          : { status: 'SUSPENDED', suspendedUntil: until, restrictionReason: dto.reason, restrictedAt: now },
      });
      await tx.userSession.updateMany({ where: { userId, revokedAt: null }, data: { revokedAt: now, revokedReason: `admin_${dto.action}` } });
      await tx.biometricCredential.updateMany({ where: { userId, revokedAt: null }, data: { revokedAt: now } });
      // a ban also closes the door to new accounts: phone, devices (install + hardware), licence, payout accounts
      if (dto.action === 'ban') await this.integrity.banIdentities(tx, userId, null, admin.id, dto.reason);
      await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: `user.${dto.action}`, entityType: 'user', entityId: userId, reason: dto.reason, before, after: { until: until?.toISOString() ?? null } }, tx);
    });
    return { userId, status: dto.action === 'ban' ? 'BANNED' : 'SUSPENDED', until: until?.toISOString() ?? null };
  }

  async unrestrict(userId: string, dto: UnrestrictDto, admin: AuthAdmin) {
    const before = await this.prisma.user.findUnique({ where: { id: userId }, select: { status: true } });
    if (!before) throw new AppError(ErrorCode.NOT_FOUND);
    if (before.status !== 'BANNED' && before.status !== 'SUSPENDED') throw new AppError(ErrorCode.INVALID_STATE);
    await this.prisma.$transaction(async (tx) => {
      await tx.user.update({ where: { id: userId }, data: { status: 'ACTIVE', suspendedUntil: null, restrictionReason: null, restrictedAt: null } });
      if (before.status === 'BANNED') await tx.bannedIdentity.updateMany({ where: { userId, liftedAt: null }, data: { liftedAt: new Date(), liftedBy: admin.id } });
      await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'user.unrestrict', entityType: 'user', entityId: userId, reason: dto.reason, before }, tx);
    });
    return { userId, status: 'ACTIVE' };
  }

  async setSetting(key: string, value: Prisma.InputJsonValue, admin: AuthAdmin) {
    const known = await this.prisma.systemSetting.findUnique({ where: { key } });
    if (!known) throw new AppError(ErrorCode.NOT_FOUND, 'Unknown setting');
    if (key.startsWith('app.release.')) throw new AppError(ErrorCode.VALIDATION, 'Use PUT /admin/releases/:platform', { field: key });
    if (typeof value !== typeof known.value) throw new AppError(ErrorCode.VALIDATION, 'Type must match the current value');
    const bad = otpSettingProblem(key, value);
    if (bad) throw new AppError(ErrorCode.VALIDATION, `${key} ${bad}`, { field: key });
    await this.settings.set(key, value, admin.id);
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'settings.update', entityType: 'system_setting', entityId: key, before: known.value, after: value });
  }

  // ───────────── sign-in codes (OTP) ─────────────

  /** OTP settings with their safe ranges, and how codes behaved in the last 24 hours. */
  async otp() {
    const values: Record<string, unknown> = {};
    for (const [k, r] of Object.entries(OTP_SETTINGS)) values[k] = await this.settings.get(k, r.fallback);
    values['otp.smsDomain'] = await this.settings.get('otp.smsDomain', 'sukna.online');
    const since = new Date(Date.now() - 86_400_000);
    const [sent, verified, locked, expired] = await Promise.all([
      this.prisma.otpChallenge.count({ where: { createdAt: { gt: since } } }),
      this.prisma.otpChallenge.count({ where: { createdAt: { gt: since }, consumedAt: { not: null } } }),
      this.prisma.$queryRaw<{ n: number }[]>`SELECT count(*)::int AS n FROM otp_challenges WHERE created_at > ${since} AND attempts >= max_attempts AND consumed_at IS NULL`.then((r) => r[0]?.n ?? 0),
      this.prisma.otpChallenge.count({ where: { createdAt: { gt: since }, consumedAt: null, expiresAt: { lt: new Date() } } }),
    ]);
    return { values, ranges: OTP_SETTINGS, last24h: { sent, verified, locked, expired, successRate: sent ? Math.round((verified / sent) * 100) : null } };
  }

  async setOtp(values: Record<string, unknown>, admin: AuthAdmin) {
    const keys = Object.keys(values);
    const allowed = new Set([...Object.keys(OTP_SETTINGS), 'otp.smsDomain']);
    const unknown = keys.filter((k) => !allowed.has(k));
    if (unknown.length) throw new AppError(ErrorCode.VALIDATION, `Unknown: ${unknown.join(', ')}`);
    const problems = keys.map((k) => [k, otpSettingProblem(k, values[k])] as const).filter(([, p]) => p);
    if (problems.length) throw new AppError(ErrorCode.VALIDATION, problems.map(([k, p]) => `${k} ${p}`).join('; '), { fields: problems.map(([k]) => k) });
    const before = (await this.otp()).values;
    const combined = otpCombinationProblem({ ...before, ...values });
    if (combined) throw new AppError(ErrorCode.VALIDATION, combined, { fields: ['otp.ttlSeconds', 'otp.resendCooldownSeconds'] });
    for (const k of keys) await this.settings.set(k, values[k] as Prisma.InputJsonValue, admin.id);
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'settings.otp', entityType: 'system_setting', entityId: 'otp', before, after: values });
    return this.otp();
  }

  // ───────────── app releases (store versions, required updates) ─────────────

  async releases() {
    const out: Record<string, AppRelease & { storeUrl: string }> = {};
    for (const p of APP_PLATFORMS) out[p] = { ...(await this.settings.get<AppRelease>(releaseKey(p), DEFAULT_RELEASE)), storeUrl: STORE_URLS[p] };
    return out;
  }

  async setRelease(platform: AppPlatform, body: unknown, admin: AuthAdmin) {
    const problems = releaseProblems(body);
    if (problems.length) throw new AppError(ErrorCode.VALIDATION, `Invalid: ${problems.join(', ')}`, { fields: problems });
    const b = body as AppRelease;
    const next: AppRelease = { version: b.version, build: b.build, minBuild: b.minBuild, releasedAt: b.releasedAt, notes: { ar: b.notes.ar.trim(), en: b.notes.en.trim(), fr: b.notes.fr.trim() } };
    const before = await this.settings.get<AppRelease>(releaseKey(platform), DEFAULT_RELEASE);
    const back = releaseRegression(before, next);
    if (back) throw new AppError(ErrorCode.VALIDATION, 'A store build never goes back', { fields: [back] });
    await this.settings.set(releaseKey(platform), next as unknown as Prisma.InputJsonValue, admin.id);
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'settings.app_release', entityType: 'system_setting', entityId: releaseKey(platform), before, after: next });
    return this.releases();
  }

  // ───────────── team: admins, roles and permissions ─────────────

  /** Roles with their permissions (read-only: roles are defined by migrations). */
  async roles() {
    const rows = await this.prisma.role.findMany({ orderBy: { id: 'asc' }, select: { key: true, name: true, permissions: { select: { permission: { select: { key: true } } } }, _count: { select: { admins: true } } } });
    const perms = await this.prisma.permission.findMany({ orderBy: { key: 'asc' }, select: { key: true, description: true } });
    return {
      roles: rows.map((r) => ({ key: r.key, name: r.name, permissions: r.permissions.map((p) => p.permission.key).sort(), members: r._count.admins })),
      permissions: perms,
    };
  }

  async team() {
    const rows = await this.prisma.adminUser.findMany({
      orderBy: [{ isActive: 'desc' }, { createdAt: 'asc' }],
      select: { id: true, email: true, name: true, isActive: true, lastLoginAt: true, createdAt: true, totpConfirmedAt: true, passwordChangeRequired: true, roles: { select: { role: { select: { key: true, permissions: { select: { permission: { select: { key: true } } } } } } } } },
    });
    return rows.map(({ roles, totpConfirmedAt, ...a }) => ({
      ...a,
      twoFactor: !!totpConfirmedAt,
      roles: roles.map((r) => r.role.key),
      permissions: permissionsOf(roles.map((r) => ({ permissions: r.role.permissions.map((p) => p.permission.key) }))),
    }));
  }

  private async activeSuperAdmins(tx: Prisma.TransactionClient) {
    // Serialise team changes so two admins can't remove the last super admin at once.
    await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext('olfa:admin-team'))`;
    return tx.adminUser.count({ where: { isActive: true, roles: { some: { role: { key: 'super_admin' } } } } });
  }

  private refuse(code: string) {
    const msg: Record<string, string> = {
      self: 'You cannot change your own roles or access',
      super_admin_only: 'Only a super admin can grant or remove the super admin role',
      last_super_admin: 'At least one active super admin must remain',
      no_roles: 'An active team member needs at least one role',
      unknown_role: 'Unknown role',
    };
    throw new AppError(ErrorCode.FORBIDDEN, msg[code] ?? 'Not allowed', { reason: code });
  }

  /** Adds a team member with a one-time password (shown once, must be changed at first sign-in). */
  async addMember(dto: TeamMemberDto, a: AuthAdmin) {
    const email = dto.email.trim().toLowerCase();
    const roles = [...new Set(dto.roles)];
    if (roles.length === 0) this.refuse('no_roles');
    if (roles.includes('super_admin') && !(a.roles ?? []).includes('super_admin')) this.refuse('super_admin_only');
    const temp = temporaryPassword();
    const passwordHash = await argon2.hash(temp, { type: argon2.argon2id });
    const created = await this.prisma.$transaction(async (tx) => {
      if (await tx.adminUser.findUnique({ where: { email }, select: { id: true } })) throw new AppError(ErrorCode.CONFLICT, 'This email is already on the team');
      const ids = await tx.role.findMany({ where: { key: { in: roles } }, select: { id: true } });
      const x = await tx.adminUser.create({ data: { email, name: dto.name.trim(), passwordHash, passwordChangeRequired: true, roles: { create: ids.map((r) => ({ roleId: r.id })) } }, select: { id: true } });
      await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: 'admin.team_add', entityType: 'admin', entityId: x.id, after: { email, roles } }, tx);
      return x;
    });
    return { id: created.id, temporaryPassword: temp };
  }

  async setRoles(id: string, dto: TeamRolesDto, a: AuthAdmin) {
    const after = [...new Set(dto.roles)].sort();
    await this.prisma.$transaction(async (tx) => {
      const supers = await this.activeSuperAdmins(tx);
      const t = await tx.adminUser.findUnique({ where: { id }, select: { isActive: true, roles: { select: { role: { select: { key: true } } } } } });
      if (!t) throw new AppError(ErrorCode.NOT_FOUND);
      const before = t.roles.map((r) => r.role.key).sort();
      const err = checkTeamChange({ actorId: a.id, actorRoles: a.roles ?? [], targetId: id, before, after, activeBefore: t.isActive, activeAfter: t.isActive, activeSuperAdmins: supers });
      if (err) this.refuse(err);
      const ids = await tx.role.findMany({ where: { key: { in: after } }, select: { id: true } });
      await tx.adminUserRole.deleteMany({ where: { adminId: id } });
      await tx.adminUserRole.createMany({ data: ids.map((r) => ({ adminId: id, roleId: r.id })) });
      await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: 'admin.team_roles', entityType: 'admin', entityId: id, before: { roles: before }, after: { roles: after } }, tx);
    });
    return { id, roles: after };
  }

  /** Switching someone off takes effect on their next request (the guard re-reads it). */
  async setActive(id: string, dto: TeamActiveDto, a: AuthAdmin) {
    await this.prisma.$transaction(async (tx) => {
      const supers = await this.activeSuperAdmins(tx);
      const t = await tx.adminUser.findUnique({ where: { id }, select: { isActive: true, roles: { select: { role: { select: { key: true } } } } } });
      if (!t) throw new AppError(ErrorCode.NOT_FOUND);
      const roles = t.roles.map((r) => r.role.key);
      const err = checkTeamChange({ actorId: a.id, actorRoles: a.roles ?? [], targetId: id, before: roles, after: roles, activeBefore: t.isActive, activeAfter: dto.active, activeSuperAdmins: supers });
      if (err) this.refuse(err);
      await tx.adminUser.update({ where: { id }, data: { isActive: dto.active } });
      await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: dto.active ? 'admin.team_activate' : 'admin.team_deactivate', entityType: 'admin', entityId: id }, tx);
    });
    return { id, active: dto.active };
  }

  /** New one-time password and a fresh two-factor set-up (lost phone / forgotten password). */
  async resetAccess(id: string, a: AuthAdmin) {
    const temp = temporaryPassword();
    const passwordHash = await argon2.hash(temp, { type: argon2.argon2id });
    await this.prisma.$transaction(async (tx) => {
      const t = await tx.adminUser.findUnique({ where: { id }, select: { roles: { select: { role: { select: { key: true } } } } } });
      if (!t) throw new AppError(ErrorCode.NOT_FOUND);
      if (id === a.id) this.refuse('self');
      if (t.roles.some((r) => r.role.key === 'super_admin') && !(a.roles ?? []).includes('super_admin')) this.refuse('super_admin_only');
      await tx.adminUser.update({ where: { id }, data: { passwordHash, passwordChangeRequired: true, totpSecretEnc: null, totpConfirmedAt: null, totpLastStep: null } });
      await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: 'admin.team_reset_access', entityType: 'admin', entityId: id }, tx);
    });
    return { id, temporaryPassword: temp };
  }

  /** The signed-in admin replaces their password (required after a one-time password). */
  async changePassword(dto: PasswordChangeDto, a: AuthAdmin) {
    const x = await this.prisma.adminUser.findUniqueOrThrow({ where: { id: a.id }, select: { email: true, passwordHash: true } });
    if (!(await argon2.verify(x.passwordHash, dto.current))) throw new AppError(ErrorCode.UNAUTHORIZED, 'Current password is wrong');
    const problem = passwordProblem(dto.next, x.email);
    if (problem) throw new AppError(ErrorCode.VALIDATION, 'Choose a stronger password', { reason: problem });
    if (await argon2.verify(x.passwordHash, dto.next)) throw new AppError(ErrorCode.VALIDATION, 'Choose a different password', { reason: 'same' });
    await this.prisma.adminUser.update({ where: { id: a.id }, data: { passwordHash: await argon2.hash(dto.next, { type: argon2.argon2id }), passwordChangeRequired: false } });
    await this.audit.record({ actorType: 'ADMIN', actorId: a.id, action: 'admin.password_change', entityType: 'admin', entityId: a.id });
    return { ok: true };
  }

  /** Newest first, 100 at a time (cursor = last id). */
  async auditLog(q: AuditQuery) {
    const rows = await this.prisma.auditLog.findMany({
      where: {
        ...(q.action ? { action: { startsWith: q.action } } : {}),
        ...(q.entityId ? { entityId: q.entityId } : {}),
        ...(q.before && /^\d+$/.test(q.before) ? { id: { lt: BigInt(q.before) } } : {}),
      },
      orderBy: { id: 'desc' },
      take: 100,
      select: { id: true, actorType: true, actorId: true, action: true, entityType: true, entityId: true, reason: true, before: true, after: true, createdAt: true },
    });
    const adminIds = [...new Set(rows.filter((r) => r.actorType === 'ADMIN' && r.actorId).map((r) => r.actorId!))];
    const names = new Map((await this.prisma.adminUser.findMany({ where: { id: { in: adminIds } }, select: { id: true, name: true } })).map((x) => [x.id, x.name]));
    return {
      items: rows.map((r) => ({ ...r, id: r.id.toString(), actorName: r.actorId ? names.get(r.actorId) ?? null : null })),
      next: rows.length === 100 ? rows[rows.length - 1].id.toString() : null,
    };
  }

  listSettings() {
    return this.prisma.systemSetting.findMany({ orderBy: { key: 'asc' } });
  }
}

/** +971 50 •••• 1234 style: enough to recognise, not to reuse. */
export function maskPhone(e164: string): string {
  return e164.length <= 6 ? '••••' : `${e164.slice(0, 4)} •••• ${e164.slice(-4)}`;
}

@ApiTags('admin')
@Controller('v1/admin')
export class AdminController {
  constructor(private readonly admin: AdminService) {}

  @Public() @RateLimit(10, 900) @Post('auth/login') @HttpCode(200)
  login(@Body() dto: AdminLoginDto, @Req() req: OlfaRequest) {
    return this.admin.login(dto, req.ipHash);
  }

  @ApiBearerAuth() @RequirePermissions() @AdminMfaSetup() @Get('me')
  me(@CurrentAdmin() a: AuthAdmin) {
    return this.admin.me(a);
  }

  @ApiBearerAuth() @RequirePermissions() @AdminMfaSetup() @RateLimit(10, 900) @Post('auth/totp/setup') @HttpCode(200)
  totpSetup(@CurrentAdmin() a: AuthAdmin) {
    return this.admin.totpSetup(a);
  }

  @ApiBearerAuth() @RequirePermissions() @AdminMfaSetup() @RateLimit(10, 900) @Post('auth/totp/confirm') @HttpCode(200)
  totpConfirm(@CurrentAdmin() a: AuthAdmin, @Body() dto: TotpCodeDto) {
    return this.admin.totpConfirm(a, dto);
  }

  @ApiBearerAuth() @RequirePermissions() @AdminMfaSetup() @RateLimit(10, 900) @Post('me/password') @HttpCode(200)
  changePassword(@Body() dto: PasswordChangeDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.changePassword(dto, a);
  }

  @ApiBearerAuth() @RequirePermissions('admins.manage') @Get('team/roles')
  roles() {
    return this.admin.roles();
  }

  @ApiBearerAuth() @RequirePermissions('admins.manage') @Get('team')
  team() {
    return this.admin.team();
  }

  @ApiBearerAuth() @RequirePermissions('admins.manage') @RateLimit(20, 3600) @Post('team')
  addMember(@Body() dto: TeamMemberDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.addMember(dto, a);
  }

  @ApiBearerAuth() @RequirePermissions('admins.manage') @Put('team/:id/roles')
  setRoles(@Param('id', ParseUUIDPipe) id: string, @Body() dto: TeamRolesDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.setRoles(id, dto, a);
  }

  @ApiBearerAuth() @RequirePermissions('admins.manage') @Put('team/:id/active')
  setActive(@Param('id', ParseUUIDPipe) id: string, @Body() dto: TeamActiveDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.setActive(id, dto, a);
  }

  @ApiBearerAuth() @RequirePermissions('admins.manage') @RateLimit(20, 3600) @Post('team/:id/reset-access') @HttpCode(200)
  resetAccess(@Param('id', ParseUUIDPipe) id: string, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.resetAccess(id, a);
  }

  @ApiBearerAuth() @RequirePermissions('audit.read') @Get('audit')
  auditLog(@Query() q: AuditQuery) {
    return this.admin.auditLog(q);
  }

  @ApiBearerAuth() @RequirePermissions() @Get('stats')
  stats() {
    return this.admin.stats();
  }

  @ApiBearerAuth() @RequirePermissions('users.read') @Get('users')
  users(@Query() q: UsersQuery) {
    return this.admin.users(q);
  }

  @ApiBearerAuth() @RequirePermissions('users.read') @Get('users/:id')
  user(@Param('id', ParseUUIDPipe) id: string) {
    return this.admin.user(id);
  }

  @ApiBearerAuth() @RequirePermissions('reports.manage') @Get('reports')
  reports(@Query() q: ReportsQuery) {
    return this.admin.reports(q);
  }

  @ApiBearerAuth() @RequirePermissions('reports.manage') @Post('reports/:id/resolve') @HttpCode(200)
  resolveReport(@Param('id', ParseUUIDPipe) id: string, @Body() dto: ResolveReportDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.resolveReport(id, dto, a);
  }

  @ApiBearerAuth() @RequirePermissions('reports.manage') @Get('users/:id/violations')
  violations(@Param('id', ParseUUIDPipe) id: string) {
    return this.admin.violations(id);
  }

  @ApiBearerAuth() @RequirePermissions('reports.manage') @Post('users/:id/hold') @HttpCode(200)
  hold(@Param('id', ParseUUIDPipe) id: string, @Body() dto: HoldDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.setHold(id, dto.on, dto.reason, a);
  }

  @ApiBearerAuth() @RequirePermissions('support.manage') @Get('support/faq')
  faq() {
    return this.admin.faqAll();
  }

  @ApiBearerAuth() @RequirePermissions('settings.manage') @Get('settings')
  settings() {
    return this.admin.listSettings();
  }

  @ApiBearerAuth() @RequirePermissions('plans.manage') @Get('plans/free-welcome')
  freeWelcome() {
    return this.admin.freeWelcome();
  }

  @ApiBearerAuth() @RequirePermissions('plans.manage') @Put('plans/free-welcome')
  setFreeWelcome(@Body() body: Record<string, unknown>, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.setFreeWelcome(body ?? {}, a);
  }

  @ApiBearerAuth() @RequirePermissions('settings.manage') @Get('otp')
  otp() {
    return this.admin.otp();
  }

  @ApiBearerAuth() @RequirePermissions('settings.manage') @Put('otp')
  setOtp(@Body() body: { values: Record<string, unknown> }, @CurrentAdmin() a: AuthAdmin) {
    if (!body || typeof body.values !== 'object' || body.values === null || Array.isArray(body.values)) throw new AppError(ErrorCode.VALIDATION, 'values must be an object');
    return this.admin.setOtp(body.values, a);
  }

  @ApiBearerAuth() @RequirePermissions('settings.manage') @Get('releases')
  releases() {
    return this.admin.releases();
  }

  @ApiBearerAuth() @RequirePermissions('settings.manage') @Put('releases/:platform')
  setRelease(@Param('platform', new ParseEnumPipe(APP_PLATFORMS)) platform: AppPlatform, @Body() body: unknown, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.setRelease(platform, body, a);
  }

  @ApiBearerAuth() @RequirePermissions('settings.manage') @Put('settings/:key') @HttpCode(204)
  async setting(@Param('key') key: string, @Body() body: { value: Prisma.InputJsonValue }, @CurrentAdmin() a: AuthAdmin) {
    await this.admin.setSetting(key, body.value, a);
  }

  @ApiBearerAuth() @RequirePermissions('users.manage') @Post('users/:id/restrict') @HttpCode(200)
  restrict(@Param('id') id: string, @Body() dto: RestrictDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.restrict(id, dto, a);
  }

  @ApiBearerAuth() @RequirePermissions('users.manage') @Post('users/:id/unrestrict') @HttpCode(200)
  unrestrict(@Param('id') id: string, @Body() dto: UnrestrictDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.unrestrict(id, dto, a);
  }

  @ApiBearerAuth() @RequirePermissions('users.manage') @Post('users/:id/manager/revoke') @HttpCode(204)
  revokeManager(@Param('id', ParseUUIDPipe) id: string, @Body() dto: UnrestrictDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.revokeManager(id, dto.reason, a);
  }

  @ApiBearerAuth() @RequirePermissions('settings.manage') @Get('matching/weights')
  weights() {
    return this.admin.getWeights();
  }

  @ApiBearerAuth() @RequirePermissions('settings.manage') @Put('matching/weights')
  setWeights(@Body() dto: WeightsDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.setWeights(dto, a);
  }

  @ApiBearerAuth() @RequirePermissions('plans.manage') @Get('plans')
  plans() {
    return this.admin.plans();
  }

  @ApiBearerAuth() @RequirePermissions('settings.manage') @Get('ads')
  ads() {
    return this.admin.ads();
  }

  @ApiBearerAuth() @RequirePermissions('settings.manage') @Put('ads')
  setAds(@Body() dto: AdsDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.setAds(dto, a);
  }

  @ApiBearerAuth() @RequirePermissions('plans.manage') @Put('plans/:code/entitlements')
  setEntitlements(@Param('code', new ParseEnumPipe(PlanCode)) code: PlanCode, @Body() dto: EntitlementsDto, @CurrentAdmin() a: AuthAdmin) {
    return this.admin.setEntitlements(code, dto, a);
  }
}

@Module({ imports: [JwtModule.register({}), IntegrityModule], controllers: [AdminController], providers: [AdminService] })
export class AdminModule {}

/** Strike weight of an upheld report. */
export function violationWeight(reason: string): number {
  return reason === 'UNDERAGE' || reason === 'HARASSMENT' || reason === 'SPAM_SCAM' ? 3 : reason === 'INAPPROPRIATE_PHOTO' || reason === 'FAKE_PROFILE' ? 2 : 1;
}
