import { Inject, Injectable, Logger } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { AppError } from '../../common/errors';
import { AuditService, PrismaService, SettingsService } from '../../common/infra';
import { ENV, Env } from '../../config/env';
import { nextPack } from '../../domain/compat';
import { AccountFacts, AUTO_HOLD_REASONS, choosePicks, decideAccount, FlagKind, localDayHour, parseAccountRules, parsePicksRules } from '../../domain/automation';
import { privacyOf } from '../../domain/privacy';
import { MatchingService } from '../matching/matching.service';
import { NotificationsService } from '../notifications/notifications.module';
import { profileInclude, toPublicProfile } from '../profiles/profile.mapper';

const DAY = 86_400_000;
const dateOf = (dayKey: string) => new Date(`${dayKey}T00:00:00Z`);

/** Minutes until the next local `hour`:00 in `tz` (for "new picks in …"). */
export function minutesUntilLocalHour(now: Date, tz: string, hour: number): number {
  const { hour: h } = localDayHour(now, tz);
  let minute = now.getUTCMinutes(); // every IANA zone in use is a whole or half/quarter hour off UTC
  try {
    minute = Number(new Intl.DateTimeFormat('en-GB', { timeZone: tz, minute: '2-digit' }).format(now));
  } catch {
    /* UTC */
  }
  const left = ((hour - h + 24) % 24) * 60 - minute;
  return left > 0 ? left : left + 24 * 60;
}

/**
 * Smart scheduling: each member gets a fixed set of picks per local day,
 * prepared at `matching.picks.hour` (or on first open), in a rotation that
 * never repeats someone picked within `rotationDays`, with people never shown
 * before first. Picks don't count as "shown" in Discover and cost nothing.
 */
@Injectable()
export class DailyPicksService {
  private readonly log = new Logger('DailyPicks');
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly matching: MatchingService,
    private readonly notifications: NotificationsService,
    @Inject(ENV) private readonly env: Env,
  ) {}

  rules() {
    return this.settings.get<unknown>('matching.picks', {}).then(parsePicksRules);
  }

  /** Prepares today's picks once (concurrent callers wait for the first). Returns the day key. */
  async ensure(userId: string, now = new Date()): Promise<{ dayKey: string; created: boolean }> {
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { timezone: true, status: true, accountType: true, deletedAt: true } });
    const { dayKey } = localDayHour(now, u?.timezone ?? 'UTC');
    if (!u || u.deletedAt || u.accountType !== 'MEMBER' || !['ACTIVE', 'RESTRICTED'].includes(u.status)) return { dayKey, created: false };
    const day = dateOf(dayKey);
    if (await this.prisma.dailyPick.count({ where: { userId, dayKey: day } })) return { dayKey, created: false };
    // one preparer per member and day
    if (!(await this.notifications.claim(userId, { key: `picks-prepare:${dayKey}`, seconds: 20 * 3600 }))) {
      for (let i = 0; i < 10 && !(await this.prisma.dailyPick.count({ where: { userId, dayKey: day } })); i++) await new Promise((r) => setTimeout(r, 300));
      return { dayKey, created: false };
    }
    const rules = await this.rules();
    const history = await this.prisma.dailyPick.groupBy({ by: ['candidateId'], where: { userId, dayKey: { gt: new Date(day.getTime() - 365 * DAY) } }, _max: { dayKey: true } });
    const lastPicked = new Map(history.map((h) => [h.candidateId, h._max.dayKey!]));
    const inRotation = new Set(history.filter((h) => h._max.dayKey!.getTime() > day.getTime() - rules.rotationDays * DAY).map((h) => h.candidateId));
    let ranked: { id: string; compatibility?: number | null }[] = [];
    try {
      ranked = (await this.matching.discover(userId, { limit: rules.count * 3 }, { exclude: inRotation, record: false, cooldownHours: 0 })).items as typeof ranked;
      // a small community: fill from earlier picks (oldest first — choosePicks orders them)
      if (ranked.length < rules.count) ranked = [...ranked, ...((await this.matching.discover(userId, { limit: rules.count * 3 }, { record: false, cooldownHours: 0 })).items as typeof ranked)];
    } catch (e) {
      if (e instanceof AppError) return { dayKey, created: false }; // incomplete profile etc.
      throw e;
    }
    const ids = ranked.map((r) => r.id);
    const shown = ids.length ? await this.prisma.discoveryHistory.findMany({ where: { viewerId: userId, candidateId: { in: ids }, action: 'SHOWN' }, distinct: ['candidateId'], select: { candidateId: true } }) : [];
    const picks = choosePicks(ids, { count: rules.count, rotationDays: rules.rotationDays, today: day, lastPicked, shownBefore: new Set(shown.map((s) => s.candidateId)) });
    const score = new Map(ranked.map((r) => [r.id, Math.max(0, Math.min(100, Math.round(r.compatibility ?? 0)))]));
    await this.prisma.dailyPick.createMany({ data: picks.map((candidateId, position) => ({ userId, dayKey: day, candidateId, position, score: score.get(candidateId) ?? 0 })), skipDuplicates: true });
    return { dayKey, created: picks.length > 0 };
  }

  /** Today's picks as profiles, minus anyone liked, passed, matched or blocked since. */
  async today(userId: string) {
    const { dayKey } = await this.ensure(userId);
    const rules = await this.rules();
    const tz = (await this.prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { timezone: true } })).timezone;
    const rows = await this.prisma.dailyPick.findMany({ where: { userId, dayKey: dateOf(dayKey) }, orderBy: { position: 'asc' } });
    const ids = rows.map((r) => r.candidateId);
    const [liked, passed, blocked, users, viewer] = await Promise.all([
      this.prisma.like.findMany({ where: { fromUserId: userId, toUserId: { in: ids } }, select: { toUserId: true } }),
      this.prisma.pass.findMany({ where: { fromUserId: userId, toUserId: { in: ids } }, select: { toUserId: true } }),
      this.prisma.blockedUser.findMany({ where: { OR: [{ blockerId: userId, blockedId: { in: ids } }, { blockedId: userId, blockerId: { in: ids } }] }, select: { blockerId: true, blockedId: true } }),
      this.prisma.user.findMany({ where: { id: { in: ids }, status: 'ACTIVE', deletedAt: null }, include: profileInclude }),
      this.prisma.userPrivacySettings.findUnique({ where: { userId } }),
    ]);
    const gone = new Set([...liked.map((x) => x.toUserId), ...passed.map((x) => x.toUserId), ...blocked.flatMap((b) => [b.blockerId, b.blockedId])]);
    const byId = new Map(users.map((u) => [u.id, u]));
    const items = rows
      .filter((r) => !gone.has(r.candidateId) && byId.has(r.candidateId))
      .map((r) => ({ ...toPublicProfile(byId.get(r.candidateId)!, this.env.CDN_BASE_URL, { compatibility: r.score, viewer: privacyOf(viewer) }), seen: !!r.seenAt }));
    return { dayKey, total: rows.length, refreshInMinutes: minutesUntilLocalHour(new Date(), tz, rules.hour), items };
  }

  async markSeen(userId: string, candidateId: string) {
    await this.prisma.dailyPick.updateMany({ where: { userId, candidateId, seenAt: null, dayKey: { gt: new Date(Date.now() - 2 * DAY) } }, data: { seenAt: new Date() } });
  }

  /**
   * Hourly: members whose local clock just reached the picks hour get their
   * picks prepared and one alert ("today's picks are ready"), once a day.
   */
  async runScheduled(now = new Date()): Promise<{ prepared: number; announced: number }> {
    const rules = await this.rules();
    const limit = await this.settings.get('matching.picks.maxPerRun', 5000);
    // only members active in the last two weeks; invalid time zones never match the join
    const due = await this.prisma.$queryRaw<{ id: string }[]>`
      SELECT u.id FROM users u JOIN pg_timezone_names z ON z.name = u.timezone
      WHERE u.account_type = 'MEMBER' AND u.status = 'ACTIVE' AND u.deleted_at IS NULL AND u.frozen_at IS NULL AND u.dormant_at IS NULL
        AND u.last_active_at > ${now}::timestamptz - interval '14 days'
        AND extract(hour FROM (${now}::timestamptz AT TIME ZONE z.name)) = ${rules.hour} -- z.name: always a valid zone
      ORDER BY u.last_active_at DESC LIMIT ${limit}`;
    let prepared = 0;
    let announced = 0;
    for (const { id } of due) {
      try {
        const r = await this.ensure(id, now);
        if (!r.created) continue;
        prepared++;
        if (await this.notifications.notify(id, 'DAILY_PICKS', 'push.daily_picks', { dayKey: r.dayKey }, undefined, { dedupe: { key: `picks:${r.dayKey}`, seconds: 20 * 3600 } })) announced++;
      } catch (e) {
        this.log.warn(`picks for ${id} failed: ${String(e)}`);
      }
    }
    return { prepared, announced };
  }
}

/**
 * "Someone new for you": when a new member's profile is approved, the people
 * they mutually fit (same hard rules as Discover, both ways) and who were
 * active lately hear about it — each recipient at most once per day.
 */
@Injectable()
export class SuggestionsService {
  private readonly log = new Logger('Suggestions');
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly matching: MatchingService,
    private readonly notifications: NotificationsService,
  ) {}

  async runScheduled(now = new Date()): Promise<{ newcomers: number; notified: number }> {
    if (!(await this.settings.get('notifications.newMemberAlerts', true))) return { newcomers: 0, notified: 0 };
    const perNewcomer = await this.settings.get('notifications.newMemberAudience', 50);
    const gapH = await this.settings.get('notifications.suggestionGapHours', 24);
    const newcomers = await this.prisma.userVerification.findMany({
      where: { type: 'PROFILE_REVIEW', revokedAt: null, verifiedAt: { gt: new Date(now.getTime() - 26 * 3600_000) }, user: { status: 'ACTIVE', accountType: 'MEMBER', deletedAt: null, createdAt: { gt: new Date(now.getTime() - 30 * DAY) } } },
      select: { userId: true },
      take: 500,
    });
    let count = 0;
    let notified = 0;
    for (const { userId: newId } of newcomers) {
      // announced once, ever
      if (!(await this.notifications.claim(newId, { key: 'announce:new-member', seconds: 3650 * 86_400 }))) continue;
      count++;
      try {
        // mutual fit is symmetric: who the newcomer would see = who would see the newcomer
        const audience = (await this.matching.discover(newId, { limit: perNewcomer }, { record: false, cooldownHours: 0 })).items as { id: string }[];
        const active = await this.prisma.user.findMany({ where: { id: { in: audience.map((a) => a.id) }, lastActiveAt: { gt: new Date(now.getTime() - 14 * DAY) }, dormantAt: null }, select: { id: true } });
        for (const r of active) {
          if (await this.notifications.notify(r.id, 'NEW_SUGGESTION', 'push.new_suggestion', { userId: newId }, undefined, { dedupe: { key: 'suggestion', seconds: gapH * 3600 } })) notified++;
        }
      } catch (e) {
        this.log.warn(`audience for ${newId} failed: ${String(e)}`);
      }
    }
    return { newcomers: count, notified };
  }
}

type FactRow = { user_id: string; status: string; device_peers: number; device_banned: boolean; dup_photo: boolean };

/**
 * Automated account management (hourly). Works with what the database already
 * does on its own (reports → hold, banned phones/devices refused at sign-in):
 *  · inactive members are hidden from Discover until they come back;
 *  · an account signed in on a banned account's device, or using a photo
 *    identical to another account's, goes on hold (hidden from Discover, no new
 *    likes, chats continue) and opens a flag for the team;
 *  · several accounts on one device open a flag only.
 * Nothing is banned or deleted automatically; every action is in the audit log.
 */
@Injectable()
export class AccountRulesService {
  private readonly log = new Logger('AccountRules');
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly notifications: NotificationsService,
    private readonly audit: AuditService,
  ) {}

  rules() {
    return this.settings.get<unknown>('automation.accounts', {}).then(parseAccountRules);
  }

  async run(): Promise<{ dormant: number; flagged: number; held: number }> {
    const r = await this.rules();
    let dormant = 0;
    if (r.inactiveDays > 0) {
      const rows = await this.prisma.$queryRaw<{ id: string }[]>`
        UPDATE users SET dormant_at = now()
        WHERE account_type = 'MEMBER' AND status = 'ACTIVE' AND deleted_at IS NULL AND dormant_at IS NULL
          AND COALESCE(last_active_at, created_at) < now() - make_interval(days => ${r.inactiveDays})
        RETURNING id`;
      dormant = rows.length;
      for (const { id } of rows) await this.notifications.notify(id, 'SYSTEM', 'push.profile_dormant', {}, undefined, { dedupe: { key: 'dormant', seconds: 30 * 86_400 } }).catch(() => undefined);
    }

    // Signals per account (members that are not closed).
    const facts = await this.prisma.$queryRaw<FactRow[]>`
      WITH dev AS (
        SELECT d.user_id, count(DISTINCT d2.user_id)::int AS device_peers, bool_or(u2.status = 'BANNED') AS device_banned
        FROM device_links d
        JOIN device_links d2 ON d2.kind = d.kind AND d2.value_hash = d.value_hash AND d2.user_id <> d.user_id
        JOIN users u2 ON u2.id = d2.user_id AND u2.account_type = 'MEMBER' AND (u2.deleted_at IS NULL OR u2.status = 'BANNED')
        WHERE d.kind = 'HARDWARE'
        GROUP BY 1
      ), dup AS (
        SELECT DISTINCT p.user_id FROM user_photos p
        JOIN user_photos q ON q.phash = p.phash AND q.user_id <> p.user_id AND q.created_at < p.created_at AND q.deleted_at IS NULL AND q.status = 'APPROVED'
        WHERE p.phash IS NOT NULL AND p.deleted_at IS NULL AND p.status IN ('APPROVED', 'PENDING_REVIEW') AND p.created_at > now() - interval '3 days'
      )
      SELECT u.id AS user_id, u.status::text AS status,
             COALESCE(dev.device_peers, 0) AS device_peers, COALESCE(dev.device_banned, false) AS device_banned,
             (dup.user_id IS NOT NULL) AS dup_photo
      FROM users u LEFT JOIN dev ON dev.user_id = u.id LEFT JOIN dup ON dup.user_id = u.id
      WHERE u.account_type = 'MEMBER' AND u.deleted_at IS NULL AND u.status NOT IN ('BANNED', 'DELETED')
        AND (dev.user_id IS NOT NULL OR dup.user_id IS NOT NULL)`;

    let flagged = 0;
    let held = 0;
    for (const f of facts) {
      const fa: AccountFacts = { status: f.status, devicePeers: f.device_peers, deviceBanned: f.device_banned, duplicatePhoto: f.dup_photo };
      const d = decideAccount(fa, r);
      const opened: FlagKind[] = [];
      for (const kind of d.flags) {
        // a flag the team resolved in the last 30 days is not reopened for the same signal
        const n = await this.prisma.$executeRaw`
          INSERT INTO account_flags (user_id, kind, details)
          SELECT ${f.user_id}::uuid, ${kind}, ${JSON.stringify({ devicePeers: f.device_peers, deviceBanned: f.device_banned, duplicatePhoto: f.dup_photo })}::jsonb
          WHERE NOT EXISTS (SELECT 1 FROM account_flags x WHERE x.user_id = ${f.user_id}::uuid AND x.kind = ${kind} AND x.status <> 'OPEN' AND x.resolved_at > now() - interval '30 days')
          ON CONFLICT (user_id, kind) WHERE status = 'OPEN' DO NOTHING`;
        if (n) opened.push(kind);
      }
      flagged += opened.length;
      if (!opened.length) continue;
      if (d.hold && d.reason) {
        const { count } = await this.prisma.user.updateMany({ where: { id: f.user_id, moderationHoldAt: null }, data: { moderationHoldAt: new Date(), moderationHoldReason: d.reason } });
        if (count) {
          held++;
          await this.prisma.accountFlag.updateMany({ where: { userId: f.user_id, status: 'OPEN', kind: { in: opened } }, data: { autoAction: 'HIDDEN' } });
          // the same violations record the report holds use (signal only, no strike)
          await this.prisma.userViolation.create({ data: { userId: f.user_id, kind: 'AUTO_HOLD', severity: 0, source: 'AUTO', details: { reason: d.reason, flags: opened } } });
          await this.notifications.notify(f.user_id, 'ACCOUNT_RESTRICTED', 'push.account_restricted', {}, undefined, { dedupe: { key: 'restricted', seconds: 86_400 } }).catch(() => undefined);
        }
      }
      await this.audit.record({ actorType: 'SYSTEM', action: d.hold ? 'automation.hold' : 'automation.flag', entityType: 'user', entityId: f.user_id, after: { flags: opened, reason: d.reason } });
    }
    if (dormant || flagged) this.log.log(`accounts: dormant=${dormant} flagged=${flagged} held=${held}`);
    return { dormant, flagged, held };
  }

  /** The team's decision on a flag. Dismissing the last open "hidden" flag shows the account again. */
  async resolve(adminId: string, flagId: string, decision: 'CONFIRMED' | 'DISMISSED', note?: string) {
    return this.prisma.$transaction(async (tx) => {
      const flag = await tx.accountFlag.findUnique({ where: { id: flagId } });
      if (!flag || flag.status !== 'OPEN') return { ok: false };
      await tx.accountFlag.update({ where: { id: flagId }, data: { status: decision, resolvedAt: new Date(), resolvedBy: adminId } });
      let restored = false;
      if (decision === 'DISMISSED' && flag.autoAction === 'HIDDEN') {
        // only a hold these rules placed; a hold from reports stays with the reports process
        const stillHidden = await tx.accountFlag.count({ where: { userId: flag.userId, status: 'OPEN', autoAction: 'HIDDEN' } });
        if (!stillHidden) {
          const { count } = await tx.user.updateMany({ where: { id: flag.userId, moderationHoldReason: { in: [...AUTO_HOLD_REASONS] } }, data: { moderationHoldAt: null, moderationHoldReason: null } });
          restored = count > 0;
        }
      }
      await this.audit.record({ actorType: 'ADMIN', actorId: adminId, action: `automation.flag_${decision.toLowerCase()}`, entityType: 'user', entityId: flag.userId, reason: note, after: { flagId, kind: flag.kind, restored } }, tx);
      return { ok: true, restored };
    });
  }

  async list(status: string, kind?: string, cursor?: string) {
    const where: Prisma.AccountFlagWhereInput = { status, ...(kind ? { kind } : {}) };
    const rows = await this.prisma.accountFlag.findMany({
      where,
      orderBy: { createdAt: 'desc' },
      take: 50,
      ...(cursor ? { cursor: { id: cursor }, skip: 1 } : {}),
      include: { user: { select: { id: true, status: true, createdAt: true, lastActiveAt: true, moderationHoldAt: true, moderationHoldReason: true, profile: { select: { displayName: true, countryCode: true } } } } },
    });
    return { items: rows, nextCursor: rows.length === 50 ? rows[49].id : null };
  }

  async overview() {
    const [open, dormant, picksToday, suppressed, rules, picks, reportHolds] = await Promise.all([
      this.prisma.accountFlag.groupBy({ by: ['kind', 'autoAction'], where: { status: 'OPEN' }, _count: { _all: true } }),
      this.prisma.user.count({ where: { dormantAt: { not: null }, deletedAt: null } }),
      this.prisma.dailyPick.count({ where: { createdAt: { gt: new Date(Date.now() - DAY) } } }),
      this.prisma.notificationThrottle.aggregate({ _sum: { suppressed: true } }),
      this.rules(),
      this.settings.get<unknown>('matching.picks', {}).then(parsePicksRules),
      // holds placed by the database after reports (reviewed in Reports)
      this.prisma.user.count({ where: { moderationHoldAt: { not: null }, moderationHoldReason: { in: ['multiple_reports', 'underage_report'] } } }),
    ]);
    return {
      reportHolds,
      openFlags: open.map((o) => ({ kind: o.kind, autoAction: o.autoAction, count: o._count._all })),
      dormant,
      picksLast24h: picksToday,
      repeatsHeldBack: suppressed._sum.suppressed ?? 0,
      rules,
      picks,
      notifications: {
        messageGapSeconds: await this.settings.get('notifications.messageGapSeconds', 60),
        likeGapMinutes: await this.settings.get('notifications.likeGapMinutes', 30),
        suggestionGapHours: await this.settings.get('notifications.suggestionGapHours', 24),
        newMemberAlerts: await this.settings.get('notifications.newMemberAlerts', true),
      },
      autoOpenChat: await this.settings.get('matching.autoOpenChat', true),
    };
  }
}

/**
 * Continuous assessment: once a chat's last compatibility result is older than
 * compat.roundGapDays and a released pack has enough topics never asked in it,
 * both people hear "new questions are ready" — once per pack and chat.
 */
@Injectable()
export class CompatRoundsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly notifications: NotificationsService,
  ) {}

  async run(now = new Date()): Promise<{ chats: number; notified: number }> {
    if (!(await this.settings.get('compat.enabled', true))) return { chats: 0, notified: 0 };
    const gap = await this.settings.get('compat.roundGapDays', 7);
    const min = await this.settings.get('compat.minTopicsPerRound', 4);
    const [packs, active] = await Promise.all([
      this.prisma.compatPack.findMany({ select: { id: true, releasedAt: true } }),
      this.prisma.compatQuestion.findMany({ where: { active: true }, select: { topic: true, pack: true } }),
    ]);
    const byPack = new Map<number, string[]>();
    for (const q of active) byPack.set(q.pack, [...(byPack.get(q.pack) ?? []), q.topic]);
    // chats whose latest round has a result old enough, still an active match
    const chats = await this.prisma.$queryRaw<{ conversation_id: string; topics: string[] }[]>`
      SELECT r.conversation_id,
             (SELECT array_agg(DISTINCT q.topic) FROM compat_sessions s, compat_questions q
               WHERE s.conversation_id = r.conversation_id AND q.id = ANY (s.male_questions || s.female_questions)) AS topics
      FROM compat_results r
      JOIN conversations c ON c.id = r.conversation_id
      JOIN matches m ON m.id = c.match_id AND m.status = 'ACTIVE'
      WHERE r.round = (SELECT max(round) FROM compat_sessions s WHERE s.conversation_id = r.conversation_id)
        AND r.computed_at < ${now}::timestamptz - make_interval(days => ${gap})
        AND r.computed_at > ${now}::timestamptz - interval '180 days'
      LIMIT 5000`;
    let notified = 0;
    for (const c of chats) {
      const pack = nextPack(packs, byPack, new Set(c.topics ?? []), now, min);
      if (pack == null) continue;
      const members = await this.prisma.conversationMember.findMany({ where: { conversationId: c.conversation_id }, select: { userId: true } });
      for (const m of members) {
        const sent = await this.notifications.claim(m.userId, { key: `compat-round:${c.conversation_id}:${pack}`, seconds: 3650 * 86_400 });
        if (sent) {
          await this.notifications.push(m.userId, 'push.compat_new_round', { conversationId: c.conversation_id }).catch(() => undefined);
          notified++;
        }
      }
    }
    return { chats: chats.length, notified };
  }
}
