-- v0.47 — the six profile slots take short videos too (≤ 15 s, of the member).
-- A video row keeps its re-encoded MP4 renditions and a poster frame in `variants`;
-- like photos it is private until a reviewer approves it.
ALTER TABLE user_photos
  ADD COLUMN kind varchar(8) NOT NULL DEFAULT 'image',
  ADD COLUMN duration_ms integer;

ALTER TABLE user_photos
  ADD CONSTRAINT user_photos_kind_ck CHECK (kind IN ('image', 'video')),
  -- what is kept is never longer than 15 seconds (trimmed on upload); photos have no duration
  ADD CONSTRAINT user_photos_duration_ck CHECK (
    (kind = 'image' AND duration_ms IS NULL) OR
    (kind = 'video' AND (duration_ms IS NULL OR duration_ms BETWEEN 1 AND 15000))
  );
