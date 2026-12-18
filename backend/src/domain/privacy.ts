/**
 * Privacy rules applied to what one member sees of another. Pure functions so
 * every endpoint (discovery, profiles, matches, likes, chat) behaves the same.
 */
export interface PrivacyPrefs {
  discoverable: boolean;
  showOnline: boolean;
  readReceipts: boolean;
  incognito: boolean;
  blurPhotos: boolean;
  /** The Map tab: HIDDEN (no distance, not on the map) · NEARBY (rounded distance only) · MAP (also an approximate point). */
  mapVisibility: MapVisibility;
}

export type MapVisibility = 'HIDDEN' | 'NEARBY' | 'MAP';
export const MAP_VISIBILITIES: readonly MapVisibility[] = ['HIDDEN', 'NEARBY', 'MAP'];

export const DEFAULT_PRIVACY: PrivacyPrefs = { discoverable: true, showOnline: true, readReceipts: true, incognito: false, blurPhotos: false, mapVisibility: 'NEARBY' };

export const ONLINE_WINDOW_MS = 5 * 60_000;

export function privacyOf(row: Partial<PrivacyPrefs> | null | undefined): PrivacyPrefs {
  const mv = row?.mapVisibility;
  return {
    ...DEFAULT_PRIVACY,
    ...Object.fromEntries(Object.entries(row ?? {}).filter(([k, v]) => k !== 'mapVisibility' && k in DEFAULT_PRIVACY && typeof v === 'boolean')),
    mapVisibility: mv && MAP_VISIBILITIES.includes(mv) ? mv : DEFAULT_PRIVACY.mapVisibility,
  };
}

/** A distance is shown on someone's profile only if they show their city and are not hidden from people nearby. */
export const sharesDistance = (showCity: boolean, p: PrivacyPrefs) => showCity && p.mapVisibility !== 'HIDDEN';

/** Reciprocal: you only see others' online status if you show yours. */
export function isOnlineVisible(viewer: PrivacyPrefs, target: PrivacyPrefs, targetLastActive: Date | null | undefined, now = Date.now()): boolean {
  if (!viewer.showOnline || !target.showOnline || !targetLastActive) return false;
  return now - targetLastActive.getTime() < ONLINE_WINDOW_MS;
}

export type ActivityBucket = 'today' | 'yesterday' | 'week' | 'month' | 'year' | 'older';

/**
 * How recently someone was active, as a coarse bucket — never a precise time.
 * Same reciprocal rule as online status: both must keep "show activity" on.
 * today < 24 h · yesterday < 48 h · week < 7 d · month < 30 d · year < 365 d ·
 * older beyond that (still shown: the dot is red); unknown or not shared shows nothing.
 * Apps colour it: online / today green · yesterday / week orange · month and older red.
 */
export function activityBucket(viewer: PrivacyPrefs, target: PrivacyPrefs, targetLastActive: Date | null | undefined, now = Date.now()): ActivityBucket | null {
  if (!viewer.showOnline || !target.showOnline || !targetLastActive) return null;
  const h = (now - targetLastActive.getTime()) / 3_600_000;
  if (h < 0 || h < 24) return 'today';
  if (h < 48) return 'yesterday';
  if (h < 24 * 7) return 'week';
  if (h < 24 * 30) return 'month';
  if (h < 24 * 365) return 'year';
  return 'older';
}

/** Reciprocal: read receipts flow only when both people keep them on. */
export function readReceiptsVisible(sender: PrivacyPrefs, reader: PrivacyPrefs): boolean {
  return sender.readReceipts && reader.readReceipts;
}

/** Photos stay blurred for non-matches when the owner asks for it. */
export function photosBlurred(target: PrivacyPrefs, matched: boolean, isSelf = false): boolean {
  return target.blurPhotos && !matched && !isSelf;
}

/**
 * Incognito (Premium): visible in discovery only to people the user liked.
 * Effective only while the plan includes it.
 */
export function visibleInDiscovery(target: PrivacyPrefs, targetHasIncognito: boolean, targetLikedViewer: boolean): boolean {
  if (!target.discoverable) return false;
  if (target.incognito && targetHasIncognito) return targetLikedViewer;
  return true;
}
