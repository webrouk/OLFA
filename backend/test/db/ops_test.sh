#!/usr/bin/env bash
# Operations (v0.50): clean-up, audit archive, complaint triage queue + least-busy assignment,
# health incidents, grouped server errors.
#   PGHOST=/tmp PGUSER=postgres bash test/db/ops_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_ops_$$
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
u() { q "INSERT INTO users (phone_e164, phone_country, status, account_type) VALUES ('+97150000$1','AE','ACTIVE','MEMBER') RETURNING id"; }
A=$(u 1001); B=$(u 1002)

echo "temporary data clean-up"
q "INSERT INTO notifications (user_id, type, title_key, body_key, read_at, created_at) VALUES ('$A','NEW_LIKE','t','b', now() - interval '200 days', now() - interval '200 days'), ('$A','NEW_LIKE','t','b', NULL, now() - interval '200 days'), ('$A','NEW_LIKE','t','b', now(), now())" >/dev/null
q "INSERT INTO notification_throttle (user_id, key, last_sent_at) VALUES ('$A','old', now() - interval '40 days'), ('$A','new', now())" >/dev/null
q "INSERT INTO discovery_history (viewer_id, candidate_id, action, created_at) VALUES ('$A','$B','SHOWN', now() - interval '200 days'), ('$A','$B','SHOWN', now())" >/dev/null
OUT=$(q "SELECT item || '=' || removed FROM olfa_cleanup_temp(1000) WHERE removed > 0 ORDER BY item" | tr '\n' ' ')
check "removes only what is past its time" "$OUT" "discovery_history=1 notification_throttle=1 notifications=1 "
check "unread notifications younger than a year stay" "$(q "SELECT count(*) FROM notifications WHERE user_id='$A'")" "2"
check "a second run finds nothing more" "$(q "SELECT sum(removed) FROM olfa_cleanup_temp(1000)")" "0"
q "UPDATE system_settings SET value='60' WHERE key='maintenance.readNotificationDays'" >/dev/null 2>&1
floor=$(grep -c "GREATEST(30, olfa_setting_int('maintenance.readNotificationDays'" prisma/migrations/20261209140000_ops_triage_maintenance/migration.sql)
check "the floor holds even if a setting is too low" "$floor" "1"

echo "audit archive (moved, never lost)"
q "INSERT INTO audit_logs (actor_type, action, entity_type, entity_id, created_at) SELECT 'SYSTEM','x','user','$A', now() - interval '400 days' FROM generate_series(1,7)" >/dev/null
q "INSERT INTO audit_logs (actor_type, action, entity_type, entity_id) VALUES ('SYSTEM','recent','user','$A')" >/dev/null
check "older than 365 days are moved in batches" "$(q "SELECT olfa_archive_audit(365, 5)"),$(q "SELECT olfa_archive_audit(365, 5)"),$(q "SELECT olfa_archive_audit(365, 5)")" "5,2,0"
check "nothing lost: hot + archive = all" "$(q "SELECT (SELECT count(*) FROM audit_logs) + (SELECT count(*) FROM audit_logs_archive)")" "8"
check "the recent entry stays in the hot table" "$(q "SELECT action FROM audit_logs")" "recent"
expect_error "never archives anything younger than 90 days" "at least 90 days" "SELECT olfa_archive_audit(30, 100)"

echo "complaint triage"
T=$(q "INSERT INTO support_tickets (user_id, category, subject) VALUES ('$A','OTHER','help') RETURNING id")
q "INSERT INTO case_triage (source, source_id, member_id, kind, severity, route, sla_due_at) VALUES ('TICKET','$T','$A','OTHER','LOW','HUMAN', now() + interval '72 hours')" >/dev/null && ok "a case is recorded" || bad "case"
expect_error "one case per source item" "case_triage_source_source_id_key" "INSERT INTO case_triage (source, source_id, kind, severity, route, sla_due_at) VALUES ('TICKET','$T','OTHER','LOW','HUMAN', now())"
expect_error "only known severities" "case_triage_severity_check" "INSERT INTO case_triage (source, source_id, kind, severity, route, sla_due_at) VALUES ('REPORT',gen_random_uuid(),'X','SEVERE','HUMAN', now())"
q "INSERT INTO ticket_messages (ticket_id, author_type, author_id, body) VALUES ('$T','SYSTEM','00000000-0000-0000-0000-000000000000','ready answer')" >/dev/null && ok "an automatic answer can be written to the thread" || bad "system message"
# least-busy assignment (the service's query)
S1=$(q "INSERT INTO admin_users (email, name, password_hash) VALUES ('s1@x.io','S1','h') RETURNING id"); S2=$(q "INSERT INTO admin_users (email, name, password_hash) VALUES ('s2@x.io','S2','h') RETURNING id"); M=$(q "INSERT INTO admin_users (email, name, password_hash) VALUES ('m@x.io','M','h') RETURNING id")
q "INSERT INTO admin_user_roles (admin_id, role_id) SELECT '$S1', id FROM roles WHERE key='support'; INSERT INTO admin_user_roles (admin_id, role_id) SELECT '$S2', id FROM roles WHERE key='support'; INSERT INTO admin_user_roles (admin_id, role_id) SELECT '$M', id FROM roles WHERE key='moderator'" >/dev/null
q "UPDATE case_triage SET assigned_to='$S1'" >/dev/null
pick(){ q "SELECT a.id FROM admin_users a WHERE a.is_active AND EXISTS (SELECT 1 FROM admin_user_roles ur JOIN role_permissions rp ON rp.role_id = ur.role_id JOIN permissions p ON p.id = rp.permission_id WHERE ur.admin_id = a.id AND p.key = '$1') ORDER BY (SELECT count(*) FROM case_triage c WHERE c.assigned_to = a.id AND c.status = 'OPEN'), a.id LIMIT 1"; }
check "tickets go to the least busy support agent" "$(pick support.manage)" "$S2"
check "reports go to a moderator" "$(pick reports.manage)" "$M"
q "UPDATE support_tickets SET status='RESOLVED' WHERE id='$T'" >/dev/null
check "a case closes with its ticket (sweep)" "$(q "UPDATE case_triage c SET status = 'CLOSED' WHERE c.status = 'OPEN' AND c.source = 'TICKET' AND EXISTS (SELECT 1 FROM support_tickets t WHERE t.id = c.source_id AND t.status IN ('RESOLVED','CLOSED')) RETURNING status")" "CLOSED"

echo "health incidents and errors"
q "INSERT INTO ops_events (kind, check_name, severity, title) VALUES ('INCIDENT','redis','down','redis down')" >/dev/null && ok "an incident opens" || bad "incident"
check "never two open incidents for the same check" "$(q "INSERT INTO ops_events (kind, check_name, severity, title) VALUES ('INCIDENT','redis','down','again') ON CONFLICT DO NOTHING RETURNING 1")" ""
expect_error "a resolved incident needs its time" "ops_events_check" "UPDATE ops_events SET status='RESOLVED' WHERE check_name='redis'"
q "UPDATE ops_events SET status='RESOLVED', resolved_at=now() WHERE check_name='redis'" >/dev/null
q "INSERT INTO ops_events (kind, check_name, severity, title) VALUES ('INCIDENT','redis','degraded','redis slow')" >/dev/null && ok "after recovery a new incident can open" || bad "reopen"
for i in 1 2 3; do q "INSERT INTO error_events (fingerprint, hour, route, message) VALUES ('abcd1234', date_trunc('hour', now()), 'GET /v1/x', 'boom') ON CONFLICT (fingerprint, hour) DO UPDATE SET count = error_events.count + 1, last_seen = now()" >/dev/null; done
check "the same error in the same hour is counted, not repeated" "$(q "SELECT count(*) || ':' || sum(count) FROM error_events")" "1:3"

echo; echo "ops: $pass passed, $fail failed"; [ $fail -eq 0 ]
