/**
 * App releases, per store. The admin panel records what is live in the App
 * Store / Google Play (version name + build number) and the oldest build that
 * may still be used; the app compares its own build number and either offers
 * the update or requires it. Build numbers (pubspec `x.y.z+N` → N) are the only
 * thing compared — version names are for people.
 */
export const APP_PLATFORMS = ['ios', 'android'] as const;
export type AppPlatform = (typeof APP_PLATFORMS)[number];

export interface AppRelease {
  /** Shown to members, e.g. "1.4.0". */
  version: string;
  /** Store build number of that version (monotonic). */
  build: number;
  /** Builds below this must update before continuing (security fix, API change). */
  minBuild: number;
  /** When that version went live in the store (ISO date). */
  releasedAt: string;
  /** What's new, per language (short). */
  notes: { ar: string; en: string; fr: string };
}

export const settingKey = (p: AppPlatform) => `app.release.${p}`;

export const STORE_URLS: Record<AppPlatform, string> = {
  ios: 'https://apps.apple.com/app/id0000000000', // replaced by the real App Store id at publication
  android: 'https://play.google.com/store/apps/details?id=app.olfa',
};

export const DEFAULT_RELEASE: AppRelease = { version: '0.1.0', build: 1, minBuild: 1, releasedAt: '2026-12-04', notes: { ar: '', en: '', fr: '' } };

const VERSION = /^\d{1,3}\.\d{1,3}\.\d{1,3}$/;
const DATE = /^\d{4}-\d{2}-\d{2}$/;

/** Field problems, or [] when the release can be saved. */
export function releaseProblems(r: unknown): string[] {
  if (!r || typeof r !== 'object') return ['release'];
  const x = r as Record<string, unknown>;
  const p: string[] = [];
  if (typeof x.version !== 'string' || !VERSION.test(x.version)) p.push('version');
  if (!Number.isInteger(x.build) || (x.build as number) < 1 || (x.build as number) > 2_100_000_000) p.push('build');
  if (!Number.isInteger(x.minBuild) || (x.minBuild as number) < 1) p.push('minBuild');
  else if (Number.isInteger(x.build) && (x.minBuild as number) > (x.build as number)) p.push('minBuild'); // can't require a build that isn't out
  if (typeof x.releasedAt !== 'string' || !DATE.test(x.releasedAt) || Number.isNaN(Date.parse(x.releasedAt))) p.push('releasedAt');
  const n = x.notes as Record<string, unknown> | undefined;
  if (!n || typeof n !== 'object' || ['ar', 'en', 'fr'].some((k) => typeof n[k] !== 'string' || (n[k] as string).length > 500)) p.push('notes');
  return p;
}

/** What an installed build should do. */
export function updateStatus(r: AppRelease, installedBuild: number) {
  return {
    updateAvailable: installedBuild < r.build,
    updateRequired: installedBuild < r.minBuild,
  };
}

/** A release only ever moves forward (a store can't go back to an older build). */
export function releaseRegression(before: AppRelease, after: AppRelease): string | null {
  if (after.build < before.build) return 'build';
  if (after.minBuild < before.minBuild) return null; // relaxing the minimum is allowed
  return null;
}
