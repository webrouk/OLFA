-- v0.53 — Network security (VPN / Tor / proxy / data-center / scripted traffic), connection
-- location checks, and continuous monitoring (outside checks, page speed, hourly API figures).
-- Addresses are never stored in clear: an HMAC (same pepper as everywhere else) plus a
-- /24 (IPv4) or /48 (IPv6) prefix the team can read.

-- ── lists of address ranges: loaded from public lists by the worker, or added by the team.
--    ALLOW always wins (a company office, a partner's servers, store review networks).
CREATE TABLE net_ranges (
  id         bigserial   PRIMARY KEY,
  cidr       inet        NOT NULL, -- a network with its mask (inet keeps host bits; we always store the network address)
  kind       varchar(12) NOT NULL CHECK (kind IN ('VPN', 'TOR', 'PROXY', 'DATACENTER', 'ALLOW')),
  source     varchar(16) NOT NULL DEFAULT 'MANUAL' CHECK (source IN ('MANUAL', 'TOR_LIST', 'VPN_LIST', 'DC_LIST')),
  label      varchar(80),
  added_by   uuid        REFERENCES admin_users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz,
  UNIQUE (cidr, kind, source),
  -- lists are replaced by the worker; only the team's own entries carry an author
  CHECK (source = 'MANUAL' OR added_by IS NULL)
);
CREATE INDEX net_ranges_source_idx ON net_ranges (source);

-- ── what was refused, recorded or paused (clean requests are not stored)
CREATE TABLE net_events (
  id        bigserial   PRIMARY KEY,
  at        timestamptz NOT NULL DEFAULT now(),
  user_id   uuid        REFERENCES users(id) ON DELETE SET NULL,
  is_admin  boolean     NOT NULL DEFAULT false,
  ip_hash   char(64)    NOT NULL,
  ip_prefix varchar(48) NOT NULL,
  country   char(2),
  kinds     text[]      NOT NULL DEFAULT '{}',
  signals   text[]      NOT NULL DEFAULT '{}',
  score     smallint    NOT NULL CHECK (score BETWEEN 0 AND 100),
  action    varchar(8)  NOT NULL CHECK (action IN ('FLAG', 'BLOCK', 'PAUSE')),
  route     varchar(120) NOT NULL DEFAULT '',
  CHECK (kinds <@ ARRAY['VPN', 'TOR', 'PROXY', 'DATACENTER', 'BOT']::text[])
);
CREATE INDEX net_events_at_idx ON net_events (at DESC);
CREATE INDEX net_events_action_idx ON net_events (action, at DESC);
CREATE INDEX net_events_user_idx ON net_events (user_id, at DESC) WHERE user_id IS NOT NULL;

-- ── where members connect from (for impossible-travel and device/connection mismatch checks)
CREATE TABLE login_geo (
  id        bigserial   PRIMARY KEY,
  user_id   uuid        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  at        timestamptz NOT NULL DEFAULT now(),
  ip_hash   char(64)    NOT NULL,
  ip_prefix varchar(48) NOT NULL,
  country   char(2),
  lat       double precision CHECK (lat BETWEEN -90 AND 90),
  lon       double precision CHECK (lon BETWEEN -180 AND 180),
  CHECK ((lat IS NULL) = (lon IS NULL))
);
CREATE INDEX login_geo_user_idx ON login_geo (user_id, at DESC);

-- new kinds of account flag: a person looks at them; nothing is held automatically
ALTER TABLE account_flags DROP CONSTRAINT account_flags_kind_check;
ALTER TABLE account_flags ADD CONSTRAINT account_flags_kind_check
  CHECK (kind IN ('DUPLICATE_DEVICE', 'BANNED_DEVICE', 'DUPLICATE_PHOTO', 'NETWORK_MISMATCH', 'IMPOSSIBLE_TRAVEL', 'RISKY_NETWORK'));

-- ── monitoring
-- outside checks of the site and the API, every 5 minutes
CREATE TABLE uptime_checks (
  id        bigserial   PRIMARY KEY,
  target    varchar(32) NOT NULL,
  at        timestamptz NOT NULL DEFAULT now(),
  ok        boolean     NOT NULL,
  status    smallint,
  ms        integer     NOT NULL CHECK (ms >= 0),
  error     varchar(200),
  cert_days smallint
);
CREATE INDEX uptime_checks_target_idx ON uptime_checks (target, at DESC);

-- page speed measured in visitors' browsers (a sample of visits; no address, no identifier)
CREATE TABLE rum_samples (
  id     bigserial   PRIMARY KEY,
  at     timestamptz NOT NULL DEFAULT now(),
  page   varchar(64) NOT NULL,
  metric varchar(4)  NOT NULL CHECK (metric IN ('LCP', 'INP', 'CLS', 'FCP', 'TTFB')),
  value  double precision NOT NULL CHECK (value >= 0),
  device varchar(8)  NOT NULL CHECK (device IN ('mobile', 'desktop'))
);
CREATE INDEX rum_samples_metric_idx ON rum_samples (metric, at DESC);

-- the API's own figures per hour (minute counters in Redis are only kept 2 hours)
CREATE TABLE api_hourly (
  hour     timestamptz PRIMARY KEY,
  requests integer     NOT NULL CHECK (requests >= 0),
  errors   integer     NOT NULL CHECK (errors >= 0 AND errors <= requests),
  p95_ms   integer     NOT NULL CHECK (p95_ms >= 0)
);

-- ── nightly clean-up (called by the maintenance job after olfa_cleanup_temp)
CREATE FUNCTION olfa_cleanup_network(p_batch int) RETURNS TABLE (item text, removed int) LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  DELETE FROM net_events WHERE id IN (SELECT id FROM net_events WHERE at < now() - make_interval(days => GREATEST(7, olfa_setting_int('network.eventDays', 90))) LIMIT p_batch);
  GET DIAGNOSTICS n = ROW_COUNT; item := 'net_events'; removed := n; RETURN NEXT;
  DELETE FROM login_geo WHERE id IN (SELECT id FROM login_geo WHERE at < now() - make_interval(days => GREATEST(30, olfa_setting_int('network.geoDays', 180))) LIMIT p_batch);
  GET DIAGNOSTICS n = ROW_COUNT; item := 'login_geo'; removed := n; RETURN NEXT;
  DELETE FROM net_ranges WHERE expires_at IS NOT NULL AND expires_at < now();
  GET DIAGNOSTICS n = ROW_COUNT; item := 'net_ranges'; removed := n; RETURN NEXT;
  DELETE FROM uptime_checks WHERE id IN (SELECT id FROM uptime_checks WHERE at < now() - interval '35 days' LIMIT p_batch);
  GET DIAGNOSTICS n = ROW_COUNT; item := 'uptime_checks'; removed := n; RETURN NEXT;
  DELETE FROM rum_samples WHERE id IN (SELECT id FROM rum_samples WHERE at < now() - interval '35 days' LIMIT p_batch);
  GET DIAGNOSTICS n = ROW_COUNT; item := 'rum_samples'; removed := n; RETURN NEXT;
  DELETE FROM api_hourly WHERE hour < now() - interval '400 days';
  GET DIAGNOSTICS n = ROW_COUNT; item := 'api_hourly'; removed := n; RETURN NEXT;
END $$;

INSERT INTO system_settings (key, value, description) VALUES
  ('network.policy', '{"mode": "block", "block": {"VPN": true, "TOR": true, "PROXY": true, "DATACENTER": true, "BOT": true}, "exemptAdmins": true, "allowUsers": [], "burstPerMinute": 600, "banMinutes": 15, "locationCheck": true}',
   'VPN / Tor / proxy / data-center / script traffic: off, flag (record only) or block; kinds refused; admin exemption; members allowed from anywhere; burst pause'),
  ('network.eventDays', '90', 'Days refused / recorded connections are kept'),
  ('network.geoDays', '180', 'Days connection locations are kept for travel checks')
ON CONFLICT (key) DO NOTHING;
