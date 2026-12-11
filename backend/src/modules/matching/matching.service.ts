import { Inject, Injectable } from '@nestjs/common';
import { EducationLevel, MaritalStatus, Prisma } from '@prisma/client';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { ENV, Env } from '../../config/env';
import { AppError, ErrorCode } from '../../common/errors';
import { PrismaService, SettingsService } from '../../common/infra';
import { applyExposure } from '../../domain/boosts';
import { compatibility, DEFAULT_WEIGHTS, Member, mutuallyCompatible, parseWeights, rankCandidates, religionAccepted, Weights } from '../../domain/matching';
import { dayWindow } from '../../domain/quota-period';
import { defaultInterest, InterestedIn, mixByGender, poolSplit } from '../../domain/gender-mix';
import { ageOn } from '../../domain/security';
import { isQualifiedSect } from '../../domain/reference';
import ref from '../../reference/reference.json';
import { discoveryScope, publicDistanceKm, sortNearest } from '../../domain/proximity';
import { privacyOf } from '../../domain/privacy';
import { profileInclude, toPublicProfile } from '../profiles/profile.mapper';
import { EntitlementsService } from '../quotas/quotas.module';

const CANDIDATES_SQL = readFileSync(join(__dirname, 'sql', 'candidates.sql'), 'utf8');

export interface DiscoveryFilters {
  limit: number;
  ageMin?: number;
  ageMax?: number;
  countryCode?: string;
  /** Premium: several countries at once (each ISO 3166-1 alpha-2). */
  countryCodes?: string[];
  /** Premium: Arabic-, English-, French- or Spanish-speaking countries (shared/reference/country_language_groups.tsv). */
  countryGroups?: string[];
  city?: string;
  interests?: string[];
  // paid
  maritalStatuses?: MaritalStatus[];
  educations?: EducationLevel[];
  occupation?: string;
  nationality?: string;
  /** Free for every plan: religion and, under it, sects ("religion.sect"). */
  religions?: string[];
  sects?: string[];
  /** Free for every plan; never part of the compatibility score. */
  ethnicities?: string[];
  /** Height / weight ranges; members who left them empty are excluded only when a range is set. */
  heightMin?: number;
  heightMax?: number;
  weightMin?: number;
  weightMax?: number;
  minCompatibility?: number;
  sort?: 'nearest' | 'best';
  /** Free for every plan: regions (ISO 3166-2) of the searched country. */
  regions?: string[];
  /** Free for every plan: speaks at least one of these languages. */
  languages?: string[];
  /** Free for every plan: religiosity levels (only members who shared theirs, with consent). */
  religiosity?: string[];
  /** Paid: occupation categories. */
  occupationCategories?: string[];
}

/**
 * The searcher's filters as the JSON object candidates.sql reads ($12): only
 * the filters actually set, so an unused filter costs nothing. They run inside
 * the SQL, before the pool limit, so a narrow filter finds every match (the
 * TypeScript checks after the query stay as a second line of defence).
 */
export function searchFilterJson(f: DiscoveryFilters): Record<string, unknown> {
  const o: Record<string, unknown> = {};
  const list = (k: string, v?: readonly string[]) => {
    if (v?.length) o[k] = [...v];
  };
  if (f.nationality) o.nationality = f.nationality;
  list('maritalStatuses', f.maritalStatuses);
  list('educations', f.educations);
  if (f.occupation) o.occupation = f.occupation;
  if (f.city?.trim()) o.city = f.city.trim();
  list('ethnicities', f.ethnicities);
  list('regions', f.regions);
  list('languages', f.languages);
  list('religiosity', f.religiosity);
  list('occupationCategories', f.occupationCategories);
  list('religions', f.religions);
  list('sects', f.sects);
  list('interests', f.interests);
  for (const k of ['heightMin', 'heightMax', 'weightMin', 'weightMax'] as const) if (f[k] != null) o[k] = f[k];
  return o;
}

/** Inclusive range check; an empty value fails only when a bound is set. */
export function inRange(v: number | null | undefined, min?: number, max?: number): boolean {
  if (min == null && max == null) return true;
  if (v == null) return false;
  return (min == null || v >= min) && (max == null || v <= max);
}

export function usesPaidFilters(f: DiscoveryFilters, basicInterests: Set<string>): boolean {
  return (
    !!f.maritalStatuses?.length ||
    !!f.educations?.length ||
    !!f.occupation ||
    !!f.occupationCategories?.length ||
    !!f.nationality ||
    f.minCompatibility != null ||
    (f.interests?.length ?? 0) > 1 ||
    (f.interests ?? []).some((k) => !basicInterests.has(k))
  );
}

type CandidateRow = {
  id: string;
  birth_date: Date;
  gender: Member['profile']['gender'];
  country_code: string;
  city: string;
  marital_status: Member['profile']['maritalStatus'];
  education: Member['profile']['education'];
  occupation: string;
  marriage_timeline: Member['profile']['marriageTimeline'];
  has_children: boolean | null;
  wants_children: boolean | null;
  smoking: boolean | null;
  willing_to_relocate: boolean | null;
  age_min: number;
  age_max: number;
  same_country_only: boolean;
  country_codes: string[];
  cities: string[];
  marital_statuses: MaritalStatus[];
  education_levels: EducationLevel[];
  occupations: string[];
  pref_wants_children: boolean | null;
  interests: string[];
  nationality: string | null;
  height_cm: number | null;
  weight_kg: number | null;
  religion: string | null;
  sect: string | null;
  ethnicity: string | null;
  boosted: boolean;
  pref_religions: string[];
  pref_sects: string[];
  show_location: boolean;
  distance_km: number | null;
  map_visibility: 'HIDDEN' | 'NEARBY' | 'MAP';
};

/** Internal callers (daily picks, new-member audience) — never the public endpoint. */
export interface DiscoverOptions {
  /** leave these members out (e.g. picked within the rotation window) */
  exclude?: ReadonlySet<string>;
  /** false: don't record the results as "shown" in Discover */
  record?: boolean;
  /** override matching.shownCooldownHours (0 = also people shown recently) */
  cooldownHours?: number;
}

@Injectable()
export class MatchingService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: SettingsService,
    private readonly entitlements: EntitlementsService,
    @Inject(ENV) private readonly env: Env,
  ) {}

  async weights(): Promise<Weights> {
    try {
      return parseWeights(await this.settings.get<unknown>('matching.weights', DEFAULT_WEIGHTS));
    } catch {
      return DEFAULT_WEIGHTS; // never let a bad admin value break discovery
    }
  }

  /** Loads a user as a matching Member (profile + preferences + interests). */
  async member(userId: string): Promise<Member | null> {
    const u = await this.prisma.user.findUnique({
      where: { id: userId },
      select: { profile: true, preferences: true, interests: { select: { interest: { select: { key: true } } } } },
    });
    if (!u?.profile || !u.preferences) return null;
    const p = u.profile;
    const pr = u.preferences;
    return {
      profile: {
        id: userId,
        gender: p.gender,
        age: ageOn(p.birthDate, new Date()),
        countryCode: p.countryCode,
        city: p.city,
        maritalStatus: p.maritalStatus,
        education: p.education,
        occupation: p.occupation,
        interests: u.interests.map((i) => i.interest.key),
        marriageTimeline: p.marriageTimeline,
        hasChildren: p.hasChildren,
        wantsChildren: p.wantsChildren,
        smoking: p.smoking,
        willingToRelocate: p.willingToRelocate,
        religion: p.religion,
        sect: p.sect,
      },
      prefs: {
        ageMin: pr.ageMin,
        ageMax: pr.ageMax,
        sameCountryOnly: pr.sameCountryOnly,
        countryCodes: pr.countryCodes,
        cities: pr.cities,
        maritalStatuses: pr.maritalStatuses,
        educationLevels: pr.educationLevels,
        occupations: pr.occupations,
        wantsChildren: pr.wantsChildren,
        religions: pr.religions,
        sects: pr.sects,
      },
    };
  }

  /** Used by the like flow: preference check + score for the match row. */
  async pairCheck(a: string, b: string): Promise<{ compatible: boolean; score: number }> {
    const [ma, mb] = await Promise.all([this.member(a), this.member(b)]);
    if (!ma || !mb) return { compatible: false, score: 0 };
    return { compatible: mutuallyCompatible(ma, mb), score: compatibility(ma, mb, await this.weights()).score };
  }

  /**
   * Discovery: SQL coarse filter → mutual hard filters → score → rank →
   * de-duplicate → record "shown" → public profiles.
   */
  async discover(viewerId: string, f: DiscoveryFilters, opts: DiscoverOptions = {}) {
    const viewer = await this.member(viewerId);
    if (!viewer) throw new AppError(ErrorCode.VALIDATION, 'Complete your profile first');
    if ((f.sects ?? []).some((x) => !isQualifiedSect(x) || ((f.religions?.length ?? 0) > 0 && !f.religions!.includes(x.split('.')[0])))) {
      throw new AppError(ErrorCode.VALIDATION, 'Each sect must belong to one of the chosen religions');
    }

    const ent = await this.entitlements.forUser(viewerId);
    const basic = new Set((await this.prisma.interest.findMany({ where: { isBasic: true }, select: { key: true } })).map((i) => i.key));
    if (usesPaidFilters(f, basic) && !ent.advancedFilters) throw new AppError(ErrorCode.ENTITLEMENT_REQUIRED, 'Advanced filters require Premium', { feature: 'advancedFilters' });

    // Requested filters can only narrow the user's saved preferences.
    const ageMin = Math.max(viewer.prefs.ageMin, f.ageMin ?? 18);
    const ageMax = Math.min(viewer.prefs.ageMax, f.ageMax ?? 99);
    if (ageMin > ageMax) return { items: [], weightsVersion: (await this.weights()).version };
    const today = new Date();
    const yearsAgo = (n: number, extraDay = 0) => new Date(Date.UTC(today.getUTCFullYear() - n, today.getUTCMonth(), today.getUTCDate() + extraDay));
    const minBirth = yearsAgo(ageMax + 1, 1); // oldest allowed
    const maxBirth = yearsAgo(ageMin); // youngest allowed

    const viewerPrivacy = privacyOf(await this.prisma.userPrivacySettings.findUnique({ where: { userId: viewerId } }));
    const vp = await this.prisma.userProfile.findUniqueOrThrow({
      where: { userId: viewerId },
      select: { birthDate: true, countryCode: true, locationCountry: true, latitude: true, longitude: true },
    });
    // "Own country" = where the user is now (detected), else residence.
    const homeCountry = vp.locationCountry ?? vp.countryCode;
    const scope = discoveryScope({
      homeCountry,
      requestedCountry: f.countryCode,
      requestedCountries: [...(f.countryCodes ?? []), ...(f.countryGroups ?? []).flatMap((g) => (ref.countryGroups as Record<string, string[]>)[g] ?? [])],
      prefSameCountryOnly: viewer.prefs.sameCountryOnly,
      prefCountries: viewer.prefs.countryCodes,
      canSearchOutside: ent.searchOutsideCountry,
    });
    if (!scope.ok) throw new AppError(ErrorCode.ENTITLEMENT_REQUIRED, 'Searching outside your country requires Premium', { feature: 'searchOutsideCountry' });
    const countries = scope.countries;
    if (countries && countries.length === 0) return { items: [], weightsVersion: (await this.weights()).version };
    // Regions narrow the searched country; one outside it can never match.
    if (f.regions?.length && countries && f.regions.some((r) => !countries.includes(r.slice(0, 2)))) {
      throw new AppError(ErrorCode.VALIDATION, 'Each region must be in the searched country', { field: 'regions' });
    }
    const viewerBirth = vp.birthDate;
    const minPhotos = await this.settings.get('profile.minPhotos', 2);
    const cooldownH = opts.cooldownHours ?? (await this.settings.get('matching.shownCooldownHours', 24));
    const pool = Math.min(400, f.limit * 20);
    const search = searchFilterJson(f);

    // "Interested in" (v0.61): one pool per gender, sized by the mix, so a dense
    // area of one gender can never crowd the other out of the page.
    const interestedIn = ((await this.prisma.userPreference.findUnique({ where: { userId: viewerId }, select: { interestedIn: true } }))?.interestedIn ??
      defaultInterest(viewer.profile.gender)) as InterestedIn;
    const split = poolSplit(interestedIn, pool);
    const readPool = (gender: 'MALE' | 'FEMALE', size: number) =>
      this.prisma.$queryRawUnsafe<CandidateRow[]>(
        CANDIDATES_SQL, // static SQL file; every value below is a bind parameter
        viewerId,
        gender,
        minBirth,
        maxBirth,
        viewerBirth,
        countries,
        minPhotos,
        cooldownH,
        size,
        vp.latitude,
        vp.longitude,
        JSON.stringify(search),
      );
    const rows = (await Promise.all([readPool('FEMALE', split.FEMALE), readPool('MALE', split.MALE)])).flat();

    const candidates: Member[] = rows
      .filter((r) => !f.city || r.city.trim().toLocaleLowerCase() === f.city.trim().toLocaleLowerCase())
      .filter((r) => !f.interests?.length || f.interests.some((k) => r.interests.includes(k)))
      .filter((r) => !f.maritalStatuses?.length || f.maritalStatuses.includes(r.marital_status))
      .filter((r) => !f.educations?.length || f.educations.includes(r.education))
      .filter((r) => !f.occupation || r.occupation === f.occupation)
      .filter((r) => inRange(r.height_cm, f.heightMin, f.heightMax) && inRange(r.weight_kg, f.weightMin, f.weightMax))
      .filter((r) => !f.nationality || r.nationality === f.nationality)
      .filter((r) => religionAccepted(f.religions ?? [], f.sects ?? [], r.religion, r.sect))
      .filter((r) => !f.ethnicities?.length || (!!r.ethnicity && f.ethnicities.includes(r.ethnicity)))
      .map((r) => ({
        profile: {
          id: r.id,
          gender: r.gender,
          age: ageOn(r.birth_date, today),
          countryCode: r.country_code,
          city: r.city,
          maritalStatus: r.marital_status,
          education: r.education,
          occupation: r.occupation,
          interests: r.interests,
          marriageTimeline: r.marriage_timeline,
          hasChildren: r.has_children,
          wantsChildren: r.wants_children,
          smoking: r.smoking,
          willingToRelocate: r.willing_to_relocate,
          religion: r.religion,
          sect: r.sect,
        },
        prefs: {
          ageMin: r.age_min,
          ageMax: r.age_max,
          sameCountryOnly: r.same_country_only,
          countryCodes: r.country_codes.map((c) => c.trim()),
          cities: r.cities,
          maritalStatuses: r.marital_statuses,
          educationLevels: r.education_levels,
          occupations: r.occupations,
          wantsChildren: r.pref_wants_children,
          religions: r.pref_religions,
          sects: r.pref_sects,
        },
      }));

    const weights = await this.weights();
    const tz = (await this.prisma.user.findUniqueOrThrow({ where: { id: viewerId }, select: { timezone: true } })).timezone;
    // a member hidden from people nearby has no distance: not in the ranking, not on the card
    const rowById = new Map(rows.map((r) => [r.id, r.map_visibility === 'HIDDEN' ? { ...r, distance_km: null } : r]));
    const ranked0 = rankCandidates(viewer, candidates, { weights, minScore: f.minCompatibility, dayKey: dayWindow(today, tz).dayKey });
    // daily picks: people picked recently for this member are left out here (the rotation)
    const scored = opts.exclude?.size ? ranked0.filter((x) => !opts.exclude!.has(x.member.profile.id)) : ranked0;
    const sortMode = f.sort ?? (await this.settings.get<string>('matching.defaultSort', 'nearest'));
    const sorted = (
      sortMode === 'best'
        ? scored
        : sortNearest(
            scored.map((x) => ({ item: x, score: x.result.score, distanceKm: rowById.get(x.member.profile.id)?.distance_km ?? null, countryCode: x.member.profile.countryCode })),
            homeCountry,
          ).map((p) => p.item)
    );
    // Fair exposure: boosted now → within their daily share → over it (order kept inside each tier).
    const exposureIds = sorted.map((x) => x.member.profile.id);
    const since = new Date(today.getTime() - 24 * 3_600_000);
    const shownRows = exposureIds.length
      ? await this.prisma.discoveryHistory.groupBy({ by: ['candidateId'], where: { candidateId: { in: exposureIds }, action: 'SHOWN', createdAt: { gt: since } }, _count: { _all: true } })
      : [];
    const exposed = applyExposure(
      sorted,
      (x) => x.member.profile.id,
      {
        boosted: new Set(rows.filter((r) => r.boosted).map((r) => r.id)),
        shown24h: new Map(shownRows.map((r) => [r.candidateId, r._count._all])),
        dailyShare: await this.entitlements.dailyExposure(exposureIds),
      },
      await this.settings.get<number>('boost.maxPerPage', 3),
    );
    // the page keeps the order above inside each gender, mixed ~75/25 (or at random for BOTH)
    const ranked = mixByGender(exposed, (x) => x.member.profile.gender, interestedIn, f.limit);
    if (ranked.length === 0) return { items: [], weightsVersion: weights.version };

    const ids = ranked.map((r) => r.member.profile.id);
    await this.prisma.$transaction([
      ...ranked.map((r) =>
        this.prisma.compatibilityScore.upsert({
          where: { viewerId_candidateId: { viewerId, candidateId: r.member.profile.id } },
          create: { viewerId, candidateId: r.member.profile.id, score: r.result.score, breakdown: r.result.breakdown as unknown as Prisma.InputJsonValue, weightsVersion: weights.version },
          update: { score: r.result.score, breakdown: r.result.breakdown as unknown as Prisma.InputJsonValue, weightsVersion: weights.version, computedAt: today },
        }),
      ),
      // only Discover pages count as "shown" (record: false for internal lookups)
      ...(opts.record === false ? [] : [this.prisma.discoveryHistory.createMany({ data: ids.map((candidateId) => ({ viewerId, candidateId, action: 'SHOWN' as const })) })]),
    ]);

    const users = await this.prisma.user.findMany({ where: { id: { in: ids } }, include: profileInclude });
    const byId = new Map(users.map((u) => [u.id, u]));
    return {
      items: ranked.map((r) => {
        const row = rowById.get(r.member.profile.id);
        return toPublicProfile(byId.get(r.member.profile.id)!, this.env.CDN_BASE_URL, { compatibility: r.result.score, distanceKm: publicDistanceKm(row?.distance_km, row?.show_location ?? false), viewer: viewerPrivacy });
      }),
      weightsVersion: weights.version,
    };
  }
}
