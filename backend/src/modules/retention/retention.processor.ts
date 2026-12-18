import { SubStatus, sweepStatus } from '../../domain/subscription-admin';
import { InjectQueue, Processor, WorkerHost } from '@nestjs/bullmq';
import { Logger, OnApplicationBootstrap } from '@nestjs/common';
import { Queue } from 'bullmq';
import { PrismaService, SettingsService } from '../../common/infra';
import { NotificationsService } from '../notifications/notifications.module';
import { StorageService } from '../media/storage.service';
import { StorePricesService } from '../subscriptions/store-prices.service';
import { schedulesOf } from '../ops/schedules';

export const RETENTION_QUEUE = 'retention';

type RetentionRow = { action: 'warned' | 'expired' | 'deleted_unmatched' | 'deleted_empty'; conversation_id: string; user_id: string | null };

/**
 * Hourly sweep (idempotent):
 *  · inbox chats with no message for 15 days leave the list (warning at day 10)
 *  · archived chats are removed after 30 days (warning 7 days before)
 *  · unmatched chats are deleted 30 days after the unmatch without a re-match
 * All windows come from app_settings; the rules live in olfa_run_retention().
 */
@Processor(RETENTION_QUEUE)
export class RetentionProcessor extends WorkerHost implements OnApplicationBootstrap {
  private readonly log = new Logger('Retention');
  constructor(
    private readonly prisma: PrismaService,
    private readonly notifications: NotificationsService,
    private readonly storage: StorageService,
    private readonly storePrices: StorePricesService,
    @InjectQueue(RETENTION_QUEUE) private readonly queue: Queue,
    private readonly settings: SettingsService,
  ) {
    super();
  }

  async onApplicationBootstrap() {
    // sweep hourly; store prices daily (the stores adjust non-base storefront prices) — see ops/schedules.ts
    for (const s of schedulesOf(RETENTION_QUEUE)) await this.queue.upsertJobScheduler(s.id, { pattern: s.pattern }, { name: s.id });
  }

  private async sweepSubscriptions() {
    const now = new Date();
    const rows = await this.prisma.userSubscription.findMany({
      where: { status: { in: ['ACTIVE', 'CANCELLED', 'GRACE_PERIOD'] }, expiresAt: { lt: new Date(now.getTime() - 3_600_000) } },
      select: { id: true, userId: true, provider: true, status: true, expiresAt: true, graceUntil: true, autoRenew: true },
      take: 500,
    });
    for (const r of rows) {
      const next = sweepStatus({ status: r.status as SubStatus, expiresAt: r.expiresAt, graceUntil: r.graceUntil, autoRenew: r.autoRenew }, now);
      if (!next) continue;
      // only if a store notice didn't change it meanwhile
      const { count } = await this.prisma.userSubscription.updateMany({ where: { id: r.id, status: r.status }, data: { status: next, ...(next === 'EXPIRED' ? { autoRenew: false } : {}) } });
      if (count && next === 'EXPIRED') await this.notifications.notify(r.userId, 'SUBSCRIPTION', 'push.subscription_expired', { provider: r.provider });
    }
  }

  /** Stored objects whose rows are gone (chat media, support files, selfies). */
  private async collectGarbage(prefix?: string) {
    let removed = 0;
    for (;;) {
      const batch = await this.prisma.storageGarbage.findMany({ where: prefix ? { storageKey: { startsWith: prefix } } : {}, take: 500, orderBy: { createdAt: 'asc' } });
      if (batch.length === 0) break;
      await this.storage.deletePrivate(batch.map((b) => b.storageKey));
      await this.prisma.storageGarbage.deleteMany({ where: { storageKey: { in: batch.map((b) => b.storageKey) } } });
      removed += batch.length;
    }
    return removed;
  }

  /**
   * Every minute: disappearing messages whose time ran out are deleted for both people
   * (the apps already hid them at that moment), with their photos, documents and voice notes.
   */
  private async disappear() {
    const rows = await this.prisma.$queryRaw<{ conversation_id: string; n: number }[]>`SELECT * FROM olfa_purge_expired_messages(now(), 5000)`;
    const n = rows.reduce((a, r) => a + r.n, 0);
    const media = n ? await this.collectGarbage('chat/') : 0;
    if (n) this.log.log(`disappearing: ${n} messages in ${rows.length} chats, ${media} files`);
    return { messages: n, media };
  }

  async process(job?: { name?: string }) {
    if (job?.name === 'store-prices') {
      await this.storePrices.sync();
      return;
    }
    if (job?.name === 'disappear') return this.disappear();
    const rows = await this.prisma.$queryRaw<RetentionRow[]>`SELECT * FROM olfa_run_retention(now())`;
    for (const r of rows) {
      if (r.action === 'warned' && r.user_id) {
        // olfa_run_retention already stored the in-app notification; push it.
        await this.notifications.push(r.user_id, 'push.conversation_expiring', { conversationId: r.conversation_id }).catch((e: unknown) => this.log.warn(`push failed: ${String(e)}`));
      }
    }
    // Nearby: positions are never kept past their expiry; bump moments live a day at most.
    await this.prisma.nearbyPresence.deleteMany({ where: { expiresAt: { lt: new Date() } } });
    await this.prisma.nearbyBump.deleteMany({ where: { createdAt: { lt: new Date(Date.now() - 86_400_000) } } });
    // Requests nobody answered for 30 days lapse (the sender's copy stays as "withdrawn").
    await this.prisma.messageRequest.updateMany({ where: { status: 'PENDING', createdAt: { lt: new Date(Date.now() - 30 * 86_400_000) } }, data: { status: 'WITHDRAWN', respondedAt: new Date() } });
    // Incognito switches off when the plan no longer includes it.
    const [{ reset }] = await this.prisma.$queryRaw<{ reset: number }[]>`SELECT olfa_reset_lapsed_privacy() AS reset`;
    // Subscriptions whose store notice never came: correct the status (access already ended at expiry).
    await this.sweepSubscriptions();
    // Uploads never attached to a message within a day are dropped; then their objects.
    await this.prisma.messageAttachment.deleteMany({ where: { messageId: null, createdAt: { lt: new Date(Date.now() - 86_400_000) } } });
    await this.prisma.ticketAttachment.deleteMany({ where: { messageId: null, createdAt: { lt: new Date(Date.now() - 86_400_000) } } });
    const removed = await this.collectGarbage();
    // Reviewed selfies are deleted after verification.selfieRetentionDays; abandoned captures after a day.
    const [{ selfies }] = await this.prisma.$queryRaw<{ selfies: number }[]>`SELECT olfa_purge_selfies() AS selfies`;
    // Stories (v0.68): a day after they end (or once deleted), rows and files go
    const oldStories = await this.prisma.story.findMany({
      where: { OR: [{ expiresAt: { lt: new Date(Date.now() - 86_400_000) } }, { deletedAt: { lt: new Date(Date.now() - 3_600_000) } }, { status: { in: ['UPLOADING', 'REJECTED'] }, createdAt: { lt: new Date(Date.now() - 86_400_000) } }] },
      select: { id: true, storageKey: true, variants: true },
      take: 1000,
    });
    if (oldStories.length) {
      const keys = oldStories.flatMap((x) => [x.storageKey, ...Object.values((x.variants ?? {}) as Record<string, string>)]);
      await this.storage.deletePrivate(keys).catch((e: unknown) => this.log.warn(`story files: ${String(e)}`));
      await this.prisma.story.deleteMany({ where: { id: { in: oldStories.map((x) => x.id) } } });
    }
    // Temporary suspensions whose date passed → active again.
    const [{ lifted }] = await this.prisma.$queryRaw<{ lifted: number }[]>`SELECT olfa_lift_expired_suspensions() AS lifted`;
    const counts = rows.reduce<Record<string, number>>((a, r) => ((a[r.action] = (a[r.action] ?? 0) + 1), a), {});
    this.log.log(`sweep: ${JSON.stringify(counts)} incognitoReset=${reset} mediaRemoved=${removed} suspensionsLifted=${lifted} selfiesPurged=${selfies}`);
    return { ...counts, incognitoReset: reset };
  }
}
