#!/usr/bin/env bash
# Search by country (several at once / language groups), height, weight,
# ethnicity, several religions; one religion per profile; occupations by sector;
# the indexes behind them (v0.30).
#   PGHOST=/tmp PGUSER=postgres bash test/db/country_search_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_country_$$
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
$PSQL -d "$DB" -f prisma/seed.sql >/dev/null

echo "occupations by sector"
check "517 occupations in 27 sectors" "$(q "SELECT count(DISTINCT category_key)||'/'||count(*) FROM occupations")" "27/517"
check "industry, sports, law & judiciary, government, education" "$(q "SELECT string_agg(category_key||':'||n, ' ' ORDER BY category_key) FROM (SELECT category_key, count(*) n FROM occupations WHERE category_key IN ('industry','sports','law','government','education') GROUP BY 1) x")" "education:38 government:25 industry:27 law:22 sports:26"
check "sector names in three languages" "$(q "SELECT name_ar||'/'||name_fr FROM occupation_categories WHERE key='law'")" "القانون والقضاء/Droit et justice"
check "existing occupations kept" "$(q "SELECT count(*) FROM occupations WHERE key IN ('doctor','teacher','judge','civil_servant','athlete')")" "5"

echo "one religion per profile"
check "religion is a single value (not a list)" "$(q "SELECT data_type FROM information_schema.columns WHERE table_name='user_profiles' AND column_name='religion'")" "character varying"
check "accepted religions in preferences are a list" "$(q "SELECT data_type FROM information_schema.columns WHERE table_name='user_preferences' AND column_name='religions'")" "ARRAY"

V=20000000-0000-0000-0000-000000000001
$PSQL -d "$DB" <<SQL >/dev/null
INSERT INTO users (id, phone_e164, phone_country, status, last_active_at) VALUES ('$V','+971500000009','AE','ACTIVE', now());
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio, latitude, longitude, location_country)
  VALUES ('$V','viewer','1994-05-01','MALE','AE','Dubai','NEVER_MARRIED','BACHELOR','software_engineer','WITHIN_1_YEAR','b',25.2,55.27,'AE');
-- 80 women in 8 countries (10 each): AE SA EG MA FR GB CA SN
INSERT INTO users (id, phone_e164, phone_country, status, last_active_at)
  SELECT md5('c'||g)::uuid, '+9717'||lpad(g::text,8,'0'), 'AE', 'ACTIVE', now() - g * interval '1 minute' FROM generate_series(1,80) g;
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio,
                           height_cm, weight_kg, ethnicity, ethnicity_consent_at, religion, religion_consent_at)
  SELECT md5('c'||g)::uuid, 'c'||g, '1997-01-01', 'FEMALE', (ARRAY['AE','SA','EG','MA','FR','GB','CA','SN'])[1 + (g-1) / 10], 'x', 'NEVER_MARRIED', 'BACHELOR',
         (ARRAY['math_teacher','football_coach','factory_worker','magistrate','ambassador'])[1 + g % 5], 'WITHIN_1_YEAR', 'b',
         150 + g % 30, CASE WHEN g % 10 = 0 THEN NULL ELSE 50 + g % 25 END,
         (ARRAY['arab','amazigh',NULL,'western_european'])[1 + g % 4], CASE WHEN g % 4 <> 2 THEN now() END,
         (ARRAY['islam','christianity','judaism','islam'])[1 + g % 4], now()
  FROM generate_series(1,80) g;
INSERT INTO user_preferences (user_id, age_min, age_max) SELECT user_id, 18, 60 FROM user_profiles;
INSERT INTO user_verifications (user_id, type) SELECT user_id, 'PROFILE_REVIEW' FROM user_profiles;
INSERT INTO user_photos (user_id, storage_key, position, rights_confirmed, status)
  SELECT user_id, user_id || '/' || k, k, true, 'APPROVED' FROM user_profiles, generate_series(0,1) k;
ANALYZE;
SQL

echo "search (candidates.sql)"
QUERY=$(cat src/modules/matching/sql/candidates.sql)
# $1 = countries (SQL array literal or NULL), $2 = filters JSON
pool(){ $PSQL -d "$DB" -c "PREPARE q AS $QUERY" -c "EXECUTE q('$V','FEMALE','1980-01-01','2004-01-01','1994-05-01',$1,2,24,400,25.2,55.27,'$2')" | grep -c .; }
AR="'{AE,BH,DJ,DZ,EG,IQ,JO,KM,KW,LB,LY,MA,MR,OM,PS,QA,SA,SD,SO,SY,TN,YE,TD}'"
check "any country: 80" "$(pool NULL '{}')" "80"
check "one country (Morocco): 10" "$(pool "'{MA}'" '{}')" "10"
check "several countries (France, Canada, Senegal): 30" "$(pool "'{FR,CA,SN}'" '{}')" "30"
check "Arabic-speaking group (AE SA EG MA): 40" "$(pool "$AR" '{}')" "40"
check "height 160–169 in Arabic-speaking countries" "$(pool "$AR" '{"heightMin":160,"heightMax":169}')" "$(q "SELECT count(*) FROM user_profiles WHERE gender='FEMALE' AND country_code IN ('AE','SA','EG','MA') AND height_cm BETWEEN 160 AND 169")"
check "weight range leaves out empty weights" "$(pool NULL '{"weightMin":35,"weightMax":250}')" "72"
check "ethnicity (Arab or Amazigh), shared only" "$(pool NULL '{"ethnicities":["arab","amazigh"]}')" "$(q "SELECT count(*) FROM user_profiles WHERE gender='FEMALE' AND ethnicity IN ('arab','amazigh')")"
check "several religions (Christianity or Judaism): 40" "$(pool NULL '{"religions":["christianity","judaism"]}')" "40"
check "judiciary sector (magistrate) in French-speaking countries" "$(pool "'{FR,CA,SN,MA}'" '{"occupationCategories":["law"]}')" "$(q "SELECT count(*) FROM user_profiles WHERE gender='FEMALE' AND country_code IN ('FR','CA','SN','MA') AND occupation='magistrate'")"
check "a country list is a bind parameter (no SQL from input)" "$(pool "'{\"X;DROP TABLE users;--\"}'" '{}')/$(q "SELECT count(*) FROM users")" "0/81"
check "indexes: country, height, weight" "$(q "SELECT count(*) FROM pg_indexes WHERE indexname IN ('user_profiles_discovery_idx','user_profiles_country_knn_idx','user_profiles_height_idx','user_profiles_weight_idx')")" "4"
echo; echo "country search: $pass passed, $fail failed"; [ $fail -eq 0 ]
