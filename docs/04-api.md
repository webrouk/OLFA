# 04 — API Reference (v1)

Base URL `https://<host>/v1`. JSON only. Interactive OpenAPI/Swagger at `/docs` (non-production), raw spec at `/docs/openapi.json`.

## Languages

The app and the API speak Arabic (`ar`), English (`en`) and French (`fr`). The app opens in the
phone's language when it is one of these (any region) and in English otherwise; the user can
override it in Settings. The app sends that language as `Accept-Language` on every request.
The server applies the same rule (`src/domain/locale.ts`): SMS codes and new accounts take the
request's language, push notifications use the saved `users.locale` (`PUT /me/locale {locale: ar|en|fr}`),
and anything unknown falls back to English.

## Conventions

- **Auth**: `Authorization: Bearer <accessToken>` (JWT, 15 min). Refresh with `POST /auth/refresh` — tokens rotate; replaying an old refresh token revokes the whole device family.
- **Language**: `Accept-Language: ar|en` (SMS text, server-rendered pushes).
- **Validation**: unknown fields are rejected (`400`), all inputs validated (class-validator).
- **Account state**: endpoints marked *pending OK* work before approval (profile setup); everything else needs an `ACTIVE` account.
- **Errors** — always:
  ```json
  { "error": { "code": "QUOTA_EXCEEDED", "message": "…", "details": { }, "requestId": "…" } }
  ```

| code | HTTP | meaning |
|---|---|---|
| `VALIDATION` | 400 | bad input (`details.field`) |
| `UNAUTHORIZED` | 401 | missing/expired/revoked token |
| `FORBIDDEN` / `ACCOUNT_NOT_ACTIVE` / `BLOCKED` | 403 | not allowed |
| `NOT_FOUND` | 404 | also returned for resources you may not see (no IDOR leaks) |
| `CONFLICT` / `DUPLICATE` | 409 | already exists / already liked |
| `NOT_ELIGIBLE` / `UNDERAGE` | 422 | outside mutual preferences / under 18 |
| `ENTITLEMENT_REQUIRED` | 402 | paid feature (`details.feature`) |
| `QUOTA_EXCEEDED` / `RATE_LIMITED` / `OTP_COOLDOWN` / `OTP_LOCKED` | 429 | `details.retryAfter` when known |
| `OTP_INVALID` / `OTP_EXPIRED` | 400 | `details.attemptsLeft` |

## Authentication

| Method | Path | Auth | Notes |
|---|---|---|---|
| POST | `/auth/otp/request` | public | `{dialCode, nationalNumber, country, deviceId}` → `{challengeId, expiresInSeconds, resendAfterSeconds}`. Limits: 3/10 min per phone, 10/h per IP and per device, 45 s cooldown. |
| POST | `/auth/otp/verify` | public | `{challengeId, code, deviceId, platform, timezone?, locale?}` → tokens + `isNewUser`, `accountStatus`, `profileComplete`. 5 wrong attempts lock the challenge; code expires after 5 min; single use. |
| POST | `/auth/refresh` | public | `{refreshToken}` → new pair (rotation). |
| POST | `/auth/logout` | user · pending OK | revokes this device session. |
| GET | `/auth/sessions` | user · pending OK | signed-in devices. |
| DELETE | `/auth/sessions/:id` | user · pending OK | revoke a device. |
| PUT | `/auth/push-token` | user · pending OK | `{fcmToken}` for this device. |

## Profile & verification

| Method | Path | Auth | Notes |
|---|---|---|---|
| GET | `/me` | pending OK | owner view (phone, birth date, every photo with review status, preferences). |
| POST | `/me/profile` | pending OK | create — 18+ enforced server-side, `ageConfirmed: true`, `termsVersion`. |
| PATCH | `/me/profile` | pending OK | update; gender/birth date immutable; a name change on a live account waits for review. |
| PUT | `/me/preferences` | pending OK | partner preferences (hard filters); invalidates cached scores. |
| DELETE | `/me` | pending OK | request deletion: hidden immediately, all sessions revoked, purge after 30 days; signing in within 30 days restores. |
| GET | `/profiles/:id` | user | **public view**: no phone, no birth date, approved CDN photos only, location only if allowed, `isIdentityVerified` only from an ID check. |
| GET | `/interests` | public | catalogue (ar/en). |
| POST | `/me/photos/upload-url` | pending OK | `{position, mimeType, bytes, rightsConfirmed: true}` → presigned POST to **private** storage (type and max size bound into the signature). |
| POST | `/me/photos/:id/complete` | pending OK | queue processing (magic-byte check, EXIF strip, WebP variants, perceptual hash, moderation scan) → `PENDING_REVIEW`. |
| DELETE | `/me/photos/:id` | pending OK | soft delete + unpublish from CDN. |
| PUT | `/me/photos/order` | pending OK | `{photoIds[]}` |
| POST | `/me/verification/submit` | pending OK | `PENDING` review request (needs profile + ≥2 processed photos). |
| GET | `/me/verification` | pending OK | status, reject code/reason, badges (`photosReviewed`, `realPerson`, `identityVerified`), `canResubmit`. |

## Discovery, likes, matches

| Method | Path | Notes |
|---|---|---|
| GET | `/discovery?limit&ageMin&ageMax&countryCode&countryCodes&countryGroups&city&interests` | **Paid filters** `maritalStatuses, educations, occupation, minCompatibility`, multiple/non-basic interests → `402` on Free. **Countries (v0.30):** `countryCodes` (up to 60, ISO 3166-1 from countries.tsv) and `countryGroups` (`ar`, `en`, `fr` — Arabic-, English-, French-speaking countries from `country_language_groups.tsv`, expanded by the server) need Plus/Premium: any country other than the member's own → `402 searchOutsideCountry`; they narrow saved preferences, never widen them. Free filters for every plan: height/weight ranges, ethnicities, several religions/sects, regions (one searched country), languages, practice. Returns ranked public profiles with `compatibility`; each is recorded as shown (not repeated within the cooldown). |
| POST | `/likes` `{userId}` | account → mutual preferences → quota (atomic) → duplicate → save → mutual check → match (same transaction, per-pair lock) → notify both. `{matched, matchId, likesRemaining}` |
| POST | `/passes` `{userId}` | resurfaces after `matching.passResurfaceDays`. |
| POST | `/undo` `{userId}` | plan-limited (`daily_undos`); cannot undo a match. |
| GET | `/likes/received` | `{count, locked, profiles}` — identities only with `see_who_liked_you`. |
| GET | `/matches` | active matches with peer + `conversationId`. |
| POST | `/matches/:id/conversation` | starts the chat — spends 1 daily message credit, once per match (concurrent starts resolve to one conversation). |
| DELETE | `/matches/:id` | unmatch. |

## Quotas & plans

| Method | Path | Notes |
|---|---|---|
| GET | `/me/entitlements` | plan, features, `{likes, messages, undos}: {used, limit, remaining}`, `resetsAt` (UTC instant of the user's next local midnight). **The app's only source of truth.** |
| GET | `/plans` | public plan list + features + store product ids. Prices come from App Store / Google Play. |
| GET | `/me/payments` | payment history. |

Defaults (admin-editable, no app release needed): Free 10 likes / 1 message credit · Plus 100 / 5 · Premium 200 / 10.

## Messaging

REST: `GET /conversations`, `GET /conversations/:id/messages?before&limit`, `POST /conversations/:id/messages {clientMessageId (UUID), body}` (idempotent), `POST /conversations/:id/read`.

Realtime — Socket.IO namespace **`/chat`**, connect with `{ auth: { token: <accessToken> } }`:

| direction | event | payload |
|---|---|---|
| → server | `message:send` | `{conversationId, clientMessageId, body}` → ack `{ok, message}` / `{ok:false, error:{code}}` |
| → server | `typing` | `{conversationId, on}` |
| → server | `read` | `{conversationId}` |
| ← client | `message:new` | `{conversationId, message}` |
| ← client | `message:read` | `{conversationId, readerId, at}` |
| ← client | `typing` | `{conversationId, userId, on}` |

Messages consume quota per `chat.messagesConsumeCredit` (`start_only` default; or `every_message`) and a per-conversation anti-spam limit (`chat.continuationDailyLimit`). Blocked pairs cannot exchange messages.

### Photos, voice notes, phone safety, search (Nov 2026)

| method | path | notes |
|---|---|---|
| POST | `/conversations/:id/attachments {kind: IMAGE\|VOICE, mime, bytes, durationMs?, waveform?}` | returns a presigned S3 POST (private bucket). Photos ≤ 3 per message, compressed on device (≤2048 px, q86, EXIF stripped) and re-sanitised by the `chat-image` worker job. Voice ≤ 60 s, AAC-LC. |
| POST | `/conversations/:id/messages {clientMessageId, body?, attachmentIds?}` | `body` may be empty when attachments exist. DB trigger `olfa_attachment_guard` rejects >3 photos, more than one voice, or mixing (SQLSTATE P0020). |
| GET | `/conversations/:id/voice-quota` | `{used, limit}` — entitlement `voice_notes_per_conversation`: Free 10, Plus 30, Premium unlimited (-1). |
| GET | `/conversations/search?q=` | one field: partner names and message text, photo captions included. Arabic-aware via `olfa_fold()` (أ/إ/آ = ا, ة = ه, ى = ي, ؤ = و, ئ = ي, harakat/tatweel ignored, Arabic digits = 0-9) on trigram expression indexes; returns `{conversations[], messages[]}`. |

`GET /conversations` returns each row's `unread` (one grouped query) and `lastMessage {body, type, senderId, mine}`. `POST /conversations/:id/read` is called when a chat opens and when a message arrives while it is open; the `message:read` event goes to the reader's own devices (to clear badges — clients must not treat it as the peer reading) and to the peer only when both keep read receipts on. `typing` is only relayed where a message could be sent (not unmatched or closed chats).

Messages carry `containsPhone` (server-side detection, Arabic-Indic digits included). Clients show a safety note to both sides; the sender is warned before sending. Attachment URLs are short-lived signed GETs. Read receipts respect the reader's privacy setting (reciprocal).

## Safety & notifications

`GET/POST /blocks`, `DELETE /blocks/:userId`, `POST /reports {userId, reason, targetType?, targetId?, details?, block?}` (prioritised queue; `targetType: MESSAGE` stores a snapshot of the reported message for moderators), `GET /notifications`, `GET /notifications/unread-count`, `POST /notifications/:id/read`, `POST /notifications/read-all`, `DELETE /notifications/:id`.

Push sounds: APNs `sound` and Android channels `olfa_messages` / `olfa_matches` / `olfa_general` use Meetedia's own tones (`message.wav`, `match.wav`, `notification.wav`).

## Account, privacy & payments

| method | path | notes |
|---|---|---|
| GET/PUT | `/me/privacy` | visibility, incognito (Premium), online status and read receipts (both reciprocal), blur photos, show city — enforced by the server in discovery, presence and receipts. |
| GET | `/auth/sessions` · DELETE `/auth/sessions/:id` | signed-in devices (one session per device). |
| POST | `/me/freeze` · `/me/unfreeze` | hides the account everywhere; data, matches, chats and the store subscription are kept. |
| GET | `/me/export` | JSON copy of the user's data. |
| GET | `/me/payments?cursor=` | subscriptions and consultation payments/refunds, newest first. |
| POST | `/likes {toUserId, compliment?}` | compliment ≤ 300 chars; entitlement `monthly_compliments`: Free 3, Plus 10, Premium 20. |

Discovery filters accept `heightMin/heightMax` (cm) and `weightMin/weightMax` (kg).

## Account types (Nov 2026)

`PUT /me/account-type {type: MEMBER|PSYCHOLOGIST|FAMILY_COUNSELOR}` — chosen once at sign-up, after the gender step (which now also takes `heightCm` / `weightKg`). A DB trigger locks it once a profile exists (`account_type_locked`). Members get discovery, likes, matches, preferences and plans; professionals get the counselor desk, wallet and client chats. Member-only routes answer `wrong_account_type` to professionals and vice versa; professionals never appear in discovery and can't be liked.

Sign-up order — member: gender + height/weight → account type → about you (incl. religion & sect) → partner preferences → location → photos. Professional: gender + height/weight → account type → about your practice (licence, services, policy acceptance) → location → photo.

## Religion & sect

Reference keys come from `shared/reference/religions.tsv` (`GET /reference` includes them). Profile: `religion`, `sect` (must belong to the religion; consent required, `undisclosed` allowed). Preferences: `religions[]`, `sects[]` (`religion.sect`; a sect is only accepted under a chosen religion). Discovery filters: `religions=islam,christianity&sects=christianity.maronite` — a religion with no sect selected matches all of its sects; `undisclosed` profiles are excluded only when a religion filter is set.

## Professional wallet

| method | path | notes |
|---|---|---|
| GET | `/wallet` | balances per currency: available, pending (released `wallet.holdDays` after each completed session, default 7), minimum withdrawal, gross / fee / net totals, `payoutsOnHold` while an integrity case is open. |
| GET | `/wallet/entries?cursor=` | immutable ledger: EARNING (gross, fee, net), EARNING_REVERSAL (refund), WITHDRAWAL, WITHDRAWAL_RETURN, ADJUSTMENT. |
| GET/POST/DELETE | `/wallet/payout-methods` | IBAN, SWIFT, Wise, PayPal, Payoneer. Details AES-256-GCM encrypted (`PAYOUT_ENC_KEY`), only a mask is returned; fingerprints of banned accounts are refused. |
| GET/POST | `/wallet/withdrawals` · POST `/wallet/withdrawals/:id/cancel` | one open request per currency; the DB refuses a debit above the available balance. |

The fee is snapshotted on each consultation (`consultations.platformFeePercent`, default 15). The earning is written by a DB trigger when a consultation completes, and reversed on refund.

Admin: `GET /admin/withdrawals`, `POST /admin/withdrawals/:id/processing|paid|reject|failed` (failed/rejected return the money), `POST /admin/wallets/:counselorId/adjust`.

## Post-consultation questionnaire & integrity

`GET /consultations/pending-review` · `POST /consultations/:id/review` — mandatory before the member can book again (DB trigger, `review_required`). It asks for 5 ratings (overall, treatment, commitment, effectiveness, outcome), whether another session was agreed and where, and three safety questions: contact details shared, payment asked outside Meetedia, invitation to another app. Answers are confidential; the counselor sees only the overall rating.

Direct and indirect answers, plus phone numbers detected in consultation chats, become `counselor_integrity_signals`. Each (client, kind) counts once; a case opens when the 90-day score reaches 12 from at least 2 different clients. The counselor is notified, withdrawals pause, and they respond through `GET /counselors/me/integrity` and `POST /counselors/me/integrity/:id/respond`. A human decides via `POST /admin/integrity/cases/:id/decide {decision: CLEAR|WARN|SUSPEND|BAN, reason}`.

A permanent ban stores HMAC fingerprints (`IDENTITY_HMAC_SECRET`) of the phone, devices, licence and payout accounts in `banned_identities`. OTP requests, new accounts on a banned device, counselor applications with a banned licence and banned payout accounts are refused (`account_banned`).

## Store subscriptions

| method | path | notes |
|---|---|---|
| GET | `/subscriptions/products` | store product ids per plan and provider. |
| GET | `/subscriptions/me` | plan, the `accountToken` to attach to purchases, and the store state: status (ACTIVE, GRACE_PERIOD, BILLING_RETRY, ON_HOLD, PAUSED, PENDING, EXPIRED, REFUNDED, REVOKED), autoRenew, expiresAt, graceUntil, pendingPlan (downgrade at renewal), billingIssue, manageUrl. |
| POST | `/subscriptions/apple {signedTransaction, signedRenewalInfo?}` | StoreKit 2 JWS verified against Apple Root CA G3, then the App Store Server API. |
| POST | `/subscriptions/google {productId, purchaseToken}` | Play Developer API `subscriptionsv2`; acknowledged by the server. |
| POST | `/subscriptions/restore {apple[], google[]}` | re-attaches purchases; a receipt owned by another account is not transferred. |
| POST | `/subscriptions/apple/notifications` · `/subscriptions/google/rtdn?token=` | App Store Server Notifications v2 and Google RTDN: renewals, grace period, billing retry, on hold, pause, plan changes, refunds, revocations. |

The app finishes a store transaction only after the server accepts it, so an interrupted purchase is re-delivered on the next launch. Upgrades start immediately (Google: time proration); downgrades start at renewal (Google: deferred; Apple: subscription group). Cancelling is done in the store; the app links there.

## Admin (RBAC)

Admin JWTs are separate (`POST /admin/auth/login`). Every admin route declares the permissions it needs; every change is written to `audit_logs`.

| Method | Path | Permission |
|---|---|---|
| GET | `/admin/verification/queue` | `verification.review` |
| GET | `/admin/verification/:id` | `verification.review` (photos via 5-minute signed private URLs) |
| POST | `/admin/verification/:id/approve` `{rejectPhotoIds?}` | `verification.review` — publishes photos to CDN, grants badge, activates account, notifies |
| POST | `/admin/verification/:id/reject` `{code, reason, photoIds?}` | `verification.review` — stores reason, notifies, allows resubmission |
| GET/PUT | `/admin/matching/weights` | `settings.manage` (versioned) |
| GET | `/admin/plans` · PUT `/admin/plans/:code/entitlements` | `plans.manage` |
| GET | `/admin/settings` · PUT `/admin/settings/:key` | `settings.manage` |

## Health

`GET /health/live`, `GET /health/ready` (DB + Redis).

## Verification selfie (first sign-up, after the photos)

Criteria and review flow: [VERIFICATION.md](VERIFICATION.md).

| Method | Path | Notes |
|---|---|---|
| POST | `/v1/me/verification/selfie/challenge` | One-time capture: `{challengeId, gesture, expiresAt (10 min), criteria, limits, upload}` (presigned POST, image/jpeg ≤ 6 MB, private bucket) |
| POST | `/v1/me/verification/selfie` | `{challengeId, deviceChecks{faces, faceRatio, yaw, roll, leftEyeOpen?, rightEyeOpen?}, preferFemaleReviewer?}` → automatic checks → `LIVENESS` request for the team. `422 SELFIE_CHECKS_FAILED {failed:[criteria]}` |
| POST | `/v1/me/verification/submit` | `422 SELFIE_REQUIRED` until a selfie is waiting or approved |
| GET | `/v1/me/verification` | adds `selfie {required, status, rejectCode, submittedAt}` |
| GET | `/v1/admin/verification/queue` | profile reviews and stand-alone selfies, with `type` and `preferFemaleReviewer` |
| GET | `/v1/admin/verification/:id` | adds `selfie {url (signed, 5 min), gesture, checks, preferFemaleReviewer, criteria}` |

## Escrow, schedules, support, account closure (migration 20261124160000)

| Method | Path | Notes |
|---|---|---|
| GET | `/v1/counselors/:id/slots?offeringId=` | Bookable start times (UTC) from the counselor's weekly hours, time off, bookings + buffer, notice and horizon |
| POST | `/v1/consultations` | `slot` required when the counselor publishes a schedule; `409 SLOT_TAKEN`, `422 SLOT_UNAVAILABLE` |
| POST | `/v1/consultations/:id/review` | `sessionHappened` — yes (questionnaire) releases the held fee; no (`disputeReason`) opens a dispute |
| GET/PUT | `/v1/counselors/me/schedule` · PUT `/availability` · POST/DELETE `/time-off` | Controlled from the counselor's account |
| GET | `/v1/counselors/me/reviews` · PUT `/reviews/:consultationId/reply` | Rating breakdown + public reply |
| GET | `/v1/admin/consultations/disputes` · POST `/:id/escrow {decision: RELEASE|REFUND, reason}` | Support reads disputes (`consultations.manage`); releasing or refunding needs `payments.refund` too (finance) |
| GET | `/v1/support/faq?lang=` | Public, ar/en/fr |
| POST | `/v1/support/attachments` | Image/PDF ≤ 10 MB, presigned private upload |
| POST/GET | `/v1/support/tickets` · GET `/tickets/:id` · POST `/tickets/:id/messages` · POST `/tickets/:id/close` · GET `/unread` | In-page thread; staff replies arrive by socket `support:message` + push |
| POST | `/v1/support/appeal` | Closed accounts: `Authorization: Bearer <appealToken>` from the sign-in error |
| POST | `/v1/admin/users/:id/restrict {action: ban|suspend, until?, reason}` · `/unrestrict` | Permanent or temporary closure; sessions revoked |
| … | `/v1/admin/support/*` | Queue, thread, reply, status, FAQ CRUD |

Errors `403 ACCOUNT_BANNED` / `ACCOUNT_SUSPENDED` carry `{permanent, until, reason, since, appealToken}`. The app shows the closed-account screen from them.

## Discovery ads (native, Free plan only) — see docs/ADS.md

- `GET /v1/me/entitlements` adds `ads`:
  - Off: `{enabled:false, reason:'paid_plan'|'plan_off'|'switched_off'|'not_configured'}`.
  - On: `{enabled:true, placement:'discovery', firstAfter, interval, maxPerSession, preloadAhead, personalized, maxAdContentRating, units:{android, ios}}`.
  - Paid plans always get `enabled:false`.
- `GET /v1/admin/ads` and `PUT /v1/admin/ads` (permission `settings.manage`):
  - Body: `{enabled, freePlanShowsAds, firstAfter (1–50), interval (3–50), maxPerSession (0–50), preloadAhead (1–3), personalized, maxAdContentRating: G|PG|T|MA, units:{android, ios}}`.
  - Unit ids must look like `ca-app-pub-<16 digits>/<10 digits>`, or be empty.
  - Switching ads on needs at least one unit id. The change is audited (`settings.ads`).
- `PUT /v1/admin/plans/:code/entitlements` accepts `show_ads` for FREE only. A paid plan → 400, and the DB refuses it too (P0060).

## Consultation chats: retention, counselor inbox (migration 20261126090000)
- An ended consultation (completed, cancelled, declined, refunded or expired) keeps its chat for `consultations.chatRetentionDays` (30) after **the later of** the end and the last message. Any new message from either side restarts the 30 days. Then `olfa_run_retention()` deletes the conversation, its messages and attachments **for both people** (`deleted_consultation`); the consultation record itself stays (payments, reviews, disputes). Both get one warning `consultations.chatWarnBeforeDays` (3) days before.
- The chat stays writable until that date (DB trigger `olfa_message_guard`); past it the API answers 404 and the list no longer shows it, even before the hourly sweep.
- `GET /v1/conversations?section=CONSULTATION&consult=ACTIVE|ENDED|ARCHIVE&q=` — counselor inbox tabs and search (name or last message, Arabic spelling folded). Rows carry `consultState`, `folder`, `expiresAt` (deletion date) and, on the counselor side, the client's first name (`consultation.client.displayName`). Archive/restore use the existing `POST :id/archive|restore`.
- `GET /v1/conversations/:id/messages` returns `retention: { expiresAt, retentionDays }` for consultation chats (null `expiresAt` while the consultation runs).

## Payment retry
- `POST /v1/consultations/:id/payment` — a new payment attempt for a booking still `AWAITING_PAYMENT` inside its window (declined card or closed payment sheet). Same booking, time and note; earlier unfinished attempts are marked FAILED. Response = the booking response (`payment.clientSecret`).

## Managed accounts
- `GET /v1/me/manager` → `{ managerName, relation, phoneHolder, ownerConsentAt, since } | null`
- `PUT /v1/me/manager` `{ managerName, relation: FATHER|MOTHER|BROTHER|SISTER|GRANDPARENT|UNCLE|AUNT|LEGAL_GUARDIAN|RELATIVE|FRIEND, phoneHolder: OWNER|MANAGER, ownerConsent: true }` — members only; consent is required every time (DTO `Equals(true)` + `owner_consent_at NOT NULL`).
- `DELETE /v1/me/manager` — ends the arrangement (row kept with `revoked_at`, audit-logged).
- Public profiles carry `managedBy: { relation } | null` — never the manager's name. The owner's `/me` carries the full `manager`.
- Admin: `GET /v1/admin/users/:id` includes `accountManager`; `POST /v1/admin/users/:id/manager/revoke { reason }` (users.manage).

## In-chat compatibility questions
- `GET /v1/conversations/:id/compat` → `{ enabled, status: NOT_STARTED|IN_PROGRESS|RESULT, me: {answered,total,completed}, peer: {started,completed}, questions: [{id, domain, prompt{ar,en,fr}, options[{key,label}], answer}], result }` — my questions and answers only; the other person's progress, never their answers.
- `POST /v1/conversations/:id/compat/start` — either person; the question set (by gender) is fixed at this moment.
- `PUT /v1/conversations/:id/compat/answers { answers: [{questionId, optionKey}] }` — saved as chosen, changeable until the result exists. When **both** have answered everything the server computes the score once and adds a `COMPAT` message to the thread (`message.compat = { score, domains[{domain,score,topics}], agreed, talkAbout[] }`); realtime `message:new` + `compat:updated`.
- Scoring (`src/domain/compat.ts`): answers compared per topic; SCALE agreement = 1 − |a − b| / range, MATCH = same value; weighted mean, 0–100; per-domain scores.
- DB guarantees: answers only from members, only for questions in their own set, only existing options, frozen once the result exists (P0074); no result row unless both finished (P0075); answered questions keep their options (P0073).
- Admin (`settings.manage`): `GET|POST /v1/admin/compat/questions`, `PUT /v1/admin/compat/questions/:id`, `POST /v1/admin/compat/questions/:id/active {active}`, `PUT /v1/admin/compat/enabled {active}`; `GET /v1/admin/compat/stats` (users.read) — totals only.

## Counselor plans, directory placement, insights (migrations 20261127080000, 20261127090000)
Licensed professionals have their own account area: no Discovery, likes, member search or member plans (app redirect + `@MembersOnly` on the server), and never ads (ads only run in Discovery).
- **Plans:** `PRO_PLUS` and `PRO_PREMIUM` (`subscription_plans.audience = PROFESSIONAL`); `FREE` is everyone's base. A member can't hold a counselor plan and a counselor can't hold a member plan: `WRONG_ACCOUNT_TYPE` from `POST /v1/subscriptions/{apple|google}`, and DB trigger P0076.
- **Features** (admin-editable, DB trigger P0077): `directory_boost` 0/1/2 (FREE = 0), `featured_badge`, `profile_insights` (FREE = off). Defaults: Plus → boost 1 + insights; Premium → boost 2 + badge + insights.
- `GET /v1/plans?audience=PROFESSIONAL` → Free + counselor plans. Without the parameter → member plans (older apps are unchanged).
- `GET /v1/subscriptions/products` → only the products the signed-in account can buy (each with `audience`).
- `/v1/subscriptions/me|apple|google|restore` are open to counselors (each account type buys only its own plans).
- `GET /v1/counselors` order: boost (Premium, Plus, Free), then rating, number of ratings, id. Items carry `featured`; `nextCursor` is opaque (an old-style cursor restarts from the top).
- `GET /v1/counselors/:id` → also `featured`; a member opening it counts one profile view per day (`counselor_profile_views`, kept 90 days, viewer never exposed).
- `GET /v1/counselors/me/insights` (professionals) → `{ available: false, plan }` on Free, otherwise `{ available: true, plan, featured, boost, days: 30, views, uniqueVisitors, requests, conversion }` (conversion = paid requests ÷ unique visitors, 0–1).
- Admin: `GET /v1/admin/plans` (with `audience`), `PUT /v1/admin/plans/:code/entitlements` refuses counselor features on member plans and member features on counselor plans. Dashboard page: Plans & features.

## Subscription management (migration 20261128090000)
- **Plans** carry `nameFr`, `highlight` ("most popular") and taglines (`taglineAr|En|Fr`, ≤ 120). FREE is always on sale (DB check) and has no store products (trigger P0078).
- **Store products** carry `durationDays` (7, 30, 60, 90, 180 or 365) and an optional reference price (`referencePriceMinor` + ISO `currency`, both or neither). The price the user pays is always the one App Store / Google Play show; the app uses the reference price only when the store price can't load. A product id, store and plan never change once created (P0078).
- `GET /v1/plans` → also `nameFr`, `highlight`, taglines, and per active product `durationDays`, `referencePriceMinor`, `currency` (sorted by duration). The paywall and plans screen are built from this; dashboard edits show within ~30 s (entitlements cache).
- **Dashboard** (`plans.manage`): `GET /v1/admin/catalog` (plans + features + products + `entitledCount`), `PATCH /v1/admin/plans/:code`, `POST /v1/admin/plans/:code/products`, `PATCH /v1/admin/plan-products/:id`, `POST /v1/admin/subscriptions/:id/resync` (re-reads the store and applies it). `payments.read`: `GET /v1/admin/subscriptions?status&plan&provider&q&cursor` and `GET /v1/admin/subscriptions/summary`. Every change is audited.
- **Purchase validation & idempotency:** a plan is granted only after the server verifies the purchase with the store (App Store JWS / App Store Server API, Google Play Developer API); the app finishes the store transaction only after that, so a failed verify is retried by the store. Verify, restore and store notices for the same store subscription are serialized with a per-subscription advisory lock and re-read inside it; payments are unique per store transaction; notices are de-duplicated by event id. Renewal, grace, billing retry, cancellation, expiry, refund and revoke come from the store and update status, features and limits.
- **Daily sweep** (safety net when a store notice never arrives; access already ends at `expiresAt`): ACTIVE + auto-renew a day past expiry → EXPIRED, ACTIVE without renewal or CANCELLED an hour past → EXPIRED (one "expired" notice), GRACE_PERIOD past its grace → BILLING_RETRY. A later store notice still wins.

## My activity, counselor name search
- `GET /v1/swipes/recent` (members) → `{ items: [{ kind: LIKE|PASS, at, compliment, matched, profile }], limit: 30 }` — my own last 30 likes and passes, newest first; accounts gone, frozen or blocked either way are left out; `matched` = the like became an active match.
- `GET /v1/counselors?q=` — part of the counselor's display name (case-insensitive; `%` and `_` match literally), with the other filters.
- `GET /v1/counselors?sort=recommended|rating|experience` — `recommended` (default) = boost, rating, number of ratings; `rating` = rating, number of ratings; `experience` = years of experience, rating. Ties end on id. `nextCursor` carries the sort; a cursor from another sort restarts from the top.
- **Opposite gender only:** `GET /v1/profiles/:id` answers `404` when the viewer has the same gender; a like or pass between two people of the same gender is refused by a DB trigger (`P0079` → `NOT_ELIGIBLE`).

## v0.24 additions
- `GET /v1/profile-views` → `{ count, locked, limit: 30, items: [{ at, profile }] }`. Everyone gets `count`; `items` only with the plan feature `see_profile_viewers` (Premium; editable in the dashboard). Opening a profile (`GET /v1/profiles/:id`) records one view per viewer (newest 30 kept by a DB trigger); viewers in incognito are not recorded.
- Profile: `ethnicity` (key from `shared/reference/ethnicities.tsv`, `null` clears it) + `ethnicityConsent` (required unless `undisclosed`, enforced by a DB check). Public profiles return `ethnicity` (null when undisclosed). Religions/sects: 13 religions, 37 sects (keys stable).
- `GET /v1/discovery?ethnicities=a,b` (all plans). All search filters (nationality, religion/sects, ethnicity, marital status, education, occupation, city, height/weight, interests) now run inside the candidate SQL before the pool limit (bound JSON `$12`, gender-led indexes), so a narrow filter finds every matching account; the TypeScript checks remain as a second line.
- `GET /v1/plans?country=XX` → per product `referencePriceMinor`, `currency`, `priceCountry` (the storefront's synced price, else the base price). See `docs/PRICING.md`.
- Admin: `GET /v1/admin/store-prices`, `POST /v1/admin/store-prices/sync` (`plans.manage`).

## v0.25 — boosts & exposure
- `GET /v1/boosts` → `{ plan, intervalHours, expiryHours, durationMinutes, maxHeld, available, credits: [{ grantedAt, expiresAt }], nextGrantAt, active: { startsAt, endsAt, shown, likes } | null, last: {…} | null, exposure: { shown24h, dailyShare } }`. Credits are granted lazily at their exact schedule times (row-locked, unique per time).
- `POST /v1/boosts` → same body. Spends the credit expiring first and boosts for `boost.durationMinutes`. Errors: `QUOTA_EXCEEDED {quota:'boosts', nextGrantAt}`, `CONFLICT {reason:'boost_active'|'incognito'}`, `ACCOUNT_NOT_ACTIVE`. DB: a trigger spends exactly one live credit of the same member (`P0080`), an exclusion constraint allows one boost at a time, boosts are never edited.
- Discovery: candidates.sql branch C adds members boosted now; ranking applies exposure tiers (`domain/boosts.ts`, `applyExposure`) using SHOWN impressions of the last 24 h (`discovery_history_shown_candidate_idx`).
- Plan features `boost_interval_hours` (0–720, 0 = none) and `daily_exposure`; settings `boost.expiryHours`, `boost.durationMinutes`, `boost.maxPerPage`.


### Admin team, roles and audit (v0.27)

See docs/ROLES.md for the model. All routes are under `/v1/admin`.

| Method | Path | Permission | Notes |
|---|---|---|---|
| POST | `/me/password {current, next}` | signed in | Required after a one-time password; reachable before two-factor set-up |
| GET | `/team` | `admins.manage` | Members with roles, effective permissions, 2FA state, last sign-in |
| GET | `/team/roles` | `admins.manage` | Roles with their permissions and member counts; all permissions with descriptions |
| POST | `/team {email, name, roles[]}` | `admins.manage` | Returns `{id, temporaryPassword}` once; stored as argon2id; must be changed at first sign-in |
| PUT | `/team/:id/roles {roles[]}` | `admins.manage` | Not yourself; only a super admin grants/removes `super_admin`; the last active super admin stays |
| PUT | `/team/:id/active {active}` | `admins.manage` | Effective on the next request |
| POST | `/team/:id/reset-access` | `admins.manage` | New one-time password and a fresh two-factor set-up |
| GET | `/audit?action=&entityId=&before=` | `audit.read` | Newest first, 100 per page (`next` cursor) |

`POST /admin/auth/login` also returns `passwordChangeRequired`; while it is true every other route answers 403 `{passwordChangeRequired: true}`.

### Sign in vs sign up (app)

Both use `POST /auth/otp/request` and `POST /auth/otp/verify` (no password). The app shows two pages — *Create your account* (`/auth/phone`, with the terms checkbox) and *Sign in* (`/auth/sign-in`) — and `profileComplete` in the verify answer decides where the member goes next: an unknown number on the sign-in page continues to sign-up, a known number on the sign-up page goes straight in.

### Explore order

`GET /discovery?sort=nearest|best` — the app sends the member's choice (Search & filters → Explore order); boosts and fair exposure apply in both.

### v0.28 — profile structure, reference data, biometric sign-in

**Profile** (`POST /me/profile`, `PATCH /me/profile`) also takes:
`regionCode` (ISO 3166-2, must be inside `countryCode`; null clears; moving country drops an old one),
`languages` (ISO 639 codes from `spoken_languages`, ≤ 8),
`religiosity` (`very_practicing | practicing | moderate | not_practicing | prefer_not`; needs a shared religion with consent — DB trigger P0082),
and the existing `hasChildren`, `wantsChildren`, `smoking`, `willingToRelocate`. Public profiles show
`regionCode` (with the city's visibility), `languages`, `religiosity` (not when the religion is private) and the four family/lifestyle answers.

**Discovery** `GET /discovery` new filters: `regions` (free; codes of the searched country — 400 otherwise),
`languages` (free; speaks at least one), `religiosity` (free; only members who shared theirs),
`occupationCategories` (paid). All run inside `candidates.sql` on indexes (`user_profiles_region_idx`, GIN `user_profiles_languages_idx`, `user_profiles_religiosity_idx`).

**Reference tables** (generated by `shared/reference/generate.py`): `regions` (3,400+ first-level regions in ~200 countries; Arabic names for the 22 Arab League countries, GB, US, CA, DE, AU, FR and main Turkish provinces), `spoken_languages` (79, CLDR names), `occupation_categories` (26) and `occupations` (294), `religions` (22) and `sects` (67).

**Face ID / fingerprint**

| Method | Path | Notes |
|---|---|---|
| POST | `/auth/biometric` | Signed in. Turns it on for this session's device; returns `{secret, maxIdleDays}` once (server keeps SHA-256 only) |
| DELETE | `/auth/biometric` | Turns it off for this device |
| POST | `/auth/biometric/login {deviceId, secret, platform, appVersion?}` | Public. Returns tokens + a new `secret` (rotated every use). 401 `{biometric: 'invalid'}` when revoked, another device, idle > `auth.biometricMaxIdleDays` (90) — the app then uses the SMS code |

Credentials are revoked on account deletion, admin restriction and integrity bans. The first sign-in on any device is always by SMS code.

### v0.32
- `POST /conversations/:id/messages` (and socket `message:send`) take `replyToId` (a message of the same conversation); every message carries `replyTo: { id, senderId, type, body (≤160), deleted } | null`.
- `GET/PUT /admin/otp` (settings.manage): OTP settings with safe ranges and last-24 h stats; `PUT` body `{ values: { "otp.ttlSeconds": 300, … } }`. Out-of-range values are refused, also through `PUT /admin/settings/:key`.
- `GET /admin/users` adds `country`, `countryGroup` (ar|en|fr), `gender`; `GET /admin/users/:id` adds region, languages, nationality, height/weight, completeness, `occupationCategory` and `activity`.

### v0.34
- `GET /v1/discovery` for an account awaiting review (`PENDING_VERIFICATION` / `REJECTED`): allowed (browse-only) but **every filter is ignored** — only `limit` is kept. Likes, passes, compliments and profile pages still answer `ACCOUNT_NOT_ACTIVE` until approval.
- Discovery never returns an account that the team has not verified (status `ACTIVE` + `PROFILE_REVIEW` + approved photos).
- Plan feature `commission_percent` (FREE and PRO_* plans, 0–30; DB trigger P0077): `PUT /admin/plans/:code/entitlements {values:{commission_percent}}`. `GET /v1/subscriptions/plans` returns it for counselor plans; `GET /v1/wallet` `commissionPercent` is the counselor's current plan value. The consultation fee is fixed when it is paid (`olfa_counselor_commission`).


### v0.36 — security
- OTP: 6 digits, valid 180 s by default (admin range 60–300), at most 5 attempts (admin range 3–5), single use; a new code closes earlier ones; 15 wrong guesses per number and 30 per IP per hour across codes → `429 RATE_LIMITED`.
- `POST /auth/refresh`: atomic rotation; a replayed or raced token revokes the family (`401`); a deleted account → `401`, banned / suspended → `ACCOUNT_BANNED` / `ACCOUNT_SUSPENDED`.
- `POST /auth/logout`: revokes the device's whole token family.
- JWTs are verified with HS256 only. Chat sockets re-check the session every 30 s and disconnect when it is revoked.
- Tampering signals are written to the audit log as `security.*` (see docs/SECURITY.md).

### v0.37 — anti-abuse
- `POST /auth/otp/verify` accepts `deviceFp` (64 hex = SHA-256 of the device fingerprint). New errors: `DEVICE_LIMIT` (403, creating an account on a device past the limit), `UNDER_REVIEW` (403, like or compliment while on hold), `SPAM_SUSPECTED` (429, same text to many chats), `LOCATION_REJECTED` (422, `details.reason`: `mocked` · `null_island` · `impossible_travel`).
- `PUT /me/location` accepts `mocked` (bool). The device country is kept only when the network country (`CF-IPCountry`), the phone country or the country on file agrees.
- `distanceKm` on profiles is now a step (2, 5, 10, 15 … 500).
- Admin: `GET /admin/users/:id/violations`, `POST /admin/users/:id/hold {on, reason}`. `POST /admin/reports/:id/resolve` returns `suspended`. Reports list the reported member's hold, report count and violation count. Banning a member also blocks the member's identities.
- Settings: `antiabuse.maxAccountsPerDevice`, `antiabuse.deviceWindowDays`, `safety.autoHoldReporters`, `safety.strikesToSuspend`, `chat.accountDailyLimit`, `chat.duplicateFanout`. Env: `MESSAGE_ENC_KEYS` (required in production), `DEVICE_HMAC_SECRET`.

