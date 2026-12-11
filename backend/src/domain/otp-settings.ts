import { OTP_POLICY } from './security';

/**
 * Sign-in code (OTP) settings an admin can change, with safe ranges. Values
 * outside a range are refused (never clamped silently), so a typo cannot open
 * the door to brute force or lock everyone out.
 */
export const OTP_SETTINGS = {
  'otp.ttlSeconds': { min: 60, max: 300, fallback: OTP_POLICY.ttlSeconds },
  'otp.resendCooldownSeconds': { min: 15, max: 300, fallback: OTP_POLICY.resendCooldownSeconds },
  'otp.maxVerifyAttempts': { min: 3, max: 5, fallback: OTP_POLICY.maxVerifyAttempts },
  'otp.perPhoneMaxRequests': { min: 1, max: 10, fallback: OTP_POLICY.perPhoneMaxRequests },
  'otp.perPhoneWindowSeconds': { min: 300, max: 86_400, fallback: OTP_POLICY.perPhoneWindowSeconds },
  'otp.perIpMaxRequests': { min: 3, max: 100, fallback: OTP_POLICY.perIpMaxRequests },
  'otp.perIpWindowSeconds': { min: 300, max: 86_400, fallback: OTP_POLICY.perIpWindowSeconds },
} as const;
export type OtpNumberKey = keyof typeof OTP_SETTINGS;

/** The domain on the SMS's last line ("@sukna.online #123456"): a plain host name. */
export const isSmsDomain = (v: unknown): v is string =>
  typeof v === 'string' && v.length <= 63 && /^(?=.{3,63}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$/.test(v);

/** Problems with one OTP setting (empty = fine); non-OTP keys are not checked here. */
export function otpSettingProblem(key: string, value: unknown): string | null {
  if (key === 'otp.smsDomain') return isSmsDomain(value) ? null : 'must be a domain such as sukna.online';
  const r = (OTP_SETTINGS as Record<string, { min: number; max: number }>)[key];
  if (!r) return null;
  if (typeof value !== 'number' || !Number.isInteger(value)) return 'must be a whole number';
  if (value < r.min || value > r.max) return `must be between ${r.min} and ${r.max}`;
  return null;
}

/** The code must stay valid longer than the wait before a new one can be asked. */
export function otpCombinationProblem(v: Record<string, unknown>): string | null {
  const ttl = Number(v['otp.ttlSeconds'] ?? OTP_POLICY.ttlSeconds);
  const cool = Number(v['otp.resendCooldownSeconds'] ?? OTP_POLICY.resendCooldownSeconds);
  return cool >= ttl ? 'the resend wait must be shorter than the code validity' : null;
}
