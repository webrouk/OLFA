# Security — sign-in, sessions, permissions, data, tampering

The server never trusts the app about **who** is calling, **what** they may do or **which plan** they have. Identity comes from the signed access token and its live session row. Account type, status and plan are always read from the database: the account type is fixed by trigger, and subscriptions come from the App Store / Google Play verification. Request bodies never carry them.

## 1. Sign-in codes (OTP)
| Rule | Where |
|---|---|
| 6 random digits from the OS CSPRNG (`crypto.randomInt`) | `domain/security.ts` `generateOtp` |
| Stored only as `HMAC-SHA256(secret, phone:code)`; the DB refuses anything that isn't 64 hex | `hashOtp`; `otp_challenges_hash_ck` |
| Valid **3 minutes** by default; admins may set 60–300 s; the DB refuses more than 5 minutes | `OTP_POLICY.ttlSeconds`, `OTP_SETTINGS`; `otp_challenges_ttl_ck` |
| **At most 5 attempts** per code; admins may set 3–5 | `OTP_SETTINGS`; `otp_challenges_attempts_ck` |
| Each attempt is reserved atomically **before** comparing, so parallel guesses can't exceed the limit | `AuthService.verifyOtp` |
| Comparison in constant time | `safeEqualHex` |
| **Single use**: consumed with a conditional update; a used code can never be reopened, attempts never go down, expiry never moves later | `olfa_otp_guard` (P0095) |
| A new code closes every earlier open code for that number | `requestOtp` |
| Bound to the device that asked for it | `deviceId` check |
| Request limits per number, per IP and per device, plus a resend wait | `requestOtp` (admin-tunable) |
| Guess budget across codes: 15 per number and 30 per IP each hour | `verifyOtp` |

## 2. Sessions
- Access token: JWT HS256 (algorithm pinned on verify), **15 minutes**, carrying `typ: access` and the session id.
- Every request checks that the session row is still live, so logout and revocation take effect at once.
- Refresh token: 32 random bytes, returned once, stored only as SHA-256 (the DB refuses plain tokens). It lives 60 days and is kept in the phone's secure storage (Keychain / Keystore).
- **Rotation** on every refresh is atomic: of two refreshes with the same token, only one wins. The loser counts as a **replay** and revokes the whole token family (audited as `session.reuse_detected`).
- Refresh also re-checks the account: a deleted account gets 401, and a banned or suspended one gets the closed-account screen.
- **Logout** revokes the device's whole family. Revoking another device works from Settings → Devices. Admin bans revoke every session.
- A revoked session can never be reopened, and a session can't change its owner or token (`olfa_session_guard`).
- Real-time chat sockets re-check their session at least every 30 seconds and disconnect after a sign-out, revocation or ban.

## 3. Permissions
- **RBAC** for the dashboard: roles → permissions, one `@RequirePermissions` per admin route. Admin TOTP is required (`domain/rbac.ts`, `test/unit/rbac.test.ts`, `test/db/rbac_test.sh`).
- **Account types**: `@MembersOnly` and `@ProfessionalsOnly` on every route. The type is immutable by DB trigger.
- **Ownership on every id**: every user route filters by the caller (`where: { id, userId }`, `clientId`, `counselorId`, conversation membership through `assertCanChat`). Another person's id answers **404**, identical to a missing one, so ids can't be probed. Socket events validate ids before use.
- Database triggers keep the rules even if the API had a bug: blocked users, unmatched chats, quoted messages from the same conversation, plan audience, commission range.

## 4. Data
- All SQL is parameterised. Prisma queries and tagged `$queryRaw` bind every value. The one `$queryRawUnsafe` call runs a static SQL file with bind parameters only.
- One live account per phone number: unique index `users_phone_live_uq` plus an E.164 `CHECK` constraint.
- Input validation on the server: a global `ValidationPipe` with `whitelist` and `forbidNonWhitelisted`, so unknown fields are refused. DTOs set types, ranges and enums, ids are checked with `ParseUUIDPipe`, and the database adds CHECK constraints.

## 5. Rate limits and tampering
- Redis atomic counters: per route (`@RateLimit`), per user or IP, plus the OTP limits above and socket send/typing limits.
- **SecurityMonitor** handles refused tokens, wrong account type, 404 on an id route, unknown fields, rate limits and wrong codes:
  - each event is logged without bodies, phone numbers or tokens;
  - the first event in a 10-minute window, and every 20th one after it, goes to the audit log as `security.*` / `security.suspicious_burst`;
  - Dashboard → Audit log → "Tampering attempts" lists them.

## Not covered here (honest limits)
- Chat messages are encrypted in transit (TLS) and at rest by the database / storage provider. They are **not** end-to-end encrypted.
- iOS cannot block screenshots; the app hides chats during screen recording only.
