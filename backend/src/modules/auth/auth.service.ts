import { Inject, Injectable } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { createHmac, randomUUID } from 'node:crypto';
import { Prisma } from '@prisma/client';
import { ENV, Env } from '../../config/env';
import { AppError, ErrorCode } from '../../common/errors';
import { AuditService, PrismaService, RateLimiter, SettingsService } from '../../common/infra';
import { checkOtp, generateOtp, hashOtp, newRefreshToken, OTP_POLICY, safeEqualHex, sha256 } from '../../domain/security';
import { isValidTimeZone } from '../../domain/quota-period';
import { restrictionDetails, restrictionOf } from '../../domain/restriction';
import { BiometricLoginDto, RequestOtpDto, VerifyOtpDto } from './auth.dto';
import { checkBiometric } from '../../domain/biometric';
import { SMS_PROVIDER, SmsProvider } from './sms.provider';
import { BansService } from '../integrity/integrity.module';
import { AppLocaleCode } from '../../domain/locale';
import { checkPhone, countryOfE164 } from '../../domain/phone-plan';

/** How long a just-rotated refresh token may be presented again (lost response). */
export const REFRESH_REUSE_WINDOW_MS = 60_000;

@Injectable()
export class AuthService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly jwt: JwtService,
    private readonly limiter: RateLimiter,
    private readonly settings: SettingsService,
    private readonly audit: AuditService,
    @Inject(SMS_PROVIDER) private readonly sms: SmsProvider,
    @Inject(ENV) private readonly env: Env,
    private readonly bans: BansService,
  ) {}

  /** Steps 1–3: validate phone, apply abuse limits, store a hashed OTP, send SMS. */
  async requestOtp(dto: RequestOtpDto, ipHash: string, locale: AppLocaleCode = 'en') {
    // the number must fit the chosen country's mobile plan, with that country's own calling code
    const checked = checkPhone(dto.country, dto.dialCode, dto.nationalNumber);
    if (!checked.ok) throw new AppError(ErrorCode.VALIDATION, 'Invalid phone number', { field: 'nationalNumber', reason: checked.reason });
    const phone = checked.e164;
    // A permanently banned number gets no code (and no SMS cost).
    await this.bans.assertNotBanned('PHONE', phone);

    return this.sendCode(phone, dto.deviceId, ipHash, locale, 'signin', null);
  }

  /** Limits, cooldown, a hashed code (only the newest one works) and the SMS. */
  private async sendCode(phone: string, deviceId: string, ipHash: string, locale: AppLocaleCode, purpose: 'signin' | 'phone_change', userId: string | null) {
    const cooldown = await this.settings.get('otp.resendCooldownSeconds', OTP_POLICY.resendCooldownSeconds);
    const ttl = await this.settings.get('otp.ttlSeconds', OTP_POLICY.ttlSeconds);
    const maxAttempts = await this.settings.get('otp.maxVerifyAttempts', OTP_POLICY.maxVerifyAttempts);

    // Abuse prevention: per phone, per IP and per device windows (Redis, atomic); admin-tunable.
    const [perPhone, perPhoneWin, perIp, perIpWin] = await Promise.all([
      this.settings.get('otp.perPhoneMaxRequests', OTP_POLICY.perPhoneMaxRequests),
      this.settings.get('otp.perPhoneWindowSeconds', OTP_POLICY.perPhoneWindowSeconds),
      this.settings.get('otp.perIpMaxRequests', OTP_POLICY.perIpMaxRequests),
      this.settings.get('otp.perIpWindowSeconds', OTP_POLICY.perIpWindowSeconds),
    ]);
    await this.limiter.hit(`otp:phone:${phone}`, perPhone, perPhoneWin);
    await this.limiter.hit(`otp:ip:${ipHash}`, perIp, perIpWin);
    await this.limiter.hit(`otp:device:${deviceId}`, perIp, perIpWin);

    const last = await this.prisma.otpChallenge.findFirst({ where: { phoneE164: phone }, orderBy: { createdAt: 'desc' } });
    if (last) {
      const wait = Math.ceil((last.createdAt.getTime() + cooldown * 1000 - Date.now()) / 1000);
      if (wait > 0) throw new AppError(ErrorCode.OTP_COOLDOWN, 'Please wait before requesting a new code', { retryAfter: wait });
    }

    const code = generateOtp();
    // only the newest code works: any earlier open code for this number is closed
    await this.prisma.otpChallenge.updateMany({ where: { phoneE164: phone, consumedAt: null }, data: { consumedAt: new Date() } });
    const challenge = await this.prisma.otpChallenge.create({
      data: {
        phoneE164: phone,
        codeHash: hashOtp(this.env.OTP_HMAC_SECRET, phone, code),
        maxAttempts,
        ipHash,
        deviceId,
        purpose,
        userId,
        expiresAt: new Date(Date.now() + ttl * 1000),
      },
    });
    const body = {
      ar: `رمز التحقق في ميتيديا: ${code}. لا تشاركه مع أحد.`,
      en: `Your Meetedia code is ${code}. Do not share it.`,
      fr: `Votre code Meetedia est ${code}. Ne le partagez avec personne.`,
    }[locale];
    // Last line = domain-bound one-time code (iOS offers it only to Meetedia; Android's
    // SMS User Consent API reads the 6 digits from any line).
    const domain = await this.settings.get<string>('otp.smsDomain', 'sukna.online');
    await this.sms.send(phone, `${body}\n\n@${domain} #${code}`);
    return { challengeId: challenge.id, expiresInSeconds: ttl, resendAfterSeconds: cooldown };
  }

  /** Steps 4–6: verify, create the account if new, open a device session. */
  async verifyOtp(dto: VerifyOtpDto, meta: { ipHash: string; userAgent?: string; locale?: AppLocaleCode }) {
    const c = await this.prisma.otpChallenge.findUnique({ where: { id: dto.challengeId } });
    if (!c || c.deviceId !== dto.deviceId) throw new AppError(ErrorCode.OTP_INVALID);
    if (c.purpose !== 'signin') throw new AppError(ErrorCode.OTP_INVALID); // a phone-change code never signs in
    await this.spendCode(c, dto.code, meta.ipHash);

    const now = new Date();
    await this.bans.assertNotBanned('PHONE', c.phoneE164);
    // A device that belonged to a banned account cannot open a NEW account.
    const known = await this.prisma.user.findFirst({ where: { phoneE164: c.phoneE164, deletedAt: null }, select: { id: true } });
    const installHash = this.deviceHash('INSTALL', dto.deviceId);
    const hardwareHash = dto.deviceFp ? this.deviceHash('HARDWARE', dto.deviceFp) : null;
    if (!known) {
      await this.bans.assertNotBanned('DEVICE', dto.deviceId);
      if (hardwareHash) await this.bans.assertNotBanned('DEVICE', hardwareHash, true);
    }
    const country = await this.countryForDial(c.phoneE164);
    const { user, isNew } = await this.prisma.$transaction(async (tx) => {
      const existing = await tx.user.findFirst({ where: { phoneE164: c.phoneE164, deletedAt: null } });
      if (existing) {
        // Signing in during the 30-day deletion grace period restores the account.
        const restored = existing.deletionRequestedAt
          ? await tx.user.update({ where: { id: existing.id }, data: { deletionRequestedAt: null } })
          : existing;
        return { user: restored, isNew: false };
      }
      const created = await tx.user.create({
        data: {
          phoneE164: c.phoneE164,
          phoneCountry: country,
          phoneVerifiedAt: now,
          // the app's language (it follows the phone: ar / en / fr, otherwise en)
          locale: dto.locale ?? meta.locale ?? 'en',
          timezone: dto.timezone && isValidTimeZone(dto.timezone) ? dto.timezone : 'UTC',
        },
      });
      // the device that creates an account is recorded; the database refuses a device
      // past antiabuse.maxAccountsPerDevice (P0096 → DEVICE_LIMIT, the sign-up rolls back)
      await this.linkDevice(tx, created.id, installHash, hardwareHash, dto.platform, true);
      return { user: created, isNew: true };
    });
    if (!isNew) await this.linkDevice(this.prisma, user.id, installHash, hardwareHash, dto.platform, false);

    const restricted = await this.restrictionError(user);
    if (restricted) throw restricted;
    if (user.status === 'SUSPENDED') await this.prisma.user.update({ where: { id: user.id }, data: { status: 'ACTIVE', suspendedUntil: null } });
    const tokens = await this.openSession(user.id, dto, meta);
    if (isNew) await this.audit.record({ actorType: 'USER', actorId: user.id, action: 'user.register', entityType: 'user', entityId: user.id, ipHash: meta.ipHash });
    const profile = await this.prisma.userProfile.findUnique({ where: { userId: user.id }, select: { userId: true } });
    const counselor = profile ? null : await this.prisma.counselorProfile.findUnique({ where: { userId: user.id }, select: { userId: true } });
    return { ...tokens, isNewUser: isNew, accountStatus: user.status === 'SUSPENDED' ? 'ACTIVE' : user.status, accountType: user.accountType, profileComplete: !!profile || !!counselor };
  }

  /** Checks and consumes a code exactly once (attempt reserved atomically before comparing). */
  private async spendCode(c: { id: string; phoneE164: string; codeHash: string; attempts: number; maxAttempts: number; expiresAt: Date; consumedAt: Date | null }, code: string, ipHash: string) {
    // A guess budget per number and per IP across codes (new codes do not reset it).
    await this.limiter.hit(`otp:verify:phone:${c.phoneE164}`, 15, 3600);
    await this.limiter.hit(`otp:verify:ip:${ipHash}`, 30, 3600);

    const now0 = new Date();
    const pre = checkOtp(
      { codeHash: c.codeHash, attempts: c.attempts, maxAttempts: c.maxAttempts, expiresAt: c.expiresAt, consumedAt: c.consumedAt },
      c.codeHash, // state only: expiry / lock / used
      now0,
    );
    if (pre !== 'ok') throw new AppError(pre === 'expired' ? ErrorCode.OTP_EXPIRED : pre === 'locked' ? ErrorCode.OTP_LOCKED : ErrorCode.OTP_INVALID);
    // Reserve the attempt atomically BEFORE comparing: parallel guesses can never
    // exceed the maximum (each one needs its own slot).
    const slot = await this.prisma.otpChallenge.updateMany({
      where: { id: c.id, consumedAt: null, expiresAt: { gt: now0 }, attempts: { lt: c.maxAttempts } },
      data: { attempts: { increment: 1 } },
    });
    if (slot.count !== 1) throw new AppError(ErrorCode.OTP_LOCKED, undefined, { attemptsLeft: 0 });
    if (!safeEqualHex(c.codeHash, hashOtp(this.env.OTP_HMAC_SECRET, c.phoneE164, code))) {
      const used = c.attempts + 1;
      throw new AppError(used >= c.maxAttempts ? ErrorCode.OTP_LOCKED : ErrorCode.OTP_INVALID, undefined, { attemptsLeft: Math.max(0, c.maxAttempts - used) });
    }

    // Consume exactly once even under concurrent verifies (a code is never reused).
    const consumed = await this.prisma.otpChallenge.updateMany({ where: { id: c.id, consumedAt: null }, data: { consumedAt: new Date() } });
    if (consumed.count !== 1) throw new AppError(ErrorCode.OTP_INVALID);
  }

  // ───────────── changing the phone number (signed in) ─────────────

  /** Sends a code to the NEW number; the account keeps the old one until it is confirmed. */
  async requestPhoneChange(userId: string, dto: RequestOtpDto, ipHash: string, locale: AppLocaleCode) {
    const checked = checkPhone(dto.country, dto.dialCode, dto.nationalNumber);
    if (!checked.ok) throw new AppError(ErrorCode.VALIDATION, 'Invalid phone number', { field: 'nationalNumber', reason: checked.reason });
    const me = await this.prisma.user.findUnique({ where: { id: userId }, select: { phoneE164: true } });
    if (!me) throw new AppError(ErrorCode.UNAUTHORIZED);
    if (me.phoneE164 === checked.e164) throw new AppError(ErrorCode.VALIDATION, 'This is already your number', { field: 'nationalNumber', reason: 'same' });
    await this.bans.assertNotBanned('PHONE', checked.e164);
    // per account too: changing numbers again and again is not a way to send SMS
    await this.limiter.hit(`otp:phonechange:${userId}`, 5, 86_400);
    const taken = await this.prisma.user.findFirst({ where: { phoneE164: checked.e164, deletedAt: null }, select: { id: true } });
    if (taken) throw new AppError(ErrorCode.CONFLICT, 'This number belongs to another account', { field: 'nationalNumber', reason: 'taken' });
    return this.sendCode(checked.e164, dto.deviceId, ipHash, locale, 'phone_change', userId);
  }

  /** Confirms the new number with its code; other devices are signed out. */
  async confirmPhoneChange(userId: string, sessionId: string, dto: { challengeId: string; code: string; deviceId: string }, ipHash: string) {
    const c = await this.prisma.otpChallenge.findUnique({ where: { id: dto.challengeId } });
    // the code must have been asked by this account, from this device, for a number change
    if (!c || c.purpose !== 'phone_change' || c.userId !== userId || c.deviceId !== dto.deviceId) throw new AppError(ErrorCode.OTP_INVALID);
    await this.spendCode(c, dto.code, ipHash);
    await this.bans.assertNotBanned('PHONE', c.phoneE164);
    const before = await this.prisma.$transaction(async (tx) => {
      const taken = await tx.user.findFirst({ where: { phoneE164: c.phoneE164, deletedAt: null, NOT: { id: userId } }, select: { id: true } });
      if (taken) throw new AppError(ErrorCode.CONFLICT, 'This number belongs to another account', { reason: 'taken' });
      const u = await tx.user.findUniqueOrThrow({ where: { id: userId }, select: { phoneE164: true } });
      await tx.user.update({ where: { id: userId }, data: { phoneE164: c.phoneE164, phoneCountry: countryOfE164(c.phoneE164), phoneVerifiedAt: new Date() } });
      // a new number is a new key to the account: every other device signs in again
      const current = await tx.userSession.findUnique({ where: { id: sessionId }, select: { familyId: true } });
      await tx.userSession.updateMany({ where: { userId, revokedAt: null, ...(current ? { NOT: { familyId: current.familyId } } : {}) }, data: { revokedAt: new Date(), revokedReason: 'phone_changed' } });
      return u.phoneE164;
    });
    // numbers are never written to the audit log in full
    const mask = (e: string) => `${e.slice(0, 4)}…${e.slice(-2)}`;
    await this.audit.record({ actorType: 'USER', actorId: userId, action: 'user.phone_changed', entityType: 'user', entityId: userId, before: { phone: mask(before) }, after: { phone: mask(c.phoneE164) } });
    return { phone: c.phoneE164, country: countryOfE164(c.phoneE164) };
  }

  /** HMAC of a device identifier (the raw id is never stored). */
  private deviceHash(kind: 'INSTALL' | 'HARDWARE', value: string): string {
    const secret = this.env.DEVICE_HMAC_SECRET ?? this.env.IDENTITY_HMAC_SECRET ?? `device:${this.env.OTP_HMAC_SECRET}`;
    return createHmac('sha256', secret).update(`${kind}:${value.trim()}`).digest('hex');
  }

  private async linkDevice(db: Prisma.TransactionClient | PrismaService, userId: string, install: string, hardware: string | null, platform: string, registered: boolean) {
    for (const [kind, valueHash] of [['INSTALL', install], ['HARDWARE', hardware]] as const) {
      if (!valueHash) continue;
      await db.$executeRaw`
        INSERT INTO device_links (user_id, kind, value_hash, platform, registered)
        VALUES (${userId}::uuid, ${kind}, ${valueHash}, ${platform}, ${registered})
        ON CONFLICT (kind, value_hash, user_id) DO UPDATE SET last_seen_at = now()`;
    }
  }

  /** Refresh-token rotation with reuse detection (a replayed token revokes the family). */
  async refresh(refreshToken: string) {
    const hash = sha256(refreshToken);
    const s = await this.prisma.userSession.findUnique({ where: { refreshTokenHash: hash } });
    if (!s) throw new AppError(ErrorCode.UNAUTHORIZED);
    if (s.revokedAt && s.revokedReason?.startsWith('admin_')) {
      // closed by the admin panel: tell the app why (closed-account screen), not a silent sign-out
      const u = await this.prisma.user.findUnique({ where: { id: s.userId }, select: { id: true, status: true, suspendedUntil: true, restrictionReason: true, restrictedAt: true } });
      const restricted = u && (await this.restrictionError(u));
      throw restricted || new AppError(ErrorCode.UNAUTHORIZED);
    }
    // Lost response, not theft: the app sent this token, the server rotated it, but the
    // phone never received the new one (killed, offline, timeout). Within a short reuse
    // window the still-unused successor is retired and a fresh one issued, so a person is
    // never signed out by a bad connection. Outside the window it is treated as a replay.
    if (s.revokedAt && s.revokedReason === 'rotated' && Date.now() - s.revokedAt.getTime() <= REFRESH_REUSE_WINDOW_MS) {
      const successor = await this.prisma.userSession.findFirst({
        where: { familyId: s.familyId, revokedAt: null, createdAt: { gte: new Date(s.revokedAt.getTime() - 5_000) } },
        orderBy: { createdAt: 'desc' },
      });
      // rotating the successor is atomic too: a second racer is still caught as a replay
      if (successor) return this.issueFrom(successor);
    }
    if (s.revokedAt) {
      await this.prisma.userSession.updateMany({
        where: { familyId: s.familyId, revokedAt: null },
        data: { revokedAt: new Date(), revokedReason: 'token_reuse' },
      });
      await this.audit.record({ actorType: 'SYSTEM', action: 'session.reuse_detected', entityType: 'user', entityId: s.userId });
      throw new AppError(ErrorCode.UNAUTHORIZED);
    }
    return this.issueFrom(s);
  }

  /** Rotates a live session: closes it and opens its successor (sliding expiry). */
  private async issueFrom(s: { id: string; userId: string; familyId: string; deviceId: string; platform: string; appVersion: string | null; fcmToken: string | null; ipHash: string | null; userAgent: string | null; expiresAt: Date }) {
    if (s.expiresAt < new Date()) throw new AppError(ErrorCode.UNAUTHORIZED);
    // the account itself must still be allowed in (deleted / banned / suspended)
    const owner = await this.prisma.user.findUnique({ where: { id: s.userId }, select: { id: true, status: true, deletedAt: true, suspendedUntil: true, restrictionReason: true, restrictedAt: true } });
    if (!owner || owner.deletedAt) throw new AppError(ErrorCode.UNAUTHORIZED);
    const blocked = await this.restrictionError(owner);
    if (blocked) throw blocked;

    const next = newRefreshToken();
    // Rotate atomically: of two requests with the same token only one wins; the
    // other is treated as a replay and closes the whole family.
    const created = await this.prisma.$transaction(async (tx) => {
      const won = await tx.userSession.updateMany({ where: { id: s.id, revokedAt: null }, data: { revokedAt: new Date(), revokedReason: 'rotated' } });
      if (won.count !== 1) return null;
      return tx.userSession.create({
        data: {
          userId: s.userId,
          familyId: s.familyId,
          refreshTokenHash: next.hash,
          deviceId: s.deviceId,
          platform: s.platform,
          appVersion: s.appVersion,
          fcmToken: s.fcmToken,
          ipHash: s.ipHash,
          userAgent: s.userAgent,
          expiresAt: new Date(Date.now() + this.env.REFRESH_TTL_DAYS * 86_400_000),
        },
      });
    });
    if (!created) {
      await this.prisma.userSession.updateMany({ where: { familyId: s.familyId, revokedAt: null }, data: { revokedAt: new Date(), revokedReason: 'token_reuse' } });
      await this.audit.record({ actorType: 'SYSTEM', action: 'session.reuse_detected', entityType: 'user', entityId: s.userId });
      throw new AppError(ErrorCode.UNAUTHORIZED);
    }
    return { accessToken: await this.signAccess(s.userId, created.id), accessTokenExpiresIn: this.env.JWT_ACCESS_TTL_SECONDS, refreshToken: next.token };
  }

  /**
   * Banned / suspended → the error the app turns into the closed-account screen. It carries a
   * short-lived appeal token so the person can still write to support (POST /support/appeal).
   */
  private async restrictionError(user: { id: string; status: string; suspendedUntil?: Date | null; restrictionReason?: string | null; restrictedAt?: Date | null }) {
    const r = restrictionOf(user);
    if (r.kind === 'none') return null;
    const appealToken = await this.jwt.signAsync({ sub: user.id, typ: 'appeal' }, { secret: this.env.JWT_ACCESS_SECRET, expiresIn: 7200 });
    return new AppError(r.kind === 'banned' ? ErrorCode.ACCOUNT_BANNED : ErrorCode.ACCOUNT_SUSPENDED, undefined, { ...restrictionDetails(r), appealToken });
  }

  /** Signing out closes this device's session and its whole refresh-token family. */
  async logout(sessionId: string) {
    const s = await this.prisma.userSession.findUnique({ where: { id: sessionId }, select: { familyId: true, userId: true } });
    if (!s) return;
    await this.prisma.userSession.updateMany({ where: { familyId: s.familyId, revokedAt: null }, data: { revokedAt: new Date(), revokedReason: 'logout' } });
    await this.audit.record({ actorType: 'USER', actorId: s.userId, action: 'auth.logout', entityType: 'user', entityId: s.userId });
  }

  async listSessions(userId: string, currentSessionId: string) {
    const rows = await this.prisma.userSession.findMany({
      where: { userId, revokedAt: null, expiresAt: { gt: new Date() } },
      select: { id: true, platform: true, appVersion: true, createdAt: true, lastUsedAt: true },
      orderBy: { lastUsedAt: 'desc' },
    });
    return rows.map((r) => ({ ...r, current: r.id === currentSessionId }));
  }

  async revokeSession(userId: string, sessionId: string) {
    const r = await this.prisma.userSession.updateMany({ where: { id: sessionId, userId, revokedAt: null }, data: { revokedAt: new Date(), revokedReason: 'user_revoked' } });
    if (r.count === 0) throw new AppError(ErrorCode.NOT_FOUND);
  }

  async setPushToken(sessionId: string, fcmToken: string) {
    await this.prisma.userSession.update({ where: { id: sessionId }, data: { fcmToken } });
  }

  // ───────────── Face ID / fingerprint ─────────────

  /** Turns biometric sign-in on for the device of the current session; returns the device secret once. */
  async biometricEnroll(userId: string, sessionId: string) {
    const s = await this.prisma.userSession.findUniqueOrThrow({ where: { id: sessionId }, select: { deviceId: true } });
    const secret = newRefreshToken();
    await this.prisma.$transaction([
      this.prisma.biometricCredential.updateMany({ where: { userId, deviceId: s.deviceId, revokedAt: null }, data: { revokedAt: new Date() } }),
      this.prisma.biometricCredential.create({ data: { userId, deviceId: s.deviceId, secretHash: secret.hash } }),
    ]);
    await this.audit.record({ actorType: 'USER', actorId: userId, action: 'auth.biometric_on', entityType: 'user', entityId: userId });
    return { secret: secret.token, maxIdleDays: await this.settings.get('auth.biometricMaxIdleDays', 90) };
  }

  async biometricDisable(userId: string, sessionId: string) {
    const s = await this.prisma.userSession.findUniqueOrThrow({ where: { id: sessionId }, select: { deviceId: true } });
    await this.prisma.biometricCredential.updateMany({ where: { userId, deviceId: s.deviceId, revokedAt: null }, data: { revokedAt: new Date() } });
    await this.audit.record({ actorType: 'USER', actorId: userId, action: 'auth.biometric_off', entityType: 'user', entityId: userId });
  }

  /**
   * Signs in with the device secret the OS released after Face ID / fingerprint.
   * The secret is replaced on every use. Anything wrong → 401 with
   * `biometric: 'invalid'`, and the app falls back to the SMS code.
   */
  async biometricLogin(dto: BiometricLoginDto, meta: { ipHash: string; userAgent?: string }) {
    const invalid = () => new AppError(ErrorCode.UNAUTHORIZED, 'Sign in with the SMS code', { biometric: 'invalid' });
    const c = await this.prisma.biometricCredential.findUnique({ where: { secretHash: sha256(dto.secret) } });
    if (!c) throw invalid();
    const check = checkBiometric(c, dto.deviceId, new Date(), await this.settings.get('auth.biometricMaxIdleDays', 90));
    if (check !== 'ok') {
      if (check === 'idle' || check === 'other_device') await this.prisma.biometricCredential.update({ where: { id: c.id }, data: { revokedAt: new Date() } });
      throw invalid();
    }
    const user = await this.prisma.user.findUnique({ where: { id: c.userId } });
    if (!user || user.deletedAt) throw invalid();
    await this.bans.assertNotBanned('PHONE', user.phoneE164);
    const restricted = await this.restrictionError(user);
    if (restricted) throw restricted;
    const next = newRefreshToken();
    // Rotate only if nobody used this secret in the meantime (a copy loses the race).
    const rotated = await this.prisma.biometricCredential.updateMany({ where: { id: c.id, secretHash: c.secretHash, revokedAt: null }, data: { secretHash: next.hash, lastUsedAt: new Date() } });
    if (rotated.count !== 1) throw invalid();
    if (user.deletionRequestedAt) await this.prisma.user.update({ where: { id: user.id }, data: { deletionRequestedAt: null } });
    if (user.status === 'SUSPENDED') await this.prisma.user.update({ where: { id: user.id }, data: { status: 'ACTIVE', suspendedUntil: null } });
    const tokens = await this.openSession(user.id, dto, meta);
    await this.audit.record({ actorType: 'USER', actorId: user.id, action: 'auth.biometric_login', entityType: 'user', entityId: user.id, ipHash: meta.ipHash });
    const profile = await this.prisma.userProfile.findUnique({ where: { userId: user.id }, select: { userId: true } });
    const counselor = profile ? null : await this.prisma.counselorProfile.findUnique({ where: { userId: user.id }, select: { userId: true } });
    return { ...tokens, secret: next.token, isNewUser: false, accountStatus: user.status === 'SUSPENDED' ? 'ACTIVE' : user.status, accountType: user.accountType, profileComplete: !!profile || !!counselor };
  }

  private async openSession(userId: string, dto: { deviceId: string; platform: 'ios' | 'android' | 'web'; appVersion?: string }, meta: { ipHash: string; userAgent?: string }) {
    // One live session per device: signing in again on the same device replaces it.
    await this.prisma.userSession.updateMany({ where: { userId, deviceId: dto.deviceId, revokedAt: null }, data: { revokedAt: new Date(), revokedReason: 'replaced' } });
    const rt = newRefreshToken();
    const session = await this.prisma.userSession.create({
      data: {
        userId,
        familyId: randomUUID(),
        refreshTokenHash: rt.hash,
        deviceId: dto.deviceId,
        platform: dto.platform,
        appVersion: dto.appVersion,
        ipHash: meta.ipHash,
        userAgent: meta.userAgent?.slice(0, 200),
        expiresAt: new Date(Date.now() + this.env.REFRESH_TTL_DAYS * 86_400_000),
      },
    });
    return { accessToken: await this.signAccess(userId, session.id), accessTokenExpiresIn: this.env.JWT_ACCESS_TTL_SECONDS, refreshToken: rt.token };
  }

  private signAccess(userId: string, sessionId: string) {
    return this.jwt.signAsync({ sub: userId, sid: sessionId, typ: 'access' }, { secret: this.env.JWT_ACCESS_SECRET, expiresIn: this.env.JWT_ACCESS_TTL_SECONDS });
  }

  private async countryForDial(e164: string): Promise<string> {
    return countryOfE164(e164);
  }
}
