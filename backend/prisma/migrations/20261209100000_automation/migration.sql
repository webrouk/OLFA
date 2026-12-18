-- v0.49 — automation: daily picks, conversations that open on a mutual like,
-- notification de-duplication and preferences, automatic account rules.

-- ═════════════ 1. Mutual interest: the chat opens by itself ═════════════
-- A match opens its conversation at once (auto_opened). The daily message
-- credit is then spent by whoever sends the first message, as before.
ALTER TABLE conversations ADD COLUMN auto_opened boolean NOT NULL DEFAULT false;

-- ═════════════ 2. Daily picks ═════════════
CREATE TABLE daily_picks (
  user_id      uuid        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  day_key      date        NOT NULL,
  candidate_id uuid        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  position     smallint    NOT NULL CHECK (position BETWEEN 0 AND 29),
  score        smallint    NOT NULL DEFAULT 0 CHECK (score BETWEEN 0 AND 100),
  seen_at      timestamptz,
  created_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, day_key, candidate_id),
  CHECK (user_id <> candidate_id)
);
-- "when was this person last picked for me?" (the rotation)
CREATE INDEX daily_picks_rotation_idx ON daily_picks (user_id, candidate_id, day_key DESC);

-- ═════════════ 3. Notifications: preferences and de-duplication ═════════════
CREATE TABLE notification_preferences (
  user_id     uuid        PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  matches     boolean     NOT NULL DEFAULT true,  -- mutual likes, re-matches
  likes       boolean     NOT NULL DEFAULT true,  -- likes and compliments
  messages    boolean     NOT NULL DEFAULT true,
  suggestions boolean     NOT NULL DEFAULT true,  -- daily picks, suitable new members
  updated_at  timestamptz NOT NULL DEFAULT now()
);

-- One row per (member, alert kind): an alert is sent only when the last one of
-- that kind is older than its window (claimed atomically, so never twice).
CREATE TABLE notification_throttle (
  user_id      uuid        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  key          varchar(80) NOT NULL,
  last_sent_at timestamptz NOT NULL DEFAULT now(),
  suppressed   integer     NOT NULL DEFAULT 0,
  PRIMARY KEY (user_id, key)
);

ALTER TYPE notification_type ADD VALUE IF NOT EXISTS 'DAILY_PICKS';
ALTER TYPE notification_type ADD VALUE IF NOT EXISTS 'NEW_SUGGESTION';

-- ═════════════ 4. Automatic account rules ═════════════
-- (Reports already hold an account in the database — olfa_report_hold, v0.37 —
-- and banned phones/devices cannot sign in. These rules add the rest.)
-- Inactive members are hidden from Discover until their next visit.
ALTER TABLE users ADD COLUMN dormant_at timestamptz;

-- What the rules found, for a person to review. One open flag per account and kind.
CREATE TABLE account_flags (
  id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind        varchar(24) NOT NULL CHECK (kind IN ('DUPLICATE_DEVICE', 'BANNED_DEVICE', 'DUPLICATE_PHOTO')),
  details     jsonb       NOT NULL DEFAULT '{}',
  -- what the rule did on its own: NONE (flag only) or HIDDEN (moderation hold: hidden from Discover, no new likes)
  auto_action varchar(12) NOT NULL DEFAULT 'NONE' CHECK (auto_action IN ('NONE', 'HIDDEN')),
  status      varchar(12) NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'CONFIRMED', 'DISMISSED')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  resolved_at timestamptz,
  resolved_by uuid        REFERENCES admin_users(id) ON DELETE SET NULL,
  CHECK ((status = 'OPEN') = (resolved_at IS NULL))
);
CREATE UNIQUE INDEX account_flags_open_uq ON account_flags (user_id, kind) WHERE status = 'OPEN';
CREATE INDEX account_flags_queue_idx ON account_flags (status, created_at DESC);

-- Discover never shows a dormant member (the v0.37 function, one more condition).
CREATE OR REPLACE FUNCTION olfa_candidate_ok(p_viewer uuid, p_cand uuid, p_min_photos int, p_cooldown_h int) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT
        EXISTS (SELECT 1 FROM users mu WHERE mu.id = p_cand AND mu.account_type = 'MEMBER')
    -- shown to others only once the team has verified the account (status ACTIVE + profile review)
    AND EXISTS (SELECT 1 FROM users au WHERE au.id = p_cand AND au.status = 'ACTIVE' AND au.moderation_hold_at IS NULL AND au.dormant_at IS NULL) -- not while held, nor while dormant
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
