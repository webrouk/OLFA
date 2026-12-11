import { Prisma } from '@prisma/client';
import { ageOn } from '../../domain/security';
import { activityBucket, isOnlineVisible, photosBlurred, PrivacyPrefs, privacyOf, sharesDistance } from '../../domain/privacy';

/** Everything needed to render a profile; loaded with this include. */
export const profileInclude = {
  profile: true,
  interests: { include: { interest: { select: { key: true } } } },
  photos: { where: { deletedAt: null }, orderBy: { position: 'asc' } },
  verifications: { where: { revokedAt: null }, select: { type: true } },
  privacy: true,
  accountManager: { select: { managerName: true, relation: true, phoneHolder: true, ownerConsentAt: true, revokedAt: true } },
} satisfies Prisma.UserInclude;

export type UserWithProfile = Prisma.UserGetPayload<{ include: typeof profileInclude }>;

type Variants = { thumb?: string; card?: string; full?: string; blur?: string; video_hd?: string; video_sd?: string };

/** How the viewer relates to the profile (drives privacy rules). */
export interface ViewContext {
  compatibility?: number;
  distanceKm?: number | null;
  viewer?: PrivacyPrefs; // the viewer's own privacy (reciprocal rules)
  matched?: boolean;
}

const url = (cdn: string, key?: string) => (key ? `${cdn}/${key}` : null);

/**
 * PUBLIC view: no phone, no exact birth date, no status, no non-approved
 * photos, location only if the owner allows it. Photos are CDN variants only.
 */
export function toPublicProfile(u: UserWithProfile, cdn: string, extra: ViewContext = {}, isSelf = false) {
  const p = u.profile!;
  const priv = privacyOf(u.privacy);
  // Blurred until matched: only the pre-blurred variant leaves the server.
  const blurred = photosBlurred(priv, extra.matched ?? false, isSelf);
  // New account awaiting moderation: others see only the basics — never unreviewed photos or text.
  const underReview = !isSelf && u.status === 'PENDING_VERIFICATION';
  const photos = underReview ? [] : u.photos
    .filter((ph) => ph.status === 'APPROVED')
    .map((ph) => {
      const v = (ph.variants ?? {}) as Variants;
      // a video while photos are blurred: only the blurred poster, never the clip
      if (blurred) return { id: ph.id, position: ph.position, kind: 'image', thumbUrl: url(cdn, v.blur), cardUrl: url(cdn, v.blur), fullUrl: null, blurred: true };
      const base = { id: ph.id, position: ph.position, thumbUrl: url(cdn, v.thumb), cardUrl: url(cdn, v.card), fullUrl: url(cdn, v.full) };
      return ph.kind === 'video' && v.video_hd
        ? { ...base, kind: 'video', videoUrl: url(cdn, v.video_hd), videoSdUrl: url(cdn, v.video_sd ?? v.video_hd), durationMs: ph.durationMs }
        : { ...base, kind: 'image' };
    });
  const badges = new Set(u.verifications.map((v) => v.type));
  return {
    id: u.id,
    displayName: p.displayName,
    age: ageOn(p.birthDate, new Date()),
    gender: p.gender,
    countryCode: p.showLocation ? p.countryCode : null,
    city: p.showLocation ? p.city : null,
    showLocation: p.showLocation,
    nationality: p.nationality,
    distanceKm: sharesDistance(p.showLocation, priv) ? extra.distanceKm ?? null : null, // rounded; never coordinates; none when hidden from people nearby
    maritalStatus: p.maritalStatus,
    education: p.education,
    occupation: p.occupation,
    heightCm: p.heightCm,
    weightKg: p.weightKg,
    religion: p.religion === 'undisclosed' ? null : p.religion,
    sect: p.religion === 'undisclosed' ? null : p.sect,
    ethnicity: p.ethnicity === 'undisclosed' ? null : p.ethnicity,
    // region follows the city's visibility; practice level follows the religion's
    regionCode: p.showLocation ? p.regionCode ?? null : null,
    languages: p.languages ?? [],
    religiosity: p.religion === 'undisclosed' || p.religiosity === 'prefer_not' ? null : p.religiosity ?? null,
    // family and lifestyle answers (null = not answered)
    hasChildren: p.hasChildren,
    wantsChildren: p.wantsChildren,
    smoking: p.smoking,
    willingToRelocate: p.willingToRelocate,
    marriageTimeline: p.marriageTimeline,
    bio: underReview ? null : p.bio,
    interests: u.interests.map((i) => i.interest.key),
    photos,
    isPhotosReviewed: badges.has('PROFILE_REVIEW'),
    isLivenessVerified: badges.has('LIVENESS'),
    isIdentityVerified: badges.has('IDENTITY'), // only from a real ID check
    completeness: p.completeness,
    compatibility: extra.compatibility ?? null,
    photosBlurred: blurred,
    underReview,
    // "Managed by her father": the relation only — never the manager's name or contact
    managedBy: u.accountManager && !u.accountManager.revokedAt ? { relation: u.accountManager.relation } : null,
    // reciprocal presence; never a precise last-seen time
    online: isSelf ? null : isOnlineVisible(extra.viewer ?? privacyOf(null), priv, u.lastActiveAt),
    // coarse "active today / this week…" (same reciprocal rule; no exact time)
    activity: isSelf ? null : activityBucket(extra.viewer ?? privacyOf(null), priv, u.lastActiveAt),
  };
}

/** OWNER view: public view + private fields and every photo with its review state. */
export function toOwnProfile(u: UserWithProfile, cdn: string) {
  const base = u.profile ? toPublicProfile(u, cdn, {}, true) : null;
  return {
    id: u.id,
    accountStatus: u.status,
    locale: u.locale,
    timezone: u.timezone,
    phone: u.phoneE164, // owner only
    frozenAt: u.frozenAt,
    // who runs this account on the owner's behalf (owner / manager only)
    manager: u.accountManager && !u.accountManager.revokedAt
      ? { managerName: u.accountManager.managerName, relation: u.accountManager.relation, phoneHolder: u.accountManager.phoneHolder, ownerConsentAt: u.accountManager.ownerConsentAt }
      : null,
    privacy: { ...privacyOf(u.privacy), showCity: u.profile?.showLocation ?? true },
    profile: base && {
      ...base,
      countryCode: u.profile!.countryCode,
      city: u.profile!.city,
      regionCode: u.profile!.regionCode ?? null, // the owner always sees their own
      religiosity: u.profile!.religiosity ?? null,
      birthDate: u.profile!.birthDate.toISOString().slice(0, 10),
      hasChildren: u.profile!.hasChildren,
      wantsChildren: u.profile!.wantsChildren,
      smoking: u.profile!.smoking,
      willingToRelocate: u.profile!.willingToRelocate,
      locationCountry: u.profile!.locationCountry, // owner only; coordinates are never returned
      photos: u.photos.map((ph) => {
        const v = (ph.variants ?? {}) as Variants;
        return { id: ph.id, position: ph.position, kind: ph.kind, durationMs: ph.durationMs, status: ph.status, rejectReason: ph.rejectReason, thumbUrl: ph.status === 'APPROVED' ? url(cdn, v.thumb) : null };
      }),
    },
  };
}
