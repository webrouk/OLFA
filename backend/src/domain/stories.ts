/**
 * Stories (v0.68): a photo or a short video on a member's profile for a day.
 * Pure rules shared by the API and the worker.
 */
export const STORY_MAX_SECONDS = 15;
export const STORY_DEFAULT_HOURS = 24;
export const STORY_DEFAULT_MAX_LIVE = 10;

export type StoryStatus = 'UPLOADING' | 'PROCESSING' | 'LIVE' | 'HIDDEN' | 'REJECTED';

/**
 * What the automated scan decided: live at once when an automated classifier
 * checked it and found nothing; hidden for a moderator when it flagged it — or
 * when no classifier is configured (provider "manual"): nothing goes out unchecked.
 */
export function storyStatusAfterScan(scan: { flagged: boolean; provider?: string }): 'LIVE' | 'HIDDEN' {
  return scan.flagged || !scan.provider || scan.provider === 'manual' ? 'HIDDEN' : 'LIVE';
}

/** The 24-hour window that starts when the story goes live. */
export function storyWindow(now: Date, hours = STORY_DEFAULT_HOURS): { liveAt: Date; expiresAt: Date } {
  const h = Math.max(1, Math.min(72, Math.round(hours)));
  return { liveAt: now, expiresAt: new Date(now.getTime() + h * 3_600_000) };
}

/** Seen by others: live, not removed, not expired. */
export function storyVisible(s: { status: string; deletedAt: Date | null; expiresAt: Date | null }, now: Date): boolean {
  return s.status === 'LIVE' && !s.deletedAt && !!s.expiresAt && s.expiresAt.getTime() > now.getTime();
}

/** Counts against the limit while it is being prepared or live. */
export function storyCountsAgainstLimit(s: { status: string; deletedAt: Date | null; expiresAt: Date | null; createdAt: Date }, now: Date): boolean {
  if (s.deletedAt) return false;
  if (s.status === 'UPLOADING' || s.status === 'PROCESSING') return now.getTime() - s.createdAt.getTime() < 3_600_000; // abandoned uploads free their place after an hour
  return (s.status === 'LIVE' || s.status === 'HIDDEN') && !!s.expiresAt && s.expiresAt.getTime() > now.getTime();
}
