import { Body, Controller, Delete, Get, HttpCode, Inject, Injectable, Module, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiProperty, ApiPropertyOptional, ApiTags } from '@nestjs/swagger';
import { EducationLevel, MaritalStatus } from '@prisma/client';
import { Transform, Type } from 'class-transformer';
import { ArrayMaxSize, IsArray, IsEnum, IsInt, IsOptional, IsString, IsUUID, Length, Matches, Max, MaxLength, Min, IsIn } from 'class-validator';
import { monthWindow } from '../../domain/quota-period';
import { privacyOf } from '../../domain/privacy';
import { ENV, Env } from '../../config/env';
import { AppError, ErrorCode, fromPgError } from '../../common/errors';
import { AllowPending, AuthUser, CurrentUser, MembersOnly, RateLimit } from '../../common/http';
import { AuditService, MessageCipher, PrismaService, SettingsService } from '../../common/infra';
import { profileInclude, toPublicProfile } from '../profiles/profile.mapper';
import { NotificationsService } from '../notifications/notifications.module';
import { EntitlementsService, QuotaService } from '../quotas/quotas.module';
import { MatchingService } from './matching.service';
import { ChatEvents, MessagingModule } from '../messaging/messaging.module';
import { RequestsModule, RequestsService } from '../requests/requests.module';
import { randomUUID } from 'node:crypto';

import ref from '../../reference/reference.json';

const RELIGIOSITY = ['very_practicing', 'practicing', 'moderate', 'not_practicing'];
const OCC_CATS = Object.fromEntries(Object.values(ref.occupationCategories as Record<string, string>).map((c) => [c, true]));

const csv = ({ value }: { value: unknown }) => (typeof value === 'string' ? value.split(',').filter(Boolean) : value);
const upperCsv = (x: { value: unknown }) => {
  const v = csv(x);
  return Array.isArray(v) ? v.map((c) => (typeof c === 'string' ? c.toUpperCase() : c)) : v;
};

class DiscoveryQuery {
  @ApiPropertyOptional({ default: 10, maximum: 20 }) @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(20) limit = 10;
  @ApiPropertyOptional() @IsOptional() @Type(() => Number) @IsInt() @Min(18) @Max(99) ageMin?: number;
  @ApiPropertyOptional() @IsOptional() @Type(() => Number) @IsInt() @Min(18) @Max(99) ageMax?: number;
  @ApiPropertyOptional({ description: 'ISO 3166-1 alpha-2 (countries.tsv; includes XK)' }) @IsOptional() @Transform(({ value }) => (typeof value === 'string' ? value.toUpperCase() : value)) @IsIn(ref.countries) countryCode?: string;
  @ApiPropertyOptional({ description: 'Premium · comma-separated ISO 3166-1 codes (up to 60)' }) @IsOptional() @Transform((x) => upperCsv(x)) @IsArray() @ArrayMaxSize(60) @IsIn(ref.countries, { each: true }) countryCodes?: string[];
  @ApiPropertyOptional({ description: 'Premium · ar | en | fr | es: Arabic-, English-, French- or Spanish-speaking countries', enum: Object.keys(ref.countryGroups), isArray: true }) @IsOptional() @Transform(csv) @IsArray() @ArrayMaxSize(3) @IsIn(Object.keys(ref.countryGroups), { each: true }) countryGroups?: string[];
  @ApiPropertyOptional() @IsOptional() @IsString() @MaxLength(80) city?: string;
  @ApiPropertyOptional({ description: 'comma-separated; free plans: one basic interest' }) @IsOptional() @Transform(csv) @IsArray() @ArrayMaxSize(8) @IsString({ each: true }) interests?: string[];
  @ApiPropertyOptional({ enum: MaritalStatus, isArray: true, description: 'paid' }) @IsOptional() @Transform(csv) @IsArray() @IsEnum(MaritalStatus, { each: true }) maritalStatuses?: MaritalStatus[];
  @ApiPropertyOptional({ enum: EducationLevel, isArray: true, description: 'paid' }) @IsOptional() @Transform(csv) @IsArray() @IsEnum(EducationLevel, { each: true }) educations?: EducationLevel[];
  @ApiPropertyOptional({ description: 'paid · occupation key' }) @IsOptional() @IsIn(ref.occupations) occupation?: string;
  @ApiPropertyOptional({ minimum: 120, maximum: 230 }) @IsOptional() @Type(() => Number) @IsInt() @Min(120) @Max(230) heightMin?: number;
  @ApiPropertyOptional({ minimum: 120, maximum: 230 }) @IsOptional() @Type(() => Number) @IsInt() @Min(120) @Max(230) heightMax?: number;
  @ApiPropertyOptional({ minimum: 35, maximum: 250 }) @IsOptional() @Type(() => Number) @IsInt() @Min(35) @Max(250) weightMin?: number;
  @ApiPropertyOptional({ minimum: 35, maximum: 250 }) @IsOptional() @Type(() => Number) @IsInt() @Min(35) @Max(250) weightMax?: number;
  @ApiPropertyOptional({ description: 'paid · nationality ISO code' }) @IsOptional() @IsIn(ref.nationalities) nationality?: string;
  @ApiPropertyOptional({ description: 'comma-separated religion keys (all plans)' }) @IsOptional() @Transform(csv) @IsArray() @ArrayMaxSize(10) @IsIn(ref.religions, { each: true }) religions?: string[];
  @ApiPropertyOptional({ description: 'comma-separated "religion.sect" keys; must belong to the chosen religions' }) @IsOptional() @Transform(csv) @IsArray() @ArrayMaxSize(20) @IsString({ each: true }) @MaxLength(71, { each: true }) sects?: string[];
  @ApiPropertyOptional({ description: 'comma-separated ethnicity keys (all plans); members who did not share theirs are left out only when this is set' }) @IsOptional() @Transform(csv) @IsArray() @ArrayMaxSize(20) @IsIn(ref.ethnicities, { each: true }) ethnicities?: string[];
  @ApiPropertyOptional({ description: 'comma-separated ISO 3166-2 region codes (all plans); must be in the searched country' }) @IsOptional() @Transform(csv) @IsArray() @ArrayMaxSize(20) @IsIn(ref.regions, { each: true }) regions?: string[];
  @ApiPropertyOptional({ description: 'comma-separated spoken-language codes (all plans): speaks at least one' }) @IsOptional() @Transform(csv) @IsArray() @ArrayMaxSize(10) @IsIn(ref.languages, { each: true }) languages?: string[];
  @ApiPropertyOptional({ description: 'comma-separated religiosity levels (all plans)', enum: RELIGIOSITY, isArray: true }) @IsOptional() @Transform(csv) @IsArray() @IsIn(RELIGIOSITY, { each: true }) religiosity?: string[];
  @ApiPropertyOptional({ description: 'paid · comma-separated occupation category keys' }) @IsOptional() @Transform(csv) @IsArray() @ArrayMaxSize(10) @IsIn(Object.keys(OCC_CATS), { each: true }) occupationCategories?: string[];
  @ApiPropertyOptional({ enum: ['nearest', 'best'], description: 'nearest (default): closest first, then own country' }) @IsOptional() @IsIn(['nearest', 'best']) sort?: 'nearest' | 'best';
  @ApiPropertyOptional({ description: 'paid' }) @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(100) minCompatibility?: number;
}

class TargetDto {
  @ApiProperty() @IsUUID() userId: string;
}

const NO_CONTACT = /^(?![\s\S]*(\+?\d[\d\s]{7,}|@|https?:\/\/|www\.))[\s\S]*$/i;

class LikeDto extends TargetDto {
  /** A compliment travels with the like and is shown to the other person first (monthly quota). */
  @ApiPropertyOptional({ maxLength: 300 }) @IsOptional() @IsString() @Length(2, 300) @Matches(NO_CONTACT, { message: 'contact details are not allowed' }) compliment?: string;
}

class ReceivedQuery {
  @ApiPropertyOptional() @IsOptional() @IsUUID() cursor?: string;
}

@Injectable()
export class LikesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly matching: MatchingService,
    private readonly quotas: QuotaService,
    private readonly entitlements: EntitlementsService,
    private readonly notifications: NotificationsService,
    private readonly settings: SettingsService,
    @Inject(ENV) private readonly env: Env,
    private readonly events: ChatEvents,
    private readonly requests: RequestsService,
    private readonly cipher: MessageCipher,
  ) {}

  /**
   * Mutual interest: the conversation opens by itself, for both, the moment the
   * second like lands. Nothing is spent here — the daily "start a chat" credit
   * is taken from whoever sends the first message (messaging.send).
   */
  async openMatchChat(matchId: string, by: string): Promise<string | null> {
    const m = await this.prisma.match.findUnique({ where: { id: matchId }, select: { userAId: true, userBId: true, status: true, conversation: { select: { id: true } } } });
    if (!m || m.status !== 'ACTIVE') return null;
    if (m.conversation) return m.conversation.id;
    try {
      const c = await this.prisma.conversation.create({
        data: { matchId, startedBy: by, autoOpened: true, members: { create: [{ userId: m.userAId }, { userId: m.userBId }] } },
        select: { id: true },
      });
      this.events.emit('conversation', { conversationId: c.id, userIds: [m.userAId, m.userBId], section: 'INBOX' });
      return c.id;
    } catch (e) {
      // the other like's request opened it a moment earlier (unique match_id)
      if (fromPgError(e)?.code === ErrorCode.CONFLICT) return (await this.prisma.conversation.findUnique({ where: { matchId }, select: { id: true } }))?.id ?? null;
      throw e;
    }
  }

  /**
   * 1 account (SQL) · 2 quota (SQL, atomic) · 3 preferences (engine) ·
   * 4 duplicates (SQL) · 5 save · 6 mutual check · 7 match in the same
   * transaction (pair-locked) · 8 notify both.
   */
  async like(fromId: string, toId: string, compliment?: string) {
    if (fromId === toId) throw new AppError(ErrorCode.VALIDATION);
    const pair = await this.matching.pairCheck(fromId, toId);
    if (!pair.compatible) throw new AppError(ErrorCode.NOT_ELIGIBLE, 'Outside mutual preferences');
    const ent = await this.entitlements.forUser(fromId);
    const w = await this.quotas.window(fromId);

    const text = compliment?.trim() || null;
    let row: { like_id: string; match_id: string | null; likes_remaining: number };
    let complimentsRemaining: number | null = null;
    try {
      row = await this.prisma.$transaction(async (tx) => {
        // The compliment credit and the like succeed or fail together.
        if (text) {
          const tz = (await tx.user.findUniqueOrThrow({ where: { id: fromId }, select: { timezone: true } })).timezone;
          const mw = monthWindow(new Date(), tz);
          complimentsRemaining = await this.quotas.consume(fromId, 'compliments', ent.monthlyCompliments, { type: 'compliment', id: toId }, tx, mw);
        }
        const [r] = await tx.$queryRaw<(typeof row)[]>`
          SELECT like_id, match_id, likes_remaining FROM olfa_like(${fromId}::uuid, ${toId}::uuid, ${w.start}, ${w.end}, ${ent.dailyLikes})`;
        if (text) await tx.like.update({ where: { id: r.like_id }, data: { compliment: text } });
        return r;
      });
    } catch (e) {
      throw fromPgError(e) ?? e;
    }

    let conversationId: string | null = null;
    if (row.match_id) {
      await this.prisma.match.update({ where: { id: row.match_id }, data: { score: pair.score } });
      conversationId = (await this.settings.get('matching.autoOpenChat', true)) ? await this.openMatchChat(row.match_id, fromId) : null;
      // the compliment of a like that matched becomes the first chat message
      if (text && conversationId) {
        const m = await this.prisma.message.create({ data: { conversationId, senderId: fromId, clientMessageId: randomUUID(), body: this.cipher.seal(conversationId, fromId, text) } }).catch(() => null);
        if (m) await this.prisma.messageReceipt.create({ data: { messageId: m.id, userId: toId } }).catch(() => undefined);
      }
      const data = { matchId: row.match_id, ...(conversationId ? { conversationId } : {}) };
      // one alert per match and person, even if a request is retried
      const dedupe = { key: `match:${row.match_id}`, seconds: 7 * 86_400 };
      await Promise.all([
        this.notifications.notify(fromId, 'NEW_MATCH', 'push.new_match', data, undefined, { dedupe }),
        this.notifications.notify(toId, 'NEW_MATCH', 'push.new_match', data, undefined, { dedupe }),
      ]);
    } else {
      // The liked person learns *that* someone liked them; identity is gated by plan —
      // except for compliments, which always arrive with the sender.
      // v0.69: a compliment is a message request — it waits on the receiver's "Message requests" page
      if (text) await this.requests.create(fromId, toId, 'COMPLIMENT', text, false, row.like_id).catch(() => undefined); // a duplicate or refused text never undoes the like
      // plain likes: at most one alert per window (the Likes tab lists them all)
      else await this.notifications.notify(toId, 'NEW_LIKE', 'push.new_like', {}, undefined, { dedupe: { key: 'like', seconds: 60 * (await this.settings.get('notifications.likeGapMinutes', 30)) } });
    }
    return { matched: !!row.match_id, matchId: row.match_id, conversationId, likesRemaining: row.likes_remaining, complimentsRemaining };
  }

  async pass(fromId: string, toId: string) {
    const days = await this.settings.get('matching.passResurfaceDays', 30);
    const expiresAt = days > 0 ? new Date(Date.now() + days * 86_400_000) : null;
    await this.prisma.$transaction([
      this.prisma.pass.upsert({ where: { fromUserId_toUserId: { fromUserId: fromId, toUserId: toId } }, create: { fromUserId: fromId, toUserId: toId, expiresAt }, update: { expiresAt, createdAt: new Date() } }),
      this.prisma.discoveryHistory.create({ data: { viewerId: fromId, candidateId: toId, action: 'PASSED' } }),
    ]);
  }

  /** Undo the last decision on a profile (unlimited on every plan since v0.62). Matches cannot be undone this way. */
  async undo(fromId: string, toId: string) {
    const ent = await this.entitlements.forUser(fromId);
    const [a, b] = [fromId, toId].sort();
    const match = await this.prisma.match.findUnique({ where: { userAId_userBId: { userAId: a, userBId: b } } });
    if (match) throw new AppError(ErrorCode.CONFLICT, 'Already matched — use unmatch instead');
    const [like, pass] = await Promise.all([
      this.prisma.like.findUnique({ where: { fromUserId_toUserId: { fromUserId: fromId, toUserId: toId } } }),
      this.prisma.pass.findUnique({ where: { fromUserId_toUserId: { fromUserId: fromId, toUserId: toId } } }),
    ]);
    if (!like && !pass) throw new AppError(ErrorCode.NOT_FOUND);
    await this.prisma.$transaction(async (tx) => {
      if (ent.dailyUndos >= 0) await this.quotas.consume(fromId, 'undos', ent.dailyUndos, { type: 'undo', id: toId }, tx); // -1 = unlimited (v0.62: every plan)
      if (like) await tx.like.delete({ where: { id: like.id } }); // like quota is not refunded (anti-abuse)
      if (pass) await tx.pass.delete({ where: { id: pass.id } });
    });
  }

  /**
   * Count for everyone; identities only with see_who_liked_you. Compliments
   * are always shown with their sender, first. Cursor-paginated (30 per page).
   */
  /**
   * My own recent activity: the last 30 profiles I liked or passed, newest
   * first, with whether a like became a match. Only my own actions; accounts
   * that are gone, frozen or blocked either way are left out.
   */
  async recent(userId: string) {
    const LIMIT = 30;
    const viewer = privacyOf(await this.prisma.userPrivacySettings.findUnique({ where: { userId } }));
    const visible = { status: 'ACTIVE' as const, deletedAt: null, frozenAt: null, blocksMade: { none: { blockedId: userId } }, blocksReceived: { none: { blockerId: userId } }, profile: { isNot: null } };
    const [likes, passes] = await Promise.all([
      this.prisma.like.findMany({ where: { fromUserId: userId, to: visible }, orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: LIMIT, select: { createdAt: true, compliment: true, to: { include: profileInclude } } }),
      this.prisma.pass.findMany({ where: { fromUserId: userId, to: visible }, orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: LIMIT, select: { createdAt: true, to: { include: profileInclude } } }),
    ]);
    const merged = [
      ...likes.map((x) => ({ kind: 'LIKE' as const, at: x.createdAt, compliment: x.compliment, to: x.to })),
      ...passes.map((x) => ({ kind: 'PASS' as const, at: x.createdAt, compliment: null, to: x.to })),
    ]
      .sort((a, b) => b.at.getTime() - a.at.getTime())
      .slice(0, LIMIT);
    const likedIds = merged.filter((x) => x.kind === 'LIKE').map((x) => x.to.id);
    const matched = likedIds.length
      ? await this.prisma.match.findMany({ where: { status: 'ACTIVE', OR: [{ userAId: userId, userBId: { in: likedIds } }, { userBId: userId, userAId: { in: likedIds } }] }, select: { userAId: true, userBId: true } })
      : [];
    const m = new Set(matched.map((x) => (x.userAId === userId ? x.userBId : x.userAId)));
    return {
      items: merged.map((x) => ({ kind: x.kind, at: x.at, compliment: x.compliment, matched: x.kind === 'LIKE' && m.has(x.to.id), profile: toPublicProfile(x.to, this.env.CDN_BASE_URL, { viewer }) })),
      limit: LIMIT,
    };
  }

  /**
   * Who opened my profile: the newest 30 (the DB keeps no more). Everyone sees
   * how many; the people themselves are a Premium feature (see_profile_viewers).
   * Accounts that are gone, frozen or blocked either way are left out.
   */
  async viewers(userId: string) {
    const LIMIT = 30;
    const ent = await this.entitlements.forUser(userId);
    const where = {
      viewedId: userId,
      viewer: { status: 'ACTIVE' as const, deletedAt: null, frozenAt: null, blocksMade: { none: { blockedId: userId } }, blocksReceived: { none: { blockerId: userId } }, profile: { isNot: null } },
    };
    const count = await this.prisma.profileView.count({ where });
    if (!ent.seeProfileViewers) return { count, locked: true, items: [], limit: LIMIT };
    const viewer = privacyOf(await this.prisma.userPrivacySettings.findUnique({ where: { userId } }));
    const rows = await this.prisma.profileView.findMany({ where, orderBy: { viewedAt: 'desc' }, take: LIMIT, select: { viewedAt: true, viewer: { include: profileInclude } } });
    return { count, locked: false, limit: LIMIT, items: rows.map((r) => ({ at: r.viewedAt, profile: toPublicProfile(r.viewer, this.env.CDN_BASE_URL, { viewer }) })) };
  }

  async received(userId: string, cursor?: string) {
    const PAGE = 30;
    const ent = await this.entitlements.forUser(userId);
    const viewer = privacyOf(await this.prisma.userPrivacySettings.findUnique({ where: { userId } }));
    const where = {
      toUserId: userId,
      from: { status: 'ACTIVE' as const, deletedAt: null, frozenAt: null, blocksMade: { none: { blockedId: userId } }, blocksReceived: { none: { blockerId: userId } } },
      NOT: { from: { likesReceived: { some: { fromUserId: userId } } } }, // already liked back → it's a match
    };
    const select = { id: true, createdAt: true, compliment: true, from: { include: profileInclude } } as const;
    // v0.69: compliments are message requests now (own page); the likes list shows every like, without the text
    const [count] = await Promise.all([
      this.prisma.like.count({ where }),
    ]);
    const view = (l: { id: string; createdAt: Date; from: Parameters<typeof toPublicProfile>[0] }) => ({ likeId: l.id, at: l.createdAt, profile: toPublicProfile(l.from, this.env.CDN_BASE_URL, { viewer }) });
    if (!ent.seeWhoLikedYou) return { count, compliments: [], profiles: [], items: [], locked: true, nextCursor: null };
    const likes = await this.prisma.like.findMany({
      where,
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
      take: PAGE + 1,
      ...(cursor ? { cursor: { id: cursor }, skip: 1 } : {}),
      select,
    });
    const page = likes.slice(0, PAGE).filter((l) => l.from.profile).map(view);
    return {
      count,
      compliments: [],
      items: page,
      profiles: page.map((x) => x.profile), // v1 clients
      locked: false,
      nextCursor: likes.length > PAGE ? likes[PAGE - 1].id : null,
    };
  }
}

@Injectable()
export class MatchesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly quotas: QuotaService,
    private readonly entitlements: EntitlementsService,
    private readonly settings: SettingsService,
    private readonly audit: AuditService,
    @Inject(ENV) private readonly env: Env,
  ) {}

  async list(userId: string) {
    const viewer = privacyOf(await this.prisma.userPrivacySettings.findUnique({ where: { userId } }));
    const matches = await this.prisma.match.findMany({
      where: { status: 'ACTIVE', OR: [{ userAId: userId }, { userBId: userId }] },
      orderBy: { createdAt: 'desc' },
      include: { userA: { include: profileInclude }, userB: { include: profileInclude }, conversation: { select: { id: true, lastMessageAt: true } } },
    });
    return matches
      .map((m) => {
        const peer = m.userAId === userId ? m.userB : m.userA;
        if (peer.status !== 'ACTIVE' || peer.deletedAt || !peer.profile) return null;
        if (m.anonUserId && m.anonUserId !== userId && !m.revealedAt) return null; // anonymous until they reveal themselves (v0.69)
        return {
          id: m.id,
          createdAt: m.createdAt,
          score: m.score,
          conversationId: m.conversation?.id ?? null,
          lastMessageAt: m.conversation?.lastMessageAt ?? null,
          paused: !!peer.frozenAt, // the other person took a break
          peer: toPublicProfile(peer, this.env.CDN_BASE_URL, { compatibility: m.score ?? undefined, viewer, matched: true }),
        };
      })
      .filter(Boolean);
  }

  /** Starting a conversation spends one daily credit (atomic, in the same transaction). */
  async startConversation(userId: string, matchId: string) {
    const m = await this.prisma.match.findFirst({ where: { id: matchId, status: 'ACTIVE', OR: [{ userAId: userId }, { userBId: userId }] }, include: { conversation: true } });
    if (!m) throw new AppError(ErrorCode.NOT_FOUND);
    if (m.conversation) return { conversationId: m.conversation.id, created: false };
    const ent = await this.entitlements.forUser(userId);
    try {
      const conv = await this.prisma.$transaction(async (tx) => {
        await this.quotas.consume(userId, 'messages', ent.dailyMessages, { type: 'conversation_start', id: matchId }, tx);
        return tx.conversation.create({
          data: { matchId, startedBy: userId, members: { create: [{ userId: m.userAId }, { userId: m.userBId }] } },
        });
      });
      return { conversationId: conv.id, created: true };
    } catch (e) {
      // Both users pressed "start" at once: the unique match_id makes one win.
      const err = fromPgError(e);
      if (err?.code === ErrorCode.CONFLICT) {
        const existing = await this.prisma.conversation.findUniqueOrThrow({ where: { matchId } });
        return { conversationId: existing.id, created: false };
      }
      throw err ?? e;
    }
  }

  async unmatch(userId: string, matchId: string) {
    // With a conversation: same lifecycle as the chat menu (moves it to Unmatched for both).
    const conv = await this.prisma.conversation.findFirst({ where: { matchId, match: { OR: [{ userAId: userId }, { userBId: userId }] } }, select: { id: true } });
    if (conv) {
      try {
        await this.prisma.$executeRaw`SELECT olfa_unmatch(${conv.id}::uuid, ${userId}::uuid)`;
      } catch (e) {
        throw fromPgError(e) ?? e;
      }
      await this.audit.record({ actorType: 'USER', actorId: userId, action: 'match.unmatch', entityType: 'match', entityId: matchId });
      return;
    }
    const r = await this.prisma.match.updateMany({
      where: { id: matchId, status: 'ACTIVE', OR: [{ userAId: userId }, { userBId: userId }] },
      data: { status: 'UNMATCHED', endedAt: new Date(), endedBy: userId },
    });
    if (r.count === 0) throw new AppError(ErrorCode.NOT_FOUND);
    await this.audit.record({ actorType: 'USER', actorId: userId, action: 'match.unmatch', entityType: 'match', entityId: matchId });
  }
}

@ApiTags('discovery')
@ApiBearerAuth()
@MembersOnly() // accounts without a profile yet never see discovery
@Controller('v1')
export class MatchingController {
  constructor(private readonly matching: MatchingService, private readonly likes: LikesService, private readonly matches: MatchesService) {}

  /**
   * New accounts can browse (read-only) while their profile is reviewed; liking, filters and
   * opening profiles wait for approval — a pending account's filters are ignored here, so the
   * feed is the plain default one (they are not shown to anyone either: olfa_candidate_ok).
   */
  @AllowPending() @RateLimit(120, 3600) @Get('discovery')
  discover(@CurrentUser() u: AuthUser, @Query() q: DiscoveryQuery) {
    return this.matching.discover(u.id, u.status === 'ACTIVE' || u.status === 'RESTRICTED' ? q : browseOnly(q));
  }

  @RateLimit(300, 3600) @Post('likes') @HttpCode(200)
  like(@CurrentUser() u: AuthUser, @Body() dto: LikeDto) {
    return this.likes.like(u.id, dto.userId, dto.compliment);
  }

  @RateLimit(600, 3600) @Post('passes') @HttpCode(204)
  async pass(@CurrentUser() u: AuthUser, @Body() dto: TargetDto) {
    await this.likes.pass(u.id, dto.userId);
  }

  @Post('undo') @HttpCode(204)
  async undo(@CurrentUser() u: AuthUser, @Body() dto: TargetDto) {
    await this.likes.undo(u.id, dto.userId);
  }

  @Get('swipes/recent')
  recent(@CurrentUser() u: AuthUser) {
    return this.likes.recent(u.id);
  }

  @Get('profile-views')
  viewers(@CurrentUser() u: AuthUser) {
    return this.likes.viewers(u.id);
  }

  @Get('likes/received')
  received(@CurrentUser() u: AuthUser, @Query() q: ReceivedQuery) {
    return this.likes.received(u.id, q.cursor);
  }

  @Get('matches')
  list(@CurrentUser() u: AuthUser) {
    return this.matches.list(u.id);
  }

  @Post('matches/:id/conversation') @HttpCode(200)
  start(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    return this.matches.startConversation(u.id, id);
  }

  @Delete('matches/:id') @HttpCode(204)
  async unmatch(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.matches.unmatch(u.id, id);
  }
}

@Module({ imports: [MessagingModule, RequestsModule], controllers: [MatchingController], providers: [MatchingService, LikesService, MatchesService], exports: [MatchingService] })
export class MatchingModule {}

/** Pending accounts browse the default feed: only paging survives, every filter is dropped. */
export function browseOnly(q: DiscoveryQuery): DiscoveryQuery {
  const keep: Record<string, unknown> = {};
  for (const k of ['cursor', 'limit'] as const) if ((q as Record<string, unknown>)[k] !== undefined) keep[k] = (q as Record<string, unknown>)[k];
  return keep as DiscoveryQuery;
}
