-- v0.37 · Anti-abuse: accounts per device, chat bodies sealed at rest, moderation hold after
-- reports, a violations record, and spam signals.

-- ═════════════ 1. Accounts per device (not by IP) ═════════════
-- Two identifiers per device, both stored only as HMACs:
--   INSTALL  the app's install id (changes when the app is reinstalled)
--   HARDWARE a device fingerprint that survives reinstalling (Android ANDROID_ID,
--            iOS a Keychain id kept across reinstalls) with model and OS family
-- "registered" marks the device an account was CREATED on; signing in elsewhere
-- only adds a link. A device may create at most antiabuse.maxAccountsPerDevice
-- accounts within antiabuse.deviceWindowDays (deleted accounts still count).
CREATE TABLE device_links (
  id            bigserial PRIMARY KEY,
  user_id       uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind          varchar(10) NOT NULL CHECK (kind IN ('INSTALL', 'HARDWARE')),
  value_hash    char(64) NOT NULL CHECK (value_hash ~ '^[0-9a-f]{64}$'),
  platform      varchar(10),
  registered    boolean NOT NULL DEFAULT false,
  first_seen_at timestamptz NOT NULL DEFAULT now(),
  last_seen_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (kind, value_hash, user_id)
);
CREATE INDEX device_links_registered_idx ON device_links (kind, value_hash, first_seen_at) WHERE registered;
CREATE INDEX device_links_user_idx ON device_links (user_id);

INSERT INTO system_settings (key, value, description) VALUES
  ('antiabuse.maxAccountsPerDevice', '2', 'Accounts one device may create (1–5)'),
  ('antiabuse.deviceWindowDays', '365', 'Window for counting accounts per device (days)'),
  ('safety.autoHoldReporters', '3', 'Distinct reporters in 7 days that put an account on hold for review'),
  ('safety.strikesToSuspend', '3', 'Upheld violations (weighted, 180 days) that suspend an account for 7 days'),
  ('chat.accountDailyLimit', '1000', 'Messages one account may send per day, all chats together'),
  ('chat.duplicateFanout', '5', 'Same text to this many different chats within 10 minutes = spam')
ON CONFLICT (key) DO NOTHING;

-- the database enforces the limit too (two sign-ups at the same moment cannot both pass)
CREATE OR REPLACE FUNCTION olfa_device_limit() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE lim int; win int; n int;
BEGIN
  IF NOT NEW.registered THEN RETURN NEW; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('device:' || NEW.kind || ':' || NEW.value_hash, 0));
  lim := LEAST(5, GREATEST(1, olfa_setting_int('antiabuse.maxAccountsPerDevice', 2)));
  win := GREATEST(1, olfa_setting_int('antiabuse.deviceWindowDays', 365));
  SELECT count(DISTINCT user_id) INTO n FROM device_links
   WHERE kind = NEW.kind AND value_hash = NEW.value_hash AND registered AND user_id <> NEW.user_id
     AND first_seen_at > now() - make_interval(days => win);
  IF n >= lim THEN
    RAISE EXCEPTION 'device account limit reached' USING ERRCODE = 'P0096';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER device_links_limit BEFORE INSERT OR UPDATE OF registered ON device_links
  FOR EACH ROW EXECUTE FUNCTION olfa_device_limit();

-- ═════════════ 2. Chat messages sealed at rest ═════════════
-- Bodies are AES-256-GCM sealed by the API with a key per conversation; the
-- column holds "e<version>.<iv>.<tag>.<ciphertext>" (plain text written before
-- this release stays readable). Sealed text is longer, and cannot be indexed.
DROP INDEX IF EXISTS messages_body_fold_trgm_idx;
ALTER TABLE messages ALTER COLUMN body TYPE text;
ALTER TABLE messages ADD CONSTRAINT messages_body_len_ck CHECK (char_length(body) <= 12000);

-- ═════════════ 3. Reports → hold → review; a record of violations ═════════════
ALTER TABLE users
  ADD COLUMN moderation_hold_at timestamptz,
  ADD COLUMN moderation_hold_reason varchar(60);
CREATE INDEX users_moderation_hold_idx ON users (moderation_hold_at) WHERE moderation_hold_at IS NOT NULL;

CREATE TABLE user_violations (
  id         bigserial PRIMARY KEY,
  user_id    uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind       varchar(40) NOT NULL,           -- REPORT_UPHELD · AUTO_HOLD · SPAM · LOCATION_SPOOF · DEVICE_LIMIT · CONTACT_SHARE · ADMIN_WARNING
  severity   smallint NOT NULL CHECK (severity BETWEEN 0 AND 3), -- 0 = signal only, 1–3 = strike weight
  source     varchar(10) NOT NULL CHECK (source IN ('AUTO', 'ADMIN', 'REPORT')),
  report_id  uuid REFERENCES reports(id) ON DELETE SET NULL,
  details    jsonb NOT NULL DEFAULT '{}',
  created_by uuid REFERENCES admin_users(id),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX user_violations_user_idx ON user_violations (user_id, created_at DESC);

-- A held account is hidden from Explore and cannot send likes or compliments
-- (current chats continue). Holds come from several independent reports or
-- one "underage" report; only a moderator lifts them.
CREATE OR REPLACE FUNCTION olfa_report_hold() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE n int; need int;
BEGIN
  need := GREATEST(2, olfa_setting_int('safety.autoHoldReporters', 3));
  -- reporters count once each, only accounts older than a day (fresh accounts can't gang up)
  SELECT count(DISTINCT r.reporter_id) INTO n FROM reports r JOIN users u ON u.id = r.reporter_id
   WHERE r.reported_user_id = NEW.reported_user_id AND r.created_at > now() - interval '7 days'
     AND u.created_at < now() - interval '1 day' AND u.status = 'ACTIVE';
  IF (n >= need OR NEW.reason = 'UNDERAGE')
     AND EXISTS (SELECT 1 FROM users WHERE id = NEW.reported_user_id AND moderation_hold_at IS NULL) THEN
    UPDATE users SET moderation_hold_at = now(), moderation_hold_reason = CASE WHEN NEW.reason = 'UNDERAGE' THEN 'underage_report' ELSE 'multiple_reports' END
     WHERE id = NEW.reported_user_id;
    INSERT INTO user_violations (user_id, kind, severity, source, report_id, details)
    VALUES (NEW.reported_user_id, 'AUTO_HOLD', 0, 'AUTO', NEW.id, jsonb_build_object('reporters', n, 'reason', NEW.reason));
    UPDATE reports SET priority = GREATEST(priority, 90) WHERE reported_user_id = NEW.reported_user_id AND status IN ('OPEN', 'IN_REVIEW');
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER reports_hold AFTER INSERT ON reports FOR EACH ROW EXECUTE FUNCTION olfa_report_hold();

CREATE OR REPLACE FUNCTION olfa_like_hold_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM users WHERE id = NEW.from_user_id AND moderation_hold_at IS NOT NULL) THEN
    RAISE EXCEPTION 'account under review' USING ERRCODE = 'P0097';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER likes_hold_guard BEFORE INSERT ON likes FOR EACH ROW EXECUTE FUNCTION olfa_like_hold_guard();

CREATE OR REPLACE FUNCTION olfa_candidate_ok(p_viewer uuid, p_cand uuid, p_min_photos int, p_cooldown_h int) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT
        EXISTS (SELECT 1 FROM users mu WHERE mu.id = p_cand AND mu.account_type = 'MEMBER')
    -- shown to others only once the team has verified the account (status ACTIVE + profile review)
    AND EXISTS (SELECT 1 FROM users au WHERE au.id = p_cand AND au.status = 'ACTIVE' AND au.moderation_hold_at IS NULL) -- not while held after reports
    AND EXISTS (SELECT 1 FROM user_verifications v WHERE v.user_id = p_cand AND v.type = 'PROFILE_REVIEW' AND v.revoked_at IS NULL)
    AND (SELECT count(*) FROM user_photos ph WHERE ph.user_id = p_cand AND ph.status = 'APPROVED' AND ph.deleted_at IS NULL) >= p_min_photos
    AND NOT EXISTS (SELECT 1 FROM user_privacy_settings ps
                    WHERE ps.user_id = p_cand
                      AND (NOT ps.discoverable
                           OR (ps.incognito AND NOT EXISTS (SELECT 1 FROM likes il WHERE il.from_user_id = p_cand AND il.to_user_id = p_viewer))))
    AND NOT EXISTS (SELECT 1 FROM blocked_users b WHERE b.blocker_id = p_viewer AND b.blocked_id = p_cand)
    AND NOT EXISTS (SELECT 1 FROM blocked_users b WHERE b.blocker_id = p_cand AND b.blocked_id = p_viewer)
    AND NOT EXISTS (SELECT 1 FROM likes l WHERE l.from_user_id = p_viewer AND l.to_user_id = p_cand)
    AND NOT EXISTS (SELECT 1 FROM passes x WHERE x.from_user_id = p_viewer AND x.to_user_id = p_cand AND (x.expires_at IS NULL OR x.expires_at > now()))
    AND NOT EXISTS (SELECT 1 FROM matches m WHERE m.user_a_id = LEAST(p_viewer, p_cand) AND m.user_b_id = GREATEST(p_viewer, p_cand))
    AND NOT EXISTS (SELECT 1 FROM discovery_history h
                    WHERE h.viewer_id = p_viewer AND h.candidate_id = p_cand AND h.action = 'SHOWN'
                      AND h.created_at > now() - make_interval(hours => p_cooldown_h))
$$;
