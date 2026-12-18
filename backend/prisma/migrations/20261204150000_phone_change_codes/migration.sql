-- v0.41 — changing the phone number is confirmed with a code sent to the NEW number.
-- A code is either for signing in (no account attached) or for a number change
-- (attached to the account that asked); the two never mix.
ALTER TABLE otp_challenges
  ADD COLUMN purpose varchar(16) NOT NULL DEFAULT 'signin',
  ADD COLUMN user_id uuid REFERENCES users(id) ON DELETE CASCADE;

ALTER TABLE otp_challenges
  ADD CONSTRAINT otp_challenges_purpose_ck CHECK (
    (purpose = 'signin' AND user_id IS NULL) OR (purpose = 'phone_change' AND user_id IS NOT NULL)
  );

CREATE INDEX otp_challenges_user_idx ON otp_challenges (user_id) WHERE user_id IS NOT NULL;

-- the guard also keeps purpose and owner fixed after issue
CREATE OR REPLACE FUNCTION olfa_otp_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.consumed_at IS NOT NULL AND NEW.consumed_at IS DISTINCT FROM OLD.consumed_at THEN
    RAISE EXCEPTION 'a used sign-in code cannot be reused' USING ERRCODE = 'P0095';
  END IF;
  IF NEW.attempts < OLD.attempts OR NEW.code_hash <> OLD.code_hash OR NEW.phone_e164 <> OLD.phone_e164 OR NEW.expires_at > OLD.expires_at
     OR NEW.purpose <> OLD.purpose OR NEW.user_id IS DISTINCT FROM OLD.user_id THEN
    RAISE EXCEPTION 'sign-in codes only move forward' USING ERRCODE = 'P0095';
  END IF;
  RETURN NEW;
END $$;

-- members stay signed in until they sign out: the refresh window slides to a year
-- (env REFRESH_TTL_DAYS, default 365); nothing to migrate — every refresh extends it.
