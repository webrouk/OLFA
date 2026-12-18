# Accounts, roles and permissions

Meetedia has two kinds of identity. They never mix.

| Identity | Table | Signs in with | What decides access |
|---|---|---|---|
| Member (marriage) | `users` (`account_type = MEMBER`) | Mobile number + one-time SMS code | Account type (`@MembersOnly`), account status, plan entitlements |
| Dashboard team | `admin_users` | Email + password + authenticator code | **Permissions only**, granted through roles |

- A member **never** holds a role or a permission; an admin token is
  signed with a different secret and is refused on app routes, and the reverse.
- A family **account manager** is a relation on one member account (who manages it,
  e.g. father), not a role. It never reaches the dashboard.
- Consultations and professional accounts were removed in v0.59; every account is a
  member account (set when the profile is created).

## Permissions (what code checks)

Routes declare `@RequirePermissions(...)`; the guard loads the admin's permissions on
every request (so role changes and switching someone off take effect at once). Code
never checks a role name. The list lives in `backend/src/domain/rbac.ts` and
`prisma/seed.sql`; `test/db/rbac_test.sh` fails if a route asks for a permission that
does not exist or the two lists drift.

| Permission | Allows |
|---|---|
| `users.read` | View members |
| `users.manage` | Restrict / ban / reactivate, revoke an account manager |
| `verification.review` | Approve or reject profiles, photos, selfies |
| `reports.manage` | Handle reports |
| `chat.moderate` | View reported message content (reserved) |
| `plans.manage` | Plans, limits, store products and prices |
| `payments.read` | Subscriptions and payments |
| `payments.refund` | Refunds and payment corrections |
| `settings.manage` | System settings, compatibility weights and questions, ads |
| `admins.manage` | Team members, roles, access resets |
| `support.manage` | Tickets and FAQ |
| `notifications.send` | Broadcast notifications (reserved) |
| `audit.read` | Audit log |
| `integrity.manage` | Lift account bans |

## Roles (bundles of permissions)

| Role | Holds |
|---|---|
| `super_admin` | Everything, including the team |
| `admin` | Everything except `admins.manage` |
| `moderator` | users.read, verification.review, reports.manage, chat.moderate, integrity.manage |
| `support` | users.read, support.manage |
| `finance` | users.read, payments.read, payments.refund, plans.manage |
| `viewer` | users.read, payments.read, audit.read |

Separation of duties that the tests pin: support cannot move money; finance cannot
verify, moderate or ban; moderators cannot touch money, plans or settings; only a
super admin manages the team.

## Team rules (`checkTeamChange`)

- Nobody changes their own roles or switches themselves off.
- Only a super admin grants, removes, resets or switches off a super admin.
- At least one active super admin always remains (team changes are serialised with an
  advisory lock).
- New members and access resets get a one-time password (shown once, stored as
  argon2id) that must be replaced at first sign-in; two-factor sign-in is then set up.
- Every change is written to `audit_logs` (`admin.team_*`, `admin.password_change`).

The first super admin is created from the server: `npm run admin:create -- --email … --name … --role super_admin`.
