/**
 * Meetedia automation rules — pure decisions, so they can be tested and tuned
 * from app_settings without touching the jobs that apply them.
 *
 *  · Daily picks: a fixed set of suggestions per member per local day, in a
 *    rotation that never repeats someone picked in the last `rotationDays`,
 *    and puts people never shown before first.
 *  · Account rules: inactive → hidden until they come back; repeated reports →
 *    hidden pending review; duplicates → flagged for the team (and hidden when
 *    the device belongs to a banned account). Every automatic action opens a
 *    flag a person reviews; nothing is deleted or banned automatically.
 */

// ───────────── daily picks ─────────────

export interface PicksRules {
  /** how many picks a day */
  count: number;
  /** a member picked for you is not picked again for this many days */
  rotationDays: number;
  /** local hour (0–23) the picks are prepared and announced */
  hour: number;
}
export const DEFAULT_PICKS: PicksRules = { count: 7, rotationDays: 30, hour: 9 };

export function parsePicksRules(v: unknown): PicksRules {
  const o = (v && typeof v === 'object' ? v : {}) as Record<string, unknown>;
  const int = (x: unknown, d: number, lo: number, hi: number) => (Number.isInteger(x) && (x as number) >= lo && (x as number) <= hi ? (x as number) : d);
  return { count: int(o.count, DEFAULT_PICKS.count, 1, 30), rotationDays: int(o.rotationDays, DEFAULT_PICKS.rotationDays, 1, 365), hour: int(o.hour, DEFAULT_PICKS.hour, 0, 23) };
}

/**
 * Chooses today's picks from candidates already ranked best-first.
 * - someone picked within `rotationDays` is skipped;
 * - people never shown to this member come before those already seen in
 *   Discover (ranking kept inside each group);
 * - if the fresh pool runs short, the ones picked longest ago fill the rest,
 *   so a small community still gets a full set.
 */
export function choosePicks(
  ranked: readonly string[],
  opts: { count: number; rotationDays: number; today: Date; lastPicked: ReadonlyMap<string, Date>; shownBefore: ReadonlySet<string> },
): string[] {
  const cutoff = opts.today.getTime() - opts.rotationDays * 86_400_000;
  const seen = new Set<string>();
  const unique = ranked.filter((id) => !seen.has(id) && (seen.add(id), true));
  const outOfRotation = unique.filter((id) => (opts.lastPicked.get(id)?.getTime() ?? -Infinity) <= cutoff);
  const fresh = outOfRotation.filter((id) => !opts.shownBefore.has(id) && !opts.lastPicked.has(id));
  const rest = outOfRotation.filter((id) => !fresh.includes(id));
  const picks = [...fresh, ...rest].slice(0, opts.count);
  if (picks.length < opts.count) {
    const recent = unique
      .filter((id) => !picks.includes(id))
      .sort((a, b) => (opts.lastPicked.get(a)?.getTime() ?? 0) - (opts.lastPicked.get(b)?.getTime() ?? 0));
    picks.push(...recent.slice(0, opts.count - picks.length));
  }
  return picks;
}

/** The member's local calendar day (YYYY-MM-DD) and hour, in their time zone. */
export function localDayHour(now: Date, timeZone: string): { dayKey: string; hour: number } {
  let tz = timeZone;
  try {
    new Intl.DateTimeFormat('en-CA', { timeZone: tz });
  } catch {
    tz = 'UTC';
  }
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-CA', { timeZone: tz, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', hourCycle: 'h23' }).formatToParts(now).map((p) => [p.type, p.value]));
  return { dayKey: `${parts.year}-${parts.month}-${parts.day}`, hour: Number(parts.hour) % 24 };
}

// ───────────── account rules ─────────────
// Reports already put an account on hold in the database the moment the
// threshold is reached (olfa_report_hold, v0.37), and banned phones/devices
// cannot sign in. These rules add what was missing, using the same hold
// (hidden from Discover, no new likes, current chats continue).

export interface AccountRules {
  /** no activity for this many days → hidden from Discover until the next visit (0 = off) */
  inactiveDays: number;
  /** more member accounts than this signed in on one device → flagged */
  maxAccountsPerDevice: number;
  /** signed in on the device of a banned account → on hold pending review */
  holdOnBannedDevice: boolean;
  /** an approved photo identical to one on another, older account → on hold pending review */
  holdOnDuplicatePhoto: boolean;
}
export const DEFAULT_ACCOUNT_RULES: AccountRules = { inactiveDays: 60, maxAccountsPerDevice: 2, holdOnBannedDevice: true, holdOnDuplicatePhoto: true };

export function parseAccountRules(v: unknown): AccountRules {
  const o = (v && typeof v === 'object' ? v : {}) as Record<string, unknown>;
  const d = DEFAULT_ACCOUNT_RULES;
  const int = (x: unknown, def: number, lo: number, hi: number) => (Number.isInteger(x) && (x as number) >= lo && (x as number) <= hi ? (x as number) : def);
  const bool = (x: unknown, def: boolean) => (typeof x === 'boolean' ? x : def);
  return {
    inactiveDays: int(o.inactiveDays, d.inactiveDays, 0, 3650),
    maxAccountsPerDevice: int(o.maxAccountsPerDevice, d.maxAccountsPerDevice, 1, 50),
    holdOnBannedDevice: bool(o.holdOnBannedDevice, d.holdOnBannedDevice),
    holdOnDuplicatePhoto: bool(o.holdOnDuplicatePhoto, d.holdOnDuplicatePhoto),
  };
}

export type FlagKind = 'DUPLICATE_DEVICE' | 'BANNED_DEVICE' | 'DUPLICATE_PHOTO';
export const FLAG_KINDS: readonly FlagKind[] = ['DUPLICATE_DEVICE', 'BANNED_DEVICE', 'DUPLICATE_PHOTO'];
/** hold reasons set by these rules (only these are lifted when the team dismisses the flag) */
export const AUTO_HOLD_REASONS = ['banned_device', 'duplicate_photo'] as const;

export interface AccountFacts {
  status: string;
  /** other member accounts signed in on this account's device (hardware fingerprint) */
  devicePeers: number;
  /** one of them is banned */
  deviceBanned: boolean;
  /** an approved photo identical to one on an older account */
  duplicatePhoto: boolean;
}

export interface AccountDecision {
  /** put on hold: hidden from Discover, no new likes, until a reviewer decides */
  hold: boolean;
  flags: FlagKind[];
  reason: (typeof AUTO_HOLD_REASONS)[number] | null;
}

/** What the rules say for one account (accounts already closed are left to the team). */
export function decideAccount(f: AccountFacts, r: AccountRules): AccountDecision {
  const flags: FlagKind[] = [];
  let reason: AccountDecision['reason'] = null;
  if (f.deviceBanned) {
    flags.push('BANNED_DEVICE');
    if (r.holdOnBannedDevice) reason = 'banned_device';
  } else if (f.devicePeers + 1 > r.maxAccountsPerDevice) {
    flags.push('DUPLICATE_DEVICE');
  }
  if (f.duplicatePhoto) {
    flags.push('DUPLICATE_PHOTO');
    if (r.holdOnDuplicatePhoto && !reason) reason = 'duplicate_photo';
  }
  const open = ['ACTIVE', 'RESTRICTED', 'PENDING_VERIFICATION'].includes(f.status);
  return { hold: !!reason && open, flags, reason: open ? reason : null };
}
