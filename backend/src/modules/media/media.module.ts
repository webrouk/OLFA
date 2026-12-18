import { InjectQueue, BullModule } from '@nestjs/bullmq';
import { Body, Controller, Delete, Get, HttpCode, Inject, Injectable, Logger, Module, Param, ParseUUIDPipe, Post, Put } from '@nestjs/common';
import { ApiBearerAuth, ApiProperty, ApiTags } from '@nestjs/swagger';
import { Queue } from 'bullmq';
import { ArrayMaxSize, ArrayUnique, Equals, IsArray, IsIn, IsInt, IsUUID, Max, Min } from 'class-validator';
import { randomUUID } from 'node:crypto';
import { ENV, Env } from '../../config/env';
import { AppError, ErrorCode } from '../../common/errors';
import { AllowPending, AuthAdmin, AuthUser, CurrentAdmin, CurrentUser, MembersOnly, RateLimit, RequirePermissions } from '../../common/http';
import { AuditService, PrismaService, SettingsService } from '../../common/infra';
import { STORY_DEFAULT_HOURS, STORY_DEFAULT_MAX_LIVE, storyCountsAgainstLimit, storyVisible, storyWindow } from '../../domain/stories';
import { MAX_VIDEO_BYTES, VIDEO_MIME } from '../../domain/video';
import { ALLOWED_MIME, MAX_UPLOAD_BYTES } from './image-pipeline';

/** Photos and short videos share the six slots. */
const MEDIA_MIME = [...ALLOWED_MIME, ...VIDEO_MIME] as string[];
const isVideo = (mime: string) => (VIDEO_MIME as readonly string[]).includes(mime);
const maxBytes = (mime: string) => (isVideo(mime) ? MAX_VIDEO_BYTES : MAX_UPLOAD_BYTES);
import { StorageService } from './storage.service';

export const MEDIA_QUEUE = 'media';
const MAX_PHOTOS = 6;

class UploadUrlDto {
  @ApiProperty({ minimum: 0, maximum: 5 }) @IsInt() @Min(0) @Max(5) position: number;
  @ApiProperty({ enum: MEDIA_MIME }) @IsIn(MEDIA_MIME) mimeType: string;
  @ApiProperty({ maximum: MAX_VIDEO_BYTES, description: `images ≤ ${MAX_UPLOAD_BYTES} bytes, videos ≤ ${MAX_VIDEO_BYTES}` }) @IsInt() @Min(1) @Max(MAX_VIDEO_BYTES) bytes: number;
  @ApiProperty({ description: 'User confirms the photo/video is of them and theirs to share' }) @Equals(true) rightsConfirmed: true;
}

class ReorderDto {
  @ApiProperty({ type: [String] }) @IsArray() @ArrayUnique() @ArrayMaxSize(MAX_PHOTOS) @IsUUID('4', { each: true }) photoIds: string[];
}

@Injectable()
export class MediaService {
  private readonly log = new Logger('Media');
  constructor(
    private readonly prisma: PrismaService,
    private readonly storage: StorageService,
    private readonly audit: AuditService,
    @InjectQueue(MEDIA_QUEUE) private readonly queue: Queue,
    @Inject(ENV) private readonly env: Env,
  ) {}

  /** Step 1: reserve a slot and return a presigned POST bound to type + size. */
  async createUpload(userId: string, dto: UploadUrlDto) {
    const live = await this.prisma.userPhoto.findMany({ where: { userId, deletedAt: null }, select: { id: true, position: true, status: true } });
    const inSlot = live.find((p) => p.position === dto.position);
    if (!inSlot && live.length >= MAX_PHOTOS) throw new AppError(ErrorCode.VALIDATION, `Maximum ${MAX_PHOTOS} photos`);
    if (dto.bytes > maxBytes(dto.mimeType)) throw new AppError(ErrorCode.VALIDATION, 'File too large', { field: 'bytes' });
    if (inSlot) await this.remove(userId, inSlot.id); // replacing a slot

    const id = randomUUID();
    const key = `originals/${userId}/${id}`;
    await this.prisma.userPhoto.create({
      data: { id, userId, storageKey: key, mimeType: dto.mimeType, bytes: dto.bytes, position: dto.position, rightsConfirmed: true, status: 'UPLOADING', kind: isVideo(dto.mimeType) ? 'video' : 'image' },
    });
    const post = await this.storage.presignUpload(key, dto.mimeType, Math.min(dto.bytes + 1024, maxBytes(dto.mimeType)));
    return { photoId: id, upload: { url: post.url, fields: post.fields, expiresInSeconds: 300 } };
  }

  /** Step 2: the client confirms the upload; processing runs in the worker. */
  async complete(userId: string, photoId: string) {
    const photo = await this.prisma.userPhoto.findFirst({ where: { id: photoId, userId, deletedAt: null } });
    if (!photo) throw new AppError(ErrorCode.NOT_FOUND);
    if (photo.status !== 'UPLOADING') return { photoId, status: photo.status };
    let size: number | undefined;
    try {
      size = (await this.storage.head(photo.storageKey)).ContentLength;
    } catch {
      throw new AppError(ErrorCode.UPLOAD_INVALID, 'Upload not found');
    }
    if (!size || size > (photo.kind === 'video' ? MAX_VIDEO_BYTES : MAX_UPLOAD_BYTES)) throw new AppError(ErrorCode.UPLOAD_INVALID, 'Invalid size');
    await this.prisma.userPhoto.update({ where: { id: photoId }, data: { status: 'PROCESSING', bytes: size } });
    // videos are re-encoded (longer job, fewer retries); photos as before
    await this.queue.add(photo.kind === 'video' ? 'video' : 'process', { photoId }, { jobId: `${photo.kind}:${photoId}`, attempts: photo.kind === 'video' ? 2 : 3, backoff: { type: 'exponential', delay: 5000 }, removeOnComplete: 1000 });
    return { photoId, status: 'PROCESSING' };
  }

  async remove(userId: string, photoId: string) {
    const photo = await this.prisma.userPhoto.findFirst({ where: { id: photoId, userId, deletedAt: null } });
    if (!photo) throw new AppError(ErrorCode.NOT_FOUND);
    await this.prisma.userPhoto.update({ where: { id: photoId }, data: { deletedAt: new Date() } });
    const v = (photo.variants ?? {}) as Record<string, string>;
    const published = Object.values(v).filter((k) => k.startsWith('p/'));
    await this.storage.unpublish(published).catch((e) => this.log.error(`unpublish failed ${photoId}: ${e}`));
    await this.audit.record({ actorType: 'USER', actorId: userId, action: 'photo.delete', entityType: 'photo', entityId: photoId });
  }

  async reorder(userId: string, ids: string[]) {
    const photos = await this.prisma.userPhoto.findMany({ where: { userId, deletedAt: null }, select: { id: true } });
    if (photos.length !== ids.length || !photos.every((p) => ids.includes(p.id))) throw new AppError(ErrorCode.VALIDATION, 'photoIds must list every photo once');
    // Two-phase update avoids the (user_id, position) unique index colliding mid-way.
    await this.prisma.$transaction([
      ...ids.map((id, i) => this.prisma.userPhoto.update({ where: { id }, data: { position: 10 + i } })),
      ...ids.map((id, i) => this.prisma.userPhoto.update({ where: { id }, data: { position: i } })),
    ]);
  }
}

@ApiTags('media')
@ApiBearerAuth()
@Controller('v1/me/photos')
export class MediaController {
  constructor(private readonly media: MediaService) {}

  @AllowPending() @RateLimit(30, 3600) @Post('upload-url')
  upload(@CurrentUser() u: AuthUser, @Body() dto: UploadUrlDto) {
    return this.media.createUpload(u.id, dto);
  }

  @AllowPending() @Post(':id/complete') @HttpCode(202)
  complete(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    return this.media.complete(u.id, id);
  }

  @AllowPending() @Delete(':id') @HttpCode(204)
  async remove(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.media.remove(u.id, id);
  }

  @AllowPending() @Put('order') @HttpCode(204)
  async reorder(@CurrentUser() u: AuthUser, @Body() dto: ReorderDto) {
    await this.media.reorder(u.id, dto.photoIds);
  }
}

class StoryUploadDto {
  @ApiProperty({ enum: MEDIA_MIME }) @IsIn(MEDIA_MIME) mimeType: string;
  @ApiProperty({ maximum: MAX_VIDEO_BYTES }) @IsInt() @Min(1) @Max(MAX_VIDEO_BYTES) bytes: number;
  @ApiProperty({ description: 'The member confirms the photo/video is theirs to share' }) @Equals(true) rightsConfirmed: true;
}

/**
 * Stories (v0.68): a photo or a video (trimmed to 15 s) on the profile for 24 hours.
 * Upload → processing in the worker (same pipeline as profile media + automated scan)
 * → LIVE, or HIDDEN when the scan flags it. Files stay private: viewers get
 * short-lived signed links, only where they could open the profile itself.
 */
@Injectable()
export class StoriesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly storage: StorageService,
    private readonly settings: SettingsService,
    private readonly audit: AuditService,
    @InjectQueue(MEDIA_QUEUE) private readonly queue: Queue,
  ) {}

  async createUpload(userId: string, dto: StoryUploadDto) {
    if (dto.bytes > maxBytes(dto.mimeType)) throw new AppError(ErrorCode.VALIDATION, 'File too large', { field: 'bytes' });
    const max = await this.settings.get('stories.maxLive', STORY_DEFAULT_MAX_LIVE);
    const now = new Date();
    const mine = await this.prisma.story.findMany({ where: { userId, deletedAt: null, createdAt: { gt: new Date(now.getTime() - 4 * 86_400_000) } }, select: { status: true, deletedAt: true, expiresAt: true, createdAt: true } });
    if (mine.filter((x) => storyCountsAgainstLimit(x, now)).length >= max) throw new AppError(ErrorCode.VALIDATION, `Up to ${max} stories at a time`, { field: 'stories', max });
    const id = randomUUID();
    const key = `stories/${userId}/${id}/original`;
    await this.prisma.story.create({ data: { id, userId, kind: isVideo(dto.mimeType) ? 'video' : 'image', storageKey: key, mimeType: dto.mimeType, bytes: dto.bytes } });
    const post = await this.storage.presignUpload(key, dto.mimeType, Math.min(dto.bytes + 1024, maxBytes(dto.mimeType)));
    return { storyId: id, upload: { url: post.url, fields: post.fields, expiresInSeconds: 300 } };
  }

  async complete(userId: string, storyId: string) {
    const st = await this.prisma.story.findFirst({ where: { id: storyId, userId, deletedAt: null } });
    if (!st) throw new AppError(ErrorCode.NOT_FOUND);
    if (st.status !== 'UPLOADING') return { storyId, status: st.status };
    let size: number | undefined;
    try {
      size = (await this.storage.head(st.storageKey)).ContentLength;
    } catch {
      throw new AppError(ErrorCode.UPLOAD_INVALID, 'Upload not found');
    }
    if (!size || size > maxBytes(st.mimeType ?? '')) throw new AppError(ErrorCode.UPLOAD_INVALID, 'Invalid size');
    await this.prisma.story.update({ where: { id: storyId }, data: { status: 'PROCESSING', bytes: size } });
    await this.queue.add('story', { storyId }, { jobId: `story:${storyId}`, attempts: 2, backoff: { type: 'exponential', delay: 5000 }, removeOnComplete: 1000 });
    return { storyId, status: 'PROCESSING' };
  }

  async remove(userId: string, storyId: string) {
    const { count } = await this.prisma.story.updateMany({ where: { id: storyId, userId, deletedAt: null }, data: { deletedAt: new Date() } });
    if (!count) throw new AppError(ErrorCode.NOT_FOUND);
    await this.audit.record({ actorType: 'USER', actorId: userId, action: 'story.delete', entityType: 'story', entityId: storyId });
  }

  private async out(s: { id: string; kind: string; variants: unknown; durationMs: number | null; liveAt: Date | null; expiresAt: Date | null; createdAt: Date; status: string }) {
    const v = (s.variants ?? {}) as Record<string, string>;
    const [url, poster] = await Promise.all([
      v[s.kind === 'video' ? 'video_hd' : 'full'] ? this.storage.signedPrivateUrl(v[s.kind === 'video' ? 'video_hd' : 'full'], 3600) : Promise.resolve(null),
      v.card ? this.storage.signedPrivateUrl(v.card, 3600) : Promise.resolve(null),
    ]);
    return { id: s.id, kind: s.kind, status: s.status, url, posterUrl: poster, durationMs: s.durationMs, postedAt: s.liveAt ?? s.createdAt, expiresAt: s.expiresAt };
  }

  /** My stories (any state, last 24 h) with how many people saw each. */
  async mine(userId: string) {
    const rows = await this.prisma.story.findMany({
      where: { userId, deletedAt: null, OR: [{ expiresAt: { gt: new Date() } }, { expiresAt: null, createdAt: { gt: new Date(Date.now() - 86_400_000) } }] },
      orderBy: { createdAt: 'asc' },
      include: { _count: { select: { views: true } } },
    });
    return { items: await Promise.all(rows.map(async (r) => ({ ...(await this.out(r)), views: r._count.views }))) };
  }

  /**
   * Stories tab (v0.69): members with a live story the viewer may see — matched, or interested in each
   * other (same rule as Explore), never blocked either way. Unseen first, newest first.
   */
  async feed(viewerId: string) {
    const me = await this.prisma.userProfile.findUnique({ where: { userId: viewerId }, select: { gender: true, interestedIn: true } });
    if (!me) return { items: [] };
    const now = new Date();
    const wants = (i: string) => (i === 'BOTH' ? undefined : i === 'WOMEN' ? 'FEMALE' : 'MALE');
    const g = wants(me.interestedIn);
    const owners = await this.prisma.user.findMany({
      where: {
        id: { not: viewerId }, status: 'ACTIVE', deletedAt: null, frozenAt: null,
        blocksMade: { none: { blockedId: viewerId } }, blocksReceived: { none: { blockerId: viewerId } },
        profile: { is: { ...(g ? { gender: g as 'MALE' | 'FEMALE' } : {}), interestedIn: { in: me.gender === 'FEMALE' ? ['WOMEN', 'BOTH'] : ['MEN', 'BOTH'] } } },
        stories: { some: { status: 'LIVE', deletedAt: null, expiresAt: { gt: now } } },
      },
      select: { id: true, profile: { select: { displayName: true } }, stories: { where: { status: 'LIVE', deletedAt: null, expiresAt: { gt: now } }, orderBy: { liveAt: 'desc' }, select: { id: true, liveAt: true, expiresAt: true, createdAt: true, status: true, deletedAt: true, views: { where: { viewerId }, select: { viewedAt: true } } } } },
      take: 60,
    });
    const items = owners
      .map((o) => {
        const live = o.stories.filter((r) => storyVisible(r, now));
        return { userId: o.id, displayName: o.profile?.displayName ?? '', count: live.length, unseen: live.some((r) => r.views.length === 0), latestAt: live[0]?.liveAt ?? null };
      })
      .filter((x) => x.count > 0)
      .sort((a, b) => Number(b.unseen) - Number(a.unseen) || (b.latestAt?.getTime() ?? 0) - (a.latestAt?.getTime() ?? 0));
    return { items };
  }

  /** Someone's live stories — only for a member who could open their profile (not blocked either way, active account). */
  async forProfile(viewerId: string, ownerId: string) {
    if (viewerId === ownerId) return this.mine(viewerId);
    const [blocked, owner] = await Promise.all([
      this.prisma.blockedUser.findFirst({ where: { OR: [{ blockerId: viewerId, blockedId: ownerId }, { blockerId: ownerId, blockedId: viewerId }] }, select: { blockerId: true } }),
      this.prisma.user.findFirst({ where: { id: ownerId, status: 'ACTIVE', deletedAt: null, frozenAt: null }, select: { id: true } }),
    ]);
    if (blocked || !owner) return { items: [] };
    const now = new Date();
    const rows = await this.prisma.story.findMany({ where: { userId: ownerId, status: 'LIVE', deletedAt: null, expiresAt: { gt: now } }, orderBy: { liveAt: 'asc' }, include: { views: { where: { viewerId }, select: { viewedAt: true } } } });
    return { items: await Promise.all(rows.filter((r) => storyVisible(r, now)).map(async (r) => ({ ...(await this.out(r)), seen: r.views.length > 0 }))) };
  }

  /** Moderation queue: stories held by the scan (or waiting because no classifier is set up). */
  async queue(): Promise<unknown> {
    const rows = await this.prisma.story.findMany({
      where: { status: 'HIDDEN', deletedAt: null },
      orderBy: { createdAt: 'asc' },
      take: 100,
      include: { user: { select: { id: true, profile: { select: { displayName: true, countryCode: true } } } } },
    });
    return Promise.all(rows.map(async (r) => ({ ...(await this.out(r)), user: r.user, moderation: r.moderation })));
  }

  /** Approve: live for a fresh full window from now. Reject: removed. */
  async decide(adminId: string, storyId: string, approve: boolean) {
    const st = await this.prisma.story.findFirst({ where: { id: storyId, status: 'HIDDEN', deletedAt: null } });
    if (!st) throw new AppError(ErrorCode.NOT_FOUND);
    if (approve) {
      const w = storyWindow(new Date(), await this.settings.get('stories.hours', STORY_DEFAULT_HOURS));
      await this.prisma.story.update({ where: { id: storyId }, data: { status: 'LIVE', ...w } });
    } else {
      await this.prisma.story.update({ where: { id: storyId }, data: { status: 'REJECTED', rejectReason: 'moderator', deletedAt: new Date() } });
    }
    await this.audit.record({ actorType: 'ADMIN', actorId: adminId, action: approve ? 'story.approve' : 'story.reject', entityType: 'story', entityId: storyId });
  }

  async markViewed(viewerId: string, storyId: string) {
    const st = await this.prisma.story.findFirst({ where: { id: storyId, status: 'LIVE', deletedAt: null, expiresAt: { gt: new Date() } }, select: { userId: true } });
    if (!st || st.userId === viewerId) return;
    const blocked = await this.prisma.blockedUser.findFirst({ where: { OR: [{ blockerId: viewerId, blockedId: st.userId }, { blockerId: st.userId, blockedId: viewerId }] }, select: { blockerId: true } });
    if (blocked) return;
    await this.prisma.storyView.upsert({ where: { storyId_viewerId: { storyId, viewerId } }, create: { storyId, viewerId }, update: {} });
  }
}

@ApiTags('stories')
@ApiBearerAuth()
@MembersOnly()
@Controller('v1')
export class StoriesController {
  constructor(private readonly stories: StoriesService) {}

  @RateLimit(30, 3600) @Post('me/stories/upload-url')
  upload(@CurrentUser() u: AuthUser, @Body() dto: StoryUploadDto) {
    return this.stories.createUpload(u.id, dto);
  }

  @Post('me/stories/:id/complete') @HttpCode(202)
  complete(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    return this.stories.complete(u.id, id);
  }

  @Delete('me/stories/:id') @HttpCode(204)
  async remove(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.stories.remove(u.id, id);
  }

  @Get('me/stories')
  mine(@CurrentUser() u: AuthUser) {
    return this.stories.mine(u.id);
  }

  @RateLimit(300, 3600) @Get('stories/feed')
  feed(@CurrentUser() u: AuthUser) {
    return this.stories.feed(u.id);
  }

  @RateLimit(600, 3600) @Get('profiles/:id/stories')
  forProfile(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    return this.stories.forProfile(u.id, id);
  }

  @RateLimit(1200, 3600) @Post('stories/:id/view') @HttpCode(204)
  async view(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.stories.markViewed(u.id, id);
  }
}

@ApiTags('admin')
@ApiBearerAuth()
@Controller('v1/admin/stories')
export class AdminStoriesController {
  constructor(private readonly stories: StoriesService) {}

  @RequirePermissions('verification.review') @Get()
  queue() {
    return this.stories.queue();
  }

  @RequirePermissions('verification.review') @Post(':id/approve') @HttpCode(204)
  async approve(@CurrentAdmin() a: AuthAdmin, @Param('id', ParseUUIDPipe) id: string) {
    await this.stories.decide(a.id, id, true);
  }

  @RequirePermissions('verification.review') @Post(':id/reject') @HttpCode(204)
  async reject(@CurrentAdmin() a: AuthAdmin, @Param('id', ParseUUIDPipe) id: string) {
    await this.stories.decide(a.id, id, false);
  }
}

@Module({
  imports: [BullModule.registerQueue({ name: MEDIA_QUEUE })],
  controllers: [MediaController, StoriesController, AdminStoriesController],
  providers: [MediaService, StoriesService, StorageService],
  exports: [StorageService],
})
export class MediaModule {}
