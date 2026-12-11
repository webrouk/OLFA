#!/usr/bin/env bash
# v0.61 "Interested in" (replaces opposite_gender_test.sh: the opposite-gender-only
# rule was lifted at the owner's request — members of any gender can now meet).
#   PGHOST=/tmp PGUSER=postgres bash test/db/interested_in_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_og_$$
PSQL="psql -v ON_ERROR_STOP=1 -qtA"
pass=0; fail=0
ok()  { echo "  ✓ $1"; pass=$((pass+1)); }
bad() { echo "  ✗ $1"; fail=$((fail+1)); }
expect_error(){ out=$($PSQL -d "$DB" -c "\\set VERBOSITY verbose" -c "$3" 2>&1); if echo "$out" | grep -q "$2"; then ok "$1"; else bad "$1 (expected $2, got: ${out:0:160})"; fi; }
q(){ $PSQL -d "$DB" -c "$1" 2>&1; }
createdb "$DB" || exit 1
trap 'dropdb --if-exists "$DB" >/dev/null 2>&1' EXIT
for m in prisma/migrations/*/migration.sql; do $PSQL -d "$DB" -f "$m" >/dev/null || { echo "migration $m failed"; exit 1; }; done
$PSQL -d "$DB" -f prisma/seed.sql >/dev/null
M1=00000000-0000-0000-0000-0000000000b1; M2=00000000-0000-0000-0000-0000000000b2; W1=00000000-0000-0000-0000-0000000000c1
$PSQL -d "$DB" <<SQL >/dev/null
INSERT INTO users (id, phone_e164, phone_country, status, account_type) VALUES ('$M1','+971500000401','AE','ACTIVE','MEMBER'),('$M2','+971500000402','AE','ACTIVE','MEMBER'),('$W1','+971500000403','AE','ACTIVE','MEMBER');
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio)
SELECT id, n, '1995-01-01', g::gender, 'AE', 'Dubai', 'NEVER_MARRIED', 'BACHELOR', 'engineer', 'WITHIN_1_YEAR', 'b' FROM (VALUES ('$M1'::uuid,'A','MALE'),('$M2'::uuid,'B','MALE'),('$W1'::uuid,'C','FEMALE')) v(id,n,g);
SQL
echo "interested in (any gender can meet)"
q "INSERT INTO likes (from_user_id, to_user_id) VALUES ('$M1','$M2')" >/dev/null && ok "a man can like a man" || bad "man → man like"
q "INSERT INTO passes (from_user_id, to_user_id) VALUES ('$M2','$W1')" >/dev/null && ok "a pass works across genders" || bad "pass"
q "INSERT INTO likes (from_user_id, to_user_id) VALUES ('$M1','$W1')" >/dev/null && ok "a man can like a woman" || bad "man → woman like"
q "INSERT INTO likes (from_user_id, to_user_id) VALUES ('$W1','$M1')" >/dev/null && ok "a woman can like a man" || bad "woman → man like"
[ "$(q "SELECT count(*) FROM pg_trigger WHERE tgname IN ('likes_opposite_gender','passes_opposite_gender')")" = "0" ] && ok "the opposite-gender triggers are gone" || bad "triggers still there"
$PSQL -d "$DB" -c "INSERT INTO user_preferences (user_id) VALUES ('$M1')" >/dev/null
[ "$(q "SELECT interested_in FROM user_preferences WHERE user_id='$M1'")" = "BOTH" ] && ok "a new preference row defaults to BOTH (the app always asks at sign-up)" || bad "default"
expect_error "only WOMEN, MEN or BOTH" "22P02" "UPDATE user_preferences SET interested_in='ANY' WHERE user_id='$M1'"
q "UPDATE user_preferences SET interested_in='MEN' WHERE user_id='$M1'" >/dev/null && ok "a man can choose men" || bad "choose men"
[ "$(q "SELECT count(*) FROM system_settings WHERE key='matching.oppositeGenderOnly'")" = "0" ] && ok "the old opposite-gender setting is gone" || bad "setting"
echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
