import { Body, Controller, Get, HttpCode, Inject, Injectable, Module, Param, ParseUUIDPipe, Post } from '@nestjs/common';
import { ApiBearerAuth, ApiProperty, ApiTags } from '@nestjs/swagger';
import { IsString, Length } from 'class-validator';
import { randomUUID } from 'node:crypto';
import { ENV, Env } from '../../config/env';
import { requestBodyOk } from '../../domain/nearby';
import { AppError, ErrorCode, fromPgError } from '../../common/errors';
import { AuthUser, CurrentUser, MembersOnly, RateLimit } from '../../common/http';
import { MessageCipher, PrismaService, SettingsService } from '../../common/infra';
import { profileInclude, toPublicProfile } from '../profiles/profile.mapper';
import { NotificationsModule, NotificationsService, SyncEvents } from '../notifications/notifications.module';
import { ChatEvents, MessagingModule } from '../messaging/messaging.module';

export type RequestSource = 'COMPLIMENT' | 'NEARBY' | 'QR' | 'BUMP';

/**
 * Message requests (v0.69): a first message to someone you are not matched with.
 * It waits in the receiver's "Message requests" page; when they reply it becomes a
 * normal chat (a match is created and the request leaves the page). The sender can be
 * anonymous — the receiver then sees only that someone nearby wants to talk, until the
 * sender chooses to reveal themselves in the chat.
 *
 * Request texts are sealed at rest like chat messages (the request id plays the part of
 * the conversation id in the key derivation).
 */
@Injectable()
export class RequestsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly notifications: NotificationsService,
    private readonly cipher: MessageCipher,
    private readonly events: ChatEvents,
    private readonly sync: SyncEvents,
    @Inject(ENV) private readonly env: Env,
  ) {}

  /** Creates a request. Callers have already checked mutual compatibility. */
  async create(fromId: string, toId: string, source: RequestSource, body: string, anonymous = false, likeId: string | null = null) {
    if (fromId === toId) throw new AppError(ErrorCode.VALIDATION);
    if (!requestBodyOk(body)) throw new AppError(ErrorCode.VALIDATION, 'Message request text is not allowed');
    const [a, b] = [fromId, toId].sort();
    const [blocked, match, target] = await Promise.all([
      this.prisma.blockedUser.findFirst({ where: { OR: [{ blockerId: fromId, blockedId: toId }, { blockerId: toId, blockedId: fromId }] }, select: { blockerId: true } }),
      this.prisma.match.findUnique({ where: { userAId_userBId: { userAId: a, userBId: b } }, select: { status: true } }),
      this.prisma.user.findFirst({ where: { id: toId, status: 'ACTIVE', deletedAt: null, frozenAt: null, profile: { isNot: null } }, select: { id: true } }),
    ]);
    if (blocked) throw new AppError(ErrorCode.BLOCKED);
    if (!target) throw new AppError(ErrorCode.NOT_FOUND);
    if (match?.status === 'ACTIVE') throw new AppError(ErrorCode.CONFLICT, 'Already matched — message them in the chat');
    const limit = await this.settings.get('requests.dailyLimit', 10);
    const since = new Date(Date.now() - 86_400_000);
    if ((await this.prisma.messageRequest.count({ where: { fromUserId: fromId, createdAt: { gte: since } } })) >= limit) throw new AppError(ErrorCode.QUOTA_EXCEEDED, 'Daily message-request limit reached');

    const id = randomUUID();
    try {
      await this.prisma.messageRequest.create({ data: { id, fromUserId: fromId, toUserId: toId, source, body: this.cipher.seal(id, fromId, body.trim()), anonymous, likeId } });
    } catch (e) {
      if (fromPgError(e)?.code === ErrorCode.CONFLICT) throw new AppError(ErrorCode.DUPLICATE, 'A request to this person is already waiting');
      throw e;
    }
    const key = source === 'COMPLIMENT' ? 'push.message_request' : 'push.nearby_request';
    // an anonymous sender is never named, not even in the notification data
    await this.notifications.notify(toId, 'MESSAGE_REQUEST', key, anonymous ? { requestId: id } : { requestId: id, fromUserId: fromId });
    this.sync.touch([fromId, toId], ['conversations']);
    return { id, status: 'PENDING' as const };
  }

  private async card(userId: string) {
    const u = await this.prisma.user.findUnique({ where: { id: userId }, include: profileInclude });
    if (!u?.profile) return null;
    const p = toPublicProfile(u, this.env.CDN_BASE_URL, { matched: false });
    return { id: p.id, displayName: p.displayName, age: p.age, photos: p.photos.slice(0, 1) };
  }

  private open(r: { id: string; fromUserId: string; body: string }) {
    return this.cipher.open(r.id, r.fromUserId, r.body);
  }

  async inbox(userId: string) {
    const rows = await this.prisma.messageRequest.findMany({ where: { toUserId: userId, status: 'PENDING' }, orderBy: { createdAt: 'desc' }, take: 100 });
    return Promise.all(rows.map(async (r) => ({
      id: r.id, source: r.source, at: r.createdAt, anonymous: r.anonymous, body: this.open(r),
      from: r.anonymous ? null : await this.card(r.fromUserId),
    })));
  }

  async sent(userId: string) {
    const rows = await this.prisma.messageRequest.findMany({ where: { fromUserId: userId }, orderBy: { createdAt: 'desc' }, take: 100 });
    return Promise.all(rows.map(async (r) => ({
      id: r.id, source: r.source, at: r.createdAt, anonymous: r.anonymous, status: r.status, body: this.open(r),
      conversationId: r.status === 'ACCEPTED' ? r.conversationId : null,
      to: await this.card(r.toUserId),
    })));
  }

  async count(userId: string) {
    return { pending: await this.prisma.messageRequest.count({ where: { toUserId: userId, status: 'PENDING' } }) };
  }

  private async pending(id: string, userId: string, side: 'to' | 'from') {
    const r = await this.prisma.messageRequest.findFirst({ where: { id, ...(side === 'to' ? { toUserId: userId } : { fromUserId: userId }), status: 'PENDING' } });
    if (!r) throw new AppError(ErrorCode.NOT_FOUND);
    return r;
  }

  async decline(userId: string, id: string) {
    await this.pending(id, userId, 'to');
    await this.prisma.messageRequest.update({ where: { id }, data: { status: 'DECLINED', respondedAt: new Date() } });
    this.sync.touch([userId], ['conversations']);
    return { status: 'DECLINED' as const };
  }

  async withdraw(userId: string, id: string) {
    const r = await this.pending(id, userId, 'from');
    await this.prisma.messageRequest.update({ where: { id }, data: { status: 'WITHDRAWN', respondedAt: new Date() } });
    this.sync.touch([userId, r.toUserId], ['conversations']);
    return { status: 'WITHDRAWN' as const };
  }

  /**
   * Replying accepts the request: match + conversation (if needed), the request text
   * becomes the first message, the reply the second — all in one transaction.
   */
  async reply(userId: string, id: string, text: string) {
    const r = await this.pending(id, userId, 'to');
    const reply = text.trim();
    if (!reply || [...reply].length > 2000) throw new AppError(ErrorCode.VALIDATION);
    const opener = this.open(r);
    if (!opener) throw new AppError(ErrorCode.INVALID_STATE);
    const blocked = await this.prisma.blockedUser.findFirst({ where: { OR: [{ blockerId: r.fromUserId, blockedId: userId }, { blockerId: userId, blockedId: r.fromUserId }] }, select: { blockerId: true } });
    if (blocked) throw new AppError(ErrorCode.BLOCKED);
    const [a, b] = [r.fromUserId, userId].sort();

    const out = await this.prisma.$transaction(async (tx) => {
      let match = await tx.match.findUnique({ where: { userAId_userBId: { userAId: a, userBId: b } }, include: { conversation: { select: { id: true } } } });
      if (match && match.status !== 'ACTIVE') throw new AppError(ErrorCode.CONVERSATION_CLOSED, 'This match has ended');
      if (!match) {
        match = await tx.match.create({ data: { userAId: a, userBId: b, status: 'ACTIVE', anonUserId: r.anonymous ? r.fromUserId : null }, include: { conversation: { select: { id: true } } } });
      }
      const conversationId =
        match.conversation?.id ??
        (await tx.conversation.create({ data: { matchId: match.id, startedBy: r.fromUserId, members: { create: [{ userId: a }, { userId: b }] } }, select: { id: true } })).id;
      const put = async (senderId: string, peerId: string, body: string) => {
        const m = await tx.message.create({ data: { conversationId, senderId, clientMessageId: randomUUID(), body: this.cipher.seal(conversationId, senderId, body) } });
        await tx.messageReceipt.create({ data: { messageId: m.id, userId: peerId } });
      };
      await put(r.fromUserId, userId, opener);
      await put(userId, r.fromUserId, reply);
      await tx.messageRequest.update({ where: { id }, data: { status: 'ACCEPTED', respondedAt: new Date(), conversationId } });
      return { conversationId, matchId: match.id };
    });
    this.events.emit('conversation', { conversationId: out.conversationId, userIds: [r.fromUserId, userId], section: 'INBOX' });
    await this.notifications.notify(r.fromUserId, 'NEW_MESSAGE', 'push.new_message', { conversationId: out.conversationId });
    this.sync.touch([r.fromUserId, userId], ['conversations', 'matches']);
    return { status: 'ACCEPTED' as const, ...out };
  }

  /** The anonymous side shows who they are: from then on the chat looks like any other. */
  async reveal(userId: string, conversationId: string) {
    const c = await this.prisma.conversation.findFirst({ where: { id: conversationId, members: { some: { userId } }, match: { anonUserId: userId, revealedAt: null } }, select: { matchId: true, members: { select: { userId: true } } } });
    if (!c?.matchId) throw new AppError(ErrorCode.NOT_FOUND);
    await this.prisma.match.update({ where: { id: c.matchId }, data: { revealedAt: new Date() } });
    this.events.emit('conversation', { conversationId, userIds: c.members.map((m) => m.userId), section: 'INBOX' });
    this.sync.touch(c.members.map((m) => m.userId), ['conversations']);
    return { revealed: true };
  }
}

class ReplyDto {
  @ApiProperty({ maxLength: 2000 }) @IsString() @Length(1, 2000) text!: string;
}

@ApiTags('requests')
@ApiBearerAuth()
@MembersOnly()
@Controller('v1')
export class RequestsController {
  constructor(private readonly requests: RequestsService) {}

  @Get('requests') inbox(@CurrentUser() u: AuthUser) { return this.requests.inbox(u.id); }
  @Get('requests/sent') sent(@CurrentUser() u: AuthUser) { return this.requests.sent(u.id); }
  @Get('requests/count') count(@CurrentUser() u: AuthUser) { return this.requests.count(u.id); }

  @Post('requests/:id/reply') @HttpCode(200) @RateLimit(30, 3600)
  reply(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: ReplyDto) { return this.requests.reply(u.id, id, dto.text); }

  @Post('requests/:id/decline') @HttpCode(200) @RateLimit(60, 3600)
  decline(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) { return this.requests.decline(u.id, id); }

  @Post('requests/:id/withdraw') @HttpCode(200) @RateLimit(30, 3600)
  withdraw(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) { return this.requests.withdraw(u.id, id); }

  @Post('conversations/:id/reveal') @HttpCode(200) @RateLimit(10, 3600)
  reveal(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) { return this.requests.reveal(u.id, id); }
}

@Module({ imports: [MessagingModule, NotificationsModule], controllers: [RequestsController], providers: [RequestsService], exports: [RequestsService] })
export class RequestsModule {}
