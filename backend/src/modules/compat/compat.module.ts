import { Body, Controller, Get, HttpCode, Injectable, Logger, Module, Param, ParseUUIDPipe, Post, Put, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiProperty, ApiPropertyOptional, ApiTags } from '@nestjs/swagger';
import { Prisma } from '@prisma/client';
import { Type } from 'class-transformer';
import {
  ArrayMaxSize, ArrayMinSize, IsArray, IsBoolean, IsIn, IsInt, IsObject, IsOptional, IsString, IsUUID, Length, Matches, Max, Min, ValidateNested,
} from 'class-validator';
import { randomUUID } from 'node:crypto';
import { AppError, ErrorCode, fromPgError } from '../../common/errors';
import { AuthAdmin, AuthUser, CurrentAdmin, CurrentUser, MembersOnly, RateLimit, RequirePermissions } from '../../common/http';
import { AuditService, PrismaService, SettingsService } from '../../common/infra';
import { COMPAT_DOMAINS, nextPack, pickQuestionSets, scoreCompat, summarize, trend, type CompatDomain, type CompatQuestionDef, type TopicItem } from '../../domain/compat';
import { ChatEvents, MessagingModule, MessagingService } from '../messaging/messaging.module';
import { NotificationsModule, NotificationsService } from '../notifications/notifications.module';

// ───────────── DTOs ─────────────

class AnswerDto {
  @ApiProperty() @IsUUID() questionId: string;
  @ApiProperty() @IsString() @Length(1, 20) optionKey: string;
}

class AnswersDto {
  @ApiProperty({ type: [AnswerDto] }) @IsArray() @ArrayMinSize(1) @ArrayMaxSize(60) @ValidateNested({ each: true }) @Type(() => AnswerDto) answers: AnswerDto[];
}

class I18nText {
  @ApiProperty() @IsString() @Length(1, 300) ar: string;
  @ApiProperty() @IsString() @Length(1, 300) en: string;
  @ApiProperty() @IsString() @Length(1, 300) fr: string;
}

class OptionDto {
  @ApiProperty() @IsString() @Matches(/^[a-z0-9_]{1,20}$/) key: string;
  @ApiProperty({ minimum: 0, maximum: 10 }) @IsInt() @Min(0) @Max(10) value: number;
  @ApiProperty({ type: I18nText }) @ValidateNested() @Type(() => I18nText) label: I18nText;
}

class QuestionDto {
  @ApiProperty() @IsString() @Matches(/^[a-z][a-z0-9_]{1,39}$/) topic: string;
  @ApiProperty({ enum: COMPAT_DOMAINS }) @IsIn(COMPAT_DOMAINS as unknown as string[]) domain: CompatDomain;
  @ApiProperty({ enum: ['ALL', 'MALE', 'FEMALE'] }) @IsIn(['ALL', 'MALE', 'FEMALE']) audience: 'ALL' | 'MALE' | 'FEMALE';
  @ApiProperty({ type: I18nText }) @IsObject() @ValidateNested() @Type(() => I18nText) prompt: I18nText;
  @ApiProperty({ type: [OptionDto] }) @IsArray() @ArrayMinSize(2) @ArrayMaxSize(6) @ValidateNested({ each: true }) @Type(() => OptionDto) options: OptionDto[];
  @ApiProperty({ minimum: 1, maximum: 10 }) @IsInt() @Min(1) @Max(10) weight: number;
  @ApiProperty({ enum: ['SCALE', 'MATCH'] }) @IsIn(['SCALE', 'MATCH']) scoring: 'SCALE' | 'MATCH';
  @ApiPropertyOptional() @IsOptional() @IsInt() @Min(0) @Max(100000) sortOrder?: number;
  @ApiPropertyOptional() @IsOptional() @IsBoolean() active?: boolean;
  @ApiPropertyOptional({ enum: ['CORE', 'SECONDARY'] }) @IsOptional() @IsIn(['CORE', 'SECONDARY']) tier?: 'CORE' | 'SECONDARY';
  @ApiPropertyOptional({ minimum: 1, maximum: 999 }) @IsOptional() @IsInt() @Min(1) @Max(999) pack?: number;
}

class PackDto {
  @ApiProperty({ minimum: 1, maximum: 999 }) @IsInt() @Min(1) @Max(999) id: number;
  @ApiProperty({ type: I18nText }) @IsObject() @ValidateNested() @Type(() => I18nText) title: I18nText;
  @ApiProperty({ description: 'ISO date-time; members get the new questions from then on' }) @IsString() @Length(10, 40) releasedAt: string;
}

class ReportQuery {
  @ApiPropertyOptional() @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(100) round?: number;
}

class ActiveDto {
  @ApiProperty() @IsBoolean() active: boolean;
}

// ───────────── service ─────────────

type ResultOut = { round: number; score: number; core: number | null; secondary: number | null; domains: { domain: CompatDomain; score: number; topics: number }[]; agreed: number; talkAbout: string[]; computedAt: Date; messageId: string | null };
type StoredItem = TopicItem & { aUser: string; bUser: string };
type QRow = { id: string; topic: string; domain: CompatDomain; weight: number; scoring: string; options: Prisma.JsonValue; tier: string; prompt: Prisma.JsonValue };

@Injectable()
export class CompatService {
  private readonly log = new Logger('Compat');
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly audit: AuditService,
    private readonly messaging: MessagingService,
    private readonly events: ChatEvents,
    private readonly notifications: NotificationsService,
  ) {}

  /** Match chats only, between two members of an ACTIVE match. */
  private async assertMatchChat(userId: string, conversationId: string, forWrite: boolean) {
    const r = await this.messaging.assertCanChat(userId, conversationId, { forWrite });
    if (r.kind !== 'MATCH') throw new AppError(ErrorCode.NOT_ELIGIBLE, 'compatibility questions are for match chats');
    return r;
  }

  private toDef(q: QRow): CompatQuestionDef {
    return { id: q.id, topic: q.topic, domain: q.domain, weight: q.weight, scoring: q.scoring === 'MATCH' ? 'MATCH' : 'SCALE', tier: q.tier === 'CORE' ? 'CORE' : 'SECONDARY', options: (q.options as { key: string; value: number }[]).map((o) => ({ key: o.key, value: o.value })) };
  }

  private async lastRound(conversationId: string) {
    return this.prisma.compatSession.findFirst({ where: { conversationId }, orderBy: { round: 'desc' }, include: { result: true, packRef: true } });
  }

  /** Topics already asked in this chat (any round) — never asked again. */
  private async askedTopics(conversationId: string): Promise<Set<string>> {
    const rows = await this.prisma.$queryRaw<{ topic: string }[]>`
      SELECT DISTINCT q.topic FROM compat_sessions s, compat_questions q
      WHERE s.conversation_id = ${conversationId}::uuid AND q.id = ANY (s.male_questions || s.female_questions)`;
    return new Set(rows.map((r) => r.topic));
  }

  /** Is a next round possible, and from when? (after a result: next released pack with enough unasked topics, after the gap) */
  private async nextRound(conversationId: string, last: Awaited<ReturnType<CompatService['lastRound']>>) {
    if (last && !last.result) return null; // current round still running
    const [packs, active, asked] = await Promise.all([
      this.prisma.compatPack.findMany({ select: { id: true, releasedAt: true, title: true } }),
      this.prisma.compatQuestion.findMany({ where: { active: true }, select: { topic: true, pack: true } }),
      this.askedTopics(conversationId),
    ]);
    const byPack = new Map<number, string[]>();
    for (const q of active) byPack.set(q.pack, [...(byPack.get(q.pack) ?? []), q.topic]);
    const min = await this.settings.get('compat.minTopicsPerRound', 4);
    const pack = nextPack(packs, byPack, asked, new Date(), min);
    const gapDays = last ? await this.settings.get('compat.roundGapDays', 7) : 0;
    const availableAt = last?.result ? new Date(last.result.computedAt.getTime() + gapDays * 86_400_000) : new Date(0);
    if (pack == null) {
      // the next pack that will be released (for "new questions on …")
      const upcoming = packs.filter((p) => p.releasedAt > new Date() && (byPack.get(p.id) ?? []).some((t) => !asked.has(t))).sort((x, y) => x.releasedAt.getTime() - y.releasedAt.getTime())[0];
      return upcoming ? { pack: upcoming.id, title: upcoming.title, availableAt: new Date(Math.max(upcoming.releasedAt.getTime(), availableAt.getTime())), ready: false } : null;
    }
    const p = packs.find((x) => x.id === pack)!;
    return { pack, title: p.title, availableAt, ready: availableAt.getTime() <= Date.now() };
  }

  private resultOut(r: { round: number; score: number; breakdown: Prisma.JsonValue; computedAt: Date; messageId: string | null }): ResultOut {
    const b = r.breakdown as { domains?: ResultOut['domains']; agreed?: number; talkAbout?: string[]; core?: number | null; secondary?: number | null };
    return { round: r.round, score: r.score, core: b.core ?? null, secondary: b.secondary ?? null, domains: b.domains ?? [], agreed: b.agreed ?? 0, talkAbout: b.talkAbout ?? [], computedAt: r.computedAt, messageId: r.messageId };
  }

  /**
   * What this member may see: the current round (their own questions and
   * answers, the other person's progress — never their answers), every earlier
   * result, the overall picture across rounds, and whether a new round is open.
   */
  async state(userId: string, conversationId: string) {
    const { peerId } = await this.assertMatchChat(userId, conversationId, false);
    const enabled = await this.settings.get('compat.enabled', true);
    const last = await this.lastRound(conversationId);
    const results = await this.prisma.compatResult.findMany({ where: { conversationId }, orderBy: { round: 'asc' } });
    const history = results.map((r) => this.resultOut(r));
    const next = await this.nextRound(conversationId, last);
    const overall = history.length > 1 ? await this.overall(conversationId) : null;
    const tr = history.length > 1 ? trend(history[history.length - 2], history[history.length - 1]) : null;
    const base = { enabled, history, overall, trend: tr, next: next ? { ...next, availableAt: next.availableAt.toISOString() } : null };
    if (!last) return { ...base, round: 0, status: 'NOT_STARTED' as const, pack: null, me: null, peer: null, questions: [], result: null };
    const progress = await this.progress(conversationId, last.round);
    const me = progress.get(userId) ?? { answered: 0, total: 0 };
    const peer = progress.get(peerId) ?? { answered: 0, total: 0 };
    const myIds = await this.myQuestionIds(conversationId, last.round, userId);
    const [questions, mine] = await Promise.all([
      this.prisma.compatQuestion.findMany({ where: { id: { in: myIds } } }),
      this.prisma.compatAnswer.findMany({ where: { conversationId, round: last.round, userId }, select: { questionId: true, optionKey: true } }),
    ]);
    const byId = new Map(questions.map((q) => [q.id, q]));
    const myAnswer = new Map(mine.map((a) => [a.questionId, a.optionKey]));
    const result = last.result ? this.resultOut(last.result) : null;
    return {
      ...base,
      round: last.round,
      status: result ? ('RESULT' as const) : ('IN_PROGRESS' as const),
      pack: { id: last.pack, title: last.packRef.title },
      startedByMe: last.startedBy === userId,
      me: { answered: me.answered, total: me.total, completed: me.total > 0 && me.answered === me.total },
      peer: { started: peer.answered > 0, completed: peer.total > 0 && peer.answered === peer.total },
      questions: myIds.map((id) => byId.get(id)).filter((q): q is NonNullable<typeof q> => !!q).map((q) => ({
        id: q.id, domain: q.domain, tier: q.tier, prompt: q.prompt,
        options: (q.options as { key: string; label: unknown }[]).map((o) => ({ key: o.key, label: o.label })),
        answer: myAnswer.get(q.id) ?? null,
      })),
      result,
    };
  }

  private async progress(conversationId: string, round: number) {
    const rows = await this.prisma.$queryRaw<{ user_id: string; answered: number; total: number }[]>`SELECT * FROM olfa_compat_round_progress(${conversationId}::uuid, ${round}::int)`;
    return new Map(rows.map((r) => [r.user_id, { answered: Number(r.answered), total: Number(r.total) }]));
  }

  private async myQuestionIds(conversationId: string, round: number, userId: string) {
    const [row] = await this.prisma.$queryRaw<{ ids: string[] | null }[]>`SELECT olfa_compat_round_questions(${conversationId}::uuid, ${round}::int, ${userId}::uuid) AS ids`;
    return row?.ids ?? [];
  }

  /**
   * Either person starts round 1, or the next round once it is open (after the
   * previous result + compat.roundGapDays, from the next released pack, with
   * no topic asked before in this chat — the database enforces it too).
   */
  async start(userId: string, conversationId: string) {
    const { peerId } = await this.assertMatchChat(userId, conversationId, true);
    if (!(await this.settings.get('compat.enabled', true))) throw new AppError(ErrorCode.NOT_ELIGIBLE, 'compatibility questions are switched off');
    const last = await this.lastRound(conversationId);
    if (last && !last.result) return this.state(userId, conversationId); // already running
    const next = await this.nextRound(conversationId, last);
    if (!next) throw new AppError(ErrorCode.NOT_ELIGIBLE, 'no new questions yet');
    if (!next.ready) throw new AppError(ErrorCode.NOT_ELIGIBLE, 'the next round opens later', { availableAt: next.availableAt.toISOString() });
    const asked = await this.askedTopics(conversationId);
    const active = (await this.prisma.compatQuestion.findMany({ where: { active: true, pack: next.pack }, select: { id: true, topic: true, audience: true, sortOrder: true } })).filter((q) => !asked.has(q.topic));
    const sets = pickQuestionSets(active);
    if (!sets.male.length || !sets.female.length) throw new AppError(ErrorCode.NOT_ELIGIBLE, 'no active questions');
    const round = (last?.round ?? 0) + 1;
    try {
      await this.prisma.compatSession.create({ data: { conversationId, round, pack: next.pack, startedBy: userId, maleQuestions: sets.male, femaleQuestions: sets.female } });
      await this.notifications.push(peerId, 'push.compat_started', { conversationId, round: String(round) }).catch(() => undefined);
    } catch (e) {
      const err = fromPgError(e);
      if (err?.code !== ErrorCode.CONFLICT) throw err ?? e; // started by the other person at the same moment: fine
    }
    this.events.emit('compat', { conversationId, userIds: [userId, peerId] });
    return this.state(userId, conversationId);
  }

  /**
   * Save answers for the current round (any number, any order; changeable until
   * its result is out). When both have answered everything, the result is
   * computed once and added to the chat as its own message.
   */
  async answer(userId: string, conversationId: string, dto: AnswersDto) {
    const { peerId } = await this.assertMatchChat(userId, conversationId, true);
    const last = await this.lastRound(conversationId);
    if (!last) throw new AppError(ErrorCode.INVALID_STATE, 'not started');
    try {
      await this.prisma.$transaction(
        dto.answers.map((a) =>
          this.prisma.compatAnswer.upsert({
            where: { conversationId_round_userId_questionId: { conversationId, round: last.round, userId, questionId: a.questionId } },
            create: { conversationId, round: last.round, userId, questionId: a.questionId, optionKey: a.optionKey },
            update: { optionKey: a.optionKey },
          }),
        ),
      );
    } catch (e) {
      throw fromPgError(e) ?? e;
    }
    const p = await this.progress(conversationId, last.round);
    const done = [...p.values()].filter((x) => x.total > 0 && x.answered === x.total).length;
    if (done === 2) await this.finish(userId, peerId, conversationId, last.round);
    else this.events.emit('compat', { conversationId, userIds: [userId, peerId] });
    return this.state(userId, conversationId);
  }

  private async compare(conversationId: string, round: number, a: string, b: string) {
    const answers = await this.prisma.compatAnswer.findMany({ where: { conversationId, round }, include: { question: true } });
    const defs = [...new Map(answers.map((x) => [x.questionId, this.toDef(x.question as unknown as QRow)])).values()];
    const of = (u: string) => Object.fromEntries(answers.filter((x) => x.userId === u).map((x) => [x.questionId, x.optionKey]));
    return scoreCompat(defs, of(a), of(b));
  }

  private async finish(userId: string, peerId: string, conversationId: string, round: number) {
    const outcome = await this.compare(conversationId, round, userId, peerId);
    // stored as computed (weights may be tuned later; a past result never changes)
    const items: StoredItem[] = outcome.items.map((x) => ({ ...x, aUser: userId, bUser: peerId }));
    let messageId: string | null = null;
    try {
      messageId = await this.prisma.$transaction(async (tx) => {
        // the card takes its place in the message order like any message
        const m = await tx.message.create({ data: { conversationId, senderId: userId, clientMessageId: randomUUID(), type: 'COMPAT', body: '' } });
        await tx.messageReceipt.create({ data: { messageId: m.id, userId: peerId } });
        await tx.compatResult.create({
          data: {
            conversationId, round, score: outcome.score, messageId: m.id,
            breakdown: { v: 2, core: outcome.core, secondary: outcome.secondary, domains: outcome.domains, agreed: outcome.agreed, talkAbout: outcome.talkAbout, items } as unknown as Prisma.InputJsonValue,
          },
        });
        return m.id;
      });
    } catch (e) {
      const err = fromPgError(e);
      if (err?.code === ErrorCode.CONFLICT) return; // the other person's request finished it first
      throw err ?? e;
    }
    const out = await this.messaging.messageOut(messageId);
    this.events.emit('message', { conversationId, userIds: [userId, peerId], message: out });
    for (const u of [userId, peerId]) await this.notifications.push(u, 'push.compat_ready', { conversationId, round: String(round) }).catch((e: unknown) => this.log.warn(`push failed: ${String(e)}`));
  }

  /** Stored items of a round (older results: recomputed from the answers). */
  private async roundItems(conversationId: string, round: number, breakdown: Prisma.JsonValue): Promise<StoredItem[]> {
    const b = breakdown as { v?: number; items?: StoredItem[] };
    if (b?.v === 2 && b.items) return b.items;
    const users = await this.prisma.compatAnswer.findMany({ where: { conversationId, round }, distinct: ['userId'], select: { userId: true } });
    if (users.length < 2) return [];
    return (await this.compare(conversationId, round, users[0].userId, users[1].userId)).items.map((x) => ({ ...x, aUser: users[0].userId, bUser: users[1].userId }));
  }

  /** Every finished round together: the overall compatibility so far. */
  private async overall(conversationId: string) {
    const results = await this.prisma.compatResult.findMany({ where: { conversationId }, orderBy: { round: 'asc' } });
    const all: StoredItem[] = [];
    for (const r of results) all.push(...(await this.roundItems(conversationId, r.round, r.breakdown)));
    const s = summarize(all);
    return { score: s.score, core: s.core, secondary: s.secondary, domains: s.domains, rounds: results.length, topics: all.length };
  }

  /**
   * The shared report of a finished round — the same for both, seen from each
   * side: score (core / secondary), by domain, and every topic as a point of
   * agreement, a difference, or something to talk about, with both answers.
   */
  async report(userId: string, conversationId: string, round?: number) {
    await this.assertMatchChat(userId, conversationId, false);
    const r = round
      ? await this.prisma.compatResult.findUnique({ where: { conversationId_round: { conversationId, round } } })
      : await this.prisma.compatResult.findFirst({ where: { conversationId }, orderBy: { round: 'desc' } });
    if (!r) throw new AppError(ErrorCode.NOT_FOUND, 'no result yet — both people must finish first');
    const items = await this.roundItems(conversationId, r.round, r.breakdown);
    const qids = [...new Set(items.flatMap((x) => [x.a.questionId, x.b.questionId]))];
    const qs = new Map((await this.prisma.compatQuestion.findMany({ where: { id: { in: qids } }, select: { id: true, prompt: true, options: true } })).map((q) => [q.id, q]));
    const label = (qid: string, key: string) => (qs.get(qid)?.options as { key: string; label: unknown }[] | undefined)?.find((o) => o.key === key)?.label ?? null;
    const view = items.map((x) => {
      const mineIsA = x.aUser === userId;
      const me = mineIsA ? x.a : x.b;
      const them = mineIsA ? x.b : x.a;
      return {
        topic: x.topic, domain: x.domain, tier: x.tier, weight: x.weight, agreement: Math.round(100 * x.agreement), verdict: x.verdict,
        prompt: qs.get(me.questionId)?.prompt ?? null,
        mine: label(me.questionId, me.optionKey),
        theirs: label(them.questionId, them.optionKey),
      };
    });
    const prev = r.round > 1 ? await this.prisma.compatResult.findUnique({ where: { conversationId_round: { conversationId, round: r.round - 1 } } }) : null;
    const out = this.resultOut(r);
    return {
      ...out,
      agreements: view.filter((x) => x.verdict === 'AGREE'),
      differences: view.filter((x) => x.verdict === 'DIFFER'),
      discuss: view.filter((x) => x.verdict === 'DISCUSS'),
      trend: prev ? trend(this.resultOut(prev), out) : null,
    };
  }

  // ───────────── admin ─────────────

  questions() {
    return this.prisma.compatQuestion.findMany({
      orderBy: [{ domain: 'asc' }, { sortOrder: 'asc' }],
      include: { _count: { select: { answers: true } } },
    });
  }

  async createQuestion(dto: QuestionDto, admin: AuthAdmin) {
    try {
      const q = await this.prisma.compatQuestion.create({ data: { ...dto, prompt: { ...dto.prompt }, options: dto.options as unknown as Prisma.InputJsonValue } });
      await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'compat.question_created', entityType: 'compat_question', entityId: q.id, after: dto as unknown as Prisma.InputJsonValue });
      return q;
    } catch (e) {
      throw fromPgError(e) ?? e;
    }
  }

  async updateQuestion(id: string, dto: QuestionDto, admin: AuthAdmin) {
    const before = await this.prisma.compatQuestion.findUnique({ where: { id } });
    if (!before) throw new AppError(ErrorCode.NOT_FOUND);
    try {
      const q = await this.prisma.compatQuestion.update({ where: { id }, data: { ...dto, prompt: { ...dto.prompt }, options: dto.options as unknown as Prisma.InputJsonValue } });
      await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'compat.question_updated', entityType: 'compat_question', entityId: id, before: before as unknown as Prisma.InputJsonValue, after: dto as unknown as Prisma.InputJsonValue });
      return q;
    } catch (e) {
      throw fromPgError(e) ?? e;
    }
  }

  async setActive(id: string, active: boolean, admin: AuthAdmin) {
    await this.prisma.compatQuestion.update({ where: { id }, data: { active } }).catch(() => { throw new AppError(ErrorCode.NOT_FOUND); });
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: active ? 'compat.question_on' : 'compat.question_off', entityType: 'compat_question', entityId: id });
  }

  /** Question packs: a release date each; new rounds draw from released packs. */
  async packs() {
    const [packs, counts] = await Promise.all([
      this.prisma.compatPack.findMany({ orderBy: { id: 'asc' } }),
      this.prisma.compatQuestion.groupBy({ by: ['pack', 'tier'], where: { active: true }, _count: { _all: true } }),
    ]);
    const rounds = await this.prisma.compatSession.groupBy({ by: ['pack'], _count: { _all: true } });
    return packs.map((p) => ({
      ...p,
      core: counts.find((c) => c.pack === p.id && c.tier === 'CORE')?._count._all ?? 0,
      secondary: counts.find((c) => c.pack === p.id && c.tier === 'SECONDARY')?._count._all ?? 0,
      rounds: rounds.find((r) => r.pack === p.id)?._count._all ?? 0,
      released: p.releasedAt <= new Date(),
    }));
  }

  async savePack(dto: PackDto, admin: AuthAdmin) {
    const releasedAt = new Date(dto.releasedAt);
    if (Number.isNaN(releasedAt.getTime())) throw new AppError(ErrorCode.VALIDATION, 'releasedAt', { field: 'releasedAt' });
    const p = await this.prisma.compatPack.upsert({ where: { id: dto.id }, create: { id: dto.id, title: { ...dto.title }, releasedAt }, update: { title: { ...dto.title }, releasedAt } });
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'compat.pack_saved', entityType: 'compat_pack', entityId: String(dto.id), after: dto as unknown as Prisma.InputJsonValue });
    return p;
  }

  async setEnabled(enabled: boolean, admin: AuthAdmin) {
    await this.settings.set('compat.enabled', enabled, admin.id);
    await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'settings.compat', entityType: 'system_setting', entityId: 'compat.enabled', after: { enabled } });
  }

  /** Aggregates only — never anybody's answers. */
  async stats() {
    const [[t], buckets, domains, perQuestion, enabled] = await Promise.all([
      this.prisma.$queryRaw<{ started: number; finished: number; avg: number | null; last30: number; finished30: number }[]>`
        SELECT (SELECT count(*)::int FROM compat_sessions) AS started,
               (SELECT count(*)::int FROM compat_results) AS finished,
               (SELECT round(avg(score))::int FROM compat_results) AS avg,
               (SELECT count(*)::int FROM compat_sessions WHERE created_at > now() - interval '30 days') AS last30,
               (SELECT count(*)::int FROM compat_results WHERE computed_at > now() - interval '30 days') AS "finished30"`,
      this.prisma.$queryRaw<{ bucket: string; n: number }[]>`
        SELECT CASE WHEN score >= 80 THEN '80-100' WHEN score >= 60 THEN '60-79' WHEN score >= 40 THEN '40-59' ELSE '0-39' END AS bucket, count(*)::int AS n
        FROM compat_results GROUP BY 1`,
      this.prisma.$queryRaw<{ domain: string; avg: number }[]>`
        SELECT d->>'domain' AS domain, round(avg((d->>'score')::int))::int AS avg
        FROM compat_results r, jsonb_array_elements(r.breakdown->'domains') d GROUP BY 1`,
      this.prisma.$queryRaw<{ question_id: string; answers: number }[]>`SELECT question_id, count(*)::int AS answers FROM compat_answers GROUP BY 1`,
      this.settings.get('compat.enabled', true),
    ]);
    return {
      enabled,
      started: t.started,
      finished: t.finished,
      completionRate: t.started ? Math.round((100 * t.finished) / t.started) : 0,
      averageScore: t.avg,
      last30Days: { started: t.last30, finished: t.finished30 },
      distribution: ['0-39', '40-59', '60-79', '80-100'].map((b) => ({ bucket: b, count: buckets.find((x) => x.bucket === b)?.n ?? 0 })),
      domains: COMPAT_DOMAINS.map((d) => ({ domain: d, averageScore: domains.find((x) => x.domain === d)?.avg ?? null })),
      answersPerQuestion: Object.fromEntries(perQuestion.map((r) => [r.question_id, r.answers])),
      // continuous assessment: how many chats went on to further rounds, and how scores moved
      rounds: await this.prisma.$queryRaw<{ round: number; finished: number; avg: number | null }[]>`
        SELECT round::int, count(*)::int AS finished, round(avg(score))::int AS avg FROM compat_results GROUP BY round ORDER BY round`,
      averageChange: (await this.prisma.$queryRaw<{ change: number | null }[]>`
        SELECT round(avg(b.score - a.score))::int AS change FROM compat_results a JOIN compat_results b ON b.conversation_id = a.conversation_id AND b.round = a.round + 1`)[0]?.change ?? null,
    };
  }
}

// ───────────── controllers ─────────────

@ApiTags('compatibility')
@ApiBearerAuth()
@Controller('v1/conversations')
export class CompatController {
  constructor(private readonly compat: CompatService) {}

  @MembersOnly() @Get(':id/compat')
  state(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    return this.compat.state(u.id, id);
  }

  @MembersOnly() @RateLimit(20, 3600) @Post(':id/compat/start') @HttpCode(200)
  start(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    return this.compat.start(u.id, id);
  }

  /** The shared report of a finished round (latest by default). */
  @MembersOnly() @Get(':id/compat/report')
  report(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Query() q: ReportQuery) {
    return this.compat.report(u.id, id, q.round);
  }

  @MembersOnly() @RateLimit(240, 3600) @Put(':id/compat/answers') @HttpCode(200)
  answer(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: AnswersDto) {
    return this.compat.answer(u.id, id, dto);
  }
}

@ApiTags('admin')
@ApiBearerAuth()
@Controller('v1/admin/compat')
export class AdminCompatController {
  constructor(private readonly compat: CompatService) {}

  @RequirePermissions('settings.manage') @Get('questions')
  questions() {
    return this.compat.questions();
  }

  @RequirePermissions('settings.manage') @Post('questions')
  create(@Body() dto: QuestionDto, @CurrentAdmin() a: AuthAdmin) {
    return this.compat.createQuestion(dto, a);
  }

  @RequirePermissions('settings.manage') @Put('questions/:id')
  update(@Param('id', ParseUUIDPipe) id: string, @Body() dto: QuestionDto, @CurrentAdmin() a: AuthAdmin) {
    return this.compat.updateQuestion(id, dto, a);
  }

  @RequirePermissions('settings.manage') @Post('questions/:id/active') @HttpCode(204)
  setActive(@Param('id', ParseUUIDPipe) id: string, @Body() dto: ActiveDto, @CurrentAdmin() a: AuthAdmin) {
    return this.compat.setActive(id, dto.active, a);
  }

  @RequirePermissions('settings.manage') @Get('packs')
  packs() {
    return this.compat.packs();
  }

  /** Create or edit a pack (title, release date). Questions join a pack through their `pack` field. */
  @RequirePermissions('settings.manage') @Put('packs')
  savePack(@Body() dto: PackDto, @CurrentAdmin() a: AuthAdmin) {
    return this.compat.savePack(dto, a);
  }

  @RequirePermissions('settings.manage') @Put('enabled') @HttpCode(204)
  setEnabled(@Body() dto: ActiveDto, @CurrentAdmin() a: AuthAdmin) {
    return this.compat.setEnabled(dto.active, a);
  }

  @RequirePermissions('users.read') @Get('stats')
  stats() {
    return this.compat.stats();
  }
}

@Module({
  imports: [MessagingModule, NotificationsModule],
  controllers: [CompatController, AdminCompatController],
  providers: [CompatService],
})
export class CompatModule {}
