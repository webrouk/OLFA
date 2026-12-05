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
- Refresh token: 32 random bytes, returned once, stored only as SHA-256 (the DB refuses plain tokens). It is kept in the phone's secure storage (Keychain / Keystore). **Members stay signed in until they sign out:** the window slides — every refresh extends it to 365 days (`REFRESH_TTL_DAYS`), so only a year without opening the app ends it.
- **Rotation** on every refresh is atomic: of two refreshes with the same token, only one wins. The loser counts as a **replay** and revokes the whole token family (audited as `session.reuse_detected`).
- **Lost response ≠ theft.** If the phone sends a token, the server rotates it, but the reply never arrives (app killed, network cut), the same token may be presented again within **60 seconds**: the still-unused successor is rotated instead (atomically, so a second racer is still caught as a replay). Outside that window it is a replay as above.
- **The app only signs out when the server says the session is over** (401 from refresh: signed out, revoked from another device, replay, account deleted). No connection, timeouts or 5xx keep the session; the start screen goes straight in. A ban or suspension shows the closed-account screen.
- **App lock:** a signed-in member reopens the app with Face ID / fingerprint only (on by default where the phone has biometrics; Settings › Sign-in). It locks on a cold start and after a minute in the background. The OS answers yes/no; nothing biometric leaves the phone, and no SMS code is spent.
- Refresh also re-checks the account: a deleted account gets 401, and a banned or suspended one gets the closed-account screen.
- **Logout** revokes the device's whole family. Revoking another device works from Settings → Devices. Admin bans revoke every session.
- A revoked session can never be reopened, and a session can't change its owner or token (`olfa_session_guard`).
- Real-time chat sockets re-check their session at least every 30 seconds and disconnect after a sign-out, revocation or ban.

## 2b. Phone numbers
- One table of **mobile numbering plans** for the 244 countries (calling code, mobile lengths, how mobiles start) is shared by the server, the app and the preview (`backend/src/reference/phone-plans.json`, generated with `gen-phone-plans.py`). A code is only sent when the number fits the chosen country's plan **and** the calling code is that country's own — never to a number that would reach another country.
- **Changing the number** (Settings › Mobile number): `POST /v1/auth/phone/change` sends a code to the NEW number; the account keeps the old one until `POST /v1/auth/phone/confirm`. The code is bound to the account, the device and its purpose (`otp_challenges.purpose = 'phone_change'`, `user_id`, a CHECK keeps sign-in and number-change codes apart and the guard trigger freezes both). A number already used by another account is refused; 5 changes a day per account. On success every other device is signed out (`phone_changed`) and the audit log keeps masked numbers only.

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

## 6. Fake and duplicate accounts (devices, not IP)
- Each sign-in records two device identifiers, stored only as HMACs (`device_links`):
  - **INSTALL**: the app's install id;
  - **HARDWARE**: a fingerprint that survives reinstalling the app. On Android it is ANDROID_ID with the make and model; on iOS it is a Keychain id kept on this device only. The app sends only SHA-256 of it (`deviceFp`; `platform_assets/*/DeviceIdentity.*`).
- A device may **create** at most `antiabuse.maxAccountsPerDevice` accounts (default 2, dashboard range 1–5) within 365 days. Deleted accounts still count. Signing in to an existing account is never blocked.
- The limit is enforced by a database trigger under an advisory lock (P0096 → `DEVICE_LIMIT`), so two sign-ups at the same moment can't both pass.
- A ban (from the member page or an integrity case) blocks the phone, every install id, every hardware fingerprint, the licence and the payout accounts from opening a new account. Lifting the ban lifts them.
- The IP address is used only for rate limits.
- Not done yet: Play Integrity / App Attest. They need keys from the store accounts.

## 7. Chats
- TLS in transit: HTTPS and WSS only. TLS ends at the CDN / load balancer.
- **Sealed at rest**: message bodies use AES-256-GCM with a key per conversation (HKDF from `MESSAGE_ENC_KEYS`). The conversation id and sender id are bound as associated data, so a body copied into another chat, or attributed to someone else, does not open. Keys are versioned for rotation, and production refuses to start without a key (`domain/message-crypto.ts`, `MessageCipher`).
- Bodies are opened only for the two members of the conversation, for a message one of them reports (copied into the report for moderators), and for the sender's own data export.
- Search runs on the newest 3,000 of the user's own messages, opened in memory, because sealed text can't be indexed.
- Isolation: every read and write checks membership, a block or unmatch closes the chat, and socket rooms are per conversation.
- Not end-to-end encrypted (see below).

## 8. Location
- The app sends rounded coordinates, its reverse-geocoded country and the OS **mock-location** flag. The server decides what to believe (`domain/proximity.ts`):
  - mock or simulated positions are refused;
  - (0, 0) is refused;
  - a jump of more than 300 km faster than 1,000 km/h is refused;
  - every refusal is recorded as a `LOCATION_SPOOF` signal and in the audit log, and the old position stays.
- The device's country is kept only when an independent signal agrees: the network's country from the CDN header `CF-IPCountry`, the phone number's country, or the country already on file.
- Distances are computed only on the server and shown in steps (2 · 5 · 10 km, then every 5, 10 and 50 km, hidden past 500 km), so moving one's own position can't triangulate anyone. Coordinates are never returned.

## 9. Matching
- Compatibility, the candidate pool, filters, plan gating (countries outside your own, advanced filters), daily quotas and boosts are all computed on the server, from preferences stored on the server. Matching weights can be changed only from the dashboard.
- The app never sends a score or a result, and request bodies with unknown fields are refused.
- Likes go through mutual-preference and quota checks inside one transaction.

## 10. Abuse: reports, holds, violations, limits
- **Report → hold**: several independent reporters in 7 days put an account on hold. The default is 3, counting only accounts older than a day, so fresh accounts can't gang up. One "underage" report is enough. While on hold the account is hidden from Explore and can't like or compliment (DB trigger P0097 → `UNDER_REVIEW`); its current chats continue, and its open reports jump the queue.
- **Violations**: `user_violations` records upheld reports (weight 1–3 by reason), automatic holds and signals (spam, location spoofing). Reaching `safety.strikesToSuspend` points (default 3) within 180 days suspends the account for 7 days automatically. Moderators see the history, can place or lift a hold, and can still ban permanently.
- **Per-account limits**:
  - messages: 120 a minute, 200 a day per chat, and 1,000 a day across all chats;
  - likes: per hour and the plan's daily count;
  - compliments: monthly;
  - re-match requests: 20 an hour;
  - reports: 20 an hour;
  - the same text sent to more than 5 different chats within 10 minutes is refused as spam and recorded.

## Not covered here (honest limits)
- Chat messages are encrypted in transit (TLS) and at rest by the database / storage provider. They are **not** end-to-end encrypted.
- iOS cannot block screenshots; the app hides chats during screen recording only.
