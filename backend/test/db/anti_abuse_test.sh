#!/usr/bin/env bash
# Accounts per device, reports → hold, violations, sealed chat bodies (v0.37).
#   PGHOST=/tmp PGUSER=postgres bash test/db/anti_abuse_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_abuse_$$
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
h() { printf '%064d' "$1"; }
u() { q "INSERT INTO users (phone_e164, phone_country, status, created_at) VALUES ('+97150000$1','AE','ACTIVE', now() - interval '30 days') RETURNING id"; }

echo "accounts per device"
U1=$(u 1001); U2=$(u 1002); U3=$(u 1003)
q "INSERT INTO device_links (user_id, kind, value_hash, registered) VALUES ('$U1','HARDWARE','$(h 7)',true)" >/dev/null && ok "first account on a device" || bad "first"
q "INSERT INTO device_links (user_id, kind, value_hash, registered) VALUES ('$U2','HARDWARE','$(h 7)',true)" >/dev/null && ok "second account on the same device (limit 2)" || bad "second"
expect_error "a third account on that device is refused" "device account limit" "INSERT INTO device_links (user_id, kind, value_hash, registered) VALUES ('$U3','HARDWARE','$(h 7)',true)"
q "INSERT INTO device_links (user_id, kind, value_hash, registered) VALUES ('$U3','HARDWARE','$(h 7)',false)" >/dev/null && ok "signing in on that device is still fine" || bad "sign-in link"
expect_error "only hashes are stored" "device_links_value_hash_check" "INSERT INTO device_links (user_id, kind, value_hash) VALUES ('$U1','INSTALL','raw-android-id')"
q "UPDATE system_settings SET value='3' WHERE key='antiabuse.maxAccountsPerDevice'" >/dev/null
q "UPDATE device_links SET registered = true WHERE user_id='$U3'" >/dev/null && ok "the limit follows the dashboard setting" || bad "setting"

echo "reports put an account on hold for review"
T=$(u 2000); R1=$(u 2001); R2=$(u 2002); R3=$(u 2003); NEW=$(q "INSERT INTO users (phone_e164, phone_country, status) VALUES ('+971500003000','AE','ACTIVE') RETURNING id")
q "INSERT INTO reports (reporter_id, reported_user_id, reason) VALUES ('$R1','$T','HARASSMENT'), ('$R2','$T','HARASSMENT')" >/dev/null
q "INSERT INTO reports (reporter_id, reported_user_id, reason) VALUES ('$NEW','$T','HARASSMENT')" >/dev/null
check "two reports + one from a day-old account: no hold yet" "$(q "SELECT moderation_hold_at IS NULL FROM users WHERE id='$T'")" "t"
q "INSERT INTO reports (reporter_id, reported_user_id, reason) VALUES ('$R3','$T','FAKE_PROFILE')" >/dev/null
check "a third independent reporter: on hold" "$(q "SELECT moderation_hold_reason FROM users WHERE id='$T'")" "multiple_reports"
check "the hold is recorded as a violation" "$(q "SELECT kind || ':' || source FROM user_violations WHERE user_id='$T'")" "AUTO_HOLD:AUTO"
check "open reports about them jump the queue" "$(q "SELECT min(priority) FROM reports WHERE reported_user_id='$T'")" "90"
expect_error "a held account cannot like" "account under review" "INSERT INTO likes (from_user_id, to_user_id) VALUES ('$T','$R1')"
K=$(u 4000); V=$(u 4001)
q "INSERT INTO reports (reporter_id, reported_user_id, reason) VALUES ('$V','$K','UNDERAGE')" >/dev/null
check "one 'underage' report is enough" "$(q "SELECT moderation_hold_reason FROM users WHERE id='$K'")" "underage_report"

echo "sealed chat bodies"
check "the body column takes sealed text" "$(q "SELECT data_type FROM information_schema.columns WHERE table_name='messages' AND column_name='body'")" "text"
check "the plain-text search index is gone" "$(q "SELECT count(*) FROM pg_indexes WHERE indexname='messages_body_fold_trgm_idx'")" "0"

echo; echo "passed $pass · failed $fail"; [ "$fail" -eq 0 ]
