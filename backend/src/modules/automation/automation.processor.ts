import { InjectQueue, Processor, WorkerHost } from '@nestjs/bullmq';
import { Logger, OnApplicationBootstrap } from '@nestjs/common';
import { Queue } from 'bullmq';
import { AccountRulesService, DailyPicksService, SuggestionsService } from './automation.service';

export const AUTOMATION_QUEUE = 'automation';

/**
 * Hourly automation (each job idempotent, safe to run twice):
 *  · :05 picks       — members whose local clock reached the picks hour
 *  · :20 suggestions — newly approved members → the people they fit, once a day each
 *  · :35 accounts    — inactive / reports / duplicates rules
 */
@Processor(AUTOMATION_QUEUE)
export class AutomationProcessor extends WorkerHost implements OnApplicationBootstrap {
  private readonly log = new Logger('Automation');
  constructor(
    private readonly picks: DailyPicksService,
    private readonly suggestions: SuggestionsService,
    private readonly accounts: AccountRulesService,
    @InjectQueue(AUTOMATION_QUEUE) private readonly queue: Queue,
  ) {
    super();
  }

  async onApplicationBootstrap() {
    await this.queue.upsertJobScheduler('picks', { pattern: '5 * * * *' }, { name: 'picks' });
    await this.queue.upsertJobScheduler('suggestions', { pattern: '20 * * * *' }, { name: 'suggestions' });
    await this.queue.upsertJobScheduler('accounts', { pattern: '35 * * * *' }, { name: 'accounts' });
  }

  async process(job: { name: string }) {
    const out = job.name === 'picks' ? await this.picks.runScheduled() : job.name === 'suggestions' ? await this.suggestions.runScheduled() : job.name === 'accounts' ? await this.accounts.run() : null;
    if (out) this.log.log(`${job.name}: ${JSON.stringify(out)}`);
    return out;
  }
}
