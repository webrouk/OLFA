#!/usr/bin/env bash
# Blocking between members (every path, both directions), replies to a message,
# and consultation reminders sent once (v0.32).
#   PGHOST=/tmp PGUSER=postgres bash test/db/blocks_replies_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_blocks_$$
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

M=00000000-0000-0000-0000-0000000000b1; F=00000000-0000-0000-0000-0000000000b2; G=00000000-0000-0000-0000-0000000000b3
$PSQL -d "$DB" <<SQL >/dev/null
INSERT INTO users (id, phone_e164, phone_country, status, last_active_at) VALUES
 ('$M','+971500000201','AE','ACTIVE',now()), ('$F','+971500000202','AE','ACTIVE',now()), ('$G','+971500000203','AE','ACTIVE',now());
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio) VALUES
 ('$M','أحمد','1990-01-01','MALE','AE','دبي','NEVER_MARRIED','BACHELOR','doctor','WITHIN_1_YEAR','b'),
 ('$F','سارة','1994-01-01','FEMALE','AE','دبي','NEVER_MARRIED','BACHELOR','teacher','WITHIN_1_YEAR','b'),
 ('$G','ليلى','1995-01-01','FEMALE','AE','دبي','NEVER_MARRIED','BACHELOR','teacher','WITHIN_1_YEAR','b');
INSERT INTO user_preferences (user_id, age_min, age_max) SELECT user_id, 18, 60 FROM user_profiles;
INSERT INTO user_verifications (user_id, type) SELECT user_id, 'PROFILE_REVIEW' FROM user_profiles;
INSERT INTO user_photos (user_id, storage_key, position, rights_confirmed, status) SELECT user_id, user_id || '/' || k, k, true, 'APPROVED' FROM user_profiles, generate_series(0,1) k;
SQL

echo "before blocking"
check "she is in his Explore" "$(q "SELECT olfa_candidate_ok('$M','$F',2,24)")" "t"
MT=00000000-0000-0000-0000-0000000000e1
q "INSERT INTO matches (id, user_a_id, user_b_id) VALUES ('$MT', LEAST('$M'::uuid,'$F'::uuid), GREATEST('$M'::uuid,'$F'::uuid))" >/dev/null
CV=$(q "INSERT INTO conversations (match_id, started_by) VALUES ('$MT','$M') RETURNING id")
q "INSERT INTO conversation_members (conversation_id, user_id) VALUES ('$CV','$M'), ('$CV','$F')" >/dev/null

echo "replies"
M1=$(q "INSERT INTO messages (conversation_id, sender_id, client_message_id, body) VALUES ('$CV','$M',gen_random_uuid(),'السلام عليكم') RETURNING id")
check "a reply quotes a message of the same chat" "$(q "INSERT INTO messages (conversation_id, sender_id, client_message_id, body, reply_to_id) VALUES ('$CV','$F',gen_random_uuid(),'وعليكم السلام','$M1') RETURNING (reply_to_id IS NOT NULL)")" "t"
MT2=00000000-0000-0000-0000-0000000000e2
q "INSERT INTO matches (id, user_a_id, user_b_id) VALUES ('$MT2', LEAST('$M'::uuid,'$G'::uuid), GREATEST('$M'::uuid,'$G'::uuid))" >/dev/null
CV2=$(q "INSERT INTO conversations (match_id, started_by) VALUES ('$MT2','$M') RETURNING id")
q "INSERT INTO conversation_members (conversation_id, user_id) VALUES ('$CV2','$M'), ('$CV2','$G')" >/dev/null
expect_error "a reply cannot quote another chat's message" "same conversation" "INSERT INTO messages (conversation_id, sender_id, client_message_id, body, reply_to_id) VALUES ('$CV2','$M',gen_random_uuid(),'x','$M1')"
check "deleting the quoted message keeps the reply (quote emptied)" "$(q "DELETE FROM messages WHERE id='$M1'; SELECT count(*) FILTER (WHERE reply_to_id IS NULL) FROM messages WHERE conversation_id='$CV'")" "1"

echo "blocking (she blocks him)"
q "INSERT INTO likes (from_user_id, to_user_id) VALUES ('$M','$G')" >/dev/null
q "INSERT INTO blocked_users (blocker_id, blocked_id) VALUES ('$F','$M')" >/dev/null
check "their match is closed for good" "$(q "SELECT status FROM matches WHERE id='$MT'")" "BLOCKED"
check "she is out of his Explore" "$(q "SELECT olfa_candidate_ok('$M','$F',2,24)")" "f"
check "and he is out of hers" "$(q "SELECT olfa_candidate_ok('$F','$M',2,24)")" "f"
expect_error "he cannot like her" "blocked\|P0" "SELECT * FROM olfa_like('$M','$F', now() - interval '1 day', now() + interval '1 day', 10)"
expect_error "nor she him" "blocked\|P0" "SELECT * FROM olfa_like('$F','$M', now() - interval '1 day', now() + interval '1 day', 10)"
check "the chat leaves both lists" "$(q "SELECT count(*) FROM olfa_conversation_list('$M', 100) WHERE conversation_id='$CV'")/$(q "SELECT count(*) FROM olfa_conversation_list('$F', 100) WHERE conversation_id='$CV'")" "0/0"
check "other people are not affected" "$(q "SELECT olfa_candidate_ok('$M','$G',2,24) OR (SELECT status FROM matches WHERE id='$MT2')='ACTIVE'")" "t"

echo "blocking an unmatched chat with a pending re-match"
q "UPDATE matches SET status='UNMATCHED', ended_at=now(), ended_by='$M' WHERE id='$MT2'" >/dev/null
q "INSERT INTO rematch_requests (conversation_id, requested_by) VALUES ('$CV2','$M')" >/dev/null
check "unmatched chat is listed before the block" "$(q "SELECT section FROM olfa_conversation_list('$G', 100) WHERE conversation_id='$CV2'")" "UNMATCHED"
q "INSERT INTO blocked_users (blocker_id, blocked_id) VALUES ('$G','$M')" >/dev/null
check "unmatched chat closed for good" "$(q "SELECT status FROM matches WHERE id='$MT2'")" "BLOCKED"
check "the pending re-match is declined" "$(q "SELECT status FROM rematch_requests WHERE conversation_id='$CV2'")" "DECLINED"
check "and the chat leaves her list" "$(q "SELECT count(*) FROM olfa_conversation_list('$G', 100) WHERE conversation_id='$CV2'")" "0"
check "unblocking does not reopen it" "$(q "DELETE FROM blocked_users WHERE blocker_id='$G'; SELECT status FROM matches WHERE id='$MT2'")" "BLOCKED"
check "blocking twice is harmless" "$(q "INSERT INTO blocked_users (blocker_id, blocked_id) VALUES ('$F','$M') ON CONFLICT DO NOTHING; SELECT count(*) FROM blocked_users WHERE blocker_id='$F'")" "1"
expect_error "nobody can block themselves" "blocked_users\|check" "INSERT INTO blocked_users (blocker_id, blocked_id) VALUES ('$M','$M')"

echo "consultation reminders"
check "one reminder per kind" "$(q "SELECT count(*) FROM information_schema.table_constraints WHERE table_name='consultation_reminders' AND constraint_type='PRIMARY KEY'")" "1"
check "settings for sign-in codes and reminders" "$(q "SELECT count(*) FROM system_settings WHERE key IN ('otp.perPhoneMaxRequests','otp.perPhoneWindowSeconds','otp.perIpMaxRequests','otp.perIpWindowSeconds','otp.smsDomain','consultations.reminders')")" "6"
echo; echo "blocks & replies: $pass passed, $fail failed"; [ $fail -eq 0 ]
