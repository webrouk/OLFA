#!/usr/bin/env bash
# Stories (v0.68): kinds, statuses, the 24-hour window, 15-second videos, one view per person.
#   PGHOST=/tmp PGUSER=postgres bash test/db/stories_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_story_$$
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

A=10000000-0000-0000-0000-000000000000
B=20000000-0000-0000-0000-000000000000
q "INSERT INTO users (id, phone_e164, phone_country, status) VALUES ('$A','+971500000000','AE','ACTIVE'), ('$B','+971500000001','AE','ACTIVE')" >/dev/null
check "settings: 10 live, 24 hours" "$(q "SELECT string_agg(key||'='||value::text, ',' ORDER BY key) FROM system_settings WHERE key LIKE 'stories.%'")" "stories.hours=24,stories.maxLive=10"
S1=$(q "INSERT INTO stories (user_id, kind, storage_key) VALUES ('$A','image','stories/a/1') RETURNING id")
check "a new story waits for its upload" "$(q "SELECT status FROM stories WHERE id='$S1'")" "UPLOADING"
expect_error "only photos and videos" "stories_kind_check" "INSERT INTO stories (user_id, kind, storage_key) VALUES ('$A','audio','stories/a/2')"
expect_error "an unknown status is refused" "stories_status_check" "UPDATE stories SET status='PUBLIC' WHERE id='$S1'"
expect_error "live needs its window" "stories_check" "UPDATE stories SET status='LIVE' WHERE id='$S1'"
q "UPDATE stories SET status='LIVE', live_at=now(), expires_at=now() + interval '24 hours' WHERE id='$S1'" >/dev/null && ok "live with a 24-hour window" || bad "go live"
expect_error "videos stop at 15 s" "stories_duration_ms_check" "INSERT INTO stories (user_id, kind, storage_key, duration_ms) VALUES ('$A','video','stories/a/3', 20000)"
q "INSERT INTO story_views (story_id, viewer_id) VALUES ('$S1','$B')" >/dev/null && ok "a view is recorded"
expect_error "one view per person" "story_views_pkey" "INSERT INTO story_views (story_id, viewer_id) VALUES ('$S1','$B')"
q "DELETE FROM users WHERE id='$A'" >/dev/null
check "a deleted account takes its stories and their views" "$(q "SELECT (SELECT count(*) FROM stories) + (SELECT count(*) FROM story_views)")" "0"
echo "stories: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
