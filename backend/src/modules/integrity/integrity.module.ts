import { Body, Controller, Global, HttpCode, Injectable, Inject, Module, Param, ParseUUIDPipe, Post } from '@nestjs/common';
import { ApiBearerAuth, ApiProperty, ApiTags } from '@nestjs/swagger';
import { BanIdentityKind, Prisma } from '@prisma/client';
import { IsString, MaxLength } from 'class-validator';
import { createHmac } from 'node:crypto';
import { ENV, Env } from '../../config/env';
import { AppError, ErrorCode } from '../../common/errors';
import { AuthAdmin, CurrentAdmin, RequirePermissions } from '../../common/http';
import { AuditService, PrismaService } from '../../common/infra';

// ───────────── bans (re-registration block) ─────────────

/**
 * Identifiers of permanently banned accounts are kept only as HMACs, so the
 * list cannot be read back into phone numbers or devices.
 */
@Injectable()
export class BansService {
  constructor(private readonly prisma: PrismaService, @Inject(ENV) private readonly env: Env) {}

  private secret() {
    // Separate secret when configured; otherwise the OTP secret with a domain prefix.
    return this.env.IDENTITY_HMAC_SECRET ?? `ban:${this.env.OTP_HMAC_SECRET}`;
  }

  hash(kind: BanIdentityKind, value: string): string {
    return createHmac('sha256', this.secret()).update(`${kind}:${value.trim()}`).digest('hex');
  }

  async isBanned(kind: BanIdentityKind, value: string, prehashed = false): Promise<boolean> {
    const valueHash = prehashed ? value : this.hash(kind, value);
    return !!(await this.prisma.bannedIdentity.findFirst({ where: { kind, valueHash, liftedAt: null }, select: { id: true } }));
  }

  async assertNotBanned(kind: BanIdentityKind, value: string, prehashed = false) {
    if (await this.isBanned(kind, value, prehashed)) throw new AppError(ErrorCode.ACCOUNT_BANNED);
  }

  /** Permanent ban: the phone number and every device of the account (HMACs) are blocked from signing up again. */
  async banIdentities(tx: Prisma.TransactionClient, userId: string, adminId: string, reason: string) {
    const u = await tx.user.findUniqueOrThrow({ where: { id: userId }, select: { phoneE164: true } });
    const devices = await tx.userSession.findMany({ where: { userId }, select: { deviceId: true }, distinct: ['deviceId'] });
    // devices that survive reinstalling the app (already HMACs)
    const hardware = await tx.$queryRaw<{ value_hash: string }[]>`SELECT DISTINCT value_hash FROM device_links WHERE user_id = ${userId}::uuid AND kind = 'HARDWARE'`;
    const rows: { kind: BanIdentityKind; valueHash: string }[] = [
      { kind: 'PHONE', valueHash: this.hash('PHONE', u.phoneE164) },
      ...devices.filter((d) => d.deviceId).map((d) => ({ kind: 'DEVICE' as const, valueHash: this.hash('DEVICE', d.deviceId) })),
      ...hardware.map((h) => ({ kind: 'DEVICE' as const, valueHash: h.value_hash })),
    ];
    for (const r of rows) {
      const live = await tx.bannedIdentity.findFirst({ where: { kind: r.kind, valueHash: r.valueHash, liftedAt: null }, select: { id: true } });
      if (!live) await tx.bannedIdentity.create({ data: { ...r, userId, reason, createdBy: adminId } });
    }
  }
}

class LiftDto {
  @ApiProperty() @IsString() @MaxLength(300) reason: string;
}

/** Lifting a ban (appeal accepted) — reversible and audited. */
@Injectable()
export class BanAdminService {
  constructor(private readonly prisma: PrismaService, private readonly audit: AuditService) {}

  async liftBan(admin: AuthAdmin, userId: string, dto: LiftDto) {
    await this.prisma.$transaction(async (tx) => {
      await tx.bannedIdentity.updateMany({ where: { userId, liftedAt: null }, data: { liftedAt: new Date(), liftedBy: admin.id } });
      await tx.user.update({ where: { id: userId }, data: { status: 'ACTIVE' } });
      await this.audit.record({ actorType: 'ADMIN', actorId: admin.id, action: 'integrity.lift_ban', entityType: 'user', entityId: userId, reason: dto.reason }, tx);
    });
    return { userId, lifted: true };
  }
}

@ApiTags('admin')
@ApiBearerAuth()
@Controller('v1/admin')
export class IntegrityAdminController {
  constructor(private readonly bans: BanAdminService) {}

  @RequirePermissions('integrity.manage') @Post('users/:id/lift-ban') @HttpCode(200)
  lift(@CurrentAdmin() a: AuthAdmin, @Param('id', ParseUUIDPipe) id: string, @Body() dto: LiftDto) {
    return this.bans.liftBan(a, id, dto);
  }
}

@Global()
@Module({
  controllers: [IntegrityAdminController],
  providers: [BansService, BanAdminService],
  exports: [BansService],
})
export class IntegrityModule {}
