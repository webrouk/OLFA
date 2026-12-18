import { InjectQueue, Processor, WorkerHost } from '@nestjs/bullmq';
import { Logger, OnApplicationBootstrap } from '@nestjs/common';
import { Queue } from 'bullmq';
import { HealthService } from './health.service';
import { MaintenanceService } from './maintenance.service';
import { QUEUES, schedulesOf } from './schedules';
import { TriageService } from './triage.service';
import { MonitorService } from './monitor.service';
import { NetworkService } from '../network/network.service';

/** Operations jobs (worker): health every minute, outside checks every 5 min, complaint sweep, hourly API figures, address lists, nightly maintenance, daily and weekly reports. */
@Processor(QUEUES.ops, { concurrency: 1 })
export class OpsProcessor extends WorkerHost implements OnApplicationBootstrap {
  private readonly log = new Logger('Ops');
  constructor(
    private readonly health: HealthService,
    private readonly maintenance: MaintenanceService,
    private readonly triage: TriageService,
    private readonly monitorSvc: MonitorService,
    private readonly network: NetworkService,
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
      case 'error-report': // the developer's daily report (uptime, API, errors, page speed, network)
        return this.monitorSvc.report('day');
      case 'weekly-report':
        return this.monitorSvc.report('week');
      case 'uptime':
        return this.monitorSvc.uptime();
      case 'api-rollup':
        return this.monitorSvc.rollup();
      case 'net-lists':
        return this.network.refreshLists();
      default:
        this.log.warn(`unknown ops job ${job.name}`);
        return null;
    }
  }
}
