#!/usr/bin/env bash
# Managed accounts and in-chat compatibility questions.
#   PGHOST=/tmp PGUSER=postgres bash test/db/chat_compat_managed_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_ccm_$$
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

C=00000000-0000-0000-0000-0000000000c1; K=00000000-0000-0000-0000-0000000000a1; O=00000000-0000-0000-0000-0000000000f1
M=00000000-0000-0000-0000-0000000000d1; F=00000000-0000-0000-0000-0000000000d2; X=00000000-0000-0000-0000-0000000000d3
$PSQL -d "$DB" <<SQL >/dev/null
INSERT INTO users (id, phone_e164, phone_country, status) VALUES
 ('$C','+971500000101','AE','ACTIVE'), ('$K','+971500000102','AE','ACTIVE'),
 ('$M','+971500000103','AE','ACTIVE'), ('$F','+971500000104','AE','ACTIVE'), ('$X','+971500000105','AE','ACTIVE');
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio) VALUES
 ('$M','أحمد','1990-01-01','MALE','AE','دبي','NEVER_MARRIED','BACHELOR','doctor','WITHIN_1_YEAR','b'),
 ('$F','سارة','1994-01-01','FEMALE','AE','دبي','NEVER_MARRIED','BACHELOR','engineer','WITHIN_1_YEAR','b'),
 ('$X','ليلى','1995-01-01','FEMALE','AE','دبي','NEVER_MARRIED','BACHELOR','engineer','WITHIN_1_YEAR','b');
SQL

echo "managed accounts"
check "member account can be managed" "$(q "INSERT INTO account_managers (user_id, manager_name, relation, owner_consent_at) VALUES ('$F','أبو سارة','FATHER', now()) RETURNING relation")" "FATHER"
expect_error "owner consent is required" 23502 "INSERT INTO account_managers (user_id, manager_name, relation) VALUES ('$X','x y','MOTHER')"
expect_error "manager name required" 23514 "INSERT INTO account_managers (user_id, manager_name, relation, owner_consent_at) VALUES ('$X',' ','MOTHER', now())"
expect_error "revocation records who revoked" 23514 "UPDATE account_managers SET revoked_at = now() WHERE user_id='$F'"
check "revoke" "$(q "UPDATE account_managers SET revoked_at = now(), revoked_by='ACCOUNT' WHERE user_id='$F' RETURNING revoked_by")" "ACCOUNT"

echo "compatibility questions"
MT=00000000-0000-0000-0000-0000000000e9
q "INSERT INTO matches (id, user_a_id, user_b_id) VALUES ('$MT','$M','$F')" >/dev/null
CM=$(q "INSERT INTO conversations (match_id, started_by) VALUES ('$MT','$M') RETURNING id")
q "INSERT INTO conversation_members (conversation_id, user_id) VALUES ('$CM','$M'), ('$CM','$F')" >/dev/null
check "question bank seeded: pack 1 = 15 topics / 17 questions, 3 packs, 35 topics" "$(q "SELECT count(DISTINCT topic) FILTER (WHERE pack=1) || '/' || count(*) FILTER (WHERE pack=1) || ',' || count(DISTINCT pack) || ',' || count(DISTINCT topic) FROM compat_questions WHERE active")" "15/17,3,35"
expect_error "a topic cannot be both shared and gender-specific" P0073 "INSERT INTO compat_questions (topic, domain, audience, prompt, options) SELECT 'fut_work','FUTURE','ALL', prompt, options FROM compat_questions WHERE topic='fut_work' AND audience='MALE'"
expect_error "option values 0..10" P0073 "INSERT INTO compat_questions (topic, domain, prompt, options) VALUES ('new_q','LIFESTYLE','{\"ar\":\"a\",\"en\":\"a\",\"fr\":\"a\"}','[{\"key\":\"a\",\"value\":11,\"label\":{\"ar\":\"x\",\"en\":\"x\",\"fr\":\"x\"}},{\"key\":\"b\",\"value\":1,\"label\":{\"ar\":\"x\",\"en\":\"x\",\"fr\":\"x\"}}]')"
expect_error "option keys unique" P0073 "INSERT INTO compat_questions (topic, domain, prompt, options) VALUES ('new_q','LIFESTYLE','{\"ar\":\"a\",\"en\":\"a\",\"fr\":\"a\"}','[{\"key\":\"a\",\"value\":0,\"label\":{\"ar\":\"x\",\"en\":\"x\",\"fr\":\"x\"}},{\"key\":\"a\",\"value\":1,\"label\":{\"ar\":\"x\",\"en\":\"x\",\"fr\":\"x\"}}]')"
q "INSERT INTO compat_sessions (conversation_id, round, pack, started_by, male_questions, female_questions)
   SELECT '$CM', 1, 1, '$M', array_agg(id ORDER BY sort_order) FILTER (WHERE audience <> 'FEMALE'), array_agg(id ORDER BY sort_order) FILTER (WHERE audience <> 'MALE') FROM compat_questions WHERE active AND pack = 1" >/dev/null
check "each side gets 15 questions" "$(q "SELECT string_agg(total::text, ',') FROM olfa_compat_round_progress('$CM', 1)")" "15,15"
WM=$(q "SELECT id FROM compat_questions WHERE topic='fut_work' AND audience='MALE'"); WF=$(q "SELECT id FROM compat_questions WHERE topic='fut_work' AND audience='FEMALE'")
expect_error "a woman cannot answer the men's version" P0074 "INSERT INTO compat_answers (conversation_id, round, user_id, question_id, option_key) VALUES ('$CM',1,'$F','$WM','o1')"
expect_error "outsiders cannot answer" P0074 "INSERT INTO compat_answers (conversation_id, round, user_id, question_id, option_key) VALUES ('$CM',1,'$X','$WF','o1')"
expect_error "unknown option" P0074 "INSERT INTO compat_answers (conversation_id, round, user_id, question_id, option_key) VALUES ('$CM',1,'$F','$WF','zz')"
q "INSERT INTO compat_answers (conversation_id, round, user_id, question_id, option_key) SELECT '$CM',1,'$M', unnest(male_questions), 'o0' FROM compat_sessions WHERE conversation_id='$CM' AND round=1" >/dev/null
check "one side finished, the other has not started" "$(q "SELECT string_agg(answered || '/' || total, ',' ORDER BY answered DESC) FROM olfa_compat_round_progress('$CM', 1)")" "15/15,0/15"
expect_error "no result while one side is unfinished" P0075 "INSERT INTO compat_results (conversation_id, round, score, breakdown) VALUES ('$CM', 1, 80, '{}')"
q "INSERT INTO compat_answers (conversation_id, round, user_id, question_id, option_key) SELECT '$CM',1,'$F', unnest(female_questions), 'o0' FROM compat_sessions WHERE conversation_id='$CM' AND round=1" >/dev/null
check "result once both finished" "$(q "INSERT INTO compat_results (conversation_id, round, score, breakdown) VALUES ('$CM', 1, 100, '{}') RETURNING score")" "100"
expect_error "answers are final once the result is out" P0074 "UPDATE compat_answers SET option_key='o1' WHERE conversation_id='$CM' AND user_id='$F' AND question_id='$WF'"
expect_error "answered questions keep their options" P0073 "UPDATE compat_questions SET options = options || '[{\"key\":\"o9\",\"value\":9,\"label\":{\"ar\":\"x\",\"en\":\"x\",\"fr\":\"x\"}}]'::jsonb WHERE id='$WF'"
check "but can be switched off" "$(q "UPDATE compat_questions SET active=false WHERE id='$WF' RETURNING active")" "f"
check "the result card is a COMPAT message" "$(q "INSERT INTO messages (conversation_id, sender_id, client_message_id, type) VALUES ('$CM','$M',gen_random_uuid(),'COMPAT') RETURNING type")" "COMPAT"
echo "compatibility rounds"
new_round(){ q "INSERT INTO compat_sessions (conversation_id, round, pack, started_by, male_questions, female_questions)
   SELECT '$CM', $1, $2, '$M', array_agg(id ORDER BY sort_order) FILTER (WHERE audience <> 'FEMALE'), array_agg(id ORDER BY sort_order) FILTER (WHERE audience <> 'MALE') FROM compat_questions WHERE active AND pack = $2"; }
expect_error "a round cannot skip a number" "rounds go one after another" "INSERT INTO compat_sessions (conversation_id, round, pack, started_by, male_questions, female_questions) SELECT '$CM', 3, 2, '$M', array_agg(id), array_agg(id) FROM compat_questions WHERE pack = 2"
expect_error "the same topics are never asked again in this chat" "never asked twice" "INSERT INTO compat_sessions (conversation_id, round, pack, started_by, male_questions, female_questions) SELECT '$CM', 2, 1, '$M', array_agg(id) FILTER (WHERE audience <> 'FEMALE'), array_agg(id) FILTER (WHERE audience <> 'MALE') FROM compat_questions WHERE pack = 1 AND active"
new_round 2 2 >/dev/null && ok "round 2 with the next pack" || bad "round 2"
check "round 2 has its own progress" "$(q "SELECT string_agg(answered || '/' || total, ',') FROM olfa_compat_round_progress('$CM', 2)")" "0/10,0/10"
expect_error "round 3 waits for round 2's result" "finish the current round first" "INSERT INTO compat_sessions (conversation_id, round, pack, started_by, male_questions, female_questions) SELECT '$CM', 3, 3, '$M', array_agg(id), array_agg(id) FROM compat_questions WHERE pack = 3"
q "INSERT INTO compat_answers (conversation_id, round, user_id, question_id, option_key) SELECT '$CM',2,u, unnest(male_questions), 'o1' FROM compat_sessions, (VALUES ('$M'::uuid), ('$F'::uuid)) v(u) WHERE conversation_id='$CM' AND round=2" >/dev/null
q "INSERT INTO compat_results (conversation_id, round, score, breakdown) VALUES ('$CM', 2, 72, '{}')" >/dev/null && ok "round 2 result" || bad "round 2 result"
check "earlier results are kept (history)" "$(q "SELECT string_agg(round || ':' || score, ',' ORDER BY round) FROM compat_results WHERE conversation_id='$CM'")" "1:100,2:72"
expect_error "round 1 answers stay final" P0074 "UPDATE compat_answers SET option_key='o2' WHERE conversation_id='$CM' AND round=1 AND user_id='$M' AND question_id='$WM'"
check "deleting the chat removes the questionnaire" "$(q "DELETE FROM conversations WHERE id='$CM'; SELECT (SELECT count(*) FROM compat_sessions) + (SELECT count(*) FROM compat_answers) + (SELECT count(*) FROM compat_results)")" "0"

echo; echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
