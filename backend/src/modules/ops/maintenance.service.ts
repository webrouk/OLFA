import { Injectable, Logger } from '@nestjs/common';
import { PrismaService, SettingsService } from '../../common/infra';
import { AlertsService } from './alerts.service';

const IDENT = /^[a-z_][a-z0-9_]{0,62}$/; // names come from pg_catalog; checked again before use

type TableStat = { relname: string; n_live_tup: number; n_dead_tup: number; n_mod_since_analyze: number; seq_scan: number; seq_tup_read: number; idx_scan: number | null; bytes: number };

/**
 * Nightly database maintenance (03:17 UTC):
 *  1 clean-up of temporary data (olfa_cleanup_temp: old sign-in codes, ended
 *    sessions, read notifications, alert de-duplication rows, old Discover
 *    history, stale scores, old picks, grouped errors) in batches;
 *  2 archiving: audit entries older than maintenance.auditArchiveDays (365)
 *    move to audit_logs_archive — kept, just out of the hot table;
 *  3 performance: VACUUM (ANALYZE) tables with many dead rows, ANALYZE tables
 *    that changed a lot, REINDEX CONCURRENTLY any index left invalid by an
 *    interrupted build; and a report of unused indexes and tables read by
 *    sequential scans (suggestions for a person — no index is created or
 *    dropped automatically).
 * The run is written to ops_events (dashboard › System health).
 */
@Injectable()
export class MaintenanceService {
  private readonly log = new Logger('Maintenance');
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly alerts: AlertsService,
  ) {}

  async run() {
    const started = Date.now();
    // 1 · clean-up, batch after batch (bounded so one night never runs away)
    const removed: Record<string, number> = {};
    for (let i = 0; i < 50; i++) {
      const rows = await this.prisma.$queryRaw<{ item: string; removed: number }[]>`SELECT item, removed FROM olfa_cleanup_temp(5000) UNION ALL SELECT item, removed FROM olfa_cleanup_network(5000)`;
      let any = 0;
      for (const r of rows) {
        removed[r.item] = (removed[r.item] ?? 0) + r.removed;
        any += r.removed;
      }
      if (!any) break;
    }
    // 2 · archive
    const days = Math.max(90, await this.settings.get('maintenance.auditArchiveDays', 365));
    let archived = 0;
    for (let i = 0; i < 100; i++) {
      const [{ n }] = await this.prisma.$queryRaw<{ n: number }[]>`SELECT olfa_archive_audit(${days}::int, 5000) AS n`;
      archived += n;
      if (n < 5000) break;
    }
    // 3 · performance
    const stats = await this.prisma.$queryRaw<TableStat[]>`
      SELECT relname, n_live_tup::int, n_dead_tup::int, n_mod_since_analyze::int, seq_scan::int, seq_tup_read::bigint::float8 AS seq_tup_read, idx_scan::int,
             pg_total_relation_size(relid)::float8 AS bytes
      FROM pg_stat_user_tables WHERE schemaname = 'public'`;
    const vacuumed: string[] = [];
    const analyzed: string[] = [];
    for (const t of stats) {
      if (!IDENT.test(t.relname)) continue;
      if (t.n_dead_tup > 1000 && t.n_dead_tup > 0.2 * Math.max(1, t.n_live_tup)) {
        await this.prisma.$executeRawUnsafe(`VACUUM (ANALYZE) "${t.relname}"`);
        vacuumed.push(t.relname);
      } else if (t.n_mod_since_analyze > 500 && t.n_mod_since_analyze > 0.1 * Math.max(1, t.n_live_tup)) {
        await this.prisma.$executeRawUnsafe(`ANALYZE "${t.relname}"`);
        analyzed.push(t.relname);
      }
    }
    const invalid = await this.prisma.$queryRaw<{ name: string }[]>`
      SELECT c.relname AS name FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = 'public' AND NOT i.indisvalid`;
    const reindexed: string[] = [];
    for (const { name } of invalid) {
      if (!IDENT.test(name)) continue;
      try {
        await this.prisma.$executeRawUnsafe(`REINDEX INDEX CONCURRENTLY "${name}"`);
        reindexed.push(name);
      } catch (e) {
        this.log.warn(`reindex ${name} failed: ${String(e)}`);
      }
    }
    // suggestions only
    const unusedIndexes = await this.prisma.$queryRaw<{ index: string; table: string; bytes: number }[]>`
      SELECT s.indexrelname AS index, s.relname AS table, pg_relation_size(s.indexrelid)::float8 AS bytes
      FROM pg_stat_user_indexes s JOIN pg_index i ON i.indexrelid = s.indexrelid
      WHERE s.schemaname = 'public' AND s.idx_scan = 0 AND NOT i.indisunique AND NOT i.indisprimary AND pg_relation_size(s.indexrelid) > 1048576
      ORDER BY bytes DESC LIMIT 10`;
    const seqHeavy = stats
      .filter((t) => t.seq_scan > 1000 && t.n_live_tup > 10_000 && t.seq_tup_read / Math.max(1, t.seq_scan) > 5_000 && (t.idx_scan ?? 0) < t.seq_scan)
      .sort((a, b) => b.seq_tup_read - a.seq_tup_read)
      .slice(0, 5)
      .map((t) => ({ table: t.relname, seqScans: t.seq_scan, rowsPerScan: Math.round(t.seq_tup_read / t.seq_scan) }));
    const [{ bytes }] = await this.prisma.$queryRaw<{ bytes: number }[]>`SELECT pg_database_size(current_database())::float8 AS bytes`;
    const largest = [...stats].sort((a, b) => b.bytes - a.bytes).slice(0, 5).map((t) => ({ table: t.relname, mb: Math.round(t.bytes / 1048576) }));

    const totalRemoved = Object.values(removed).reduce((a, b) => a + b, 0);
    const details = { removed, archived, vacuumed, analyzed, reindexed, unusedIndexes, seqHeavy, databaseMb: Math.round(bytes / 1048576), largest, seconds: Math.round((Date.now() - started) / 1000) };
    await this.prisma.opsEvent.create({ data: { kind: 'MAINTENANCE', status: 'DONE', title: `Maintenance: ${totalRemoved} temporary rows removed, ${archived} archived, ${vacuumed.length + analyzed.length} tables tuned`, details } });
    if (reindexed.length) await this.alerts.send(`🛠 rebuilt invalid indexes: ${reindexed.join(', ')}`);
    this.log.log(JSON.stringify(details));
    return details;
  }
}
