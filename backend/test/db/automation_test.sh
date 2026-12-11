#!/usr/bin/env bash
# Automation (v0.49): alert de-duplication, daily picks tables and schedule query,
# dormant members, account flags, chats opened on a mutual like.
#   PGHOST=/tmp PGUSER=postgres bash test/db/automation_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_auto_$$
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
u() { q "INSERT INTO users (phone_e164, phone_country, status, account_type, timezone, last_active_at, created_at) VALUES ('+97150000$1','AE','ACTIVE','MEMBER','${2:-Asia/Dubai}', now() - interval '${3:-1 hour}', now() - interval '200 days') RETURNING id"; }

# the exact statement NotificationsService.claim runs
claim(){ q "INSERT INTO notification_throttle (user_id, key, last_sent_at) VALUES ('$1', '$2', now())
  ON CONFLICT (user_id, key) DO UPDATE SET last_sent_at = now(), suppressed = 0
  WHERE notification_throttle.last_sent_at < now() - make_interval(secs => $3) RETURNING 1" | head -1; }

echo "alerts are not repeated inside their window"
A=$(u 1001); B=$(u 1002)
check "first alert of a kind goes out" "$(claim $A msg:c1 60)" "1"
check "a second one within 60 s is held back" "$(claim $A msg:c1 60)" ""
check "another chat is its own kind" "$(claim $A msg:c2 60)" "1"
check "another member is independent" "$(claim $B msg:c1 60)" "1"
q "UPDATE notification_throttle SET last_sent_at = now() - interval '2 minutes' WHERE user_id='$A' AND key='msg:c1'" >/dev/null
check "after the window it goes out again" "$(claim $A msg:c1 60)" "1"
check "new notification kinds exist" "$(q "SELECT count(*) FROM pg_enum e JOIN pg_type t ON t.oid=e.enumtypid WHERE t.typname='notification_type' AND e.enumlabel IN ('DAILY_PICKS','NEW_SUGGESTION')")" "2"
q "INSERT INTO notification_preferences (user_id, likes) VALUES ('$A', false)" >/dev/null && ok "push switches are stored per member" || bad "prefs"

echo "daily picks"
C=$(u 1003); D=$(u 1004)
q "INSERT INTO daily_picks (user_id, day_key, candidate_id, position, score) VALUES ('$A','2026-12-09','$C',0,82),('$A','2026-12-09','$D',1,77)" >/dev/null && ok "a day's picks are stored" || bad "insert picks"
expect_error "the same person twice on one day is refused" "daily_picks_pkey" "INSERT INTO daily_picks (user_id, day_key, candidate_id, position) VALUES ('$A','2026-12-09','$C',2)"
expect_error "nobody is their own pick" "daily_picks_check" "INSERT INTO daily_picks (user_id, day_key, candidate_id, position) VALUES ('$A','2026-12-10','$A',0)"
check "the rotation sees when someone was last picked" "$(q "SELECT max(day_key) FROM daily_picks WHERE user_id='$A' AND candidate_id='$C'")" "2026-12-09"
# the schedule query: members whose local hour is the picks hour (Dubai is UTC+4: 05:00 UTC = 09:00 local)
NY=$(u 1005 America/New_York); BAD=$(u 1006 'Not/AZone')
due(){ q "SELECT count(*) FROM users u JOIN pg_timezone_names z ON z.name = u.timezone
  WHERE u.account_type='MEMBER' AND u.status='ACTIVE' AND u.deleted_at IS NULL AND u.frozen_at IS NULL AND u.dormant_at IS NULL
    AND u.last_active_at > '$1'::timestamptz - interval '14 days'
    AND extract(hour FROM ('$1'::timestamptz AT TIME ZONE z.name)) = 9"; }
at(){ q "SELECT to_char((date_trunc('day', now() AT TIME ZONE '$1') + interval '9 hours 10 minutes') AT TIME ZONE '$1' AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"')"; }
check "09:10 in Dubai: the four Dubai members are due" "$(due "$(at Asia/Dubai)")" "4"
check "09:10 in New York: only the New York member" "$(due "$(at America/New_York)")" "1"
check "an unknown time zone never breaks the run" "$(q "SELECT count(*) FROM users u JOIN pg_timezone_names z ON z.name = u.timezone WHERE u.id='$BAD'")" "0"

echo "inactive members leave Discover until they come back"
OLD=$(u 1007 Asia/Dubai '90 days')
check "the dormant sweep picks the 90-day absence only" "$(q "UPDATE users SET dormant_at = now() WHERE account_type='MEMBER' AND status='ACTIVE' AND deleted_at IS NULL AND dormant_at IS NULL AND COALESCE(last_active_at, created_at) < now() - make_interval(days => 60) RETURNING id")" "$OLD"
src=$(grep -c "au.moderation_hold_at IS NULL AND au.dormant_at IS NULL" prisma/migrations/20261209100000_automation/migration.sql)
check "Discover's candidate check excludes held and dormant members" "$src" "1"
check "…and is the function in the database" "$(q "SELECT prosrc LIKE '%dormant_at IS NULL%' AND prosrc LIKE '%moderation_hold_at IS NULL%' FROM pg_proc WHERE proname='olfa_candidate_ok'")" "t"

echo "account flags"
q "INSERT INTO account_flags (user_id, kind) VALUES ('$C','DUPLICATE_PHOTO')" >/dev/null && ok "a flag opens" || bad "flag"
check "a second open flag of the same kind is ignored" "$(q "INSERT INTO account_flags (user_id, kind) VALUES ('$C','DUPLICATE_PHOTO') ON CONFLICT (user_id, kind) WHERE status = 'OPEN' DO NOTHING RETURNING 1")" ""
expect_error "only known kinds" "account_flags_kind_check" "INSERT INTO account_flags (user_id, kind) VALUES ('$C','WHATEVER')"
expect_error "a resolved flag needs its date" "account_flags_check" "UPDATE account_flags SET status='DISMISSED' WHERE user_id='$C'"
q "UPDATE account_flags SET status='DISMISSED', resolved_at=now() WHERE user_id='$C'" >/dev/null
check "dismissed recently: the same signal does not reopen it" "$(q "INSERT INTO account_flags (user_id, kind) SELECT '$C','DUPLICATE_PHOTO' WHERE NOT EXISTS (SELECT 1 FROM account_flags x WHERE x.user_id='$C' AND x.kind='DUPLICATE_PHOTO' AND x.status <> 'OPEN' AND x.resolved_at > now() - interval '30 days') ON CONFLICT (user_id, kind) WHERE status = 'OPEN' DO NOTHING RETURNING 1")" ""

echo "shared devices (the facts query)"
h() { printf '%064d' "$1"; }
q "UPDATE system_settings SET value='5' WHERE key='antiabuse.maxAccountsPerDevice'" >/dev/null
q "INSERT INTO device_links (user_id, kind, value_hash, registered) VALUES ('$A','HARDWARE','$(h 9)',true),('$B','HARDWARE','$(h 9)',false)" >/dev/null
q "UPDATE users SET status='BANNED' WHERE id='$B'" >/dev/null
check "an account on a banned account's device is detected" "$(q "SELECT bool_or(u2.status = 'BANNED') FROM device_links d JOIN device_links d2 ON d2.kind=d.kind AND d2.value_hash=d.value_hash AND d2.user_id<>d.user_id JOIN users u2 ON u2.id=d2.user_id AND u2.account_type='MEMBER' WHERE d.kind='HARDWARE' AND d.user_id='$A'")" "t"

echo "a mutual like opens the chat"
M=$(q "INSERT INTO matches (user_a_id, user_b_id) VALUES (LEAST('$C'::uuid,'$D'::uuid), GREATEST('$C'::uuid,'$D'::uuid)) RETURNING id")
CV=$(q "INSERT INTO conversations (match_id, started_by, auto_opened) VALUES ('$M','$C',true) RETURNING id")
q "INSERT INTO conversation_members (conversation_id, user_id) VALUES ('$CV','$C'),('$CV','$D')" >/dev/null && ok "conversation opened for both, marked auto-opened" || bad "auto chat"
check "no message yet (the first one spends the start credit)" "$(q "SELECT auto_opened AND last_seq = 0 FROM conversations WHERE id='$CV'")" "t"
expect_error "still one conversation per match" "conversations_match_id_key" "INSERT INTO conversations (match_id, started_by) VALUES ('$M','$D')"

echo; echo "automation: $pass passed, $fail failed"; [ $fail -eq 0 ]
