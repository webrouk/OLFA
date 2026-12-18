#!/usr/bin/env bash
# Message requests, Nearby and anonymous chats (v0.69).
#   PGHOST=/tmp PGUSER=postgres bash test/db/requests_nearby_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_req_$$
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

M=10000000-0000-0000-0000-000000000000   # man
F=20000000-0000-0000-0000-000000000000   # woman, 100 m away
G=30000000-0000-0000-0000-000000000000   # woman, 2 km away
H=40000000-0000-0000-0000-000000000000   # another man (the woman wants men too, the man wants women only)
$PSQL -d "$DB" >/dev/null <<SQL
INSERT INTO users (id, phone_e164, phone_country, status) VALUES ('$M','+971500000000','AE','ACTIVE'),('$F','+971500000001','AE','ACTIVE'),('$G','+971500000002','AE','ACTIVE'),('$H','+971500000003','AE','ACTIVE');
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio, latitude, longitude, location_country) VALUES
 ('$M','m','1994-05-01','MALE','AE','Dubai','NEVER_MARRIED','BACHELOR','x','WITHIN_1_YEAR','b',25.20,55.27,'AE'),
 ('$F','f','1996-05-01','FEMALE','AE','Dubai','NEVER_MARRIED','BACHELOR','x','WITHIN_1_YEAR','b',25.20,55.27,'AE'),
 ('$G','g','1996-05-01','FEMALE','AE','Dubai','NEVER_MARRIED','BACHELOR','x','WITHIN_1_YEAR','b',25.22,55.27,'AE'),
 ('$H','h','1994-05-01','MALE','AE','Dubai','NEVER_MARRIED','BACHELOR','x','WITHIN_1_YEAR','b',25.20,55.27,'AE');
INSERT INTO user_preferences (user_id, age_min, age_max, interested_in) VALUES ('$M',18,60,'WOMEN'),('$F',18,60,'BOTH'),('$G',18,60,'BOTH'),('$H',18,60,'BOTH');
INSERT INTO nearby_presence (user_id, mode, latitude, longitude, expires_at)
 SELECT p.user_id, CASE WHEN p.user_id='$F' THEN 'ANONYMOUS' ELSE 'VISIBLE' END,
   p.latitude + CASE p.user_id WHEN '$F' THEN 0.0009 WHEN '$G' THEN 0 WHEN '$H' THEN 0.0005 ELSE 0 END, p.longitude, now() + interval '15 minutes' FROM user_profiles p;
SQL
check "nearby: only people within 500 m who suit each other (the far one and the man are out)" "$(q "SELECT string_agg(user_id::text||':'||mode||':'||round(distance_m)::text, ',') FROM olfa_nearby_people('$M', 500, 20)")" "$F:ANONYMOUS:100"
check "nearby: radius widens to 3 km" "$(q "SELECT count(*) FROM olfa_nearby_people('$M', 3000, 20)")" "2"
q "UPDATE nearby_presence SET expires_at = now() - interval '1 minute' WHERE user_id='$F'" >/dev/null
check "nearby: an expired presence is gone" "$(q "SELECT count(*) FROM olfa_nearby_people('$M', 500, 20)")" "0"
q "UPDATE nearby_presence SET expires_at = now() + interval '5 minutes' WHERE user_id='$F'" >/dev/null
q "INSERT INTO blocked_users (blocker_id, blocked_id) VALUES ('$F','$M')" >/dev/null
check "nearby: a block hides both ways" "$(q "SELECT count(*) FROM olfa_nearby_people('$M', 500, 20)")|$(q "SELECT count(*) FROM olfa_nearby_people('$F', 500, 20) WHERE user_id='$M'")" "0|0"
q "DELETE FROM blocked_users" >/dev/null
q "DELETE FROM nearby_presence WHERE user_id='$M'" >/dev/null
check "nearby: someone who left sees nobody" "$(q "SELECT count(*) FROM olfa_nearby_people('$M', 500, 20)")" "0"
expect_error "presence modes are VISIBLE or ANONYMOUS" "nearby_presence_mode_check" "UPDATE nearby_presence SET mode='HIDDEN' WHERE user_id='$F'"
expect_error "presence accuracy above 1000 m is refused" "nearby_presence_accuracy_m_check" "UPDATE nearby_presence SET accuracy_m=5000 WHERE user_id='$F'"

R1=$(q "INSERT INTO message_requests (from_user_id, to_user_id, source, body, anonymous) VALUES ('$M','$F','NEARBY','sealed',true) RETURNING id")
check "a new request is pending" "$(q "SELECT status FROM message_requests WHERE id='$R1'")" "PENDING"
expect_error "one open request per direction" "message_requests_open_uq" "INSERT INTO message_requests (from_user_id, to_user_id, source, body) VALUES ('$M','$F','QR','x')"
expect_error "not to yourself" "message_requests_check" "INSERT INTO message_requests (from_user_id, to_user_id, source, body) VALUES ('$M','$M','QR','x')"
expect_error "a known source" "message_requests_source_check" "INSERT INTO message_requests (from_user_id, to_user_id, source, body) VALUES ('$F','$M','SMS','x')"
expect_error "answered means a time" "message_requests_check" "UPDATE message_requests SET status='DECLINED' WHERE id='$R1'"
q "UPDATE message_requests SET status='DECLINED', responded_at=now() WHERE id='$R1'" >/dev/null && ok "declined with its time"
q "INSERT INTO message_requests (from_user_id, to_user_id, source, body) VALUES ('$M','$F','BUMP','y')" >/dev/null && ok "after an answer a new request is allowed"

A=$M; B=$F
MT=$(q "INSERT INTO matches (user_a_id, user_b_id, anon_user_id) VALUES ('$A','$B','$A') RETURNING id")
check "an anonymous member is one of the two" "$(q "SELECT count(*) FROM matches WHERE id='$MT' AND revealed_at IS NULL")" "1"
expect_error "the anonymous one must be in the chat" "matches_anon_member_chk" "UPDATE matches SET anon_user_id='$G' WHERE id='$MT'"
q "UPDATE matches SET revealed_at=now(), anon_user_id=NULL WHERE id='$MT'" >/dev/null && ok "revealing clears it"
check "settings: 500 m, 15 minutes, 10 a day" "$(q "SELECT string_agg(key||'='||value::text, ',' ORDER BY key) FROM system_settings WHERE key IN ('nearby.radiusM','nearby.presenceMinutes','requests.dailyLimit')")" "nearby.presenceMinutes=15,nearby.radiusM=500,requests.dailyLimit=10"
q "DELETE FROM users WHERE id='$M'" >/dev/null
check "a deleted account takes its requests and presence" "$(q "SELECT (SELECT count(*) FROM message_requests WHERE from_user_id='$M' OR to_user_id='$M')+(SELECT count(*) FROM nearby_presence WHERE user_id='$M')")" "0"
echo "requests/nearby: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
