#!/usr/bin/env bash
# Subscription management guards + the concurrency lock used by purchase verification.
#   PGHOST=/tmp PGUSER=postgres bash test/db/subscription_management_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_sm_$$
PSQL="psql -v ON_ERROR_STOP=1 -qtA"
pass=0; fail=0
ok()  { echo "  ✓ $1"; pass=$((pass+1)); }
bad() { echo "  ✗ $1"; fail=$((fail+1)); }
check(){ if [ "$2" == "$3" ]; then ok "$1"; else bad "$1 (expected '$3', got '$2')"; fi; }
expect_error(){ out=$($PSQL -d "$DB" -c "\\set VERBOSITY verbose" -c "$3" 2>&1); if echo "$out" | grep -q "$2"; then ok "$1"; else bad "$1 (expected $2, got: ${out:0:160})"; fi; }
q(){ $PSQL -d "$DB" -c "$1" 2>&1; }
createdb "$DB" || exit 1
trap 'dropdb --if-exists "$DB" >/dev/null 2>&1' EXIT
for m in prisma/migrations/*/migration.sql; do $PSQL -d "$DB" -f "$m" >/dev/null || { echo "migration $m failed"; exit 1; }; done
$PSQL -d "$DB" -f prisma/seed.sql >/dev/null
plan(){ q "SELECT id FROM subscription_plans WHERE code='$1'"; }

echo "plans"
check "Premium, the only paid plan, is highlighted" "$(q "SELECT string_agg(code::text, ',' ORDER BY sort_order) FROM subscription_plans WHERE highlight")" "PREMIUM"
check "Premium for 1 month, 3 months and a year in both stores" "$(q "SELECT string_agg(provider||':'||duration_days, ',' ORDER BY provider, duration_days) FROM plan_products")" "APPLE:30,APPLE:90,APPLE:365,GOOGLE:30,GOOGLE:90,GOOGLE:365"
check "French names filled" "$(q "SELECT count(*) FROM subscription_plans WHERE name_fr IS NULL")" "0"
expect_error "the free plan can't be switched off" "subscription_plans_free_active_ck" "UPDATE subscription_plans SET is_active=false WHERE code='FREE'"
q "UPDATE subscription_plans SET is_active=false WHERE code='PREMIUM'" >/dev/null && ok "a paid plan can be switched off" || bad "switch off premium"
q "UPDATE subscription_plans SET is_active=true WHERE code='PREMIUM'" >/dev/null

echo "store products"
expect_error "no store product on the free plan" "P0078" "INSERT INTO plan_products (plan_id, provider, product_id, duration_days) VALUES ('$(plan FREE)','APPLE','olfa.free.x',30)"
expect_error "a product id never changes" "P0078" "UPDATE plan_products SET product_id='olfa.other' WHERE product_id='olfa.premium.quarterly'"
expect_error "a product never moves to another plan" "P0078" "UPDATE plan_products SET plan_id='$(plan FREE)' WHERE product_id='olfa.premium.quarterly'"
expect_error "durations are store periods" "plan_products_duration_ck" "UPDATE plan_products SET duration_days=31 WHERE product_id='olfa.premium.quarterly'"
expect_error "price and currency go together" "plan_products_price_pair_ck" "UPDATE plan_products SET reference_price_minor=3999, currency=NULL WHERE product_id='olfa.premium.quarterly'"
expect_error "currency is an ISO code" "plan_products_currency_check" "UPDATE plan_products SET reference_price_minor=3999, currency='aed' WHERE product_id='olfa.premium.quarterly'"
q "UPDATE plan_products SET reference_price_minor=3999, currency='AED', duration_days=365, is_active=false WHERE product_id='olfa.premium.quarterly'" >/dev/null && ok "reference price, duration and on/off are editable" || bad "edit product"
q "INSERT INTO plan_products (plan_id, provider, product_id, duration_days, reference_price_minor, currency) VALUES ('$(plan PREMIUM)','APPLE','olfa.premium.halfyear',180,29999,'AED')" >/dev/null && ok "another length can be added" || bad "add product"
expect_error "one store product, one plan" "plan_products_provider_product_id_key" "INSERT INTO plan_products (plan_id, provider, product_id, duration_days) VALUES ('$(plan PREMIUM)','APPLE','olfa.premium.halfyear',180)"

echo "purchase lock (idempotency)"
q "BEGIN; SELECT pg_advisory_xact_lock(hashtextextended('sub:APPLE:t1', 0)); COMMIT;" >/dev/null && ok "per-subscription lock takes and releases" || bad "lock"
# a second session can't take the same lock while the first holds it
( $PSQL -d "$DB" -c "BEGIN; SELECT pg_advisory_xact_lock(hashtextextended('sub:APPLE:t2', 0)); SELECT pg_sleep(1.5); COMMIT;" >/dev/null & )
sleep 0.4
check "a concurrent verify of the same subscription waits" "$(q "SELECT pg_try_advisory_xact_lock(hashtextextended('sub:APPLE:t2', 0))")" "f"
check "another subscription doesn't wait" "$(q "SELECT pg_try_advisory_xact_lock(hashtextextended('sub:APPLE:t3', 0))")" "t"
sleep 1.4

echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
