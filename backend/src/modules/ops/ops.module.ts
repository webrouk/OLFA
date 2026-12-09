import { BullModule } from '@nestjs/bullmq';
import { Controller, Get, HttpCode, Module, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiPropertyOptional, ApiTags } from '@nestjs/swagger';
import { InjectQueue } from '@nestjs/bullmq';
import { Queue } from 'bullmq';
import { IsIn, IsOptional } from 'class-validator';
import { AuthAdmin, CurrentAdmin, RequirePermissions } from '../../common/http';
import { PrismaService } from '../../common/infra';
import { MediaModule } from '../media/media.module';
import { AlertsService } from './alerts.service';
import { HealthService } from './health.service';
import { QUEUES } from './schedules';
import { TriageService } from './triage.service';

class CasesQuery {
  @ApiPropertyOptional({ enum: ['OPEN', 'CLOSED'] }) @IsOptional() @IsIn(['OPEN', 'CLOSED']) status?: string;
  @ApiPropertyOptional({ enum: ['LOW', 'MEDIUM', 'HIGH', 'CRITICAL'] }) @IsOptional() @IsIn(['LOW', 'MEDIUM', 'HIGH', 'CRITICAL']) severity?: string;
  @ApiPropertyOptional({ enum: ['true', 'false'] }) @IsOptional() @IsIn(['true', 'false']) mine?: string;
}

@ApiTags('admin')
@ApiBearerAuth()
@Controller('v1/admin/ops')
export class OpsAdminController {
  constructor(
    private readonly health: HealthService,
    private readonly triage: TriageService,
    private readonly prisma: PrismaService,
    @InjectQueue(QUEUES.ops) private readonly opsQueue: Queue,
  ) {}

  /** Live checks, open incidents, recent operations (maintenance, reports, restarts), server errors of the last 24 h. */
  @RequirePermissions('settings.manage') @Get('health')
  async status() {
    const since = new Date(Date.now() - 86_400_000);
    const [live, incidents, events, errors] = await Promise.all([
      this.health.collect(),
      this.prisma.opsEvent.findMany({ where: { kind: 'INCIDENT', OR: [{ status: 'OPEN' }, { startedAt: { gte: new Date(Date.now() - 7 * 86_400_000) } }] }, orderBy: { startedAt: 'desc' }, take: 30 }),
      this.prisma.opsEvent.findMany({ where: { kind: { in: ['MAINTENANCE', 'REPORT', 'RESTART'] } }, orderBy: { startedAt: 'desc' }, take: 15 }),
      this.prisma.errorEvent.groupBy({ by: ['fingerprint', 'route', 'message'], where: { hour: { gte: since } }, _sum: { count: true }, _max: { lastSeen: true }, orderBy: { _sum: { count: 'desc' } }, take: 20 }),
    ]);
    return { live, incidents, events, errors: errors.map((e) => ({ route: e.route, message: e.message, count: e._sum.count ?? 0, lastSeen: e._max.lastSeen })) };
  }

  /** Run maintenance now (otherwise nightly at 03:17 UTC). */
  @RequirePermissions('settings.manage') @Post('maintenance/run') @HttpCode(202)
  async runMaintenance() {
    await this.opsQueue.add('maintenance', {}, { jobId: `maintenance-manual-${Math.floor(Date.now() / 600_000)}`, removeOnComplete: 10 });
    return { queued: true };
  }

  /** The complaints queue — tickets, reports and disputes this admin may handle, most urgent first. */
  @RequirePermissions() @Get('cases')
  cases(@CurrentAdmin() a: AuthAdmin, @Query() q: CasesQuery) {
    return this.triage.list(a.permissions, { ...q, adminId: a.id });
  }

  @RequirePermissions() @Post('cases/:id/take') @HttpCode(200)
  take(@CurrentAdmin() a: AuthAdmin, @Param('id', ParseUUIDPipe) id: string) {
    return this.triage.take(a.id, a.permissions, id);
  }
}

@Module({
  imports: [MediaModule, BullModule.registerQueue({ name: QUEUES.media }, { name: QUEUES.retention }, { name: QUEUES.automation }, { name: QUEUES.ops })],
  controllers: [OpsAdminController],
  providers: [HealthService, TriageService, AlertsService],
  exports: [TriageService, HealthService],
})
export class OpsModule {}
