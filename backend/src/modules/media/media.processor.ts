import { Processor, WorkerHost } from '@nestjs/bullmq';
import { Inject, Logger } from '@nestjs/common';
import { Job } from 'bullmq';
import { PrismaService, SettingsService } from '../../common/infra';
import { STORY_DEFAULT_HOURS, storyStatusAfterScan, storyWindow } from '../../domain/stories';
import { sniffVideo } from '../../domain/video';
import { chatPreview, hamming, processImage, sanitizeChatImage, sniffImage, VariantName } from './image-pipeline';
import { sniffDocument } from '../../domain/chat-files';
import { processVideo } from './video-pipeline';
import { MEDIA_QUEUE } from './media.module';
import { MODERATION_PROVIDER, ModerationProvider } from './moderation.provider';
import { StorageService } from './storage.service';

/**
 * Runs in the worker process: verify file type by magic bytes, strip
 * metadata, build variants, hash, scan, then queue for human review.
 * Nothing is public until an admin approves (VerificationService.approve).
 */
@Processor(MEDIA_QUEUE)
export class MediaProcessor extends WorkerHost {
  private readonly log = new Logger('MediaProcessor');
  constructor(
    private readonly prisma: PrismaService,
    private readonly storage: StorageService,
    @Inject(MODERATION_PROVIDER) private readonly moderation: ModerationProvider,
    private readonly settings: SettingsService,
  ) {
    super();
  }

  async process(job: Job<{ photoId?: string; attachmentId?: string; storyId?: string }>) {
    if (job.name === 'story') return this.story(job.data.storyId!);
    if (job.name === 'chat-image') return this.chatImage(job.data.attachmentId!);
    if (job.name === 'chat-file') return this.chatFile(job.data.attachmentId!);
    if (job.name === 'video') return this.video(job.data.photoId!);
    const photo = await this.prisma.userPhoto.findUnique({ where: { id: job.data.photoId! } });
    if (!photo || photo.deletedAt || photo.status !== 'PROCESSING') return;

    const original = await this.storage.getPrivate(photo.storageKey);
    const sniffed = sniffImage(original);
    if (!sniffed) return this.reject(photo.id, 'unsupported_file');

    let out;
    try {
      out = await processImage(original);
    } catch (e) {
      this.log.warn(`photo ${photo.id} rejected: ${(e as Error).message}`);
      return this.reject(photo.id, 'unreadable_or_too_small');
    }

    const variants: Record<string, string> = {};
    for (const name of Object.keys(out.variants) as VariantName[]) {
      const key = `variants/${photo.userId}/${photo.id}/${name}.webp`;
      await this.storage.putPrivate(key, out.variants[name], 'image/webp');
      variants[name] = key;
    }

    const scan = await this.moderation.scan(out.variants.card);
    // Same or near-identical image used by ANOTHER account → fake-account signal.
    const others = await this.prisma.userPhoto.findMany({
      where: { userId: { not: photo.userId }, phash: { not: null }, deletedAt: null },
      select: { userId: true, phash: true },
      take: 5000,
      orderBy: { createdAt: 'desc' },
    });
    const duplicates = others.filter((o) => hamming(o.phash!, out.phash) <= 6).map((o) => o.userId);

    await this.prisma.userPhoto.update({
      where: { id: photo.id },
      data: {
        status: 'PENDING_REVIEW',
        mimeType: sniffed,
        width: out.width,
        height: out.height,
        sha256: out.sha256,
        phash: out.phash,
        variants,
        moderation: { ...scan, duplicateOfUsers: [...new Set(duplicates)].slice(0, 10) },
      },
    });
  }

  /**
   * Profile video: really a video (magic bytes), readable, ≥ 2 s; trimmed to its
   * first 15 s and re-encoded (HD + SD MP4, H.264/AAC, no metadata, fast start);
   * a poster frame becomes the usual image variants; sample frames are compared
   * with the member's verification selfie when a face service is configured.
   * Then — like every photo — it waits for human review before anyone sees it.
   */
  private async video(photoId: string) {
    const photo = await this.prisma.userPhoto.findUnique({ where: { id: photoId } });
    if (!photo || photo.deletedAt || photo.status !== 'PROCESSING') return;
    const original = await this.storage.getPrivate(photo.storageKey);
    const sniffed = sniffVideo(original);
    if (!sniffed) return this.reject(photo.id, 'unsupported_file');
    let out;
    try {
      out = await processVideo(original);
    } catch (e) {
      const m = (e as Error).message;
      this.log.warn(`video ${photo.id} rejected: ${m}`);
      return this.reject(photo.id, m === 'too_short' ? 'video_too_short' : m === 'too_small' ? 'video_too_small' : 'unreadable_video');
    }
    const variants: Record<string, string> = {};
    for (const [name, buf] of Object.entries(out.renditions)) {
      const key = `variants/${photo.userId}/${photo.id}/video_${name}.mp4`;
      await this.storage.putPrivate(key, buf, 'video/mp4');
      variants[`video_${name}`] = key;
    }
    for (const name of Object.keys(out.poster.variants) as VariantName[]) {
      const key = `variants/${photo.userId}/${photo.id}/${name}.webp`;
      await this.storage.putPrivate(key, out.poster.variants[name], 'image/webp');
      variants[name] = key;
    }
    const scans = await Promise.all(out.frames.map((f) => this.moderation.scan(f)));
    // is it the member themselves? (best frame vs the latest verification selfie)
    let faceMatch: number | null = null;
    if (this.moderation.sameFace) {
      const selfie = await this.prisma.selfieChallenge.findFirst({ where: { userId: photo.userId, usedAt: { not: null } }, orderBy: { createdAt: 'desc' }, select: { storageKey: true } });
      if (selfie) {
        const s = await this.storage.getPrivate(selfie.storageKey).catch(() => null);
        if (s) for (const f of out.frames) faceMatch = Math.max(faceMatch ?? 0, (await this.moderation.sameFace(s, f)) ?? 0);
      }
    }
    await this.prisma.userPhoto.update({
      where: { id: photo.id },
      data: {
        status: 'PENDING_REVIEW',
        mimeType: 'video/mp4',
        width: out.probe.width,
        height: out.probe.height,
        durationMs: out.durationMs,
        sha256: out.sha256,
        phash: out.poster.phash,
        variants,
        moderation: {
          provider: scans[0]?.provider ?? 'manual',
          flagged: scans.some((s) => s.flagged),
          labels: scans.flatMap((s) => s.labels).slice(0, 20),
          requiresHumanReview: true,
          video: { originalMs: out.probe.durationMs, trimmed: out.trimmed, codec: out.probe.codec, sourceMime: sniffed },
          // null = no automated check: the reviewer compares with the selfie by eye
          faceMatch,
          sameAsOwner: faceMatch == null ? null : faceMatch >= 90,
        },
      },
    });
  }

  /**
   * A story (v0.68): checked by magic bytes, metadata stripped; a video is trimmed to
   * 15 s and re-encoded with a poster. A clean automated scan puts it live for 24 h;
   * a flagged one stays HIDDEN for a moderator.
   */
  private async story(storyId: string) {
    const st = await this.prisma.story.findUnique({ where: { id: storyId } });
    if (!st || st.deletedAt || st.status !== 'PROCESSING') return;
    const fail = (reason: string) => this.prisma.story.update({ where: { id: st.id }, data: { status: 'REJECTED', rejectReason: reason } });
    const original = await this.storage.getPrivate(st.storageKey);
    const base = `stories/${st.userId}/${st.id}`;
    const variants: Record<string, string> = {};
    let scan: { flagged: boolean; labels?: unknown[]; provider?: string };
    let durationMs: number | null = null;
    let mime: string;
    if (st.kind === 'video') {
      if (!sniffVideo(original)) return fail('unsupported_file');
      let out;
      try {
        out = await processVideo(original);
      } catch (e) {
        const m = (e as Error).message;
        return fail(m === 'too_short' ? 'video_too_short' : m === 'too_small' ? 'video_too_small' : 'unreadable_video');
      }
      for (const [name, buf] of Object.entries(out.renditions)) {
        variants[`video_${name}`] = `${base}/video_${name}.mp4`;
        await this.storage.putPrivate(variants[`video_${name}`], buf, 'video/mp4');
      }
      for (const name of Object.keys(out.poster.variants) as VariantName[]) {
        variants[name] = `${base}/${name}.webp`;
        await this.storage.putPrivate(variants[name], out.poster.variants[name], 'image/webp');
      }
      const scans = await Promise.all(out.frames.map((f) => this.moderation.scan(f)));
      scan = { flagged: scans.some((x) => x.flagged), labels: scans.flatMap((x) => x.labels).slice(0, 20), provider: scans[0]?.provider };
      durationMs = Math.min(out.durationMs, 15_000);
      mime = 'video/mp4';
    } else {
      const sniffed = sniffImage(original);
      if (!sniffed) return fail('unsupported_file');
      let out;
      try {
        out = await processImage(original);
      } catch {
        return fail('unreadable_or_too_small');
      }
      for (const name of Object.keys(out.variants) as VariantName[]) {
        variants[name] = `${base}/${name}.webp`;
        await this.storage.putPrivate(variants[name], out.variants[name], 'image/webp');
      }
      scan = await this.moderation.scan(out.variants.card);
      mime = sniffed;
    }
    const status = storyStatusAfterScan(scan);
    const { liveAt, expiresAt } = storyWindow(new Date(), await this.settings.get('stories.hours', STORY_DEFAULT_HOURS));
    await this.prisma.story.update({ where: { id: st.id }, data: { status, variants, durationMs, mimeType: mime, moderation: JSON.parse(JSON.stringify(scan)), liveAt, expiresAt } });
    // the original upload is not needed any more (the variants carry no metadata)
    await this.storage.deletePrivate([st.storageKey]).catch(() => undefined);
  }

  private async reject(photoId: string, reason: string) {
    await this.prisma.userPhoto.update({ where: { id: photoId }, data: { status: 'REJECTED', rejectReason: reason, reviewedAt: new Date() } });
  }

  /** Chat photo: verify it is really an image, strip metadata at the original size, add a light preview. Non-images are removed. */
  private async chatImage(id: string) {
    const a = await this.prisma.messageAttachment.findUnique({ where: { id } });
    if (!a || a.kind !== 'IMAGE') return;
    const buf = await this.storage.getPrivate(a.storageKey);
    if (!sniffImage(buf)) {
      this.log.warn(`chat attachment ${id} is not an image — removed`);
      await this.prisma.messageAttachment.delete({ where: { id } });
      return;
    }
    const out = await sanitizeChatImage(buf);
    const preview = await chatPreview(out.data);
    const previewKey = `${a.storageKey}.preview`;
    await Promise.all([this.storage.putPrivate(a.storageKey, out.data, 'image/jpeg'), this.storage.putPrivate(previewKey, preview, 'image/jpeg')]);
    await this.prisma.messageAttachment.update({ where: { id }, data: { mime: 'image/jpeg', bytes: out.data.length, width: out.width, height: out.height, previewKey } });
  }

  /** Chat document: the bytes must really be the declared type (PDF, Office without macros, UTF-8 text); otherwise removed. */
  private async chatFile(id: string) {
    const a = await this.prisma.messageAttachment.findUnique({ where: { id } });
    if (!a || a.kind !== 'FILE') return;
    const buf = await this.storage.getPrivate(a.storageKey);
    if (!sniffDocument(buf, a.mime)) {
      this.log.warn(`chat attachment ${id} is not a ${a.mime} — removed`);
      await this.prisma.messageAttachment.delete({ where: { id } });
    }
  }
}
