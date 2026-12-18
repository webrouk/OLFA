#!/usr/bin/env bash
# Chats v0.60: documents, up to 4 photos (never mixed), disappearing messages,
# push previews off by default.
#   PGHOST=/tmp PGUSER=postgres bash test/db/chat_files_disappearing_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_chat60_$$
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

A=00000000-0000-0000-0000-0000000000a1; B=00000000-0000-0000-0000-0000000000b1
M=00000000-0000-0000-0000-0000000000c1; C=00000000-0000-0000-0000-0000000000d1
$PSQL -d "$DB" <<SQL >/dev/null
INSERT INTO users (id, phone_e164, phone_country, status) VALUES ('$A','+971500006001','AE','ACTIVE'), ('$B','+971500006002','AE','ACTIVE');
INSERT INTO matches (id, user_a_id, user_b_id) VALUES ('$M','$A','$B');
INSERT INTO conversations (id, match_id, started_by) VALUES ('$C','$M','$A');
INSERT INTO conversation_members (conversation_id, user_id) VALUES ('$C','$A'), ('$C','$B');
SQL
msg(){ q "INSERT INTO messages (conversation_id, sender_id, client_message_id, body, type) VALUES ('$C','$A',gen_random_uuid(),'x','${1:-TEXT}') RETURNING id"; }
att(){ q "INSERT INTO message_attachments (uploader_id, conversation_id, kind, storage_key, mime, bytes, file_name, duration_ms) VALUES ('$A','$C','$1','chat/$C/'||gen_random_uuid(),'$2',$3,$4,$5) RETURNING id"; }

echo "attachments"
IM=$(msg IMAGE)
for i in 0 1 2 3; do id=$(att IMAGE image/jpeg 9000000 NULL NULL); q "UPDATE message_attachments SET message_id = '$IM', position = $i WHERE id = '$id'" >/dev/null; done
check "four photos in one message, at their original size (9 MB each)" "$(q "SELECT count(*) FROM message_attachments WHERE message_id = '$IM'")" "4"
X=$(att IMAGE image/jpeg 1000 NULL NULL)
expect_error "a fifth photo is refused" P0020 "UPDATE message_attachments SET message_id = '$IM', position = 3 WHERE id = '$X'"
expect_error "no position beyond the fourth" 23514 "UPDATE message_attachments SET position = 4 WHERE id = '$X'"
expect_error "nothing above 25 MB" 23514 "INSERT INTO message_attachments (uploader_id, conversation_id, kind, storage_key, mime, bytes) VALUES ('$A','$C','IMAGE','chat/big','image/jpeg',26214401)"
FM=$(msg FILE)
F1=$(att FILE application/pdf 2000000 "'عقد.pdf'" NULL)
check "a document keeps its name" "$(q "UPDATE message_attachments SET message_id = '$FM' WHERE id = '$F1' RETURNING file_name")" "عقد.pdf"
P1=$(att IMAGE image/jpeg 1000 NULL NULL)
expect_error "photos and documents are never mixed" P0020 "UPDATE message_attachments SET message_id = '$FM', position = 1 WHERE id = '$P1'"
check "a long Office type fits" "$(q "UPDATE message_attachments SET mime = 'application/vnd.openxmlformats-officedocument.presentationml.presentation' WHERE id = '$F1' RETURNING length(mime)")" "73"
check "a 48 MP photo's size fits" "$(q "UPDATE message_attachments SET width = 8000, height = 6000 WHERE id = '$P1' RETURNING width*height")" "48000000"

echo "disappearing messages"
check "off by default" "$(q "SELECT coalesce(disappear_seconds::text,'off') FROM conversations WHERE id = '$C'")" "off"
check "a message without a timer never expires" "$(q "SELECT expires_at IS NULL FROM messages WHERE id = '$(msg)'")" "t"
expect_error "only the offered timers" 23514 "UPDATE conversations SET disappear_seconds = 30 WHERE id = '$C'"
q "UPDATE conversations SET disappear_seconds = 60 WHERE id = '$C'" >/dev/null
T1=$(msg)
check "a new message gets its deadline from the database clock (1 min)" "$(q "SELECT round(extract(epoch FROM expires_at - created_at)) FROM messages WHERE id = '$T1'")" "60"
S1=$(msg SYSTEM)
check "the notice about the timer itself never disappears" "$(q "SELECT expires_at IS NULL FROM messages WHERE id = '$S1'")" "t"
for s in 120 300 3600 86400 604800; do q "UPDATE conversations SET disappear_seconds = $s WHERE id = '$C'" >/dev/null; done
check "all six timers are accepted (last: one week)" "$(q "SELECT round(extract(epoch FROM expires_at - created_at)) FROM messages WHERE id = '$(msg)'")" "604800"
# a photo message that expired: message + photos go, their objects go to storage clean-up
q "UPDATE message_attachments SET preview_key = storage_key || '.preview' WHERE message_id = '$IM'" >/dev/null
q "UPDATE messages SET expires_at = now() - interval '1 second' WHERE id IN ('$T1','$IM')" >/dev/null
check "the minute sweep removes what expired (2 messages, 1 chat)" "$(q "SELECT conversation_id = '$C' AND n = 2 FROM olfa_purge_expired_messages()")" "t"
check "…their photos and previews are queued for deletion from storage" "$(q "SELECT count(*) FROM storage_garbage WHERE storage_key LIKE 'chat/$C/%'")" "8"
check "…and nothing else was removed" "$(q "SELECT count(*) FROM messages WHERE conversation_id = '$C' AND (expires_at IS NULL OR expires_at > now())")" "4"
check "nothing left to sweep" "$(q "SELECT count(*) FROM olfa_purge_expired_messages()")" "0"

echo "notifications"
check "push previews are off until the member turns them on" "$(q "INSERT INTO notification_preferences (user_id) VALUES ('$A') RETURNING previews")" "f"
check "chat settings" "$(q "SELECT string_agg(key || '=' || value, ',' ORDER BY key) FROM system_settings WHERE key IN ('chat.maxMessageChars','chat.maxAttachmentMb')")" "chat.maxAttachmentMb=25,chat.maxMessageChars=1500"

echo
echo "chat v0.60: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
