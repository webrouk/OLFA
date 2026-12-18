import { OpsModule } from '../ops/ops.module';
import { TriageService } from '../ops/triage.service';
import { Body, Controller, Delete, Get, HttpCode, Injectable, Module, Param, ParseUUIDPipe, Post } from '@nestjs/common';
import { ApiBearerAuth, ApiProperty, ApiPropertyOptional, ApiTags } from '@nestjs/swagger';
import { ReportReason, ReportTarget } from '@prisma/client';
import { IsBoolean, IsEnum, IsOptional, IsString, IsUUID, MaxLength } from 'class-validator';
import { AppError, ErrorCode } from '../../common/errors';
import { AllowPending, AuthUser, CurrentUser, RateLimit } from '../../common/http';
import { AuditService, MessageCipher, PrismaService } from '../../common/infra';

class BlockDto {
  @ApiProperty() @IsUUID() userId: string;
}

class ReportDto {
  @ApiProperty() @IsUUID() userId: string;
  @ApiProperty({ enum: ReportReason }) @IsEnum(ReportReason) reason: ReportReason;
  @ApiPropertyOptional({ enum: ReportTarget }) @IsOptional() @IsEnum(ReportTarget) targetType?: ReportTarget;
  @ApiPropertyOptional() @IsOptional() @IsUUID() targetId?: string;
  @ApiPropertyOptional() @IsOptional() @IsString() @MaxLength(1000) details?: string;
  @ApiPropertyOptional({ default: true }) @IsOptional() @IsBoolean() block?: boolean;
}

const PRIORITY: Partial<Record<ReportReason, number>> = { UNDERAGE: 100, HARASSMENT: 80, SPAM_SCAM: 60, INAPPROPRIATE_PHOTO: 50, FAKE_PROFILE: 40 };

@Injectable()
export class SafetyService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly cipher: MessageCipher,
    private readonly triage: TriageService,
  ) {}

  /**
   * Blocking hides both users from each other everywhere — Explore, likes, viewers,
   * profiles, chats — and closes their match for good, an unmatched chat too
   * (the database trigger olfa_block_cascade also declines a pending re-match,
   * whatever path created the block).
   */
  async block(userId: string, targetId: string) {
    if (userId === targetId) throw new AppError(ErrorCode.VALIDATION);
    const [a, b] = [userId, targetId].sort();
    await this.prisma.$transaction([
      this.prisma.blockedUser.upsert({ where: { blockerId_blockedId: { blockerId: userId, blockedId: targetId } }, create: { blockerId: userId, blockedId: targetId }, update: {} }),
      this.prisma.match.updateMany({ where: { userAId: a, userBId: b, status: { in: ['ACTIVE', 'UNMATCHED'] } }, data: { status: 'BLOCKED', endedAt: new Date(), endedBy: userId } }),
    ]);
    await this.audit.record({ actorType: 'USER', actorId: userId, action: 'user.block', entityType: 'user', entityId: targetId });
  }

  async unblock(userId: string, targetId: string) {
    await this.prisma.blockedUser.deleteMany({ where: { blockerId: userId, blockedId: targetId } });
  }

  list(userId: string) {
    return this.prisma.blockedUser.findMany({
      where: { blockerId: userId },
      select: { createdAt: true, blocked: { select: { id: true, profile: { select: { displayName: true } } } } },
      orderBy: { createdAt: 'desc' },
    });
  }

  /** Reports land in the moderation queue (admin dashboard), prioritised by reason. */
  async report(userId: string, dto: ReportDto) {
    if (userId === dto.userId) throw new AppError(ErrorCode.VALIDATION);
    const target = await this.prisma.user.findUnique({ where: { id: dto.userId }, select: { id: true } });
    if (!target) throw new AppError(ErrorCode.NOT_FOUND);
    // A reported message must be one the reported person sent in a chat the reporter is part of;
    // its text is snapshotted so moderators see it even if it is deleted later.
    let details = dto.details;
    if (dto.targetType === 'MESSAGE') {
      if (!dto.targetId) throw new AppError(ErrorCode.VALIDATION, 'targetId (message id) is required');
      const m = await this.prisma.message.findFirst({
        where: { id: dto.targetId, senderId: dto.userId, conversation: { members: { some: { userId } } } },
        select: { body: true, type: true, createdAt: true, conversationId: true },
      });
      if (!m) throw new AppError(ErrorCode.NOT_FOUND);
      // the reported text is opened and kept in the report for the moderators (only the reported message)
      details = [`[${m.type} · ${m.createdAt.toISOString()}] ${this.cipher.open(m.conversationId, dto.userId, m.body)}`.slice(0, 600), dto.details].filter(Boolean).join('\n— ').slice(0, 1000);
    }
    const recent = await this.prisma.report.findFirst({
      where: { reporterId: userId, reportedUserId: dto.userId, targetType: dto.targetType ?? 'USER', targetId: dto.targetId ?? null, createdAt: { gt: new Date(Date.now() - 86_400_000) } },
    });
    const report = recent ?? (await this.prisma.report.create({
      data: { reporterId: userId, reportedUserId: dto.userId, reason: dto.reason, targetType: dto.targetType ?? 'USER', targetId: dto.targetId, details, priority: PRIORITY[dto.reason] ?? 10 },
    }));
    if (!recent) await this.triage.onReport(report.id).catch(() => undefined); // severity + SLA + reviewer; critical ones alert the team
    if (dto.block ?? true) await this.block(userId, dto.userId);
    await this.audit.record({ actorType: 'USER', actorId: userId, action: 'report.create', entityType: 'user', entityId: dto.userId, after: { reason: dto.reason, reportId: report.id } });
    return { reportId: report.id, blocked: dto.block ?? true };
  }
}

@ApiTags('safety')
@ApiBearerAuth()
@Controller('v1')
export class SafetyController {
  constructor(private readonly safety: SafetyService) {}

  @AllowPending() @Get('blocks')
  list(@CurrentUser() u: AuthUser) {
    return this.safety.list(u.id);
  }

  @AllowPending() @RateLimit(60, 3600) @Post('blocks') @HttpCode(204)
  async block(@CurrentUser() u: AuthUser, @Body() dto: BlockDto) {
    await this.safety.block(u.id, dto.userId);
  }

  @AllowPending() @Delete('blocks/:userId') @HttpCode(204)
  async unblock(@CurrentUser() u: AuthUser, @Param('userId', ParseUUIDPipe) id: string) {
    await this.safety.unblock(u.id, id);
  }

  @AllowPending() @RateLimit(20, 3600) @Post('reports')
  report(@CurrentUser() u: AuthUser, @Body() dto: ReportDto) {
    return this.safety.report(u.id, dto);
  }
}

@Module({ imports: [OpsModule], controllers: [SafetyController], providers: [SafetyService] })
export class SafetyModule {}
