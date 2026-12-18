#!/usr/bin/env bash
# Sign-in codes and sessions are one-way in the database (v0.36).
#   PGHOST=/tmp PGUSER=postgres bash test/db/auth_security_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_authsec_$$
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
H=$(printf 'a%.0s' $(seq 64))
U=00000000-0000-0000-0000-0000000000c1

echo "sign-in codes"
check "default validity is 3 minutes" "$(q "SELECT value #>> '{}' FROM system_settings WHERE key='otp.ttlSeconds'")" "180"
expect_error "a plain code is never stored" "otp_challenges_hash_ck" "INSERT INTO otp_challenges (phone_e164, code_hash, expires_at) VALUES ('+971500000001', '123456', now() + interval '3 minutes')"
expect_error "a code cannot live longer than 5 minutes" "otp_challenges_ttl_ck" "INSERT INTO otp_challenges (phone_e164, code_hash, expires_at) VALUES ('+971500000001', '$H', now() + interval '15 minutes')"
expect_error "at most 5 attempts" "otp_challenges_attempts_ck" "INSERT INTO otp_challenges (phone_e164, code_hash, max_attempts, expires_at) VALUES ('+971500000001', '$H', 10, now() + interval '3 minutes')"
C=$(q "INSERT INTO otp_challenges (phone_e164, code_hash, expires_at) VALUES ('+971500000001', '$H', now() + interval '3 minutes') RETURNING id")
q "UPDATE otp_challenges SET attempts = attempts + 1 WHERE id='$C'" >/dev/null && ok "an attempt is counted" || bad "attempt"
expect_error "attempts never go back" "only move forward" "UPDATE otp_challenges SET attempts = 0 WHERE id='$C'"
expect_error "attempts stop at the maximum" "otp_challenges_attempts_ck" "UPDATE otp_challenges SET attempts = 6 WHERE id='$C'"
q "UPDATE otp_challenges SET consumed_at = now() WHERE id='$C'" >/dev/null && ok "a code is used once" || bad "consume"
expect_error "a used code cannot be reused" "cannot be reused" "UPDATE otp_challenges SET consumed_at = NULL WHERE id='$C'"
expect_error "the expiry cannot be pushed later" "only move forward" "UPDATE otp_challenges SET expires_at = expires_at + interval '1 minute' WHERE id='$C'"

echo "sessions"
q "INSERT INTO users (id, phone_e164, phone_country, status) VALUES ('$U','+971500000009','AE','ACTIVE')" >/dev/null
S=$(q "INSERT INTO user_sessions (user_id, family_id, refresh_token_hash, device_id, platform, expires_at) VALUES ('$U', gen_random_uuid(), '$H', 'dev1', 'ios', now() + interval '60 days') RETURNING id")
expect_error "only a token hash is stored" "user_sessions_hash_ck" "INSERT INTO user_sessions (user_id, family_id, refresh_token_hash, device_id, platform, expires_at) VALUES ('$U', gen_random_uuid(), 'plain-token', 'dev2', 'ios', now() + interval '60 days')"
q "UPDATE user_sessions SET revoked_at = now(), revoked_reason = 'logout' WHERE id='$S'" >/dev/null && ok "sign-out revokes" || bad "revoke"
expect_error "a revoked session cannot be re-opened" "cannot be re-opened" "UPDATE user_sessions SET revoked_at = NULL WHERE id='$S'"
expect_error "a session cannot move to another person" "keeps its owner" "UPDATE user_sessions SET user_id = gen_random_uuid() WHERE id='$S'"

echo "phone numbers"
expect_error "one live account per number" "users_phone_live_uq" "INSERT INTO users (phone_e164, phone_country, status) VALUES ('+971500000009','AE','ACTIVE')"


echo "changing the number (v0.41)"
expect_error "a number-change code belongs to an account" "otp_challenges_purpose_ck" "INSERT INTO otp_challenges (phone_e164, code_hash, purpose, expires_at) VALUES ('+971500000077', '$H', 'phone_change', now() + interval '3 minutes')"
expect_error "a sign-in code has no account" "otp_challenges_purpose_ck" "INSERT INTO otp_challenges (phone_e164, code_hash, purpose, user_id, expires_at) VALUES ('+971500000077', '$H', 'signin', '$U', now() + interval '3 minutes')"
expect_error "only the two purposes exist" "otp_challenges_purpose_ck" "INSERT INTO otp_challenges (phone_e164, code_hash, purpose, user_id, expires_at) VALUES ('+971500000077', '$H', 'reset', '$U', now() + interval '3 minutes')"
PC=$(q "INSERT INTO otp_challenges (phone_e164, code_hash, purpose, user_id, expires_at) VALUES ('+971500000077', '$H', 'phone_change', '$U', now() + interval '3 minutes') RETURNING id")
check "a number-change code is stored for its account" "$(q "SELECT purpose||':'||(user_id='$U') FROM otp_challenges WHERE id='$PC'")" "phone_change:true"
expect_error "its purpose cannot be switched to sign-in" "only move forward" "UPDATE otp_challenges SET purpose='signin', user_id=NULL WHERE id='$PC'"
expect_error "it cannot move to another account" "only move forward" "UPDATE otp_challenges SET user_id='00000000-0000-0000-0000-0000000000ff' WHERE id='$PC'"
check "older codes default to sign-in" "$(q "SELECT purpose FROM otp_challenges WHERE id='$C'")" "signin"

echo; echo "passed $pass · failed $fail"; [ "$fail" -eq 0 ]
