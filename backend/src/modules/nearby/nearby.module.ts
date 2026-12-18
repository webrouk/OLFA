import { Body, Controller, Delete, Get, HttpCode, Inject, Injectable, Module, Post } from '@nestjs/common';
import { ApiBearerAuth, ApiProperty, ApiPropertyOptional, ApiTags } from '@nestjs/swagger';
import { IsBoolean, IsIn, IsNumber, IsOptional, IsString, Length, Max, Min } from 'class-validator';
import { ENV, Env } from '../../config/env';
import { clampRadius, connectLink, distanceBand, openToken, pickBumpPartner, sealToken, tokenFromLink, tokenKey, type TokenPurpose } from '../../domain/nearby';
import { AppError, ErrorCode } from '../../common/errors';
import { AuthUser, CurrentUser, MembersOnly, RateLimit } from '../../common/http';
import { PrismaService, SettingsService } from '../../common/infra';
import { profileInclude, toPublicProfile } from '../profiles/profile.mapper';
import { MatchingModule } from '../matching/matching.module';
import { MatchingService } from '../matching/matching.service';
import { RequestsModule, RequestsService } from '../requests/requests.module';

class PresenceDto {
  @ApiProperty({ enum: ['VISIBLE', 'ANONYMOUS'] }) @IsIn(['VISIBLE', 'ANONYMOUS']) mode!: 'VISIBLE' | 'ANONYMOUS';
  @ApiProperty() @IsNumber() @Min(-90) @Max(90) lat!: number;
  @ApiProperty() @IsNumber() @Min(-180) @Max(180) lng!: number;
  @ApiPropertyOptional() @IsOptional() @IsNumber() @Min(0) @Max(1000) accuracyM?: number;
  @ApiPropertyOptional({ description: 'true when the OS says the position is mocked' }) @IsOptional() @IsBoolean() mocked?: boolean;
}
class BumpDto {
  @ApiProperty() @IsNumber() @Min(-90) @Max(90) lat!: number;
  @ApiProperty() @IsNumber() @Min(-180) @Max(180) lng!: number;
}
class ResolveDto {
  @ApiProperty({ description: 'scanned link (https://meetedia.com/c/…) or the code itself' }) @IsString() @Length(20, 600) code!: string;
}
class NearbyRequestDto {
  @ApiProperty() @IsString() @Length(20, 600) handle!: string;
  @ApiProperty({ minLength: 2, maxLength: 300 }) @IsString() @Length(2, 300) body!: string;
  @ApiProperty() @IsBoolean() anonymous!: boolean;
  @ApiProperty({ enum: ['NEARBY', 'QR', 'BUMP'] }) @IsIn(['NEARBY', 'QR', 'BUMP']) source!: 'NEARBY' | 'QR' | 'BUMP';
}

const HANDLE_TTL_MS = 20 * 60_000;
const CODE_TTL_MS = 10 * 60_000;

/**
 * "People nearby" (v0.69) — opt-in, short-lived, coarse.
 *  - a position exists on the server only while the member has Nearby open (default 15 min);
 *  - nobody ever receives coordinates or a metre figure — only "< 100 / 250 / 500 m";
 *  - people are addressed by opaque encrypted handles bound to the viewer, never by user id;
 *  - an anonymous person is listed without name or photo, and stays anonymous in the chat
 *    until they choose to reveal themselves;
 *  - hidden members are not listed and cannot scan.
 */
@Injectable()
export class NearbyService {
  private readonly key: Buffer;
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly matching: MatchingService,
    private readonly requests: RequestsService,
    @Inject(ENV) private readonly env: Env,
  ) {
    this.key = tokenKey(env.MAP_HMAC_SECRET ?? env.OTP_HMAC_SECRET);
  }

  private handle(purpose: TokenPurpose, userId: string, ttl: number, viewerId = '') {
    return sealToken(this.key, purpose, userId, Date.now() + ttl, viewerId);
  }

  async presence(userId: string, dto: PresenceDto) {
    if (dto.mocked) throw new AppError(ErrorCode.VALIDATION, 'Mock locations are not accepted');
    if (dto.lat === 0 && dto.lng === 0) throw new AppError(ErrorCode.VALIDATION);
    const ok = await this.prisma.user.findFirst({ where: { id: userId, status: 'ACTIVE', deletedAt: null, frozenAt: null, profile: { isNot: null } }, select: { id: true } });
    if (!ok) throw new AppError(ErrorCode.ACCOUNT_NOT_ACTIVE);
    const minutes = await this.settings.get('nearby.presenceMinutes', 15);
    const expiresAt = new Date(Date.now() + minutes * 60_000);
    const data = { mode: dto.mode, latitude: dto.lat, longitude: dto.lng, accuracyM: dto.accuracyM != null ? Math.round(dto.accuracyM) : null, updatedAt: new Date(), expiresAt };
    await this.prisma.nearbyPresence.upsert({ where: { userId }, create: { userId, ...data }, update: data });
    return { mode: dto.mode, expiresAt };
  }

  /** Leave Nearby: the position is deleted at once. */
  async hide(userId: string) {
    await this.prisma.nearbyPresence.deleteMany({ where: { userId } });
    return { mode: 'HIDDEN' as const };
  }

  private async myPresence(userId: string) {
    const p = await this.prisma.nearbyPresence.findFirst({ where: { userId, expiresAt: { gt: new Date() } } });
    if (!p) throw new AppError(ErrorCode.FORBIDDEN, 'Turn on Nearby first');
    return p;
  }

  private async card(userId: string, mode: 'VISIBLE' | 'ANONYMOUS') {
    if (mode === 'ANONYMOUS') return null;
    const u = await this.prisma.user.findUnique({ where: { id: userId }, include: profileInclude });
    if (!u?.profile) return null;
    const p = toPublicProfile(u, this.env.CDN_BASE_URL, { matched: false });
    return { displayName: p.displayName, age: p.age, photos: p.photos.slice(0, 1) };
  }

  async scan(userId: string) {
    await this.myPresence(userId);
    const radius = clampRadius(await this.settings.get('nearby.radiusM', 500));
    const rows = await this.prisma.$queryRaw<{ user_id: string; mode: string; distance_m: number }[]>`
      SELECT user_id, mode, distance_m FROM olfa_nearby_people(${userId}::uuid, ${radius}::int, 60::int)`;
    const items = (
      await Promise.all(
        rows.map(async (r) => {
          const band = distanceBand(r.distance_m);
          if (!band) return null;
          const mode = r.mode === 'ANONYMOUS' ? 'ANONYMOUS' : 'VISIBLE';
          return { handle: this.handle('n', r.user_id, HANDLE_TTL_MS, userId), mode, band, profile: await this.card(r.user_id, mode) };
        }),
      )
    ).filter((x): x is NonNullable<typeof x> => !!x);
    items.sort((x, y) => x.band - y.band);
    return { radiusM: radius, items };
  }

  /** My QR: a short-lived encrypted link. */
  code(userId: string) {
    const token = this.handle('c', userId, CODE_TTL_MS);
    return { token, link: connectLink(token), expiresAt: new Date(Date.now() + CODE_TTL_MS) };
  }

  private async target(viewerId: string, targetId: string) {
    if (targetId === viewerId) throw new AppError(ErrorCode.VALIDATION);
    const pair = await this.matching.pairCheck(viewerId, targetId);
    if (!pair.compatible) throw new AppError(ErrorCode.NOT_ELIGIBLE, 'Outside mutual preferences');
    return targetId;
  }

  /** A scanned code → an addressable handle and a small card of the person. */
  async resolve(userId: string, codeOrLink: string) {
    const token = tokenFromLink(codeOrLink);
    const target = token ? openToken(this.key, 'c', token, Date.now()) : null;
    if (!target) throw new AppError(ErrorCode.NOT_FOUND, 'This code is not valid or has expired');
    await this.target(userId, target);
    return { handle: this.handle('n', target, HANDLE_TTL_MS, userId), profile: await this.card(target, 'VISIBLE') };
  }

  /** "Tap the phones": record this moment, then try to pair it. */
  async bump(userId: string, lat: number, lng: number) {
    await this.prisma.nearbyBump.create({ data: { userId, latitude: lat, longitude: lng } });
    return this.bumpResult(userId);
  }

  async bumpResult(userId: string) {
    const mine = await this.prisma.nearbyBump.findFirst({ where: { userId, createdAt: { gt: new Date(Date.now() - 10_000) } }, orderBy: { createdAt: 'desc' } });
    if (!mine) return { paired: false as const };
    const others = await this.prisma.nearbyBump.findMany({ where: { userId: { not: userId }, createdAt: { gt: new Date(mine.createdAt.getTime() - 4000), lt: new Date(mine.createdAt.getTime() + 4000) } }, take: 50 });
    const partner = pickBumpPartner(
      { userId, lat: mine.latitude, lng: mine.longitude, at: mine.createdAt.getTime() },
      others.map((o) => ({ userId: o.userId, lat: o.latitude, lng: o.longitude, at: o.createdAt.getTime() })),
    );
    if (!partner) return { paired: false as const };
    try {
      await this.target(userId, partner);
    } catch {
      return { paired: false as const }; // not eligible for each other: look the same as "nobody found"
    }
    return { paired: true as const, handle: this.handle('n', partner, HANDLE_TTL_MS, userId), profile: await this.card(partner, 'VISIBLE') };
  }

  /** A message request to someone found nearby / by QR / by bump. */
  async request(userId: string, dto: NearbyRequestDto) {
    const target = openToken(this.key, 'n', dto.handle, Date.now(), userId);
    if (!target) throw new AppError(ErrorCode.NOT_FOUND, 'This person is no longer nearby');
    await this.target(userId, target);
    if (dto.source === 'NEARBY') {
      // must still be inside the radius: the list may be minutes old
      await this.myPresence(userId);
      const rows = await this.prisma.$queryRaw<{ user_id: string }[]>`
        SELECT user_id FROM olfa_nearby_people(${userId}::uuid, ${clampRadius(await this.settings.get('nearby.radiusM', 500))}::int, 200::int)`;
      if (!rows.some((r) => r.user_id === target)) throw new AppError(ErrorCode.NOT_FOUND, 'This person is no longer nearby');
    }
    return this.requests.create(userId, target, dto.source, dto.body, dto.anonymous);
  }

  /** Worker: positions leave the database as soon as they expire. */
  async purge() {
    const [p, b] = await Promise.all([
      this.prisma.nearbyPresence.deleteMany({ where: { expiresAt: { lt: new Date() } } }),
      this.prisma.nearbyBump.deleteMany({ where: { createdAt: { lt: new Date(Date.now() - 86_400_000) } } }),
    ]);
    return { presences: p.count, bumps: b.count };
  }
}

@ApiTags('nearby')
@ApiBearerAuth()
@MembersOnly()
@Controller('v1')
export class NearbyController {
  constructor(private readonly nearby: NearbyService) {}

  @Post('nearby/presence') @HttpCode(200) @RateLimit(60, 3600)
  presence(@CurrentUser() u: AuthUser, @Body() dto: PresenceDto) { return this.nearby.presence(u.id, dto); }

  @Delete('nearby/presence') @HttpCode(200) @RateLimit(60, 3600)
  hide(@CurrentUser() u: AuthUser) { return this.nearby.hide(u.id); }

  @Get('nearby') @RateLimit(180, 3600)
  scan(@CurrentUser() u: AuthUser) { return this.nearby.scan(u.id); }

  @Get('nearby/code') @RateLimit(60, 3600)
  code(@CurrentUser() u: AuthUser) { return this.nearby.code(u.id); }

  @Post('nearby/resolve') @HttpCode(200) @RateLimit(60, 3600)
  resolve(@CurrentUser() u: AuthUser, @Body() dto: ResolveDto) { return this.nearby.resolve(u.id, dto.code); }

  @Post('nearby/bump') @HttpCode(200) @RateLimit(30, 3600)
  bump(@CurrentUser() u: AuthUser, @Body() dto: BumpDto) { return this.nearby.bump(u.id, dto.lat, dto.lng); }

  @Get('nearby/bump') @RateLimit(120, 3600)
  bumpResult(@CurrentUser() u: AuthUser) { return this.nearby.bumpResult(u.id); }

  @Post('nearby/requests') @HttpCode(200) @RateLimit(30, 3600)
  request(@CurrentUser() u: AuthUser, @Body() dto: NearbyRequestDto) { return this.nearby.request(u.id, dto); }
}

@Module({ imports: [MatchingModule, RequestsModule], controllers: [NearbyController], providers: [NearbyService], exports: [NearbyService] })
export class NearbyModule {}
