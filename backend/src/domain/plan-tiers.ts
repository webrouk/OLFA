/**
 * Member plans, designed as a ladder (v0.33):
 *  - Free is generous enough to enjoy Meetedia every day (a new app must not feel
 *    locked), plus a welcome period for new accounts;
 *  - Plus is the comfortable middle: about 4× Free, filters, other countries,
 *    who liked you, no ads;
 *  - Premium is clearly the best: near-unlimited daily use, every visibility
 *    and privacy feature, and the most boosts.
 * The database holds the live values (admin dashboard → Subscription management
 * → Features & limits); these are the defaults the migration and seed write.
 * -1 = unlimited (only where marked in UNLIMITED_OK).
 */
export const PLAN_TIERS = {
  FREE: {
    daily_likes: 25, daily_messages: 3, daily_undos: 1, monthly_compliments: 5,
    visible_conversations: 10, voice_notes_per_conversation: 15,
    boost_interval_hours: 48, daily_exposure: 60,
    advanced_filters: false, search_outside_country: false, see_who_liked_you: false, see_profile_viewers: false,
    incognito: false, priority_visibility: false, show_ads: true,
  },
  PLUS: {
    daily_likes: 100, daily_messages: 10, daily_undos: 5, monthly_compliments: 15,
    visible_conversations: 30, voice_notes_per_conversation: 50,
    boost_interval_hours: 24, daily_exposure: 90,
    advanced_filters: true, search_outside_country: true, see_who_liked_you: true, see_profile_viewers: false,
    incognito: false, priority_visibility: false, show_ads: false,
  },
  PREMIUM: {
    daily_likes: 500, daily_messages: 40, daily_undos: 50, monthly_compliments: 40,
    visible_conversations: -1, voice_notes_per_conversation: -1,
    boost_interval_hours: 8, daily_exposure: 150,
    advanced_filters: true, search_outside_country: true, see_who_liked_you: true, see_profile_viewers: true,
    incognito: true, priority_visibility: true, show_ads: false,
  },
} as const;

/** Features where -1 means "unlimited". */
export const UNLIMITED_OK = new Set(['visible_conversations', 'voice_notes_per_conversation']);

/**
 * Welcome period for new Free accounts: for the first [days] days after sign-up
 * the daily limits rise to these values (never lowered below the Free plan).
 */
export interface FreeWelcome {
  days: number;
  daily_likes: number;
  daily_messages: number;
  daily_undos: number;
  monthly_compliments: number;
}
export const DEFAULT_WELCOME: FreeWelcome = { days: 14, daily_likes: 50, daily_messages: 5, daily_undos: 3, monthly_compliments: 8 };

/** Validated welcome settings (bad or missing fields fall back to the defaults). */
export function parseWelcome(raw: unknown): FreeWelcome {
  const o = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>;
  const n = (k: keyof FreeWelcome, max: number) => (Number.isInteger(o[k]) && (o[k] as number) >= 0 && (o[k] as number) <= max ? (o[k] as number) : DEFAULT_WELCOME[k]);
  return { days: n('days', 90), daily_likes: n('daily_likes', 1000), daily_messages: n('daily_messages', 200), daily_undos: n('daily_undos', 200), monthly_compliments: n('monthly_compliments', 500) };
}

/** Problems with welcome settings an admin sends (empty = fine). */
export function welcomeProblems(raw: Record<string, unknown>): string[] {
  const lim: Record<keyof FreeWelcome, number> = { days: 90, daily_likes: 1000, daily_messages: 200, daily_undos: 200, monthly_compliments: 500 };
  return Object.entries(lim)
    .filter(([k, max]) => !Number.isInteger(raw[k]) || (raw[k] as number) < 0 || (raw[k] as number) > max)
    .map(([k, max]) => `${k} must be a whole number 0–${max}`);
}

/** The Free values during the welcome period (each at least the plan's own value). */
export function withWelcome<T extends { dailyLikes: number; dailyMessages: number; dailyUndos: number; monthlyCompliments: number }>(
  ent: T,
  w: FreeWelcome,
  accountCreatedAt: Date,
  now: Date,
): T & { welcomeUntil: Date | null } {
  const until = new Date(accountCreatedAt.getTime() + w.days * 86_400_000);
  if (w.days <= 0 || now >= until) return { ...ent, welcomeUntil: null };
  return {
    ...ent,
    dailyLikes: Math.max(ent.dailyLikes, w.daily_likes),
    dailyMessages: Math.max(ent.dailyMessages, w.daily_messages),
    dailyUndos: Math.max(ent.dailyUndos, w.daily_undos),
    monthlyCompliments: Math.max(ent.monthlyCompliments, w.monthly_compliments),
    welcomeUntil: until,
  };
}
