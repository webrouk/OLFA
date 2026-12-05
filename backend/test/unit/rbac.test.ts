import { describe, expect, it } from 'vitest';
import { checkTeamChange, passwordProblem, permissionsOf, temporaryPassword, TeamChange } from '../../src/domain/rbac';

const base: TeamChange = { actorId: 'a', actorRoles: ['admin'], targetId: 'b', before: ['support'], after: ['support', 'moderator'], activeBefore: true, activeAfter: true, activeSuperAdmins: 2 };

describe('team changes', () => {
  it('an admin with admins.manage can change a support agent', () => {
    expect(checkTeamChange(base)).toBe(null);
  });
  it('nobody changes their own roles or access', () => {
    expect(checkTeamChange({ ...base, targetId: 'a' })).toBe('self');
  });
  it('only a super admin grants super admin', () => {
    expect(checkTeamChange({ ...base, after: ['super_admin'] })).toBe('super_admin_only');
    expect(checkTeamChange({ ...base, actorRoles: ['super_admin'], after: ['super_admin'] })).toBe(null);
  });
  it('only a super admin switches a super admin off', () => {
    expect(checkTeamChange({ ...base, before: ['super_admin'], after: ['super_admin'], activeAfter: false })).toBe('super_admin_only');
  });
  it('the last active super admin stays', () => {
    const c = { ...base, actorRoles: ['super_admin'], before: ['super_admin'], after: ['admin'], activeSuperAdmins: 1 };
    expect(checkTeamChange(c)).toBe('last_super_admin');
    expect(checkTeamChange({ ...c, activeSuperAdmins: 2 })).toBe(null);
  });
  it('an active member needs a role; unknown roles are refused', () => {
    expect(checkTeamChange({ ...base, after: [] })).toBe('no_roles');
    expect(checkTeamChange({ ...base, after: [], activeAfter: false })).toBe(null);
    expect(checkTeamChange({ ...base, after: ['owner'] })).toBe('unknown_role');
  });
});

describe('permissions and passwords', () => {
  it('permissions are the union of the roles', () => {
    expect(permissionsOf([{ permissions: ['users.read', 'support.manage'] }, { permissions: ['users.read', 'payments.read'] }])).toEqual(['payments.read', 'support.manage', 'users.read']);
  });
  it('one-time passwords are long, random and readable', () => {
    const a = temporaryPassword();
    const b = temporaryPassword();
    expect(a === b).toBe(false);
    expect(a.replace(/-/g, '').length).toBe(20);
    expect(/[0OIl1]/.test(a)).toBe(false);
  });
  it('chosen passwords: 12+ chars, letters and digits, not the email', () => {
    expect(passwordProblem('short1', 'sara@olfa.app')).toBe('too_short');
    expect(passwordProblem('onlylettershere', 'sara@olfa.app')).toBe('too_simple');
    expect(passwordProblem('mysara2026pass', 'sara@olfa.app')).toBe('contains_email');
    expect(passwordProblem('Tall-river-2026', 'sara@olfa.app')).toBe(null);
  });
});
