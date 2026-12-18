-- v0.36 · Sign-in and session hardening, enforced by the database as well as the API.
--   · OTP: valid 3 minutes by default (at most 5), at most 5 attempts, stored only as an
--     HMAC (64 hex), a used or closed code can never be re-opened, attempts only go up.
--   · Sessions: only hashes of refresh tokens are stored; a revoked session stays revoked.

-- current settings follow the new policy (an admin can still shorten them)
UPDATE system_settings SET value = '180'::jsonb WHERE key = 'otp.ttlSeconds' AND (value #>> '{}')::int > 180;
UPDATE system_settings SET value = '5'::jsonb WHERE key = 'otp.maxVerifyAttempts' AND (value #>> '{}')::int > 5;

-- codes still open from before this release are closed (they were issued for up to 15 minutes)
UPDATE otp_challenges SET consumed_at = now() WHERE consumed_at IS NULL AND expires_at > created_at + interval '5 minutes';

ALTER TABLE otp_challenges
  ADD CONSTRAINT otp_challenges_hash_ck CHECK (code_hash ~ '^[0-9a-f]{64}$') NOT VALID,
  ADD CONSTRAINT otp_challenges_attempts_ck CHECK (max_attempts BETWEEN 1 AND 5 AND attempts >= 0 AND attempts <= max_attempts) NOT VALID,
  ADD CONSTRAINT otp_challenges_ttl_ck CHECK (expires_at > created_at AND expires_at <= created_at + interval '5 minutes') NOT VALID;

ALTER TABLE user_sessions
  ADD CONSTRAINT user_sessions_hash_ck CHECK (refresh_token_hash ~ '^[0-9a-f]{64}$') NOT VALID;

-- one-way state: a consumed code is never re-opened, attempts never go back,
-- the code and the number never change after issue
CREATE OR REPLACE FUNCTION olfa_otp_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.consumed_at IS NOT NULL AND NEW.consumed_at IS DISTINCT FROM OLD.consumed_at THEN
    RAISE EXCEPTION 'a used sign-in code cannot be reused' USING ERRCODE = 'P0095';
  END IF;
  IF NEW.attempts < OLD.attempts OR NEW.code_hash <> OLD.code_hash OR NEW.phone_e164 <> OLD.phone_e164 OR NEW.expires_at > OLD.expires_at THEN
    RAISE EXCEPTION 'sign-in codes only move forward' USING ERRCODE = 'P0095';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER otp_challenges_guard BEFORE UPDATE ON otp_challenges FOR EACH ROW EXECUTE FUNCTION olfa_otp_guard();

CREATE OR REPLACE FUNCTION olfa_session_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.revoked_at IS NOT NULL AND NEW.revoked_at IS NULL THEN
    RAISE EXCEPTION 'a revoked session cannot be re-opened' USING ERRCODE = 'P0095';
  END IF;
  IF NEW.refresh_token_hash <> OLD.refresh_token_hash OR NEW.user_id <> OLD.user_id OR NEW.family_id <> OLD.family_id THEN
    RAISE EXCEPTION 'a session keeps its owner and token' USING ERRCODE = 'P0095';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER user_sessions_guard BEFORE UPDATE ON user_sessions FOR EACH ROW EXECUTE FUNCTION olfa_session_guard();

-- the security log is reviewed by time and by person
CREATE INDEX IF NOT EXISTS audit_logs_security_idx ON audit_logs (created_at DESC) WHERE action LIKE 'security.%';
