#!/usr/bin/env bash
# Network security + monitoring (v0.53): address lists (inet ranges, containment lookups, allow list),
# refused / recorded connections, connection locations, new flag kinds, uptime / page speed / hourly API
# tables with their checks, nightly clean-up, default policy.
#   PGHOST=/tmp PGUSER=postgres bash test/db/network_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_net_$$
PSQL="psql -v ON_ERROR_STOP=1 -qtA"
pass=0; fail=0
ok()  { echo "  ✓ $1"; pass=$((pass+1)); }
bad() { echo "  ✗ $1"; fail=$((fail+1)); }
check(){ if [ "$2" == "$3" ]; then ok "$1"; else bad "$1 (expected '$3', got '$2')"; fi; }
expect_error(){ out=$($PSQL -d "$DB" -c "$3" 2>&1); if echo "$out" | grep -q "$2"; then ok "$1"; else bad "$1 (expected $2, got: ${out:0:160})"; fi; }
q(){ $PSQL -d "$DB" -c "$1" 2>&1; }
createdb "$DB" || exit 1
trap 'dropdb --if-exists "$DB" >/dev/null 2>&1' EXIT
for m in prisma/migrations/*/migration.sql; do $PSQL -d "$DB" -f "$m" >/dev/null || { echo "migration $m failed"; exit 1; }; done
$PSQL -d "$DB" -f prisma/seed.sql >/dev/null
A=$(q "INSERT INTO users (phone_e164, phone_country, status, account_type) VALUES ('+971500001001','AE','ACTIVE','MEMBER') RETURNING id")
H=$(printf 'a%.0s' {1..64})

echo "address lists"
q "INSERT INTO net_ranges (cidr, kind, source) VALUES ('45.12.0.0/16','VPN','VPN_LIST'), ('185.220.101.7','TOR','TOR_LIST'), ('2a0d:5600::/32','DATACENTER','DC_LIST')" >/dev/null
q "INSERT INTO net_ranges (cidr, kind, source, label) VALUES ('45.12.7.0/24','ALLOW','MANUAL','office')" >/dev/null
check "an address is found inside its range (IPv4)" "$(q "SELECT string_agg(kind, ',' ORDER BY masklen(cidr) DESC) FROM net_ranges WHERE cidr >>= '45.12.7.9'::inet")" "ALLOW,VPN"
check "IPv6 ranges too" "$(q "SELECT kind FROM net_ranges WHERE cidr >>= '2a0d:5600:1::9'::inet")" "DATACENTER"
check "a single address is stored as /32 and read back as CIDR" "$(q "SELECT host(cidr) || '/' || masklen(cidr) FROM net_ranges WHERE kind='TOR'")" "185.220.101.7/32"
expect_error "the same range twice from one source is refused" "duplicate key" "INSERT INTO net_ranges (cidr, kind, source) VALUES ('45.12.0.0/16','VPN','VPN_LIST')"
expect_error "unknown kinds are refused" "net_ranges_kind_check" "INSERT INTO net_ranges (cidr, kind) VALUES ('1.2.3.0/24','EVIL')"
ADM=$(q "INSERT INTO admin_users (email, name, password_hash) VALUES ('n@x.io','N','h') RETURNING id")
expect_error "list rows never carry an author" "net_ranges_check" "INSERT INTO net_ranges (cidr, kind, source, added_by) VALUES ('1.2.3.0/24','VPN','VPN_LIST','$ADM')"
expect_error "not an address" "invalid input syntax" "INSERT INTO net_ranges (cidr, kind) VALUES ('hello','VPN')"

echo "refused and recorded connections"
q "INSERT INTO net_events (user_id, ip_hash, ip_prefix, country, kinds, signals, score, action, route) VALUES ('$A','$H','45.12.7.0/24','NL','{VPN}','{list:vpn}',90,'BLOCK','GET /v1/discovery')" >/dev/null
check "a refusal is kept with its kinds" "$(q "SELECT action || ':' || array_to_string(kinds, ',') FROM net_events")" "BLOCK:VPN"
expect_error "unknown kinds in an event are refused" "net_events_kinds_check" "INSERT INTO net_events (ip_hash, ip_prefix, kinds, score, action) VALUES ('$H','x','{SPY}',10,'FLAG')"
expect_error "score is 0–100" "net_events_score_check" "INSERT INTO net_events (ip_hash, ip_prefix, score, action) VALUES ('$H','x',120,'FLAG')"
expect_error "ALLOW is never stored as an event" "net_events_action_check" "INSERT INTO net_events (ip_hash, ip_prefix, score, action) VALUES ('$H','x',0,'ALLOW')"

echo "connection locations and flags"
q "INSERT INTO login_geo (user_id, ip_hash, ip_prefix, country, lat, lon) VALUES ('$A','$H','5.31.0.0/24','AE',25.2,55.27)" >/dev/null
expect_error "coordinates come in pairs" "login_geo_check" "INSERT INTO login_geo (user_id, ip_hash, ip_prefix, lat) VALUES ('$A','$H','x',25.2)"
expect_error "latitude within range" "login_geo_lat_check" "INSERT INTO login_geo (user_id, ip_hash, ip_prefix, lat, lon) VALUES ('$A','$H','x',95,1)"
q "INSERT INTO account_flags (user_id, kind, details) VALUES ('$A','IMPOSSIBLE_TRAVEL','{\"km\":5500}')" >/dev/null
check "new flag kinds are accepted" "$(q "SELECT kind FROM account_flags")" "IMPOSSIBLE_TRAVEL"
q "INSERT INTO account_flags (user_id, kind) VALUES ('$A','IMPOSSIBLE_TRAVEL') ON CONFLICT (user_id, kind) WHERE status = 'OPEN' DO NOTHING" >/dev/null
check "one open flag per kind (the service's insert is a no-op the second time)" "$(q "SELECT count(*) FROM account_flags")" "1"
expect_error "old kinds still checked" "account_flags_kind_check" "INSERT INTO account_flags (user_id, kind) VALUES ('$A','SOMETHING')"
q "DELETE FROM users WHERE id='$A'" >/dev/null
check "a deleted member's locations go with them, refusals stay anonymous" "$(q "SELECT (SELECT count(*) FROM login_geo) || ',' || (SELECT count(*) FROM net_events WHERE user_id IS NULL)")" "0,1"

echo "monitoring tables"
q "INSERT INTO uptime_checks (target, ok, status, ms, cert_days) VALUES ('site', true, 200, 180, 60)" >/dev/null
expect_error "time is never negative" "uptime_checks_ms_check" "INSERT INTO uptime_checks (target, ok, ms) VALUES ('site', false, -1)"
q "INSERT INTO rum_samples (page, metric, value, device) VALUES ('/', 'LCP', 1830, 'mobile')" >/dev/null
expect_error "only known page-speed metrics" "rum_samples_metric_check" "INSERT INTO rum_samples (page, metric, value, device) VALUES ('/', 'FID', 10, 'mobile')"
expect_error "errors never exceed requests" "api_hourly_check" "INSERT INTO api_hourly (hour, requests, errors, p95_ms) VALUES (now(), 5, 6, 100)"

echo "nightly clean-up"
q "INSERT INTO net_events (ip_hash, ip_prefix, score, action, at) VALUES ('$H','x',50,'FLAG', now() - interval '100 days')" >/dev/null
q "INSERT INTO net_ranges (cidr, kind, label, expires_at) VALUES ('9.9.9.0/24','ALLOW','temp', now() - interval '1 day')" >/dev/null
q "INSERT INTO uptime_checks (target, ok, ms, at) VALUES ('site', true, 100, now() - interval '40 days')" >/dev/null
q "INSERT INTO rum_samples (page, metric, value, device, at) VALUES ('/', 'CLS', 0.01, 'desktop', now() - interval '40 days')" >/dev/null
OUT=$(q "SELECT item || '=' || removed FROM olfa_cleanup_network(1000) WHERE removed > 0 ORDER BY item" | tr '\n' ' ')
check "removes old events, lapsed ranges, old checks and samples" "$OUT" "net_events=1 net_ranges=1 rum_samples=1 uptime_checks=1 "
check "recent rows stay" "$(q "SELECT (SELECT count(*) FROM net_events) || ',' || (SELECT count(*) FROM uptime_checks) || ',' || (SELECT count(*) FROM net_ranges)")" "1,1,4"

echo "default policy"
check "blocks by default, the team exempt" "$(q "SELECT value->>'mode' || ',' || (value->>'exemptAdmins') || ',' || (value->'block'->>'VPN') FROM system_settings WHERE key='network.policy'")" "block,true,true"

echo
echo "network: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
