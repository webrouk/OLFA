import { Body, Controller, Get, HttpCode, Inject, Injectable, Module, Put } from '@nestjs/common';
import { ApiBearerAuth, ApiProperty, ApiTags } from '@nestjs/swagger';
import { IsIn } from 'class-validator';
import { ENV, Env } from '../../config/env';
import { AllowPending, AuthUser, CurrentUser, MembersOnly, RateLimit } from '../../common/http';
import { AuditService, PrismaService, SettingsService } from '../../common/infra';
import { approximatePoint, cellCentre } from '../../domain/people-map';
import { MapVisibility, privacyOf } from '../../domain/privacy';
import { publicDistanceKm } from '../../domain/proximity';
import { profileInclude, toPublicProfile } from '../profiles/profile.mapper';

class MapVisibilityDto {
  @ApiProperty({ enum: ['HIDDEN', 'NEARBY', 'MAP'] }) @IsIn(['HIDDEN', 'NEARBY', 'MAP']) visibility: MapVisibility;
}

type Row = { user_id: string; visibility: MapVisibility; distance_km: number; latitude: number; longitude: number };

/**
 * The Map tab (in place of consultations). Members choose how people near them
 * see them: HIDDEN · NEARBY (a rounded distance in the "Nearby" list) · MAP (also
 * a point in an approximate ~2 km area, see domain/people-map.ts). Coordinates
 * never leave the server as stored: only generalised points and rounded distances.
 */
@Injectable()
export class MapService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly audit: AuditService,
    @Inject(ENV) private readonly env: Env,
  ) {}

  private secret() {
    return this.env.MAP_HMAC_SECRET ?? `map:${this.env.OTP_HMAC_SECRET}`;
  }

  async people(viewerId: string) {
    const [me, privRow] = await Promise.all([
      this.prisma.userProfile.findUnique({ where: { userId: viewerId }, select: { latitude: true, longitude: true } }),
      this.prisma.userPrivacySettings.findUnique({ where: { userId: viewerId } }),
    ]);
    const viewer = privacyOf(privRow);
    const [radiusKm, maxPeople, cellKm, maxAgeDays, minPhotos] = await Promise.all([
      this.settings.get('map.radiusKm', 50),
      this.settings.get('map.maxPeople', 150),
      this.settings.get('map.cellKm', 2),
      this.settings.get('map.maxLocationAgeDays', 30),
      this.settings.get('profile.minPhotos', 2),
    ]);
    const base = { visibility: viewer.mapVisibility, radiusKm, cellKm };
    if (me?.latitude == null || me.longitude == null) return { ...base, located: false, centre: null, pins: [], nearby: [] };

    const rows = await this.prisma.$queryRaw<Row[]>`
      SELECT user_id, visibility, distance_km, latitude, longitude FROM olfa_map_people(${viewerId}::uuid, ${radiusKm}::int, ${maxPeople}::int, ${minPhotos}::int, ${maxAgeDays}::int)`;
    const users = await this.prisma.user.findMany({ where: { id: { in: rows.map((r) => r.user_id) } }, include: profileInclude });
    const byId = new Map(users.map((u) => [u.id, u]));
    const nearby: Array<ReturnType<typeof toPublicProfile> & { onMap: boolean }> = [];
    const pins: Array<{ id: string; lat: number; lng: number }> = [];
    for (const r of rows) {
      const u = byId.get(r.user_id);
      if (!u?.profile) continue;
      const profile = toPublicProfile(u, this.env.CDN_BASE_URL, { viewer, distanceKm: publicDistanceKm(r.distance_km, u.profile.showLocation) });
      nearby.push({ ...profile, onMap: r.visibility === 'MAP' });
      if (r.visibility === 'MAP') pins.push({ id: r.user_id, ...approximatePoint(this.secret(), r.user_id, Number(r.latitude), Number(r.longitude), cellKm) });
    }
    return { ...base, located: true, centre: cellCentre(Number(me.latitude), Number(me.longitude), cellKm), pins, nearby };
  }

  async setVisibility(userId: string, visibility: MapVisibility) {
    await this.prisma.userPrivacySettings.upsert({ where: { userId }, create: { userId, mapVisibility: visibility }, update: { mapVisibility: visibility } });
    await this.audit.record({ actorType: 'USER', actorId: userId, action: 'privacy.map_visibility', entityType: 'user', entityId: userId, after: { visibility } });
    return { visibility };
  }
}

@ApiTags('map')
@ApiBearerAuth()
@Controller('v1')
export class MapController {
  constructor(private readonly map: MapService) {}

  /** People near me: points (approximate areas) for those on the map, and the Nearby list (rounded distances). */
  @MembersOnly() @RateLimit(240, 3600) @Get('map/people')
  people(@CurrentUser() u: AuthUser) {
    return this.map.people(u.id);
  }

  /** Hidden · nearby only · on the map — from the map itself or from Privacy. */
  @AllowPending() @RateLimit(60, 3600) @Put('me/map-visibility') @HttpCode(200)
  setVisibility(@CurrentUser() u: AuthUser, @Body() dto: MapVisibilityDto) {
    return this.map.setVisibility(u.id, dto.visibility);
  }
}

@Module({ controllers: [MapController], providers: [MapService] })
export class MapModule {}
