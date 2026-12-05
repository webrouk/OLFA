#!/usr/bin/env bash
# Admin roles and permissions: the separation of duties described in
# docs/ROLES.md, and that every permission a route requires exists.
#   PGHOST=/tmp PGUSER=postgres bash test/db/rbac_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_rbac_$$
PSQL="psql -v ON_ERROR_STOP=1 -qtA"
pass=0; fail=0
ok()  { echo "  ✓ $1"; pass=$((pass+1)); }
bad() { echo "  ✗ $1"; fail=$((fail+1)); }
check(){ if [ "$2" == "$3" ]; then ok "$1"; else bad "$1 (expected '$3', got '$2')"; fi; }
q(){ $PSQL -d "$DB" -c "$1" 2>&1; }
createdb "$DB" || exit 1
trap "dropdb --if-exists \"$DB\" >/dev/null 2>&1" EXIT
for m in prisma/migrations/*/migration.sql; do $PSQL -d "$DB" -f "$m" >/dev/null || { echo "migration $m failed"; exit 1; }; done
$PSQL -d "$DB" -f prisma/seed.sql >/dev/null
$PSQL -d "$DB" -f prisma/seed.sql >/dev/null # seed is re-runnable

has(){ q "SELECT count(*) FROM role_permissions rp JOIN roles r ON r.id=rp.role_id JOIN permissions p ON p.id=rp.permission_id WHERE r.key='$1' AND p.key='$2'"; }

echo "roles"
check "six roles" "$(q "SELECT string_agg(key, ',' ORDER BY id) FROM roles")" "super_admin,admin,moderator,support,finance,viewer"
check "super admin holds every permission" "$(q "SELECT count(*) FROM permissions") = $(q "SELECT count(*) FROM role_permissions rp JOIN roles r ON r.id=rp.role_id WHERE r.key='super_admin'")" "$(q "SELECT count(*) FROM permissions") = $(q "SELECT count(*) FROM permissions")"
check "only super admin manages the team" "$(q "SELECT string_agg(r.key, ',') FROM role_permissions rp JOIN roles r ON r.id=rp.role_id JOIN permissions p ON p.id=rp.permission_id WHERE p.key='admins.manage'")" "super_admin"

echo "separation of duties"
check "support reads disputes" "$(has support consultations.manage)" "1"
check "support cannot move money" "$(has support payments.refund)" "0"
check "support cannot pay counselors" "$(has support payouts.manage)" "0"
check "finance decides escrow (needs both)" "$(has finance consultations.manage)$(has finance payments.refund)" "11"
check "finance cannot ban or verify" "$(has finance integrity.manage)$(has finance verification.review)" "00"
check "moderator cannot touch money or plans" "$(has moderator payments.read)$(has moderator plans.manage)$(has moderator payouts.manage)" "000"
check "moderator cannot change settings" "$(has moderator settings.manage)" "0"
check "viewer only reads" "$(q "SELECT string_agg(p.key, ',' ORDER BY p.key) FROM role_permissions rp JOIN roles r ON r.id=rp.role_id JOIN permissions p ON p.id=rp.permission_id WHERE r.key='viewer'")" "audit.read,payments.read,users.read"

echo "routes ↔ permissions"
missing=""
for p in $(grep -rhoE "RequirePermissions\(([^)]*)\)" src | grep -oE "'[a-z_.]+'" | tr -d "'" | sort -u); do
  [ "$(q "SELECT count(*) FROM permissions WHERE key='$p'")" == "1" ] || missing="$missing $p"
done
check "every permission a route requires exists" "${missing:-none}" "none"
check "domain list matches the database" "$(grep -oE "^  '[a-z_.]+'," src/domain/rbac.ts | tr -d "', " | sort | paste -sd,)" "$(q "SELECT string_agg(key, ',' ORDER BY key) FROM permissions")"

echo "one-time passwords"
check "new column defaults to false" "$(q "INSERT INTO admin_users (email, name, password_hash) VALUES ('a@x.io','A','h') RETURNING password_change_required")" "f"

echo
echo "rbac: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
