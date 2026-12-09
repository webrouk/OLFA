import { InjectQueue, Processor, WorkerHost } from '@nestjs/bullmq';
import { Logger, OnApplicationBootstrap } from '@nestjs/common';
import { Queue } from 'bullmq';
import { HealthService } from './health.service';
import { MaintenanceService } from './maintenance.service';
import { QUEUES, schedulesOf } from './schedules';
import { TriageService } from './triage.service';

/** Operations jobs (worker): monitor every minute, complaint sweep every 10 min, nightly maintenance, daily error report. */
@Processor(QUEUES.ops, { concurrency: 1 })
export class OpsProcessor extends WorkerHost implements OnApplicationBootstrap {
  private readonly log = new Logger('Ops');
  constructor(
    private readonly health: HealthService,
    private readonly maintenance: MaintenanceService,
    private readonly triage: TriageService,
    @InjectQueue(QUEUES.ops) private readonly queue: Queue,
  ) {
    super();
  }

  async onApplicationBootstrap() {
    for (const s of schedulesOf(QUEUES.ops)) await this.queue.upsertJobScheduler(s.id, { pattern: s.pattern }, { name: s.id, opts: { removeOnComplete: 50, removeOnFail: 100 } });
  }

  async process(job: { name: string }) {
    switch (job.name) {
      case 'monitor':
        return this.health.monitor();
      case 'triage':
        return this.triage.sweep();
      case 'maintenance':
        return this.maintenance.run();
      case 'error-report':
        return this.health.errorReport();
      default:
        this.log.warn(`unknown ops job ${job.name}`);
        return null;
    }
  }
}
