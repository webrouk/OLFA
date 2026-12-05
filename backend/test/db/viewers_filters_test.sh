#!/usr/bin/env bash
# Who viewed my profile (last 30), ethnicity consent, the full religion list,
# store prices, and search filters applied inside the candidate SQL (a narrow
# filter must find every match even when the nearest pool is full of others).
#   PGHOST=/tmp PGUSER=postgres bash test/db/viewers_filters_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_vf_$$
PSQL="psql -v ON_ERROR_STOP=1 -qtA"
pass=0; fail=0
ok()  { echo "  ✓ $1"; pass=$((pass+1)); }
bad() { echo "  ✗ $1"; fail=$((fail+1)); }
check(){ if [ "$2" == "$3" ]; then ok "$1"; else bad "$1 (expected '$3', got '$2')"; fi; }
expect_error(){ out=$($PSQL -d "$DB" -c "\\set VERBOSITY verbose" -c "$3" 2>&1); if echo "$out" | grep -q "$2"; then ok "$1"; else bad "$1 (expected $2, got: ${out:0:160})"; fi; }
q(){ $PSQL -d "$DB" -c "$1" 2>&1; }
createdb "$DB" || exit 1
trap "dropdb --if-exists \"$DB\" >/dev/null 2>&1" EXIT
for m in prisma/migrations/*/migration.sql; do $PSQL -d "$DB" -f "$m" >/dev/null || { echo "migration $m failed"; exit 1; }; done
$PSQL -d "$DB" -f prisma/seed.sql >/dev/null

V=10000000-0000-0000-0000-000000000000
# Viewer (man, AE) + 600 women: 590 near him (Arab, Muslim/Sunni, Emirati) and
# 10 far away (Kurdish, Christian/Chaldean, Iraqi) — the old 400-row pool
# never reached the far ones.
$PSQL -d "$DB" <<SQL >/dev/null
INSERT INTO users (id, phone_e164, phone_country, status, last_active_at) VALUES ('$V','+971500000000','AE','ACTIVE', now());
INSERT INTO users (id, phone_e164, phone_country, status, last_active_at)
  SELECT md5('w'||g)::uuid, '+9716'||lpad(g::text,8,'0'), 'AE', 'ACTIVE', now() - g * interval '1 minute' FROM generate_series(1,600) g;
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio, latitude, longitude, location_country)
  VALUES ('$V','viewer','1994-05-01','MALE','AE','Dubai','NEVER_MARRIED','BACHELOR','x','WITHIN_1_YEAR','b',25.2,55.27,'AE');
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio, latitude, longitude, location_country,
                           nationality, religion, sect, religion_consent_at, ethnicity, ethnicity_consent_at, height_cm)
  SELECT md5('w'||g)::uuid, 'w'||g, '1997-01-01', 'FEMALE', 'AE', 'Dubai',
         CASE WHEN g % 5 = 0 THEN 'DIVORCED' ELSE 'NEVER_MARRIED' END::marital_status, 'BACHELOR', 'x', 'WITHIN_1_YEAR', 'b',
         CASE WHEN g <= 590 THEN round(25.2 + (g % 50) * 0.01, 2) ELSE 26.0 END, CASE WHEN g <= 590 THEN round(55.27 + (g / 50) * 0.01, 2) ELSE 56.3 END, 'AE',
         CASE WHEN g <= 590 THEN 'AE' ELSE 'IQ' END,
         CASE WHEN g <= 590 THEN 'islam' ELSE 'christianity' END, CASE WHEN g <= 590 THEN 'sunni' ELSE 'chaldean' END, now(),
         CASE WHEN g <= 590 THEN 'arab' ELSE 'kurdish' END, now(), 150 + g % 30
  FROM generate_series(1,600) g;
INSERT INTO user_preferences (user_id, age_min, age_max) SELECT user_id, 18, 60 FROM user_profiles;
INSERT INTO user_verifications (user_id, type) SELECT user_id, 'PROFILE_REVIEW' FROM user_profiles;
INSERT INTO user_photos (user_id, storage_key, position, rights_confirmed, status)
  SELECT user_id, user_id || '/' || k, k, true, 'APPROVED' FROM user_profiles, generate_series(0,1) k;
ANALYZE;
SQL
QUERY=$(cat src/modules/matching/sql/candidates.sql)
[ -n "${DEBUG:-}" ] && $PSQL -d "$DB" -c "PREPARE q AS $QUERY" -c "EXECUTE q('$V','MALE','1980-01-01','2004-01-01','1994-05-01',NULL,2,24,400,25.2,55.27,'{}')" 2>&1 | head -3
run(){ $PSQL -d "$DB" -c "PREPARE q AS $QUERY" -c "EXECUTE q('$V','MALE','1980-01-01','2004-01-01','1994-05-01',NULL,2,24,${2:-400},25.2,55.27,'$1')" | grep -c . ; }

echo "filters inside the candidate SQL"
check "no filter: the pool stops at its size" "$(run '{}')" "400"
check "nationality IQ finds all 10 far-away matches" "$(run '{"nationality":"IQ"}')" "10"
check "ethnicity kurdish finds all 10" "$(run '{"ethnicities":["kurdish"]}')" "10"
check "religion christianity / sect chaldean finds all 10" "$(run '{"religions":["christianity"],"sects":["christianity.chaldean"]}')" "10"
check "a sect narrows only its own religion (sunni + any christian)" "$(run '{"religions":["islam","christianity"],"sects":["islam.sunni"]}' 1000)" "600"
check "sect of another religion than chosen excludes" "$(run '{"religions":["christianity"],"sects":["christianity.maronite"]}')" "0"
check "marital status DIVORCED (120 of 600)" "$(run '{"maritalStatuses":["DIVORCED"]}' 1000)" "120"
check "height range 175–179 (100 of 600)" "$(run '{"heightMin":175,"heightMax":179}' 1000)" "100"
check "combined: Kurdish + divorced" "$(run '{"ethnicities":["kurdish"],"maritalStatuses":["DIVORCED"]}')" "2"
q "UPDATE user_profiles SET religion='undisclosed', sect=NULL, religion_consent_at=NULL WHERE user_id=md5('w600')::uuid" >/dev/null
check "undisclosed religion is excluded when filtering by religion" "$(run '{"religions":["christianity"]}')" "9"

echo "religion rule in SQL = domain/matching.ts religionAccepted()"
r(){ q "SELECT olfa_religion_accepted($1, $2, $3, $4)"; }
check "no filter accepts anyone" "$(r "'{}'" "'{}'" "NULL" "NULL")" "t"
check "religion filter rejects undisclosed" "$(r "'{islam}'" "'{}'" "'undisclosed'" "NULL")" "f"
check "sects only (no religions) imply their religion" "$(r "'{}'" "'{islam.shia}'" "'islam'" "'shia'")" "t"
check "sects only: other sect rejected" "$(r "'{}'" "'{islam.shia}'" "'islam'" "'sunni'")" "f"
check "religion without sect when sects narrow it is rejected" "$(r "'{islam}'" "'{islam.sunni}'" "'islam'" "NULL")" "f"

echo "indexes"
for i in user_profiles_nationality_idx user_profiles_religion_idx user_profiles_ethnicity_idx user_profiles_marital_idx user_profiles_occupation_idx; do
  check "index $i exists" "$(q "SELECT count(*) FROM pg_indexes WHERE indexname='$i'")" "1"; done

echo "ethnicity & religion reference"
check "70 ethnicities seeded" "$(q "SELECT count(*) FROM ethnicities")" "70"
check "22 religions, 67 sects" "$(q "SELECT (SELECT count(*) FROM religions)||','||(SELECT count(*) FROM sects)")" "22,67"
expect_error "ethnicity needs consent" "user_profiles_ethnicity_consent" "UPDATE user_profiles SET ethnicity='arab', ethnicity_consent_at=NULL WHERE user_id='$V'"
q "UPDATE user_profiles SET ethnicity='undisclosed', ethnicity_consent_at=NULL WHERE user_id='$V'" >/dev/null && ok "undisclosed needs no consent" || bad "undisclosed"
expect_error "unknown ethnicity refused" "foreign key" "UPDATE user_profiles SET ethnicity='martian', ethnicity_consent_at=now() WHERE user_id='$V'"
q "UPDATE user_profiles SET religion='christianity', sect='chaldean', religion_consent_at=now() WHERE user_id='$V'" >/dev/null && ok "new sect (chaldean) is accepted" || bad "chaldean"
expect_error "a sect from another religion is refused" "user_profiles_sect_fk" "UPDATE user_profiles SET religion='islam', sect='chaldean' WHERE user_id='$V'"

echo "who viewed my profile"
$PSQL -d "$DB" -c "INSERT INTO profile_views (viewed_id, viewer_id, viewed_at) SELECT '$V', md5('w'||g)::uuid, now() - (40 - g) * interval '1 minute' FROM generate_series(1,40) g" >/dev/null
check "only the 30 most recent viewers are kept" "$(q "SELECT count(*) FROM profile_views WHERE viewed_id='$V'")" "30"
check "the oldest ones were dropped" "$(q "SELECT count(*) FROM profile_views WHERE viewed_id='$V' AND viewer_id=md5('w1')::uuid")" "0"
q "INSERT INTO profile_views (viewed_id, viewer_id) VALUES ('$V', md5('w11')::uuid) ON CONFLICT (viewed_id, viewer_id) DO UPDATE SET viewed_at = now()" >/dev/null
check "a repeat visit moves the viewer to the top, still 30" "$(q "SELECT count(*)||':'||(SELECT viewer_id=md5('w11')::uuid FROM profile_views WHERE viewed_id='$V' ORDER BY viewed_at DESC LIMIT 1) FROM profile_views WHERE viewed_id='$V'")" "30:true"
expect_error "no self views" "profile_views_not_self" "INSERT INTO profile_views (viewed_id, viewer_id) VALUES ('$V','$V')"
check "Premium only (dashboard-editable)" "$(q "SELECT string_agg(p.code||'='||e.value::text, ',' ORDER BY p.sort_order) FROM feature_entitlements e JOIN subscription_plans p ON p.id=e.plan_id WHERE e.feature_key='see_profile_viewers'")" "FREE=false,PLUS=false,PREMIUM=true"

echo "store prices per storefront"
PP=$(q "INSERT INTO plan_products (plan_id, provider, product_id, duration_days) SELECT id, 'APPLE', 'olfa.test.premium.monthly', 30 FROM subscription_plans WHERE code='PREMIUM' RETURNING id" | head -1)
q "INSERT INTO store_product_prices (plan_product_id, country, currency, amount_minor) VALUES ('$PP','AE','AED',7999),('$PP','SA','SAR',7999),('$PP','EG','EGP',99999)" >/dev/null && ok "one price per storefront, in its currency" || bad "insert prices"
expect_error "one row per storefront" "duplicate key" "INSERT INTO store_product_prices (plan_product_id, country, currency, amount_minor) VALUES ('$PP','AE','AED',1)"
expect_error "a price is positive" "check constraint" "INSERT INTO store_product_prices (plan_product_id, country, currency, amount_minor) VALUES ('$PP','KW','KWD',0)"
echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
