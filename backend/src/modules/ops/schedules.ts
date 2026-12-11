/**
 * Every repeating job in one place. Each processor registers its own on start;
 * the health monitor checks they are all still there (a Redis restart or flush
 * can drop them) and puts back any that went missing.
 */
export const QUEUES = { media: 'media', retention: 'retention', automation: 'automation', ops: 'ops' } as const;

export const SCHEDULES: { queue: string; id: string; pattern: string }[] = [
  { queue: QUEUES.retention, id: 'sweep', pattern: '7 * * * *' },
  { queue: QUEUES.retention, id: 'store-prices', pattern: '23 4 * * *' },
  { queue: QUEUES.retention, id: 'disappear', pattern: '* * * * *' }, // disappearing messages: removed within a minute of their time
  { queue: QUEUES.automation, id: 'picks', pattern: '5 * * * *' },
  { queue: QUEUES.automation, id: 'suggestions', pattern: '20 * * * *' },
  { queue: QUEUES.automation, id: 'accounts', pattern: '35 * * * *' },
  { queue: QUEUES.automation, id: 'compat-rounds', pattern: '40 15 * * *' }, // 19:40 Dubai: new compatibility questions ready
  { queue: QUEUES.ops, id: 'monitor', pattern: '* * * * *' }, // every minute
  { queue: QUEUES.ops, id: 'triage', pattern: '*/10 * * * *' },
  { queue: QUEUES.ops, id: 'maintenance', pattern: '17 3 * * *' }, // 03:17 UTC, quiet hours in the Gulf
  { queue: QUEUES.ops, id: 'error-report', pattern: '7 6 * * *' }, // 06:07 UTC = 10:07 Dubai: the developer's daily report
  { queue: QUEUES.ops, id: 'weekly-report', pattern: '37 5 * * 1' }, // Mondays 09:37 Dubai
  { queue: QUEUES.ops, id: 'uptime', pattern: '*/5 * * * *' }, // outside checks of the site and the API
  { queue: QUEUES.ops, id: 'api-rollup', pattern: '2 * * * *' }, // the API's figures of the past hour
  { queue: QUEUES.ops, id: 'net-lists', pattern: '11 */6 * * *' }, // Tor / VPN / data-center lists
];
export const schedulesOf = (queue: string) => SCHEDULES.filter((s) => s.queue === queue);
