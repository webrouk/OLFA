#!/usr/bin/env bash
# Boosts and exposure: credits are spent once, only by their owner, only while
# alive; one boost at a time; boosted members join every matching viewer's pool.
#   PGHOST=/tmp PGUSER=postgres bash test/db/boosts_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_boost_$$
PSQL="psql -v ON_ERROR_STOP=1 -qtA"
pass=0; fail=0
ok()  { echo "  ✓ $1"; pass=$((pass+1)); }
bad() { echo "  ✗ $1"; fail=$((fail+1)); }
check(){ if [ "$2" == "$3" ]; then ok "$1"; else bad "$1 (expected '$3', got '$2')"; fi; }
expect_error(){ out=$($PSQL -d "$DB" -c "$3" 2>&1); if echo "$out" | grep -q "$2"; then ok "$1"; else bad "$1 (expected $2, got: ${out:0:160})"; fi; }
q(){ $PSQL -d "$DB" -c "$1" 2>&1; }
createdb "$DB" || exit 1
trap "dropdb --if-exists \"$DB\" >/dev/null 2>&1" EXIT
for m in prisma/migrations/*/migration.sql; do $PSQL -d "$DB" -f "$m" >/dev/null || { echo "migration $m failed"; exit 1; }; done
$PSQL -d "$DB" -f prisma/seed.sql >/dev/null

V=10000000-0000-0000-0000-000000000000
W=20000000-0000-0000-0000-000000000000
# viewer (man, Dubai) + 450 women nearby + 1 woman far away (W) who boosts
$PSQL -d "$DB" <<SQL >/dev/null
INSERT INTO users (id, phone_e164, phone_country, status, last_active_at) VALUES ('$V','+971500000000','AE','ACTIVE', now()), ('$W','+971500000001','AE','ACTIVE', now() - interval '3 days');
INSERT INTO users (id, phone_e164, phone_country, status, last_active_at)
  SELECT md5('w'||g)::uuid, '+9716'||lpad(g::text,8,'0'), 'AE', 'ACTIVE', now() - g * interval '1 minute' FROM generate_series(1,450) g;
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio, latitude, longitude, location_country)
  VALUES ('$V','viewer','1994-05-01','MALE','AE','Dubai','NEVER_MARRIED','BACHELOR','x','WITHIN_1_YEAR','b',25.2,55.27,'AE'),
         ('$W','far','1997-01-01','FEMALE','AE','Fujairah','NEVER_MARRIED','BACHELOR','x','WITHIN_1_YEAR','b',25.9,56.9,'AE');
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio, latitude, longitude, location_country)
  SELECT md5('w'||g)::uuid, 'w'||g, '1997-01-01', 'FEMALE', 'AE', 'Dubai', 'NEVER_MARRIED', 'BACHELOR', 'x', 'WITHIN_1_YEAR', 'b',
         round(25.2 + (g % 50) * 0.01, 2), round(55.27 + (g / 50) * 0.01, 2), 'AE' FROM generate_series(1,450) g;
INSERT INTO user_preferences (user_id, age_min, age_max) SELECT user_id, 18, 60 FROM user_profiles;
INSERT INTO user_verifications (user_id, type) SELECT user_id, 'PROFILE_REVIEW' FROM user_profiles;
INSERT INTO user_photos (user_id, storage_key, position, rights_confirmed, status)
  SELECT user_id, user_id || '/' || k, k, true, 'APPROVED' FROM user_profiles, generate_series(0,1) k;
ANALYZE;
SQL
QUERY=$(cat src/modules/matching/sql/candidates.sql)
pool(){ $PSQL -d "$DB" -c "PREPARE q AS $QUERY" -c "EXECUTE q('$V','MALE','1980-01-01','2004-01-01','1994-05-01',NULL,2,24,100,25.2,55.27,'{}')"; }

echo "plan values & settings"
check "credit every 48 / 24 / 12 h" "$(q "SELECT string_agg(p.code||'='||e.value::text, ',' ORDER BY p.sort_order) FROM feature_entitlements e JOIN subscription_plans p ON p.id=e.plan_id WHERE e.feature_key='boost_interval_hours'")" "FREE=48,PLUS=24,PREMIUM=12"
check "daily exposure share 50 / 75 / 100" "$(q "SELECT string_agg(p.code||'='||e.value::text, ',' ORDER BY p.sort_order) FROM feature_entitlements e JOIN subscription_plans p ON p.id=e.plan_id WHERE e.feature_key='daily_exposure'")" "FREE=50,PLUS=75,PREMIUM=100"
check "credits live 72 h, boost 30 min, 3 per page" "$(q "SELECT string_agg(key||'='||value::text, ',' ORDER BY key) FROM system_settings WHERE key LIKE 'boost.%'")" "boost.durationMinutes=30,boost.expiryHours=72,boost.maxPerPage=3"

echo "credits"
C1=$(q "INSERT INTO boost_credits (user_id, granted_at, expires_at) VALUES ('$W', now() - interval '1 hour', now() + interval '71 hours') RETURNING id" | head -1)
expect_error "the same schedule time is granted once" "boost_credits_once" "INSERT INTO boost_credits (user_id, granted_at, expires_at) SELECT user_id, granted_at, expires_at FROM boost_credits WHERE id='$C1'"
CX=$(q "INSERT INTO boost_credits (user_id, granted_at, expires_at) VALUES ('$W', now() - interval '80 hours', now() - interval '8 hours') RETURNING id" | head -1)
expect_error "an expired credit can't be spent" "no usable boost credit" "INSERT INTO boosts (user_id, credit_id, ends_at) VALUES ('$W','$CX', now() + interval '30 minutes')"
expect_error "someone else's credit can't be spent" "no usable boost credit" "INSERT INTO boosts (user_id, credit_id, ends_at) VALUES ('$V','$C1', now() + interval '30 minutes')"
q "INSERT INTO boosts (user_id, credit_id, ends_at) VALUES ('$W','$C1', now() + interval '30 minutes')" >/dev/null && ok "a live credit starts a boost" || bad "start boost"
check "the credit is now used" "$(q "SELECT used_at IS NOT NULL FROM boost_credits WHERE id='$C1'")" "t"
expect_error "a credit is spent once" "duplicate key\|no usable" "INSERT INTO boosts (user_id, credit_id, starts_at, ends_at) VALUES ('$W','$C1', now() + interval '2 hours', now() + interval '3 hours')"
C2=$(q "INSERT INTO boost_credits (user_id, granted_at, expires_at) VALUES ('$W', now() - interval '2 hours', now() + interval '70 hours') RETURNING id" | head -1)
expect_error "one boost at a time" "boosts_no_overlap" "INSERT INTO boosts (user_id, credit_id, ends_at) VALUES ('$W','$C2', now() + interval '20 minutes')"
expect_error "a boost is history (no edits)" "not edited" "UPDATE boosts SET ends_at = ends_at + interval '1 day' WHERE user_id='$W'"
expect_error "a boost lasts at most a day" "boosts_window" "INSERT INTO boosts (user_id, credit_id, starts_at, ends_at) VALUES ('$W','$C2', now() + interval '1 hour', now() + interval '3 days')"

echo "boosted members join the pool"
check "the boosted far-away member is in the 100-row pool" "$(pool | grep -c "^$W")" "1"
check "and flagged boosted" "$(pool | grep "^$W" | awk -F'|' '{print $20}')" "t"
check "only one row for her" "$(pool | cut -d'|' -f1 | sort | uniq -d | wc -l)" "0"
q "INSERT INTO discovery_history (viewer_id, candidate_id, action) VALUES ('$V','$W','SHOWN')" >/dev/null
check "already shown to this viewer: not repeated (cooldown)" "$(pool | grep -c "^$W")" "0"
q "DELETE FROM discovery_history" >/dev/null
q "ALTER TABLE boosts DISABLE TRIGGER boosts_immutable; UPDATE boosts SET starts_at = now() - interval '2 hours', ends_at = now() - interval '1 hour' WHERE user_id='$W'; ALTER TABLE boosts ENABLE TRIGGER boosts_immutable" >/dev/null
check "after the boost ends she is back to normal reach" "$(pool | grep -c "^$W")" "0"
check "exposure index exists" "$(q "SELECT count(*) FROM pg_indexes WHERE indexname='discovery_history_shown_candidate_idx'")" "1"
echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
