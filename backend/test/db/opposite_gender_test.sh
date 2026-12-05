#!/usr/bin/env bash
# Opposite gender only: likes and passes between two men or two women are refused.
#   PGHOST=/tmp PGUSER=postgres bash test/db/opposite_gender_test.sh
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
echo "opposite gender only"
expect_error "a man can't like a man" "P0079" "INSERT INTO likes (from_user_id, to_user_id) VALUES ('$M1','$M2')"
expect_error "nor pass on one (he never sees him)" "P0079" "INSERT INTO passes (from_user_id, to_user_id) VALUES ('$M2','$M1')"
q "INSERT INTO likes (from_user_id, to_user_id) VALUES ('$M1','$W1')" >/dev/null && ok "a man can like a woman" || bad "man → woman like"
q "INSERT INTO likes (from_user_id, to_user_id) VALUES ('$W1','$M1')" >/dev/null && ok "a woman can like a man" || bad "woman → man like"
echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
