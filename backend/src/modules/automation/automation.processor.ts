import { InjectQueue, Processor, WorkerHost } from '@nestjs/bullmq';
import { Logger, OnApplicationBootstrap } from '@nestjs/common';
import { Queue } from 'bullmq';
import { AccountRulesService, CompatRoundsService, DailyPicksService, SuggestionsService } from './automation.service';
import { schedulesOf } from '../ops/schedules';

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
    private readonly compatRounds: CompatRoundsService,
    @InjectQueue(AUTOMATION_QUEUE) private readonly queue: Queue,
  ) {
    super();
  }

  async onApplicationBootstrap() {
    for (const s of schedulesOf(AUTOMATION_QUEUE)) await this.queue.upsertJobScheduler(s.id, { pattern: s.pattern }, { name: s.id });
  }

  async process(job: { name: string }) {
    const out =
      job.name === 'picks' ? await this.picks.runScheduled()
      : job.name === 'suggestions' ? await this.suggestions.runScheduled()
      : job.name === 'accounts' ? await this.accounts.run()
      : job.name === 'compat-rounds' ? await this.compatRounds.run()
      : null;
    if (out) this.log.log(`${job.name}: ${JSON.stringify(out)}`);
    return out;
  }
}
