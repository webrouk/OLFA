#!/usr/bin/env bash
# The Map tab (v0.59): who appears, as a point or in "Nearby", and the removal of
# consultations (no consultation tables, types or professional plans left).
#   PGHOST=/tmp PGUSER=postgres bash test/db/people_map_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_map_$$
PSQL="psql -v ON_ERROR_STOP=1 -qtA"
pass=0; fail=0
ok()  { echo "  ✓ $1"; pass=$((pass+1)); }
bad() { echo "  ✗ $1"; fail=$((fail+1)); }
check(){ if [ "$2" == "$3" ]; then ok "$1"; else bad "$1 (expected '$3', got '$2')"; fi; }
expect_error(){ out=$($PSQL -d "$DB" -c "\\set VERBOSITY verbose" -c "$3" 2>&1); if echo "$out" | grep -q "$2"; then ok "$1"; else bad "$1 (expected $2, got: ${out:0:180})"; fi; }
q(){ $PSQL -d "$DB" -c "$1" 2>&1; }
createdb "$DB" || exit 1
trap 'dropdb --if-exists "$DB" >/dev/null 2>&1' EXIT
for m in prisma/migrations/*/migration.sql; do $PSQL -d "$DB" -f "$m" >/dev/null || { echo "migration $m failed"; exit 1; }; done
$PSQL -d "$DB" -f prisma/seed.sql >/dev/null

V=00000000-0000-0000-0000-0000000000a1   # the viewer (man in Dubai Marina)
W1=00000000-0000-0000-0000-0000000000b1  # on the map, 3 km away
W2=00000000-0000-0000-0000-0000000000b2  # nearby only, 6 km away
W3=00000000-0000-0000-0000-0000000000b3  # hidden, 2 km away
W4=00000000-0000-0000-0000-0000000000b4  # on the map but 120 km away (Abu Dhabi)
W5=00000000-0000-0000-0000-0000000000b5  # on the map, location 60 days old
W6=00000000-0000-0000-0000-0000000000b6  # on the map, incognito
W7=00000000-0000-0000-0000-0000000000b7  # on the map, blocked the viewer
M2=00000000-0000-0000-0000-0000000000a2  # another man on the map (shown too since v0.61: every gender)
$PSQL -d "$DB" <<SQL >/dev/null
INSERT INTO users (id, phone_e164, phone_country, status) SELECT id, '+9715000005' || lpad(n::text, 2, '0'), 'AE', 'ACTIVE'
FROM (VALUES ('$V'::uuid,1),('$W1'::uuid,2),('$W2'::uuid,3),('$W3'::uuid,4),('$W4'::uuid,5),('$W5'::uuid,6),('$W6'::uuid,7),('$W7'::uuid,8),('$M2'::uuid,9)) v(id,n);
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio, latitude, longitude, location_updated_at)
SELECT id, 'N', '1995-01-01', g::gender, 'AE', 'Dubai', 'NEVER_MARRIED', 'BACHELOR', 'engineer', 'WITHIN_1_YEAR', 'b', lat, lng, now() - make_interval(days => age_d)
FROM (VALUES ('$V'::uuid,'MALE',25.08,55.14,0), ('$W1'::uuid,'FEMALE',25.10,55.16,0), ('$W2'::uuid,'FEMALE',25.12,55.18,0), ('$W3'::uuid,'FEMALE',25.09,55.15,0),
             ('$W4'::uuid,'FEMALE',24.47,54.37,0), ('$W5'::uuid,'FEMALE',25.09,55.14,60), ('$W6'::uuid,'FEMALE',25.09,55.16,0), ('$W7'::uuid,'FEMALE',25.10,55.14,0),
             ('$M2'::uuid,'MALE',25.09,55.15,0)) v(id,g,lat,lng,age_d);
INSERT INTO user_preferences (user_id) SELECT user_id FROM user_profiles;
INSERT INTO user_verifications (user_id, type) SELECT user_id, 'PROFILE_REVIEW' FROM user_profiles;
INSERT INTO user_privacy_settings (user_id, map_visibility, incognito) VALUES
 ('$V','MAP',false), ('$W1','MAP',false), ('$W2','NEARBY',false), ('$W3','HIDDEN',false), ('$W4','MAP',false), ('$W5','MAP',false), ('$W6','MAP',true), ('$W7','MAP',false), ('$M2','MAP',false);
INSERT INTO blocked_users (blocker_id, blocked_id) VALUES ('$W7','$V');
SQL
people(){ q "SELECT string_agg(right(user_id::text, 2) || ':' || visibility, ',' ORDER BY distance_km) FROM olfa_map_people('$V', 50, 150, 0, 30)"; }

echo "who is on the map"
check "nearest first: on the map and nearby-only, every gender (v0.61), nobody else" "$(people)" "a2:MAP,b1:MAP,b2:NEARBY"
check "members become members when their profile exists" "$(q "SELECT count(*) FROM users WHERE account_type = 'MEMBER'")" "9"
check "default is nearby" "$(q "INSERT INTO users (id, phone_e164, phone_country, status) VALUES ('00000000-0000-0000-0000-0000000000c9','+971500000599','AE','ACTIVE'); INSERT INTO user_privacy_settings (user_id) VALUES ('00000000-0000-0000-0000-0000000000c9') RETURNING map_visibility")" "NEARBY"
expect_error "only three choices" 22P02 "UPDATE user_privacy_settings SET map_visibility = 'EVERYONE' WHERE user_id = '$W1'"
q "UPDATE user_privacy_settings SET map_visibility = 'HIDDEN' WHERE user_id = '$W1'" >/dev/null
check "hiding from the map takes effect at once" "$(people)" "a2:MAP,b2:NEARBY"
q "UPDATE user_privacy_settings SET map_visibility = 'MAP' WHERE user_id = '$W1'; INSERT INTO passes (from_user_id, to_user_id) VALUES ('$V','$W2')" >/dev/null
check "someone passed on is not shown again" "$(people)" "a2:MAP,b1:MAP"
check "the radius is a setting (Abu Dhabi within 150 km)" "$(q "SELECT count(*) FROM olfa_map_people('$V', 150, 150, 0, 30) WHERE user_id = '$W4'")" "1"
check "a viewer without a location sees nobody" "$(q "UPDATE user_profiles SET latitude = NULL, longitude = NULL WHERE user_id = '$V'; SELECT count(*) FROM olfa_map_people('$V', 50, 150, 0, 30)")" "0"
check "map settings" "$(q "SELECT count(*) FROM system_settings WHERE key IN ('map.radiusKm','map.maxPeople','map.cellKm','map.maxLocationAgeDays')")" "4"

echo "consultations are gone"
check "no consultation, counselor, wallet or payout tables" "$(q "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename ~ '^(consultation|counselor|wallet|payout|withdrawal)'")" "0"
check "member plans only" "$(q "SELECT string_agg(code::text, ',' ORDER BY sort_order) FROM subscription_plans")" "FREE,PREMIUM"
check "one account type" "$(q "SELECT enum_range(NULL::account_type)::text")" "{MEMBER}"
check "match chats only" "$(q "SELECT enum_range(NULL::conversation_kind)::text")" "{MATCH}"
check "no counselor permissions" "$(q "SELECT count(*) FROM permissions WHERE key IN ('counselors.review','consultations.manage','payouts.manage')")" "0"
check "no counselor FAQ" "$(q "SELECT count(*) FROM faq_entries WHERE question->>'en' ILIKE '%counselor%'")" "0"
check "the map FAQ" "$(q "SELECT count(*) FROM faq_entries WHERE question->>'en' = 'Who can see where I am on the Map?'")" "1"

echo; echo "people map: $pass passed, $fail failed"; [ $fail -eq 0 ]
