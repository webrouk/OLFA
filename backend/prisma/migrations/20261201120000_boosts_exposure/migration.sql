-- Boosts and fair exposure.
--  • Every member has a daily exposure share (times shown in Explore per rolling
--    24 h at normal priority): plan feature daily_exposure.
--  • Boost credits: one every boost_interval_hours (Free 48, Plus 24, Premium 12);
--    each lives boost.expiryHours (72 h) and unused ones add up until then.
--  • Using a credit boosts the profile for boost.durationMinutes (30): it enters
--    the candidate pool of matching viewers even when farther away, and is placed
--    first (at most boost.maxPerPage per page).

-- Exposure is counted from what Explore actually showed.
CREATE INDEX discovery_history_shown_candidate_idx ON discovery_history (candidate_id, created_at DESC) WHERE action = 'SHOWN';

CREATE TABLE boost_credits (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  granted_at timestamptz NOT NULL,
  expires_at timestamptz NOT NULL,
  used_at    timestamptz,
  CONSTRAINT boost_credits_lifetime CHECK (expires_at > granted_at),
  CONSTRAINT boost_credits_used_in_life CHECK (used_at IS NULL OR (used_at >= granted_at AND used_at < expires_at)),
  -- accrual grants at exact schedule times: running it twice adds nothing
  CONSTRAINT boost_credits_once UNIQUE (user_id, granted_at)
);
CREATE INDEX boost_credits_available_idx ON boost_credits (user_id, expires_at) WHERE used_at IS NULL;

-- Where each member's credit schedule stands (one row per member, locked while accruing).
CREATE TABLE boost_accrual (
  user_id        uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  next_grant_at  timestamptz NOT NULL,
  interval_hours int NOT NULL CHECK (interval_hours > 0)
);

CREATE TABLE boosts (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  credit_id  uuid NOT NULL UNIQUE REFERENCES boost_credits(id),
  starts_at  timestamptz NOT NULL DEFAULT now(),
  ends_at    timestamptz NOT NULL,
  CONSTRAINT boosts_window CHECK (ends_at > starts_at AND ends_at <= starts_at + interval '24 hours'),
  -- one boost at a time per member
  CONSTRAINT boosts_no_overlap EXCLUDE USING gist (user_id WITH =, tstzrange(starts_at, ends_at) WITH &&)
);
CREATE INDEX boosts_active_idx ON boosts (ends_at, user_id);

-- A boost spends exactly one of the member's own credits, unused and alive at the start.
CREATE FUNCTION olfa_boost_spend_credit() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  UPDATE boost_credits SET used_at = NEW.starts_at
  WHERE id = NEW.credit_id AND user_id = NEW.user_id AND used_at IS NULL
    AND granted_at <= NEW.starts_at AND expires_at > NEW.starts_at;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'no usable boost credit' USING ERRCODE = 'P0080';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER boosts_spend_credit BEFORE INSERT ON boosts FOR EACH ROW EXECUTE FUNCTION olfa_boost_spend_credit();
CREATE FUNCTION olfa_boost_immutable() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'boosts are history: not edited' USING ERRCODE = 'P0080';
END $$;
CREATE TRIGGER boosts_immutable BEFORE UPDATE ON boosts FOR EACH ROW EXECUTE FUNCTION olfa_boost_immutable();

-- Plan values (admin-editable like every plan feature).
INSERT INTO feature_entitlements (plan_id, feature_key, value)
SELECT p.id, f.key, f.value
FROM subscription_plans p
JOIN (VALUES ('FREE','boost_interval_hours','48'::jsonb), ('PLUS','boost_interval_hours','24'), ('PREMIUM','boost_interval_hours','12'),
             ('FREE','daily_exposure','50'), ('PLUS','daily_exposure','75'), ('PREMIUM','daily_exposure','100')) AS f(code, key, value)
  ON f.code = p.code::text
ON CONFLICT (plan_id, feature_key) DO NOTHING;

INSERT INTO system_settings (key, value, description) VALUES
  ('boost.expiryHours', '72', 'A boost credit expires this many hours after it is earned; unused credits add up until then'),
  ('boost.durationMinutes', '30', 'How long one boost keeps a profile at the top of Explore'),
  ('boost.maxPerPage', '3', 'At most this many boosted profiles lead one Explore page; the rest keep their normal place')
ON CONFLICT (key) DO NOTHING;
