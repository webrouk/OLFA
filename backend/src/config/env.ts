import { parseMasterKeys } from '../domain/message-crypto';
import { z } from 'zod';

/** All configuration comes from the environment and is validated at boot. */
const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'staging', 'production']).default('development'),
  PORT: z.coerce.number().int().default(3000),
  DATABASE_URL: z.string().url(),
  REDIS_URL: z.string().url(),
  CORS_ORIGINS: z.string().default(''), // comma-separated, e.g. https://admin.olfa.app

  JWT_ACCESS_SECRET: z.string().min(32),
  JWT_ACCESS_TTL_SECONDS: z.coerce.number().int().default(900),
  REFRESH_TTL_DAYS: z.coerce.number().int().default(365), // sliding: every refresh extends it; members stay signed in until they sign out
  ADMIN_JWT_SECRET: z.string().min(32),
  /// base64 of 32 bytes — seals admin TOTP secrets. Required for the admin dashboard in production.
  ADMIN_TOTP_KEY: z.string().refine((v) => Buffer.from(v, 'base64').length === 32, 'must be base64 of 32 bytes').optional(),
  /// Admins must use two-factor sign-in (default on).
  ADMIN_REQUIRE_TOTP: z.enum(['true', 'false']).default('true').transform((v) => v === 'true'),
  OTP_HMAC_SECRET: z.string().min(32),
  IP_HASH_PEPPER: z.string().min(16),

  SMS_PROVIDER: z.enum(['twilio', 'log']).default('twilio'),
  TWILIO_ACCOUNT_SID: z.string().optional(),
  TWILIO_AUTH_TOKEN: z.string().optional(),
  TWILIO_FROM: z.string().optional(),

  S3_ENDPOINT: z.string().url().optional(), // set for MinIO / R2
  S3_REGION: z.string().default('me-central-1'),
  S3_ACCESS_KEY_ID: z.string(),
  S3_SECRET_ACCESS_KEY: z.string(),
  S3_PRIVATE_BUCKET: z.string(), // originals, never public
  S3_PUBLIC_BUCKET: z.string(), // approved variants only, behind the CDN
  CDN_BASE_URL: z.string().url(),

  MODERATION_PROVIDER: z.enum(['rekognition', 'manual']).default('manual'),
  FCM_CREDENTIALS_JSON: z.string().optional(), // service account JSON
  /// Operations alerts (incidents, recoveries, daily error report): a Slack / Teams / Discord-style incoming webhook. Optional.
  ALERT_WEBHOOK_URL: z.string().url().optional(),
  /// Where the worker writes its liveness file (docker healthcheck reads it).
  WORKER_ALIVE_FILE: z.string().default('/tmp/olfa-worker-alive'),

  // Consultations are a person-to-person service: paid on the web gateway
  // (App Store guideline 3.1.3(d) / Play policy allow this for real-time 1:1 services).
  PAYMENT_PROVIDER: z.enum(['stripe', 'test']).default('stripe'),
  STRIPE_SECRET_KEY: z.string().optional(),
  STRIPE_WEBHOOK_SECRET: z.string().optional(),

  // Identifiers of permanently banned accounts are stored only as HMACs with this secret.
  IDENTITY_HMAC_SECRET: z.string().min(32).optional(),
  // Counselor payout details are sealed with AES-256-GCM: base64 of 32 random bytes.
  PAYOUT_ENC_KEY: z.string().refine((v) => Buffer.from(v, 'base64').length === 32, 'must be base64 of 32 bytes').optional(),
  // Chat messages are sealed at rest (AES-256-GCM, a key per conversation derived from these):
  // "1:<base64 of 32 bytes>" — add "2:<…>" to rotate; the highest version seals, all versions open.
  MESSAGE_ENC_KEYS: z.string().optional(),
  // Device fingerprints are stored only as HMACs with this secret (defaults to IDENTITY_HMAC_SECRET).
  DEVICE_HMAC_SECRET: z.string().min(32).optional(),

  // App Store (subscriptions). The root certificate is Apple Root CA - G3,
  // downloaded from https://www.apple.com/certificateauthority/ (DER or PEM file).
  APPLE_BUNDLE_ID: z.string().optional(),
  APPLE_ROOT_CA_PATH: z.string().optional(),
  APPLE_ALLOW_SANDBOX: z.enum(['true', 'false']).default('false'), // TestFlight / review builds
  APPLE_ISSUER_ID: z.string().optional(), // App Store Server API (optional: refresh on restore)
  APPLE_KEY_ID: z.string().optional(),
  APPLE_PRIVATE_KEY: z.string().optional(), // .p8 PEM, from the secret manager
  // App Store Connect API (team key, read access to app pricing) — syncs storefront prices
  ASC_ISSUER_ID: z.string().optional(),
  ASC_KEY_ID: z.string().optional(),
  ASC_PRIVATE_KEY: z.string().optional(), // .p8 PEM, from the secret manager
  ASC_APP_ID: z.string().optional(), // the app's Apple ID (numeric) in App Store Connect
  // Google Play (subscriptions)
  GOOGLE_PACKAGE_NAME: z.string().optional(),
  GOOGLE_SERVICE_ACCOUNT_JSON: z.string().optional(), // service account with "View financial data / Manage orders"
  GOOGLE_RTDN_TOKEN: z.string().min(24).optional(), // shared secret in the Pub/Sub push URL

  // ── network security (VPN / Tor / proxy / data center / scripts) — policy itself is in settings (network.policy)
  /// Proxies of our own in front of the API (load balancer, CDN): more X-Forwarded-For entries than this = another proxy.
  NET_TRUSTED_HOPS: z.coerce.number().int().min(0).max(5).default(1),
  /// Country / coordinates added by the edge (Cloudflare: CF-IPCountry; "visitor location headers" adds cf-iplatitude / cf-iplongitude).
  NET_COUNTRY_HEADER: z.string().default('cf-ipcountry'),
  NET_LAT_HEADER: z.string().default('cf-iplatitude'),
  NET_LON_HEADER: z.string().default('cf-iplongitude'),
  /// Tor exit addresses, one per line (refreshed every 6 hours). Empty = no Tor list.
  NET_TOR_LIST_URL: z.string().default('https://check.torproject.org/torbulkexitlist'),
  /// Optional public lists of VPN and data-center ranges (one CIDR per line), comma separated.
  NET_VPN_LIST_URLS: z.string().default(''),
  NET_DC_LIST_URLS: z.string().default(''),
  /// Optional address intelligence (catches VPNs no list has). proxycheck = proxycheck.io v2.
  NET_INTEL_PROVIDER: z.enum(['none', 'proxycheck']).default('none'),
  NET_INTEL_KEY: z.string().optional(),

  // ── monitoring
  /// Outside checks every 5 min: "name=url" or "name=url|text it must contain", comma separated.
  MONITOR_TARGETS: z.string().default(''),
  /// The developer's daily / weekly report (chat webhook). Defaults to ALERT_WEBHOOK_URL.
  REPORT_WEBHOOK_URL: z.string().url().optional(),
});

export type Env = z.infer<typeof schema>;

export function loadEnv(source: NodeJS.ProcessEnv = process.env): Env {
  const parsed = schema.safeParse(source);
  if (!parsed.success) {
    const issues = parsed.error.issues.map((i) => `${i.path.join('.')}: ${i.message}`).join('\n  ');
    throw new Error(`Invalid environment:\n  ${issues}`);
  }
  const env = parsed.data;
  if (env.NODE_ENV === 'production' && env.SMS_PROVIDER === 'log') {
    throw new Error('SMS_PROVIDER=log is not allowed in production');
  }
  if (env.SMS_PROVIDER === 'twilio' && (!env.TWILIO_ACCOUNT_SID || !env.TWILIO_AUTH_TOKEN || !env.TWILIO_FROM)) {
    throw new Error('Twilio credentials are required when SMS_PROVIDER=twilio');
  }
  if (env.NODE_ENV === 'production' && env.PAYMENT_PROVIDER === 'test') {
    throw new Error('PAYMENT_PROVIDER=test is not allowed in production');
  }
  if (env.NODE_ENV === 'production' && !env.MESSAGE_ENC_KEYS) {
    throw new Error('MESSAGE_ENC_KEYS is required in production (chat messages are encrypted at rest)');
  }
  if (env.MESSAGE_ENC_KEYS) parseMasterKeys(env.MESSAGE_ENC_KEYS); // throws on a malformed key
  if (env.PAYMENT_PROVIDER === 'stripe' && (!env.STRIPE_SECRET_KEY || !env.STRIPE_WEBHOOK_SECRET)) {
    throw new Error('STRIPE_SECRET_KEY and STRIPE_WEBHOOK_SECRET are required when PAYMENT_PROVIDER=stripe');
  }
  return env;
}

export const ENV = Symbol('ENV');
