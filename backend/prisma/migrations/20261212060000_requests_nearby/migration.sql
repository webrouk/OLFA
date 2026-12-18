-- v0.69 — message requests (formerly "compliments"), Nearby, anonymous chats.
--
-- A message request is one short message from someone you have not matched with: with a like,
-- from Nearby, from a scanned code or from a phone tap. It waits in the receiver's requests;
-- when they reply the chat opens (a match + conversation are created) and the request leaves
-- the page. An ANONYMOUS sender stays without name or photo for the receiver until they
-- reveal themselves in the chat (matches.anon_user_id / revealed_at).
ALTER TYPE notification_type ADD VALUE IF NOT EXISTS 'MESSAGE_REQUEST';
ALTER TYPE notification_type ADD VALUE IF NOT EXISTS 'NEARBY_CONNECT';

CREATE TABLE message_requests (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  from_user_id    uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  to_user_id      uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  source          varchar(12) NOT NULL CHECK (source IN ('COMPLIMENT','NEARBY','QR','BUMP')),
  body            text        NOT NULL,                 -- sealed like chat messages
  anonymous       boolean     NOT NULL DEFAULT false,
  status          varchar(10) NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','ACCEPTED','DECLINED','WITHDRAWN')),
  like_id         uuid REFERENCES likes(id) ON DELETE SET NULL,
  conversation_id uuid REFERENCES conversations(id) ON DELETE SET NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  responded_at    timestamptz,
  CHECK (from_user_id <> to_user_id),
  CHECK ((status = 'PENDING') = (responded_at IS NULL))
);
-- one open request per direction
CREATE UNIQUE INDEX message_requests_open_uq ON message_requests (from_user_id, to_user_id) WHERE status = 'PENDING';
CREATE INDEX message_requests_inbox_idx ON message_requests (to_user_id, created_at DESC) WHERE status = 'PENDING';
CREATE INDEX message_requests_sent_idx ON message_requests (from_user_id, created_at DESC) WHERE status = 'PENDING';

-- who is anonymous in a chat, until they reveal themselves
ALTER TABLE matches ADD COLUMN anon_user_id uuid REFERENCES users(id) ON DELETE SET NULL, ADD COLUMN revealed_at timestamptz;
ALTER TABLE matches ADD CONSTRAINT matches_anon_member_chk CHECK (anon_user_id IS NULL OR anon_user_id IN (user_a_id, user_b_id));

-- people who opened Nearby: a short-lived position, deleted when it expires or they leave
CREATE TABLE nearby_presence (
  user_id    uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  mode       varchar(10) NOT NULL CHECK (mode IN ('VISIBLE','ANONYMOUS')),
  latitude   float8 NOT NULL CHECK (latitude BETWEEN -90 AND 90),
  longitude  float8 NOT NULL CHECK (longitude BETWEEN -180 AND 180),
  accuracy_m integer CHECK (accuracy_m IS NULL OR accuracy_m BETWEEN 0 AND 1000),
  updated_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL
);
CREATE INDEX nearby_presence_ll_idx ON nearby_presence USING gist (ll_to_earth(latitude, longitude));
CREATE INDEX nearby_presence_exp_idx ON nearby_presence (expires_at);

-- "tap the phones": both phones report the same moment; the server pairs them
CREATE TABLE nearby_bumps (
  id         bigserial PRIMARY KEY,
  user_id    uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  latitude   float8 NOT NULL,
  longitude  float8 NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX nearby_bumps_time_idx ON nearby_bumps (created_at DESC);

INSERT INTO system_settings (key, value, description) VALUES
  ('nearby.radiusM', '500', 'Nearby lists people within this many metres'),
  ('nearby.presenceMinutes', '15', 'How long a Nearby presence lasts without a refresh'),
  ('requests.dailyLimit', '10', 'Message requests a member can send a day (not counting those sent with a like)')
ON CONFLICT (key) DO NOTHING;

-- People near the viewer who are also in Nearby: both active, each interested in the other's
-- gender, not blocked either way, not already matched. Returns the distance only.
CREATE FUNCTION olfa_nearby_people(p_viewer uuid, p_radius_m int, p_limit int)
RETURNS TABLE (user_id uuid, mode varchar, distance_m float8)
LANGUAGE sql STABLE AS $$
  SELECT c.user_id, c.mode,
         earth_distance(ll_to_earth(v.latitude, v.longitude), ll_to_earth(c.latitude, c.longitude))
  FROM nearby_presence v
  JOIN nearby_presence c ON c.user_id <> v.user_id AND c.expires_at > now()
  JOIN users cu ON cu.id = c.user_id AND cu.status = 'ACTIVE' AND cu.deleted_at IS NULL AND cu.frozen_at IS NULL
  JOIN users vu ON vu.id = v.user_id AND vu.status = 'ACTIVE' AND vu.deleted_at IS NULL AND vu.frozen_at IS NULL
  JOIN user_profiles cp ON cp.user_id = c.user_id
  JOIN user_profiles vp ON vp.user_id = v.user_id
  JOIN user_preferences cpr ON cpr.user_id = c.user_id
  JOIN user_preferences vpr ON vpr.user_id = v.user_id
  WHERE v.user_id = p_viewer AND v.expires_at > now()
    AND (vpr.interested_in = 'BOTH' OR (vpr.interested_in = 'WOMEN' AND cp.gender = 'FEMALE') OR (vpr.interested_in = 'MEN' AND cp.gender = 'MALE'))
    AND (cpr.interested_in = 'BOTH' OR (cpr.interested_in = 'WOMEN' AND vp.gender = 'FEMALE') OR (cpr.interested_in = 'MEN' AND vp.gender = 'MALE'))
    AND earth_box(ll_to_earth(v.latitude, v.longitude), p_radius_m) @> ll_to_earth(c.latitude, c.longitude)
    AND earth_distance(ll_to_earth(v.latitude, v.longitude), ll_to_earth(c.latitude, c.longitude)) <= p_radius_m
    AND NOT EXISTS (SELECT 1 FROM blocked_users b WHERE (b.blocker_id = p_viewer AND b.blocked_id = c.user_id) OR (b.blocker_id = c.user_id AND b.blocked_id = p_viewer))
    AND NOT EXISTS (SELECT 1 FROM matches m WHERE m.status = 'ACTIVE' AND m.user_a_id = LEAST(p_viewer, c.user_id) AND m.user_b_id = GREATEST(p_viewer, c.user_id))
  ORDER BY 3
  LIMIT p_limit
$$;
