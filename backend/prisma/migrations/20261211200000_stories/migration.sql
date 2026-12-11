-- v0.68: stories — photos or short videos (≤ 15 s) on a member's profile for 24 hours.
-- Files are private (short-lived signed links), go through the same pipeline as
-- profile media (type check by magic bytes, metadata stripped, videos trimmed to
-- 15 s and re-encoded) and an automated scan; a flagged one stays hidden for review.
CREATE TABLE stories (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind         varchar(8)  NOT NULL CHECK (kind IN ('image','video')),
  storage_key  text        NOT NULL UNIQUE,
  mime_type    varchar(32),
  bytes        integer     CHECK (bytes IS NULL OR bytes > 0),
  status       varchar(12) NOT NULL DEFAULT 'UPLOADING' CHECK (status IN ('UPLOADING','PROCESSING','LIVE','HIDDEN','REJECTED')),
  variants     jsonb       NOT NULL DEFAULT '{}',
  duration_ms  integer     CHECK (duration_ms IS NULL OR duration_ms BETWEEN 0 AND 15500),
  moderation   jsonb,
  reject_reason varchar(60),
  created_at   timestamptz NOT NULL DEFAULT now(),
  live_at      timestamptz,
  expires_at   timestamptz,
  deleted_at   timestamptz,
  -- live means it has a 24-hour window
  CHECK (status <> 'LIVE' OR (live_at IS NOT NULL AND expires_at IS NOT NULL AND expires_at > live_at))
);
CREATE INDEX stories_owner_live_idx ON stories (user_id, expires_at DESC) WHERE deleted_at IS NULL;
CREATE INDEX stories_expired_idx ON stories (expires_at) WHERE deleted_at IS NULL;

-- who has seen which story (the ring turns grey once all are seen; the owner sees the count)
CREATE TABLE story_views (
  story_id  uuid NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
  viewer_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  viewed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (story_id, viewer_id)
);
CREATE INDEX story_views_viewer_idx ON story_views (viewer_id, viewed_at DESC);

INSERT INTO system_settings (key, value, description) VALUES
  ('stories.maxLive', '10', 'Stories a member can have live at once'),
  ('stories.hours', '24', 'How long a story stays on the profile')
ON CONFLICT (key) DO NOTHING;
