import { BullModule } from '@nestjs/bullmq';
import { Logger, Module } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import { bullConnection } from './app.module';
import { ENV, Env } from './config/env';
import { InfraModule } from './common/infra';
import { MediaProcessor } from './modules/media/media.processor';
import { MEDIA_QUEUE } from './modules/media/media.module';
import { ManualOnlyModerationProvider, MODERATION_PROVIDER, RekognitionModerationProvider } from './modules/media/moderation.provider';
import { StorageService } from './modules/media/storage.service';
import { StoreGateway } from './modules/subscriptions/store.gateway';
import { StorePricesService } from './modules/subscriptions/store-prices.service';
import { NotificationsService } from './modules/notifications/notifications.module';
import { RETENTION_QUEUE, RetentionProcessor } from './modules/retention/retention.processor';
import { AUTOMATION_QUEUE, AutomationProcessor } from './modules/automation/automation.processor';
import { AccountRulesService, CompatRoundsService, DailyPicksService, SuggestionsService } from './modules/automation/automation.service';
import { MatchingService } from './modules/matching/matching.service';
import { QuotasModule } from './modules/quotas/quotas.module';
import { AlertsService } from './modules/ops/alerts.service';
import { HealthService } from './modules/ops/health.service';
import { MaintenanceService } from './modules/ops/maintenance.service';
import { OpsProcessor } from './modules/ops/ops.processor';
import { QUEUES } from './modules/ops/schedules';
import { TriageService } from './modules/ops/triage.service';
import { MonitorService } from './modules/ops/monitor.service';
import { NetworkService } from './modules/network/network.service';
import { startWatchdog } from './modules/ops/watchdog';
import { PrismaService, REDIS } from './common/infra';

/** Background worker process: image processing / moderation scans, retention sweep, automation. */
@Module({
  imports: [InfraModule, BullModule.forRootAsync(bullConnection), BullModule.registerQueue({ name: MEDIA_QUEUE }, { name: RETENTION_QUEUE }, { name: AUTOMATION_QUEUE }, { name: QUEUES.ops }), QuotasModule],
  providers: [
    StorageService,
    MediaProcessor,
    NotificationsService,
    RetentionProcessor,
    // automation: daily picks, new-member alerts, account rules
    MatchingService,
    DailyPicksService,
    SuggestionsService,
    AccountRulesService,
    CompatRoundsService,
    AutomationProcessor,
    // operations: health monitor, complaint sweep, nightly maintenance, daily error report
    AlertsService,
    HealthService,
    MaintenanceService,
    TriageService,
    MonitorService,
    NetworkService, // address lists (Tor / VPN / data center)
    OpsProcessor,
    StoreGateway,
    StorePricesService,
    RekognitionModerationProvider,
    ManualOnlyModerationProvider,
    {
      provide: MODERATION_PROVIDER,
      inject: [ENV, RekognitionModerationProvider, ManualOnlyModerationProvider],
      useFactory: (env: Env, rek: RekognitionModerationProvider, manual: ManualOnlyModerationProvider) => (env.MODERATION_PROVIDER === 'rekognition' ? rek : manual),
    },
  ],
})
class WorkerModule {}

async function bootstrap() {
  const app = await NestFactory.createApplicationContext(WorkerModule);
  app.enableShutdownHooks();
  const env = app.get<Env>(ENV);
  // heartbeat (health monitor + container healthcheck) and exit-for-restart when DB/Redis stay unreachable
  startWatchdog({ label: 'worker', prisma: app.get(PrismaService), redis: app.get(REDIS), aliveFile: env.WORKER_ALIVE_FILE });
  Logger.log('Meetedia worker started', 'Worker');
}
bootstrap();
