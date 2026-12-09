-- v0.50 — operations: complaint triage, health incidents / reports, error tracking,
-- scheduled clean-up and archiving.

-- ═════════════ 1. Complaint triage (tickets · reports · consultation disputes) ═════════════
-- One row per complaint, whatever its source; the source keeps its own workflow.
CREATE TABLE case_triage (
  id                uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  source            varchar(8)  NOT NULL CHECK (source IN ('TICKET', 'REPORT', 'DISPUTE')),
  source_id         uuid        NOT NULL,
  member_id         uuid        REFERENCES users(id) ON DELETE SET NULL,   -- who complained
  subject_user_id   uuid        REFERENCES users(id) ON DELETE SET NULL,   -- who it is about (reports, disputes)
  kind              varchar(24) NOT NULL,
  severity          varchar(8)  NOT NULL CHECK (severity IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
  route             varchar(6)  NOT NULL CHECK (route IN ('AUTO', 'HUMAN')),
  auto_answer       varchar(32),
  reasons           jsonb       NOT NULL DEFAULT '[]',
  sla_due_at        timestamptz NOT NULL,
  first_response_at timestamptz,
  escalations       smallint    NOT NULL DEFAULT 0,
  assigned_to       uuid        REFERENCES admin_users(id) ON DELETE SET NULL,
  status            varchar(8)  NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'CLOSED')),
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  UNIQUE (source, source_id)
);
CREATE INDEX case_triage_queue_idx ON case_triage (status, route, severity, sla_due_at);
CREATE INDEX case_triage_assignee_idx ON case_triage (assigned_to) WHERE status = 'OPEN';

-- ═════════════ 2. Operations log: incidents, maintenance runs, error reports ═════════════
CREATE TABLE ops_events (
  id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  kind        varchar(12) NOT NULL CHECK (kind IN ('INCIDENT', 'MAINTENANCE', 'REPORT', 'RESTART')),
  check_name  varchar(40),                -- incidents: which check
  status      varchar(10) NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'RESOLVED', 'DONE')),
  severity    varchar(10) CHECK (severity IN ('degraded', 'down')),
  title       varchar(200) NOT NULL,
  details     jsonb       NOT NULL DEFAULT '{}',
  started_at  timestamptz NOT NULL DEFAULT now(),
  resolved_at timestamptz,
  CHECK (status <> 'RESOLVED' OR resolved_at IS NOT NULL)
);
-- one open incident per check
CREATE UNIQUE INDEX ops_events_open_incident_uq ON ops_events (check_name) WHERE kind = 'INCIDENT' AND status = 'OPEN';
CREATE INDEX ops_events_recent_idx ON ops_events (kind, started_at DESC);

-- Server errors grouped by place and kind, per hour (no personal data: route + message only).
CREATE TABLE error_events (
  fingerprint char(8)     NOT NULL,
  hour        timestamptz NOT NULL,
  route       varchar(160) NOT NULL,
  message     varchar(300) NOT NULL,
  count       integer     NOT NULL DEFAULT 1,
  last_seen   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (fingerprint, hour)
);

-- ═════════════ 3. Archive for old audit entries (moved, never lost) ═════════════
CREATE TABLE audit_logs_archive (LIKE audit_logs INCLUDING DEFAULTS);
ALTER TABLE audit_logs_archive ADD PRIMARY KEY (id), ADD COLUMN archived_at timestamptz NOT NULL DEFAULT now();
CREATE INDEX audit_logs_archive_entity_idx ON audit_logs_archive (entity_type, entity_id, created_at DESC);

-- Moves audit entries older than p_days to the archive, p_batch at a time (one statement: all or nothing).
CREATE FUNCTION olfa_archive_audit(p_days int, p_batch int) RETURNS int LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  IF p_days < 90 THEN RAISE EXCEPTION 'audit entries stay at least 90 days' USING ERRCODE = 'P0080'; END IF;
  WITH moved AS (
    DELETE FROM audit_logs WHERE id IN (
      SELECT id FROM audit_logs WHERE created_at < now() - make_interval(days => p_days) ORDER BY id LIMIT p_batch FOR UPDATE SKIP LOCKED)
    RETURNING *)
  INSERT INTO audit_logs_archive (id, actor_type, actor_id, action, entity_type, entity_id, before, after, reason, ip_hash, request_id, created_at)
  SELECT id, actor_type, actor_id, action, entity_type, entity_id, before, after, reason, ip_hash, request_id, created_at FROM moved;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;

-- ═════════════ 4. Temporary data clean-up ═════════════
-- Each item: what is removed and after how long (days from app_settings, with floors).
CREATE FUNCTION olfa_cleanup_temp(p_batch int) RETURNS TABLE (item text, removed int) LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  -- sign-in codes: hashes only, useless after expiry; kept 7 days for abuse checks
  DELETE FROM otp_challenges WHERE id IN (SELECT id FROM otp_challenges WHERE created_at < now() - make_interval(days => GREATEST(7, olfa_setting_int('maintenance.otpDays', 7))) LIMIT p_batch);
  GET DIAGNOSTICS n = ROW_COUNT; item := 'otp_challenges'; removed := n; RETURN NEXT;
  -- sessions signed out or expired long ago
  DELETE FROM user_sessions WHERE id IN (SELECT id FROM user_sessions WHERE COALESCE(revoked_at, expires_at) < now() - make_interval(days => GREATEST(30, olfa_setting_int('maintenance.sessionDays', 90))) LIMIT p_batch);
  GET DIAGNOSTICS n = ROW_COUNT; item := 'user_sessions'; removed := n; RETURN NEXT;
  -- in-app notifications: read ones after 180 days, any after a year
  DELETE FROM notifications WHERE id IN (SELECT id FROM notifications WHERE (read_at IS NOT NULL AND created_at < now() - make_interval(days => GREATEST(30, olfa_setting_int('maintenance.readNotificationDays', 180)))) OR created_at < now() - interval '365 days' LIMIT p_batch);
  GET DIAGNOSTICS n = ROW_COUNT; item := 'notifications'; removed := n; RETURN NEXT;
  -- alert de-duplication rows nobody needs after a month
  DELETE FROM notification_throttle WHERE (user_id, key) IN (SELECT user_id, key FROM notification_throttle WHERE last_sent_at < now() - interval '30 days' LIMIT p_batch);
  GET DIAGNOSTICS n = ROW_COUNT; item := 'notification_throttle'; removed := n; RETURN NEXT;
  -- "shown in Discover" history: only the recent past matters (cool-down, exposure, fresh-first picks)
  DELETE FROM discovery_history WHERE id IN (SELECT id FROM discovery_history WHERE created_at < now() - make_interval(days => GREATEST(30, olfa_setting_int('maintenance.discoveryHistoryDays', 120))) LIMIT p_batch);
  GET DIAGNOSTICS n = ROW_COUNT; item := 'discovery_history'; removed := n; RETURN NEXT;
  -- compatibility scores are recomputed when shown again
  DELETE FROM compatibility_scores WHERE (viewer_id, candidate_id) IN (SELECT viewer_id, candidate_id FROM compatibility_scores WHERE computed_at < now() - interval '180 days' LIMIT p_batch);
  GET DIAGNOSTICS n = ROW_COUNT; item := 'compatibility_scores'; removed := n; RETURN NEXT;
  -- daily picks beyond the one-year rotation memory
  DELETE FROM daily_picks WHERE (user_id, day_key, candidate_id) IN (SELECT user_id, day_key, candidate_id FROM daily_picks WHERE day_key < current_date - 400 LIMIT p_batch);
  GET DIAGNOSTICS n = ROW_COUNT; item := 'daily_picks'; removed := n; RETURN NEXT;
  -- grouped server errors: 90 days
  DELETE FROM error_events WHERE hour < now() - interval '90 days';
  GET DIAGNOSTICS n = ROW_COUNT; item := 'error_events'; removed := n; RETURN NEXT;
  -- closed operations entries after a year (incidents, runs, reports)
  DELETE FROM ops_events WHERE status <> 'OPEN' AND started_at < now() - interval '365 days';
  GET DIAGNOSTICS n = ROW_COUNT; item := 'ops_events'; removed := n; RETURN NEXT;
END $$;
