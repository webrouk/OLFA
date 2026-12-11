#!/usr/bin/env bash
# A new account is hidden from Explore until the team verifies it (v0.34).
#   PGHOST=/tmp PGUSER=postgres bash test/db/pending_hidden_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_pending_$$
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

echo "pending accounts are hidden"
check "verified member is shown" "$(q "SELECT olfa_candidate_ok('$M','$F',2,24)")" "t"
q "UPDATE users SET status='PENDING_VERIFICATION' WHERE id='$G'" >/dev/null
q "DELETE FROM user_verifications WHERE user_id='$G'" >/dev/null
check "a pending account is not shown" "$(q "SELECT olfa_candidate_ok('$M','$G',2,24)")" "f"
q "UPDATE users SET status='REJECTED' WHERE id='$G'" >/dev/null
check "a rejected account is not shown" "$(q "SELECT olfa_candidate_ok('$M','$G',2,24)")" "f"
q "INSERT INTO user_verifications (user_id, type) VALUES ('$G','PROFILE_REVIEW')" >/dev/null
q "UPDATE users SET status='ACTIVE' WHERE id='$G'" >/dev/null
check "after the team approves, she is shown" "$(q "SELECT olfa_candidate_ok('$M','$G',2,24)")" "t"
q "UPDATE users SET moderation_hold_at = now() WHERE id='$G'" >/dev/null
check "an account on hold after reports is not shown" "$(q "SELECT olfa_candidate_ok('$M','$G',2,24)")" "f"
q "UPDATE users SET moderation_hold_at = NULL WHERE id='$G'" >/dev/null
q "UPDATE users SET status='SUSPENDED' WHERE id='$G'" >/dev/null
check "a suspended account is not shown" "$(q "SELECT olfa_candidate_ok('$M','$G',2,24)")" "f"

echo; echo "passed $pass · failed $fail"; [ "$fail" -eq 0 ]
