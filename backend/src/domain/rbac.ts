/**
 * Admin roles and permissions (dashboard team), kept apart from member and
 * professional accounts, which are a different kind of account entirely:
 *
 *   - Member / professional accounts (users table): sign in with a phone code;
 *     what they reach is decided by account type (@MembersOnly / @ProfessionalsOnly)
 *     and plan entitlements. They never hold a role or a permission.
 *   - Account managers (family-managed accounts): a relation on a member account,
 *     acting on that one account only; not a role.
 *   - Admin team (admin_users): email + password + authenticator code; what they
 *     reach is decided only by permissions, granted through roles. Code checks
 *     permissions (@RequirePermissions), never role names.
 *
 * Pure rules here; the service applies them inside a transaction.
 */
import { randomInt } from 'node:crypto';

export const ROLE_KEYS = ['super_admin', 'admin', 'moderator', 'support', 'finance', 'viewer'] as const;
export type RoleKey = (typeof ROLE_KEYS)[number];

/** Every permission a route can require. Keep in sync with prisma/seed.sql. */
export const PERMISSION_KEYS = [
  'users.read',
  'users.manage',
  'verification.review',
  'reports.manage',
  'chat.moderate',
  'plans.manage',
  'payments.read',
  'payments.refund',
  'settings.manage',
  'admins.manage',
  'support.manage',
  'notifications.send',
  'audit.read',
  'counselors.review',
  'consultations.manage',
  'payouts.manage',
  'integrity.manage',
] as const;
export type PermissionKey = (typeof PERMISSION_KEYS)[number];

export const isRoleKey = (k: string): k is RoleKey => (ROLE_KEYS as readonly string[]).includes(k);

export type TeamChangeError =
  | 'self' // an admin cannot change their own roles or switch themselves off
  | 'super_admin_only' // only a super admin grants or removes the super admin role
  | 'last_super_admin' // at least one active super admin must remain
  | 'no_roles' // an active admin needs at least one role
  | 'unknown_role';

export interface TeamChange {
  actorId: string;
  actorRoles: string[];
  targetId: string;
  /** Roles before and after the change (same list when only activating/deactivating). */
  before: string[];
  after: string[];
  /** Active state after the change. */
  activeAfter: boolean;
  /** Active super admins in the team before the change (including the target). */
  activeSuperAdmins: number;
  /** Whether the target is currently active. */
  activeBefore: boolean;
}

/** null when allowed, otherwise the reason it is refused. */
export function checkTeamChange(c: TeamChange): TeamChangeError | null {
  if (c.after.some((r) => !isRoleKey(r))) return 'unknown_role';
  if (c.actorId === c.targetId) return 'self';
  const touchesSuper = c.before.includes('super_admin') !== c.after.includes('super_admin') || (c.before.includes('super_admin') && c.activeBefore !== c.activeAfter);
  if (touchesSuper && !c.actorRoles.includes('super_admin')) return 'super_admin_only';
  const wasActiveSuper = c.activeBefore && c.before.includes('super_admin');
  const isActiveSuper = c.activeAfter && c.after.includes('super_admin');
  if (wasActiveSuper && !isActiveSuper && c.activeSuperAdmins <= 1) return 'last_super_admin';
  if (c.activeAfter && c.after.length === 0) return 'no_roles';
  return null;
}

/** Union of the permissions of the given roles. */
export function permissionsOf(roles: { permissions: string[] }[]): string[] {
  return [...new Set(roles.flatMap((r) => r.permissions))].sort();
}

const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789';

/**
 * One-time password for a new team member or a reset: shown once to the admin
 * who made it, stored only as an argon2id hash, and must be changed at first
 * sign-in. 20 characters from 56 symbols ≈ 116 bits.
 */
export function temporaryPassword(len = 20): string {
  let s = '';
  for (let i = 0; i < len; i++) s += ALPHABET[randomInt(ALPHABET.length)];
  return s.replace(/(.{5})(?=.)/g, '$1-');
}

/** A password an admin chooses: 12+ characters with letters and digits, not the email. */
export function passwordProblem(pw: string, email: string): 'too_short' | 'too_simple' | 'contains_email' | null {
  if (pw.length < 12) return 'too_short';
  if (!/[A-Za-z]/.test(pw) || !/\d/.test(pw)) return 'too_simple';
  const local = email.split('@')[0].toLowerCase();
  if (local.length >= 4 && pw.toLowerCase().includes(local)) return 'contains_email';
  return null;
}
