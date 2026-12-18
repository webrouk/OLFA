import { Prisma } from '@prisma/client';
import { Body, Controller, Get, HttpCode, Inject, Injectable, Logger, Module, Optional, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { NetworkService } from '../network/network.service';
import { clientIp } from '../../domain/network';
import { JwtModule, JwtService } from '@nestjs/jwt';
import { ApiBearerAuth, ApiProperty, ApiPropertyOptional, ApiTags } from '@nestjs/swagger';
import { ConnectedSocket, MessageBody, OnGatewayConnection, SubscribeMessage, WebSocketGateway, WebSocketServer } from '@nestjs/websockets';
import { Type } from 'class-transformer';
import { ArrayMaxSize, ArrayUnique, IsArray, IsBoolean, IsObject, IsDateString, IsIn, IsInt, IsOptional, IsString, IsUUID, Length, Max, MaxLength, Min, validateOrReject } from 'class-validator';
import { BullModule, InjectQueue } from '@nestjs/bullmq';
import { Queue } from 'bullmq';
import { createHash, randomUUID } from 'node:crypto';
import { containsPhoneNumber } from '../../domain/phone-detect';
import { foldForSearch, foldedLikePattern } from '../../domain/text-fold';
import { MEDIA_QUEUE, MediaModule } from '../media/media.module';
import { StorageService } from '../media/storage.service';
import { EventEmitter } from 'node:events';
import type { Server, Socket } from 'socket.io';
import { ENV, Env } from '../../config/env';
import { AppError, ErrorCode, fromPgError } from '../../common/errors';
import { AuthUser, CurrentUser, RateLimit } from '../../common/http';
import { MessageCipher, PrismaService, RateLimiter, SettingsService } from '../../common/infra';
import { profileInclude, toPublicProfile } from '../profiles/profile.mapper';
import { NotificationsService, SyncEvents } from '../notifications/notifications.module';
import { normalizeShare, ShareError } from '../../domain/chat-shares';
import { charCount, DISAPPEAR_OPTIONS, isAllowedFile, MAX_MESSAGE_CHARS, safeFileName } from '../../domain/chat-files';
import { EntitlementsService, QuotaService } from '../quotas/quotas.module';
import { privacyOf, readReceiptsVisible } from '../../domain/privacy';

class DeliveredDto {
  @ApiProperty() @IsInt() @Min(1) upToSeq: number;
}

export class SendMessageDto {
  @ApiProperty({ description: 'Client-generated UUID (idempotency key)' }) @IsUUID() clientMessageId: string;
  /** Text, or the caption of photos / documents (may be empty when attachments are sent). ≤ 1,500 characters. */
  @ApiPropertyOptional({ maxLength: MAX_MESSAGE_CHARS, description: 'Counted in characters as people see them (an emoji is one)' }) @IsOptional() @IsString() @MaxLength(MAX_MESSAGE_CHARS * 4) body?: string;
  @ApiPropertyOptional({ description: 'Up to 4 photos, or up to 4 documents, or one voice note, from POST :id/attachments', type: [String] })
  @IsOptional() @IsArray() @ArrayMaxSize(4) @ArrayUnique() @IsUUID('all', { each: true }) attachmentIds?: string[];
  /** Reply to one message of this conversation (quoted above the new one). */
  @ApiPropertyOptional({ description: 'id of a message in the same conversation' }) @IsOptional() @IsUUID() replyToId?: string;
  /**
   * v0.66: a shared item from the attach menu instead of text/attachments —
   * `{kind:'LOCATION', lat, lng, label?}`, `{kind:'CONTACT', name, phone}` or
   * `{kind:'BANK', holder, bank, account, swift?}`. Checked by domain/chat-shares.
   */
  @ApiPropertyOptional({ description: 'LOCATION | CONTACT | BANK item (see docs/CHAT.md)' }) @IsOptional() @IsObject() share?: Record<string, unknown>;
}

const IMAGE_MIMES = ['image/jpeg', 'image/png', 'image/webp', 'image/heic'];
const AUDIO_MIMES = ['audio/mp4', 'audio/aac', 'audio/mpeg'];
export const FILE_MIMES = [
  'application/pdf',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.ms-excel',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.ms-powerpoint',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'text/plain',
  'text/csv',
];

/** Ask for an upload slot: up to 4 photos at their original size or 4 documents (≤ 25 MB each), voice ≤ 60 s. */
export class AttachmentDto {
  @ApiProperty({ enum: ['IMAGE', 'VOICE', 'FILE'] }) @IsIn(['IMAGE', 'VOICE', 'FILE']) kind: 'IMAGE' | 'VOICE' | 'FILE';
  @ApiProperty({ enum: [...IMAGE_MIMES, ...AUDIO_MIMES, ...FILE_MIMES] }) @IsIn([...IMAGE_MIMES, ...AUDIO_MIMES, ...FILE_MIMES]) mime: string;
  @ApiProperty() @Type(() => Number) @IsInt() @Min(1) @Max(26_214_400) bytes: number;
  @ApiPropertyOptional() @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(16_000) width?: number;
  @ApiPropertyOptional() @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(16_000) height?: number;
  /** Documents: the original file name (shown on the bubble; cleaned by the server). */
  @ApiPropertyOptional() @IsOptional() @IsString() @MaxLength(200) fileName?: string;
  @ApiPropertyOptional({ description: 'Voice only, ≤ 60000' }) @IsOptional() @Type(() => Number) @IsInt() @Min(300) @Max(60_000) durationMs?: number;
  @ApiPropertyOptional({ description: '48 peaks 0–100 for the voice bubble' }) @IsOptional() @IsArray() @ArrayMaxSize(64) @IsInt({ each: true }) @Min(0, { each: true }) @Max(100, { each: true }) waveform?: number[];
}

class SearchQuery {
  @ApiProperty({ minLength: 2 }) @IsString() @Length(2, 60) q: string;
}

class ListQuery {
  @ApiPropertyOptional({ enum: ['INBOX', 'ARCHIVE', 'UNMATCHED'] }) @IsOptional() @IsIn(['INBOX', 'ARCHIVE', 'UNMATCHED']) section?: string;
  /** Search by the other person's name or the last message (case and diacritics folded on the device too). */
  @ApiPropertyOptional() @IsOptional() @IsString() @Length(1, 60) q?: string;
}

class DisappearingDto {
  /** 0 = off; otherwise 60 · 120 · 300 · 3600 · 86400 · 604800 seconds. */
  @ApiProperty({ enum: [0, ...DISAPPEAR_OPTIONS] }) @Type(() => Number) @IsIn([0, ...DISAPPEAR_OPTIONS]) seconds: number;
}

class RematchResponseDto {
  @ApiProperty() @IsBoolean() accept: boolean;
}

class PageQuery {
  /** Older page: messages before this position (scrolling up). */
  @ApiPropertyOptional() @IsOptional() @Type(() => Number) @IsInt() @Min(1) beforeSeq?: number;
  /** Catch-up after a reconnect or a gap: messages after this position, oldest first. */
  @ApiPropertyOptional() @IsOptional() @Type(() => Number) @IsInt() @Min(0) afterSeq?: number;
  /** @deprecated time cursor kept for older apps; use beforeSeq. */
  @ApiPropertyOptional() @IsOptional() @IsDateString() before?: string;
  @ApiPropertyOptional({ default: 30 }) @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(100) limit = 30;
}

/** In-process bus between REST/services and the WebSocket gateway. */
/** What a reply shows of the quoted message: who, what kind, and a short excerpt. */
const replySelect = { id: true, senderId: true, type: true, body: true, deletedAt: true } as const;
type ReplyRow = { id: string; senderId: string; type: string; body: string; deletedAt: Date | null } | null;
/** The quoted message under a reply (opened with the same conversation key; 160 characters). */
export const quoteOf = (r: ReplyRow, conversationId: string, cipher: MessageCipher) =>
  r ? { id: r.id, senderId: r.senderId, type: r.type, body: r.deletedAt ? '' : cipher.open(conversationId, r.senderId, r.body).slice(0, 160), deleted: !!r.deletedAt } : null;

const attachmentSelect = {
  id: true,
  kind: true,
  mime: true,
  width: true,
  height: true,
  durationMs: true,
  waveform: true,
  position: true,
  storageKey: true,
  previewKey: true,
  fileName: true,
  bytes: true,
} as const;

/** Messages whose disappearing timer has run out are never shown, even before the minute sweep removes them. */
const notExpired = (): Prisma.MessageWhereInput => ({ OR: [{ expiresAt: null }, { expiresAt: { gt: new Date() } }] });

@Injectable()
export class ChatEvents extends EventEmitter {}

@Injectable()
export class MessagingService {
  private readonly log = new Logger('Messaging');
  constructor(
    private readonly prisma: PrismaService,
    private readonly quotas: QuotaService,
    private readonly entitlements: EntitlementsService,
    private readonly settings: SettingsService,
    private readonly notifications: NotificationsService,
    private readonly events: ChatEvents,
    private readonly storage: StorageService,
    @InjectQueue(MEDIA_QUEUE) private readonly mediaQueue: Queue,
    @Inject(ENV) private readonly env: Env,
    private readonly cipher: MessageCipher,
    private readonly limiter: RateLimiter,
    private readonly sync: SyncEvents,
  ) {}

  /**
   * Membership + conversation open + no block + not locked by the plan.
   * Match chats: the match must be ACTIVE (after an unmatch the chat is
   * closed until a re-match is accepted — also enforced by a DB trigger).
   */
  async assertCanChat(userId: string, conversationId: string, opts: { forWrite?: boolean } = {}) {
    const c = await this.prisma.conversation.findUnique({
      where: { id: conversationId },
      select: {
        id: true,
        kind: true,
        match: { select: { status: true, userAId: true, userBId: true } },
        members: { select: { userId: true } },
      },
    });
    if (!c || !c.members.some((m) => m.userId === userId)) throw new AppError(ErrorCode.NOT_FOUND);
    const m = c.match!;
    if (m.status === 'BLOCKED') throw new AppError(ErrorCode.NOT_FOUND);
    if (opts.forWrite && m.status !== 'ACTIVE') throw new AppError(ErrorCode.CONVERSATION_CLOSED, 'Unmatched — request a re-match first');
    const peerId = m.userAId === userId ? m.userBId : m.userAId;
    if (m.status === 'ACTIVE') {
      const row = await this.listRows(userId).then((r) => r.find((x) => x.conversation_id === conversationId));
      if (row?.locked) throw new AppError(ErrorCode.CONVERSATION_LOCKED, 'Upgrade to open more conversations', { feature: 'visibleConversations' });
    }
    const blocked = await this.prisma.blockedUser.findFirst({ where: { OR: [{ blockerId: userId, blockedId: peerId }, { blockerId: peerId, blockedId: userId }] } });
    if (blocked) throw new AppError(ErrorCode.BLOCKED);
    return { peerId, kind: c.kind };
  }

  private async listRows(userId: string) {
    const ent = await this.entitlements.forUser(userId);
    return this.prisma.$queryRaw<{ conversation_id: string; section: 'INBOX' | 'ARCHIVE' | 'UNMATCHED'; list_position: number | null; locked: boolean; expires_at: Date | null; warn: boolean; folder: 'INBOX' | 'ARCHIVE' }[]>`
      SELECT * FROM olfa_conversation_list(${userId}::uuid, ${ent.visibleConversations}::int)`;
  }

  /**
   * Sections: INBOX · ARCHIVE · UNMATCHED. Locked rows (over the
   * plan's limit) carry no peer identity and no message preview.
   */
  async list(userId: string, section?: string, q?: string) {
    const rows = (await this.listRows(userId)).filter((r) => !section || r.section === section);
    const viewer = privacyOf(await this.prisma.userPrivacySettings.findUnique({ where: { userId } }));
    const ids = rows.filter((r) => !r.locked).map((r) => r.conversation_id);
    const convs = await this.prisma.conversation.findMany({
      where: { id: { in: ids } },
      select: {
        id: true,
        kind: true,
        lastMessageAt: true,
        disappearSeconds: true,
        rematch: { select: { requestedBy: true, status: true } },
        match: { select: { userAId: true, endedAt: true, endedBy: true, anonUserId: true, revealedAt: true, userA: { include: profileInclude }, userB: { include: profileInclude } } },
        members: { where: { userId }, select: { lastReadAt: true } },
        lastSeq: true,
        messages: { where: { deletedAt: null, ...notExpired() }, orderBy: { seq: 'desc' }, take: 1, select: { body: true, type: true, senderId: true, createdAt: true, expiresAt: true, receipts: { select: { userId: true, deliveredAt: true, readAt: true } } } },
      },
    });
    const byId = new Map(convs.map((c) => [c.id, c]));
    // Unread per conversation in one query (was one COUNT per row).
    const unreadRows = await this.prisma.$queryRaw<{ conversation_id: string; n: number }[]>`
      SELECT m.conversation_id, count(*)::int AS n
      FROM messages m
      JOIN conversation_members cm ON cm.conversation_id = m.conversation_id AND cm.user_id = ${userId}::uuid
      WHERE m.conversation_id = ANY(${ids}::uuid[]) AND m.deleted_at IS NULL AND m.sender_id <> ${userId}::uuid
        AND (m.expires_at IS NULL OR m.expires_at > now()) AND m.type <> 'SYSTEM'
        AND (cm.last_read_at IS NULL OR m.created_at > cm.last_read_at)
      GROUP BY m.conversation_id`;
    const unreadOf = new Map(unreadRows.map((r) => [r.conversation_id, r.n]));
    // My last message's ticks in the list (sent · delivered · read); "read" only
    // when both people keep read receipts on (the same rule as in the thread).
    const peerIds = [...new Set(convs.flatMap((c) => (c.match ? [c.match.userAId === userId ? c.match.userB.id : c.match.userA.id] : [])))];
    const peerPrivacy = new Map((await this.prisma.userPrivacySettings.findMany({ where: { userId: { in: peerIds } } })).map((p) => [p.userId, privacyOf(p)]));
    const last = (c: (typeof convs)[number]) => {
      const m = c.messages[0];
      if (!m) return null;
      const { receipts, ...rest } = m;
      const mine = m.senderId === userId;
      let status: 'SENT' | 'DELIVERED' | 'READ' | null = null;
      if (mine) {
        const others = receipts.filter((r) => r.userId !== userId);
        const peerId = c.match ? (c.match.userAId === userId ? c.match.userB.id : c.match.userA.id) : null;
        const showRead = peerId ? readReceiptsVisible(viewer, peerPrivacy.get(peerId) ?? privacyOf(null)) : true;
        status = others.length && others.every((r) => r.readAt) && showRead ? 'READ' : others.length && others.every((r) => r.deliveredAt) ? 'DELIVERED' : 'SENT';
      }
      return { ...rest, body: this.cipher.open(c.id, m.senderId, m.body), mine, status };
    };
    const out = await Promise.all(
      rows.map(async (r) => {
        const base = { id: r.conversation_id, section: r.section, locked: r.locked, expiresAt: r.expires_at, expiringSoon: r.warn, folder: r.folder };
        const c = byId.get(r.conversation_id);
        if (r.locked || !c) return base;
        const unread = unreadOf.get(c.id) ?? 0;
        const rematch = c.rematch ? { status: c.rematch.status, byMe: c.rematch.requestedBy === userId } : null;
        const m = c.match!;
        const peer = m.userAId === userId ? m.userB : m.userA;
        const matched = r.section !== 'UNMATCHED';
        // v0.69 anonymous chats: until the anonymous side reveals themselves the other person is not shown
        const anonymous: 'ME' | 'PEER' | null = m.anonUserId && !m.revealedAt ? (m.anonUserId === userId ? 'ME' : 'PEER') : null;
        return {
          ...base,
          anonymous,
          kind: c.kind,
          disappearSeconds: c.disappearSeconds ?? 0,
          unread,
          lastMessage: last(c),
          lastMessageAt: c.lastMessageAt,
          lastSeq: Number(c.lastSeq),
          unmatchedAt: r.section === 'UNMATCHED' ? m.endedAt : null,
          unmatchedByMe: r.section === 'UNMATCHED' ? m.endedBy === userId : null,
          rematch,
          peer: peer.profile && anonymous !== 'PEER' ? toPublicProfile(peer, this.env.CDN_BASE_URL, { viewer, matched }) : null,
        };
      }),
    );
    if (!q) return out;
    const needle = foldForSearch(q.trim());
    return out.filter((row) => {
      const r = row as { locked?: boolean; peer?: { displayName?: string } | null; lastMessage?: { body?: string } | null };
      if (r.locked) return false;
      const hay = [r.peer?.displayName, r.lastMessage?.body].filter(Boolean).join(' ');
      return foldForSearch(hay).includes(needle);
    });
  }

  async setFolder(userId: string, conversationId: string, folder: 'INBOX' | 'ARCHIVE') {
    await this.assertCanChat(userId, conversationId);
    await this.prisma.conversationMember.update({
      where: { conversationId_userId: { conversationId, userId } },
      data: { folder, archivedAt: folder === 'ARCHIVE' ? new Date() : null, retentionAnchorAt: new Date(), expiryWarnedAt: null },
    });
  }

  async unmatch(userId: string, conversationId: string) {
    try {
      await this.prisma.$executeRaw`SELECT olfa_unmatch(${conversationId}::uuid, ${userId}::uuid)`;
    } catch (e) {
      throw fromPgError(e) ?? e;
    }
    const members = await this.prisma.conversationMember.findMany({ where: { conversationId }, select: { userId: true } });
    this.events.emit('conversation', { conversationId, userIds: members.map((m) => m.userId), section: 'UNMATCHED' });
  }

  /** One request per conversation, ever (primary key in rematch_requests). */
  async requestRematch(userId: string, conversationId: string) {
    let peerId: string;
    try {
      [{ peer: peerId }] = await this.prisma.$queryRaw<{ peer: string }[]>`SELECT olfa_request_rematch(${conversationId}::uuid, ${userId}::uuid) AS peer`;
    } catch (e) {
      const err = fromPgError(e);
      if (err?.code === ErrorCode.CONFLICT) throw new AppError(ErrorCode.REMATCH_USED, 'A re-match request was already used in this conversation');
      throw err ?? e;
    }
    await this.notifications.push(peerId, 'push.rematch_request', { conversationId });
    this.events.emit('conversation', { conversationId, userIds: [userId, peerId], section: 'UNMATCHED' });
  }

  async respondRematch(userId: string, conversationId: string, accept: boolean) {
    let status: string;
    try {
      [{ status }] = await this.prisma.$queryRaw<{ status: string }[]>`SELECT olfa_respond_rematch(${conversationId}::uuid, ${userId}::uuid, ${accept}) AS status`;
    } catch (e) {
      throw fromPgError(e) ?? e;
    }
    const members = await this.prisma.conversationMember.findMany({ where: { conversationId }, select: { userId: true } });
    this.events.emit('conversation', { conversationId, userIds: members.map((m) => m.userId), section: accept ? 'INBOX' : 'UNMATCHED' });
    // the invitation was accepted: the person who asked hears it (once)
    if (status === 'ACCEPTED') {
      for (const m of members.filter((x) => x.userId !== userId)) {
        await this.notifications.notify(m.userId, 'REMATCH_ACCEPTED', 'push.rematch_accepted', { conversationId }, undefined, { dedupe: { key: `rematch:${conversationId}`, seconds: 86_400 } }).catch(() => undefined);
      }
    }
    return { status };
  }

  async page(userId: string, conversationId: string, q: PageQuery) {
    const { peerId } = await this.assertCanChat(userId, conversationId).catch((e) => {
      if (e instanceof AppError && e.code === ErrorCode.BLOCKED) throw new AppError(ErrorCode.NOT_FOUND);
      throw e;
    });
    // Ordered by the server-assigned position: newest page first; afterSeq = catch-up (oldest first).
    const after = q.afterSeq !== undefined;
    const where: Prisma.MessageWhereInput = {
      conversationId,
      deletedAt: null,
      ...notExpired(),
      ...(after ? { seq: { gt: BigInt(q.afterSeq!) } } : q.beforeSeq ? { seq: { lt: BigInt(q.beforeSeq) } } : q.before ? { createdAt: { lt: new Date(q.before) } } : {}),
    };
    const limit = after ? Math.max(q.limit, 100) : q.limit;
    const items = await this.prisma.message.findMany({
      where,
      orderBy: { seq: after ? 'asc' : 'desc' },
      take: limit + 1,
      select: {
        id: true, seq: true, clientMessageId: true, senderId: true, body: true, type: true, createdAt: true, expiresAt: true, containsPhone: true, replyTo: { select: replySelect },
        receipts: { select: { userId: true, deliveredAt: true, readAt: true } },
        attachments: { orderBy: { position: 'asc' }, select: attachmentSelect },
      },
    });
    const hasMore = items.length > limit;
    // Read receipts are reciprocal: hide "read" on my messages unless both of us keep them on.
    const prefs = await this.prisma.userPrivacySettings.findMany({ where: { userId: { in: [userId, peerId] } } });
    const mine = privacyOf(prefs.find((p) => p.userId === userId));
    const theirs = privacyOf(prefs.find((p) => p.userId === peerId));
    const showRead = readReceiptsVisible(mine, theirs);
    const [conv, peer] = await Promise.all([
      this.prisma.conversation.findUniqueOrThrow({ where: { id: conversationId }, select: { lastSeq: true, disappearSeconds: true } }),
      this.prisma.conversationMember.findUnique({ where: { conversationId_userId: { conversationId, userId: peerId } }, select: { lastReadSeq: true, lastDeliveredSeq: true } }),
    ]);
    const page = items.slice(0, limit);
    const ordered = after ? page : page.reverse(); // always oldest → newest
    const out = await Promise.all(
      ordered.map(async (m) => ({
        ...m,
        body: this.cipher.open(conversationId, m.senderId, m.body),
        replyTo: quoteOf(m.replyTo, conversationId, this.cipher),
        seq: Number(m.seq),
        attachments: await this.signAttachments(m.attachments),
        receipts: showRead ? m.receipts : m.receipts.map((r) => ({ ...r, readAt: null })),
      })),
    );
    return {
      items: await this.attachCompat(out),
      hasMore,
      readReceipts: showRead,
      lastSeq: Number(conv.lastSeq),
      disappearSeconds: conv.disappearSeconds ?? 0,
      // positions of the other person: "delivered / read up to N" for my messages
      peerDeliveredSeq: Number(peer?.lastDeliveredSeq ?? 0),
      peerReadSeq: showRead ? Number(peer?.lastReadSeq ?? 0) : null,
    };
  }

  /** The app received messages up to [upToSeq] (socket or page): "delivered" for the sender. */
  async markDelivered(userId: string, conversationId: string, upToSeq: number) {
    await this.assertCanChat(userId, conversationId);
    const conv = await this.prisma.conversation.findUniqueOrThrow({ where: { id: conversationId }, select: { lastSeq: true, members: { select: { userId: true, lastDeliveredSeq: true } } } });
    const upTo = BigInt(Math.min(upToSeq, Number(conv.lastSeq)));
    const me = conv.members.find((m) => m.userId === userId);
    if (!me || me.lastDeliveredSeq >= upTo) return { upToSeq: Number(me?.lastDeliveredSeq ?? 0) };
    const now = new Date();
    await this.prisma.$transaction([
      this.prisma.conversationMember.update({ where: { conversationId_userId: { conversationId, userId } }, data: { lastDeliveredSeq: upTo } }),
      this.prisma.messageReceipt.updateMany({ where: { userId, deliveredAt: null, message: { conversationId, seq: { lte: upTo } } }, data: { deliveredAt: now } }),
    ]);
    this.events.emit('delivered', { conversationId, userIds: conv.members.map((m) => m.userId), userId, upToSeq: Number(upTo) });
    return { upToSeq: Number(upTo) };
  }

  /**
   * Idempotent send. Quota policy (admin-configurable):
   *  - start_only (default): starting a conversation spent the daily credit; each
   *    message counts against a per-conversation anti-spam limit.
   *  - every_message: every message also consumes the daily message quota.
   */
  async send(userId: string, conversationId: string, dto: SendMessageDto) {
    const { peerId, kind } = await this.assertCanChat(userId, conversationId, { forWrite: true });
    const existing = await this.prisma.message.findUnique({
      where: { conversationId_senderId_clientMessageId: { conversationId, senderId: userId, clientMessageId: dto.clientMessageId } },
    });
    if (existing) return this.messageOut(existing.id);

    // v0.66: a shared location / contact / bank details is its own message (no caption, no attachments)
    let shared: { type: 'LOCATION' | 'CONTACT' | 'BANK'; body: string } | null = null;
    if (dto.share) {
      if ((dto.body ?? '').trim() || (dto.attachmentIds ?? []).length) throw new AppError(ErrorCode.VALIDATION, 'A shared item is sent on its own', { field: 'share' });
      try {
        shared = normalizeShare(dto.share);
      } catch (e) {
        throw new AppError(ErrorCode.VALIDATION, 'Invalid shared item', { field: e instanceof ShareError ? e.field : 'share' });
      }
    }
    const body = shared ? shared.body : (dto.body ?? '').trim();
    if (!shared && charCount(body) > MAX_MESSAGE_CHARS) throw new AppError(ErrorCode.VALIDATION, 'Message too long', { field: 'body', max: MAX_MESSAGE_CHARS });
    const attachmentIds = dto.attachmentIds ?? [];
    if (!body && attachmentIds.length === 0) throw new AppError(ErrorCode.VALIDATION, 'Empty message');
    const atts = attachmentIds.length
      ? await this.prisma.messageAttachment.findMany({ where: { id: { in: attachmentIds }, uploaderId: userId, conversationId, messageId: null } })
      : [];
    if (atts.length !== attachmentIds.length) throw new AppError(ErrorCode.VALIDATION, 'Unknown or already used attachment');
    const kinds = new Set(atts.map((a) => a.kind));
    if (kinds.size > 1) throw new AppError(ErrorCode.VALIDATION, 'Photos, documents and voice notes go in separate messages');
    const type = shared ? shared.type : atts.length === 0 ? 'TEXT' : atts[0].kind === 'VOICE' ? 'VOICE' : atts[0].kind === 'FILE' ? 'FILE' : 'IMAGE';
    if (type === 'VOICE' && atts.length > 1) throw new AppError(ErrorCode.VALIDATION, 'One voice note per message');
    // The uploads must really be there (and within the signed size) before they are attached — checked together.
    await Promise.all(atts.map((a) => this.storage.head(a.storageKey).catch(() => { throw new AppError(ErrorCode.VALIDATION, 'Upload not finished'); })));
    if (dto.replyToId) {
      const quoted = await this.prisma.message.findFirst({ where: { id: dto.replyToId, conversationId, deletedAt: null }, select: { id: true } });
      if (!quoted) throw new AppError(ErrorCode.VALIDATION, 'The quoted message is not in this conversation', { field: 'replyToId' });
    }
    // shared items carry their own safety note in the app; the duplicate check looks at the item itself
    const containsPhone = shared ? false : containsPhoneNumber(body);
    await this.antiSpam(userId, conversationId, body, kind);
    const [policy, contLimit, conv] = await Promise.all([
      this.settings.get<string>('chat.messagesConsumeCredit', 'start_only'),
      this.settings.get('chat.continuationDailyLimit', 200),
      // A chat the server opened on a mutual like: the first message is the "start",
      // and spends the start credit exactly as pressing "start a chat" used to.
      this.prisma.conversation.findUnique({ where: { id: conversationId }, select: { autoOpened: true, lastSeq: true, disappearSeconds: true } }),
    ]);
    const firstOfAutoChat = kind === 'MATCH' && policy !== 'every_message' && !!conv?.autoOpened && conv.lastSeq === 0n;

    let msg;
    try {
      msg = await this.prisma.$transaction(async (tx) => {
        // counter key "msg:<conversationId>" fits varchar(40) exactly
        await this.quotas.consume(userId, `msg:${conversationId}`, contLimit, { type: 'message', id: conversationId }, tx);
        if (firstOfAutoChat) {
          const ent = await this.entitlements.forUser(userId);
          await this.quotas.consume(userId, 'messages', ent.dailyMessages, { type: 'conversation_start', id: conversationId }, tx);
        }
        if (policy === 'every_message' && kind === 'MATCH') {
          const ent = await this.entitlements.forUser(userId);
          await this.quotas.consume(userId, 'messages', ent.dailyMessages, { type: 'message', id: conversationId }, tx);
        }
        if (type === 'VOICE') await this.consumeVoice(tx, userId, conversationId);
        // sealed at rest with this conversation's key (checks above ran on the plain text)
        const m = await tx.message.create({ data: { conversationId, senderId: userId, clientMessageId: dto.clientMessageId, body: this.cipher.seal(conversationId, userId, body), type, containsPhone, replyToId: dto.replyToId ?? null } });
        for (const [i, a] of atts.entries()) {
          await tx.messageAttachment.update({ where: { id: a.id }, data: { messageId: m.id, position: i } });
        }
        await tx.messageReceipt.create({ data: { messageId: m.id, userId: peerId } });
        // position + conversation.lastMessageAt/lastSeq are set by the database (olfa_message_sequence)
        return m;
      });
    } catch (e) {
      const err = fromPgError(e);
      if (err?.code === ErrorCode.CONFLICT) {
        // concurrent retry with the same clientMessageId
        const again = await this.prisma.message.findUniqueOrThrow({ where: { conversationId_senderId_clientMessageId: { conversationId, senderId: userId, clientMessageId: dto.clientMessageId } }, select: { id: true } });
        return this.messageOut(again.id);
      }
      throw err ?? e;
    }

    // Photos: metadata (incl. GPS) stripped at the original size, plus a light preview; documents: the type is verified.
    await Promise.all(
      atts.filter((a) => a.kind !== 'VOICE').map((a) => this.mediaQueue.add(a.kind === 'FILE' ? 'chat-file' : 'chat-image', { attachmentId: a.id }, { attempts: 3, backoff: { type: 'exponential', delay: 2000 } })),
    );
    const full = await this.prisma.message.findUniqueOrThrow({
      where: { id: msg.id },
      select: { id: true, seq: true, clientMessageId: true, senderId: true, body: true, type: true, createdAt: true, expiresAt: true, containsPhone: true, replyTo: { select: replySelect }, attachments: { orderBy: { position: 'asc' }, select: attachmentSelect } },
    });
    const out = { ...full, body, replyTo: quoteOf(full.replyTo, conversationId, this.cipher), seq: Number(full.seq), attachments: await this.signAttachments(full.attachments) };
    // live first: both people's open apps get it now; the push goes out without holding the reply
    this.events.emit('message', { conversationId, userIds: [userId, peerId], message: out });
    void this.alert(userId, peerId, conversationId, type, body, !!conv?.disappearSeconds).catch((e: unknown) => this.log.warn(`push failed: ${String(e)}`));
    return out;
  }

  /**
   * The push for a new message (the app may be closed). A burst in one chat makes one alert —
   * the open chat shows every message live. With previews on, the sender's name and the first
   * words are shown; never for disappearing messages.
   */
  private async alert(senderId: string, peerId: string, conversationId: string, type: string, body: string, disappearing: boolean) {
    const gap = await this.settings.get('notifications.messageGapSeconds', 60);
    const share = type === 'LOCATION' || type === 'CONTACT' || type === 'BANK';
    const key = share ? 'push.new_share' : type === 'VOICE' ? 'push.new_voice' : type === 'IMAGE' ? 'push.new_photo' : type === 'FILE' ? 'push.new_file' : 'push.new_message';
    // a shared item never travels in a push preview (location, phone number or bank details)
    if (share) body = '';
    // an anonymous sender (v0.69) is never named in a push until they reveal themselves
    const anon = await this.prisma.match.findFirst({ where: { anonUserId: senderId, revealedAt: null, conversation: { id: conversationId } }, select: { id: true } });
    const sender = disappearing || anon ? null : await this.prisma.userProfile.findUnique({ where: { userId: senderId }, select: { displayName: true } });
    await this.notifications.push(peerId, key, { conversationId }, {
      ...(gap > 0 ? { dedupe: { key: `msg:${conversationId}`, seconds: gap } } : {}),
      ...(sender ? { preview: { name: sender.displayName, text: body } } : {}),
    });
  }

  /**
   * Disappearing messages for this chat (either member may set it; both see a notice).
   * New messages get their deadline from the database; already-sent ones keep theirs.
   */
  async setDisappearing(userId: string, conversationId: string, seconds: number) {
    const { peerId } = await this.assertCanChat(userId, conversationId, { forWrite: true });
    const value = seconds > 0 ? seconds : null;
    const current = await this.prisma.conversation.findUniqueOrThrow({ where: { id: conversationId }, select: { disappearSeconds: true } });
    if ((current.disappearSeconds ?? null) === value) return { disappearSeconds: value ?? 0 };
    const notice = await this.prisma.$transaction(async (tx) => {
      await tx.conversation.update({ where: { id: conversationId }, data: { disappearSeconds: value, disappearSetBy: userId, disappearSetAt: new Date() } });
      // the notice itself never disappears: both people always know the timer changed
      const m = await tx.message.create({ data: { conversationId, senderId: userId, clientMessageId: randomUUID(), type: 'SYSTEM', body: this.cipher.seal(conversationId, userId, `disappear:${value ?? 0}`) } });
      await tx.messageReceipt.create({ data: { messageId: m.id, userId: peerId } });
      return m;
    });
    const out = await this.messageOut(notice.id);
    this.events.emit('message', { conversationId, userIds: [userId, peerId], message: out });
    this.sync.touch([userId, peerId], ['conversations']);
    return { disappearSeconds: value ?? 0 };
  }

  /**
   * Per-account limits on top of the per-chat ones:
   *  - at most chat.accountDailyLimit messages a day across all chats;
   *  - the same text (folded) to chat.duplicateFanout different chats within
   *    10 minutes is refused as spam and recorded as a violation signal.
   */
  private async antiSpam(userId: string, conversationId: string, body: string, kind: string) {
    const daily = await this.settings.get('chat.accountDailyLimit', 1000);
    await this.limiter.hit(`msg:day:${userId}`, daily, 86_400);
    const folded = foldForSearch(body).replace(/\s+/g, ' ').trim();
    if (kind !== 'MATCH' || folded.length < 12) return; // short greetings are naturally the same
    const fanout = await this.settings.get('chat.duplicateFanout', 5);
    const n = await this.limiter.distinct(`dup:${userId}:${createHash('sha256').update(folded).digest('hex').slice(0, 32)}`, conversationId, 600);
    if (n > fanout) {
      if (n === fanout + 1) {
        await this.prisma.userViolation.create({ data: { userId, kind: 'SPAM', severity: 0, source: 'AUTO', details: { chats: n, windowMin: 10 } } }).catch(() => undefined);
      }
      throw new AppError(ErrorCode.SPAM_SUSPECTED);
    }
  }

  /** A message as the app receives it (same shape for a first send and an idempotent retry). */
  async messageOut(id: string) {
    const m = await this.prisma.message.findUniqueOrThrow({
      where: { id },
      select: { id: true, conversationId: true, seq: true, clientMessageId: true, senderId: true, body: true, type: true, createdAt: true, expiresAt: true, containsPhone: true, replyTo: { select: replySelect }, attachments: { orderBy: { position: 'asc' }, select: attachmentSelect } },
    });
    const { conversationId, ...rest } = m;
    const [withCard] = await this.attachCompat([{ ...rest, body: this.cipher.open(conversationId, m.senderId, m.body), replyTo: quoteOf(m.replyTo, conversationId, this.cipher), seq: Number(m.seq), attachments: await this.signAttachments(m.attachments) }]);
    return withCard;
  }

  /** COMPAT messages carry their result card (score + per-domain scores; never anyone's answers). */
  private async attachCompat<T extends { id: string; type: string }>(items: T[]): Promise<(T & { compat?: unknown })[]> {
    const ids = items.filter((m) => m.type === 'COMPAT').map((m) => m.id);
    if (!ids.length) return items;
    const results = await this.prisma.compatResult.findMany({ where: { messageId: { in: ids } }, select: { messageId: true, round: true, score: true, breakdown: true, computedAt: true } });
    // the card: numbers only — the topics with both answers are in the report (GET …/compat/report?round=n)
    const card = (r: (typeof results)[number]) => {
      const b = r.breakdown as { core?: number | null; secondary?: number | null; domains?: unknown; agreed?: number; talkAbout?: string[] };
      return { round: r.round, score: r.score, core: b.core ?? null, secondary: b.secondary ?? null, domains: b.domains ?? [], agreed: b.agreed ?? 0, talkAbout: b.talkAbout ?? [], computedAt: r.computedAt };
    };
    const byMsg = new Map(results.map((r) => [r.messageId, card(r)]));
    return items.map((m) => (m.type === 'COMPAT' ? { ...m, compat: byMsg.get(m.id) ?? null } : m));
  }

  /** Voice notes per conversation: Free 15 · Premium unlimited. */
  private async consumeVoice(tx: Prisma.TransactionClient, userId: string, conversationId: string) {
    const ent = await this.entitlements.forUser(userId);
    if (ent.voiceNotesPerConversation < 0) return;
    await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtextextended(${'voice:' + conversationId + ':' + userId}, 0))`;
    const used = await tx.message.count({ where: { conversationId, senderId: userId, type: 'VOICE' } });
    if (used >= ent.voiceNotesPerConversation) {
      throw new AppError(ErrorCode.QUOTA_EXCEEDED, 'Voice note limit for this conversation', { quota: 'voice', limit: ent.voiceNotesPerConversation });
    }
  }

  /** Voice notes left in this conversation (null = unlimited). */
  async voiceLeft(userId: string, conversationId: string) {
    await this.assertCanChat(userId, conversationId);
    const ent = await this.entitlements.forUser(userId);
    if (ent.voiceNotesPerConversation < 0) return { limit: -1, used: null, remaining: null };
    const used = await this.prisma.message.count({ where: { conversationId, senderId: userId, type: 'VOICE' } });
    return { limit: ent.voiceNotesPerConversation, used, remaining: Math.max(0, ent.voiceNotesPerConversation - used) };
  }

  /** Upload slot in the private bucket (presigned POST; size and type are part of the signature). */
  async createAttachment(userId: string, conversationId: string, dto: AttachmentDto) {
    await this.assertCanChat(userId, conversationId, { forWrite: true });
    const isVoice = dto.kind === 'VOICE';
    const kindOk = dto.kind === 'VOICE' ? AUDIO_MIMES.includes(dto.mime) : dto.kind === 'IMAGE' ? IMAGE_MIMES.includes(dto.mime) : FILE_MIMES.includes(dto.mime);
    if (!kindOk) throw new AppError(ErrorCode.VALIDATION, 'mime does not match kind');
    if (isVoice && !dto.durationMs) throw new AppError(ErrorCode.VALIDATION, 'durationMs is required for voice notes');
    const maxMb = await this.settings.get('chat.maxAttachmentMb', 25);
    const maxBytes = isVoice ? 8_388_608 : Math.min(26_214_400, Math.max(1, maxMb) * 1_048_576);
    if (dto.bytes > maxBytes) throw new AppError(ErrorCode.VALIDATION, 'File too large', { field: 'bytes', max: maxBytes });
    let fileName: string | null = null;
    if (dto.kind === 'FILE') {
      fileName = safeFileName(dto.fileName ?? '', dto.mime);
      if (!isAllowedFile(fileName, dto.mime)) throw new AppError(ErrorCode.VALIDATION, 'This kind of file cannot be sent', { field: 'fileName' });
    }
    if (isVoice) {
      const left = await this.voiceLeft(userId, conversationId);
      if (left.remaining === 0) throw new AppError(ErrorCode.QUOTA_EXCEEDED, 'Voice note limit for this conversation', { quota: 'voice', limit: left.limit });
    }
    const pending = await this.prisma.messageAttachment.count({ where: { uploaderId: userId, messageId: null, createdAt: { gt: new Date(Date.now() - 3_600_000) } } });
    if (pending >= 30) throw new AppError(ErrorCode.RATE_LIMITED, 'Too many pending uploads');
    const key = `chat/${conversationId}/${randomUUID()}`;
    const a = await this.prisma.messageAttachment.create({
      data: {
        uploaderId: userId,
        conversationId,
        kind: dto.kind,
        storageKey: key,
        mime: dto.mime,
        bytes: dto.bytes,
        width: dto.kind === 'IMAGE' ? (dto.width ?? null) : null,
        height: dto.kind === 'IMAGE' ? (dto.height ?? null) : null,
        fileName,
        durationMs: isVoice ? dto.durationMs : null,
        waveform: isVoice ? (dto.waveform ?? []).slice(0, 64) : [],
      },
    });
    return { id: a.id, upload: await this.storage.presignUpload(key, dto.mime, Math.min(dto.bytes + 1024, maxBytes)) };
  }

  /**
   * Short-lived links: photos get the original (`url`) and the light preview (`previewUrl`, falls back to
   * the original until the worker made it); documents always download (never open in the page) under their name.
   */
  private async signAttachments<T extends { storageKey: string; previewKey?: string | null; kind: string; fileName?: string | null }>(list: T[]) {
    return Promise.all(
      list.map(async ({ storageKey, previewKey, ...rest }) => {
        const url = rest.kind === 'FILE' ? await this.storage.signedDownloadUrl(storageKey, rest.fileName ?? 'document', 3600) : await this.storage.signedPrivateUrl(storageKey, 3600);
        const previewUrl = rest.kind === 'IMAGE' ? (previewKey ? await this.storage.signedPrivateUrl(previewKey, 3600) : url) : null;
        return { ...rest, url, previewUrl };
      }),
    );
  }

  /**
   * One field, two kinds of results: conversations whose name matches and
   * messages whose text matches (trigram indexes). Only the user's own,
   * unlocked conversations are searched.
   */
  async search(userId: string, q: string) {
    const like = foldedLikePattern(q); // Arabic spelling variants match (أ/ا, ة/ه, ى/ي…)
    const rows = await this.listRows(userId);
    const allowed = rows.filter((r) => !r.locked).map((r) => r.conversation_id);
    if (allowed.length === 0) return { conversations: [], messages: [] };
    const [byName, recent] = await Promise.all([
      this.prisma.$queryRaw<{ conversation_id: string }[]>`
        SELECT DISTINCT cm.conversation_id
        FROM conversation_members cm
        JOIN conversations c ON c.id = cm.conversation_id
        LEFT JOIN user_profiles p ON p.user_id = cm.user_id
        WHERE cm.conversation_id = ANY(${allowed}::uuid[]) AND cm.user_id <> ${userId}::uuid
          AND olfa_fold(p.display_name) LIKE ${like}
        LIMIT 20`,
      // Message bodies are sealed at rest, so the database cannot search them:
      // the newest 3,000 text/photo messages of the user's own open chats are
      // opened here and matched with the same Arabic-aware folding.
      this.prisma.message.findMany({
        where: { conversationId: { in: allowed }, deletedAt: null, type: { in: ['TEXT', 'IMAGE', 'FILE'] }, NOT: { body: '' }, ...notExpired() },
        orderBy: { createdAt: 'desc' },
        take: 3000,
        select: { id: true, conversationId: true, body: true, createdAt: true, senderId: true },
      }),
    ]);
    const needle = foldForSearch(q.trim());
    const byText: { id: string; conversationId: string; body: string; createdAt: Date; fromMe: boolean }[] = [];
    for (const m of recent) {
      if (byText.length >= 30) break;
      const text = this.cipher.open(m.conversationId, m.senderId, m.body);
      if (needle && foldForSearch(text).includes(needle)) byText.push({ id: m.id, conversationId: m.conversationId, body: text, createdAt: m.createdAt, fromMe: m.senderId === userId });
    }
    return { conversations: byName.map((r) => r.conversation_id), messages: byText };
  }

  async markRead(userId: string, conversationId: string) {
    await this.assertCanChat(userId, conversationId);
    const now = new Date();
    const { lastSeq } = await this.prisma.conversation.findUniqueOrThrow({ where: { id: conversationId }, select: { lastSeq: true } });
    await this.prisma.$transaction([
      // reading = also delivered (the DB keeps both positions moving forward only)
      this.prisma.conversationMember.update({ where: { conversationId_userId: { conversationId, userId } }, data: { lastReadAt: now, lastReadSeq: lastSeq, lastDeliveredSeq: lastSeq } }),
      this.prisma.messageReceipt.updateMany({ where: { userId, readAt: null, message: { conversationId } }, data: { readAt: now, deliveredAt: now } }),
    ]);
    const c = await this.prisma.conversation.findUniqueOrThrow({ where: { id: conversationId }, select: { members: { select: { userId: true } } } });
    const ids = c.members.map((m) => m.userId);
    const prefs = await this.prisma.userPrivacySettings.findMany({ where: { userId: { in: ids } } });
    const reader = privacyOf(prefs.find((p) => p.userId === userId));
    const others = ids.filter((id) => id !== userId);
    // The other person learns "read" only when both keep read receipts on; the reader's own devices always sync.
    const notify = others.filter((id) => readReceiptsVisible(privacyOf(prefs.find((p) => p.userId === id)), reader));
    this.events.emit('read', { conversationId, userIds: [userId, ...notify], readerId: userId, at: now, upToSeq: Number(lastSeq) });
    // the sender always learns "delivered" (not a privacy setting)
    this.events.emit('delivered', { conversationId, userIds: ids, userId, upToSeq: Number(lastSeq) });
  }
}

/** Socket payloads are not run through the HTTP pipes: ids are checked here. */
const isUuid = (v: unknown): v is string => typeof v === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);

/**
 * Socket.IO gateway (namespace /chat). Auth: { auth: { token } } on connect.
 * Rooms: user:<id>. Horizontal scaling via the Redis adapter (main.ts).
 */
@WebSocketGateway({ namespace: '/chat', cors: { origin: true } })
export class ChatGateway implements OnGatewayConnection {
  @WebSocketServer() server: Server;
  private readonly log = new Logger('ChatGateway');

  constructor(
    private readonly jwt: JwtService,
    private readonly prisma: PrismaService,
    private readonly messaging: MessagingService,
    private readonly limiter: RateLimiter,
    events: ChatEvents,
    @Inject(ENV) private readonly env: Env,
    sync: SyncEvents,
    @Optional() private readonly net?: NetworkService,
  ) {
    // live updates: likes, matches, notifications, plan, profile, map — the app refetches only that part
    sync.on('sync', (e: { userIds: string[]; topics: string[] }) => e.userIds.forEach((u) => this.server?.to(`user:${u}`).emit('sync', { topics: e.topics })));
    events.on('message', (e: { userIds: string[]; message: unknown; conversationId: string }) =>
      e.userIds.forEach((u) => this.server?.to(`user:${u}`).emit('message:new', { conversationId: e.conversationId, message: e.message })),
    );
    events.on('read', (e: { userIds: string[]; conversationId: string; readerId: string; at: Date; upToSeq: number }) =>
      e.userIds.forEach((u) => this.server?.to(`user:${u}`).emit('message:read', { conversationId: e.conversationId, readerId: e.readerId, at: e.at, upToSeq: e.upToSeq })),
    );
    events.on('delivered', (e: { userIds: string[]; conversationId: string; userId: string; upToSeq: number }) =>
      e.userIds.forEach((u) => this.server?.to(`user:${u}`).emit('message:delivered', { conversationId: e.conversationId, userId: e.userId, upToSeq: e.upToSeq })),
    );
    // support replies appear live in the open Help thread
    events.on('support', (e: { userId: string; ticketId: string; message: unknown }) =>
      this.server?.to(`user:${e.userId}`).emit('support:message', { ticketId: e.ticketId, message: e.message }),
    );
    // compatibility progress changed (started / someone finished): the chat refreshes only that strip
    events.on('compat', (e: { userIds: string[]; conversationId: string }) =>
      e.userIds.forEach((u) => this.server?.to(`user:${u}`).emit('compat:updated', { conversationId: e.conversationId })),
    );
    // unmatch / re-match / archive moves: clients re-fetch the affected section
    events.on('conversation', (e: { userIds: string[]; conversationId: string; section: string }) =>
      e.userIds.forEach((u) => this.server?.to(`user:${u}`).emit('conversation:moved', { conversationId: e.conversationId, section: e.section })),
    );
  }

  async handleConnection(socket: Socket) {
    try {
      const token = (socket.handshake.auth?.token as string) ?? '';
      const p = await this.jwt.verifyAsync<{ sub: string; sid: string; typ: string }>(token, { secret: this.env.JWT_ACCESS_SECRET, algorithms: ['HS256'] });
      const s = await this.prisma.userSession.findUnique({ where: { id: p.sid }, select: { revokedAt: true, user: { select: { status: true, accountType: true } } } });
      if (p.typ !== 'access' || !s || s.revokedAt || !['ACTIVE', 'RESTRICTED'].includes(s.user.status)) throw new Error('unauthorized');
      // the same network rules as the REST API (a token obtained earlier does not get around a VPN block)
      if (this.net) {
        const h = socket.handshake.headers;
        const ip = clientIp(typeof h['x-forwarded-for'] === 'string' ? h['x-forwarded-for'] : undefined, socket.handshake.address, this.env.NET_TRUSTED_HOPS);
        const a = await this.net.assess({ ip, headers: h, route: 'WS /chat', userId: p.sub });
        if (a.action === 'BLOCK' || a.action === 'PAUSE') {
          socket.emit('error', { code: ErrorCode.NETWORK_BLOCKED, reason: a.reason });
          socket.disconnect(true);
          return;
        }
      }
      socket.data.user = { id: p.sub, sessionId: p.sid, status: s.user.status, accountType: s.user.accountType } satisfies AuthUser;
      socket.data.checkedAt = Date.now();
      await socket.join(`user:${p.sub}`);
    } catch {
      socket.emit('error', { code: ErrorCode.UNAUTHORIZED });
      socket.disconnect(true);
    }
  }

  private user(socket: Socket): AuthUser {
    const u = socket.data.user as AuthUser | undefined;
    if (!u) throw new AppError(ErrorCode.UNAUTHORIZED);
    return u;
  }

  /**
   * The session behind an open socket is re-checked at most every 30 s: after a
   * sign-out, a revoked device or a ban the socket is closed and nothing more is
   * sent or received on it (the connection itself is not trusted forever).
   */
  private async live(socket: Socket): Promise<AuthUser> {
    const u = this.user(socket);
    const at = (socket.data.checkedAt as number | undefined) ?? 0;
    if (Date.now() - at < 30_000) return u;
    const s = await this.prisma.userSession.findUnique({ where: { id: u.sessionId }, select: { revokedAt: true, user: { select: { status: true, deletedAt: true } } } });
    if (!s || s.revokedAt || s.user.deletedAt || !['ACTIVE', 'RESTRICTED'].includes(s.user.status)) {
      socket.emit('error', { code: ErrorCode.UNAUTHORIZED });
      socket.disconnect(true);
      throw new AppError(ErrorCode.UNAUTHORIZED);
    }
    socket.data.checkedAt = Date.now();
    return u;
  }

  @SubscribeMessage('message:send')
  async send(@ConnectedSocket() socket: Socket, @MessageBody() payload: { conversationId: string } & SendMessageDto) {
    let u: AuthUser;
    try {
      u = await this.live(socket);
    } catch {
      return { ok: false, error: { code: ErrorCode.UNAUTHORIZED } };
    }
    try {
      if (!isUuid(payload?.conversationId)) throw new AppError(ErrorCode.VALIDATION, 'conversationId');
      await this.limiter.hit(`ws:send:${u.id}`, 60, 60);
      const dto = Object.assign(new SendMessageDto(), { clientMessageId: payload?.clientMessageId, body: payload?.body, attachmentIds: payload?.attachmentIds, replyToId: payload?.replyToId, share: payload?.share });
      await validateOrReject(dto);
      const msg = await this.messaging.send(u.id, payload.conversationId, dto);
      return { ok: true, message: msg };
    } catch (e) {
      const code = e instanceof AppError ? e.code : Array.isArray(e) ? ErrorCode.VALIDATION : ErrorCode.INTERNAL;
      if (code === ErrorCode.INTERNAL) this.log.error(e);
      return { ok: false, error: { code } };
    }
  }

  @SubscribeMessage('typing')
  async typing(@ConnectedSocket() socket: Socket, @MessageBody() payload: { conversationId: string; on: boolean }) {
    try {
      const u = await this.live(socket);
      if (!isUuid(payload?.conversationId)) return;
      await this.limiter.hit(`ws:typing:${u.id}`, 120, 60);
      // Only where a message could actually be sent (not unmatched / closed chats).
      const { peerId } = await this.messaging.assertCanChat(u.id, payload.conversationId, { forWrite: true });
      this.server.to(`user:${peerId}`).emit('typing', { conversationId: payload.conversationId, userId: u.id, on: !!payload.on });
    } catch {
      /* ignore: typing is best-effort */
    }
  }

  /** The app acknowledges messages it received over the socket. */
  @SubscribeMessage('delivered')
  async delivered(@ConnectedSocket() socket: Socket, @MessageBody() payload: { conversationId: string; upToSeq: number }) {
    if (!isUuid(payload?.conversationId) || !Number.isInteger(payload?.upToSeq) || payload.upToSeq < 1) return;
    const u = await this.live(socket).catch(() => null);
    if (u) await this.messaging.markDelivered(u.id, payload.conversationId, payload.upToSeq).catch(() => undefined);
  }

  @SubscribeMessage('read')
  async read(@ConnectedSocket() socket: Socket, @MessageBody() payload: { conversationId: string }) {
    if (!isUuid(payload?.conversationId)) return;
    const u = await this.live(socket).catch(() => null);
    if (u) await this.messaging.markRead(u.id, payload.conversationId).catch(() => undefined);
  }
}

@ApiTags('messaging')
@ApiBearerAuth()
@Controller('v1/conversations')
export class MessagingController {
  constructor(private readonly messaging: MessagingService) {}

  /** Sections: INBOX · ARCHIVE · UNMATCHED (omit for all). */
  @Get()
  list(@CurrentUser() u: AuthUser, @Query() q: ListQuery) {
    return this.messaging.list(u.id, q.section, q.q);
  }

  @Post(':id/archive') @HttpCode(204)
  async archive(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.messaging.setFolder(u.id, id, 'ARCHIVE');
  }

  @Post(':id/restore') @HttpCode(204)
  async restore(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.messaging.setFolder(u.id, id, 'INBOX');
  }

  /** Moves the chat to Unmatched for both people immediately. */
  @RateLimit(20, 3600) @Post(':id/unmatch') @HttpCode(204)
  async unmatch(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.messaging.unmatch(u.id, id);
  }

  @RateLimit(20, 3600) @Post(':id/rematch') @HttpCode(204)
  async rematch(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.messaging.requestRematch(u.id, id);
  }

  @Post(':id/rematch/respond')
  respond(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: RematchResponseDto) {
    return this.messaging.respondRematch(u.id, id, dto.accept);
  }

  @Get(':id/messages')
  page(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Query() q: PageQuery) {
    return this.messaging.page(u.id, id, q);
  }

  /** Instant search across names and message text (debounced by the app). */
  @RateLimit(120, 60) @Get('search')
  search(@CurrentUser() u: AuthUser, @Query() q: SearchQuery) {
    return this.messaging.search(u.id, q.q);
  }

  @RateLimit(60, 60) @Post(':id/attachments')
  attach(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: AttachmentDto) {
    return this.messaging.createAttachment(u.id, id, dto);
  }

  /** Disappearing messages: 0 (off) · 60 · 120 · 300 · 3600 · 86400 · 604800 seconds. */
  @RateLimit(30, 3600) @Post(':id/disappearing') @HttpCode(200)
  disappearing(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: DisappearingDto) {
    return this.messaging.setDisappearing(u.id, id, dto.seconds);
  }

  @Get(':id/voice-quota')
  voice(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    return this.messaging.voiceLeft(u.id, id);
  }

  @RateLimit(120, 60) @Post(':id/messages')
  send(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: SendMessageDto) {
    return this.messaging.send(u.id, id, dto);
  }

  @Post(':id/delivered') @HttpCode(200)
  delivered(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: DeliveredDto) {
    return this.messaging.markDelivered(u.id, id, dto.upToSeq);
  }

  @Post(':id/read') @HttpCode(204)
  async read(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.messaging.markRead(u.id, id);
  }
}

@Module({
  imports: [JwtModule.register({}), MediaModule, BullModule.registerQueue({ name: MEDIA_QUEUE })],
  controllers: [MessagingController],
  providers: [MessagingService, ChatGateway, ChatEvents],
  exports: [ChatEvents, MessagingService],
})
export class MessagingModule {}
