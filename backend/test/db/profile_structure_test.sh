#!/usr/bin/env bash
# Reference data, profile structure and new search filters (v0.28):
# regions of every country, spoken languages, occupations by category, all
# religions and sects; region/languages/religiosity on profiles; the search
# filters in candidates.sql; biometric credentials.
#   PGHOST=/tmp PGUSER=postgres bash test/db/profile_structure_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
DB=olfa_struct_$$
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

echo "reference data"
check "first-level regions of ~200 countries" "$(q "SELECT count(DISTINCT country_code) >= 190 AND count(*) > 3000 FROM regions")" "t"
check "the seven emirates, in Arabic" "$(q "SELECT string_agg(name_ar, '،' ORDER BY code) FROM regions WHERE country_code='AE'")" "عجمان،أبوظبي،دبي،الفجيرة،رأس الخيمة،الشارقة،أم القيوين"
check "Saudi regions (13) and Egyptian governorates (27)" "$(q "SELECT count(*) FILTER (WHERE country_code='SA')||'/'||count(*) FILTER (WHERE country_code='EG') FROM regions")" "13/27"
check "territories that are countries are not regions of another" "$(q "SELECT count(*) FROM regions WHERE code IN ('US-PR','FR-971','CN-HK')")" "0"
check "22 religions, 67 sects" "$(q "SELECT (SELECT count(*) FROM religions)||'/'||(SELECT count(*) FROM sects)")" "22/67"
check "every occupation has a category (27)" "$(q "SELECT count(DISTINCT category_key)||'/'||count(*) FROM occupations")" "27/517"
check "79 spoken languages" "$(q "SELECT count(*) FROM spoken_languages")" "79"

U=10000000-0000-0000-0000-000000000001
V=10000000-0000-0000-0000-000000000002
$PSQL -d "$DB" <<SQL >/dev/null
INSERT INTO users (id, phone_e164, phone_country, status, last_active_at) VALUES ('$U','+971500000001','AE','ACTIVE', now()), ('$V','+971500000002','AE','ACTIVE', now());
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio, latitude, longitude, location_country)
  VALUES ('$U','viewer','1994-05-01','MALE','AE','Dubai','NEVER_MARRIED','BACHELOR','software_engineer','WITHIN_1_YEAR','b',25.2,55.27,'AE');
INSERT INTO users (id, phone_e164, phone_country, status, last_active_at)
  SELECT md5('s'||g)::uuid, '+9716'||lpad(g::text,8,'0'), 'AE', 'ACTIVE', now() - g * interval '1 minute' FROM generate_series(1,60) g;
INSERT INTO user_profiles (user_id, display_name, birth_date, gender, country_code, city, marital_status, education, occupation, marriage_timeline, bio, latitude, longitude, location_country,
                           region_code, languages, religion, religion_consent_at, religiosity)
  SELECT md5('s'||g)::uuid, 's'||g, '1997-01-01', 'FEMALE', 'AE', 'x', 'NEVER_MARRIED', 'BACHELOR',
         (ARRAY['doctor','nurse','software_engineer','teacher','lawyer','pilot'])[1 + g % 6], 'WITHIN_1_YEAR', 'b',
         round(25.2 + (g % 10) * 0.01, 2), 55.27, 'AE',
         (ARRAY['AE-DU','AE-SH','AE-AZ',NULL])[1 + g % 4],
         CASE g % 4 WHEN 0 THEN '{ar}'::text[] WHEN 1 THEN '{ar,en}'::text[] WHEN 2 THEN '{en,fr}'::text[] ELSE '{}'::text[] END,
         'islam', now(), (ARRAY['practicing','moderate',NULL])[1 + g % 3]
  FROM generate_series(1,60) g;
INSERT INTO user_preferences (user_id, age_min, age_max) SELECT user_id, 18, 60 FROM user_profiles;
INSERT INTO user_verifications (user_id, type) SELECT user_id, 'PROFILE_REVIEW' FROM user_profiles;
INSERT INTO user_photos (user_id, storage_key, position, rights_confirmed, status)
  SELECT user_id, user_id || '/' || k, k, true, 'APPROVED' FROM user_profiles, generate_series(0,1) k;
ANALYZE;
SQL

echo "profile fields"
expect_error "a region must be in the country" "user_profiles_region_country" "UPDATE user_profiles SET region_code='SA-01' WHERE user_id='$U'"
expect_error "an unknown region is refused" "foreign key" "UPDATE user_profiles SET region_code='AE-XX' WHERE user_id='$U'"
q "UPDATE user_profiles SET region_code='AE-DU', languages='{ar,en}' WHERE user_id='$U'" >/dev/null && ok "Dubai, Arabic + English" || bad "set region/languages"
expect_error "an unknown language is refused" "unknown language" "UPDATE user_profiles SET languages='{ar,xx}' WHERE user_id='$U'"
expect_error "at most 8 languages" "user_profiles_languages_max" "UPDATE user_profiles SET languages='{ar,en,fr,ur,hi,fa,tr,ku,bn}' WHERE user_id='$U'"
expect_error "religious practice needs the religion consent" "religiosity needs religion consent" "UPDATE user_profiles SET religiosity='practicing' WHERE user_id='$U'"
q "UPDATE user_profiles SET religiosity='prefer_not' WHERE user_id='$U'" >/dev/null && ok "'prefer not to say' needs no consent" || bad "prefer_not"
expect_error "only the listed practice levels" "user_profiles_religiosity_chk" "UPDATE user_profiles SET religiosity='extreme' WHERE user_id=md5('s1')::uuid"

echo "search filters (candidates.sql)"
QUERY=$(cat src/modules/matching/sql/candidates.sql)
pool(){ $PSQL -d "$DB" -c "PREPARE q AS $QUERY" -c "EXECUTE q('$U','FEMALE','1980-01-01','2004-01-01','1994-05-01',NULL,2,24,400,25.2,55.27,'$1')" | grep -c .; }
check "no filter: all 60" "$(pool '{}')" "60"
check "region Dubai: 15" "$(pool '{"regions":["AE-DU"]}')" "15"
check "Dubai or Sharjah: 30" "$(pool '{"regions":["AE-DU","AE-SH"]}')" "30"
check "speaks French: 15" "$(pool '{"languages":["fr"]}')" "15"
check "speaks Arabic or French: 45" "$(pool '{"languages":["ar","fr"]}')" "45"
check "practicing: 20" "$(pool '{"religiosity":["practicing"]}')" "20"
check "health occupations (doctor, nurse): 20" "$(pool '{"occupationCategories":["health"]}')" "20"
check "aviation (pilot): 10" "$(pool '{"occupationCategories":["aviation"]}')" "10"
check "combined: Dubai + Arabic + health" "$(pool '{"regions":["AE-DU"],"languages":["ar"],"occupationCategories":["health"]}')" "$(q "SELECT count(*) FROM user_profiles p JOIN occupations o ON o.key=p.occupation WHERE p.region_code='AE-DU' AND p.languages && '{ar}' AND o.category_key='health' AND p.user_id<>'$U'")"
check "indexes for the new filters" "$(q "SELECT count(*) FROM pg_indexes WHERE indexname IN ('user_profiles_region_idx','user_profiles_languages_idx','user_profiles_religiosity_idx')")" "3"

echo "biometric credentials"
q "INSERT INTO user_sessions (user_id, family_id, refresh_token_hash, device_id, platform, expires_at) VALUES ('$U', gen_random_uuid(), repeat('a',64), 'dev-1', 'ios', now() + interval '30 days')" >/dev/null
q "INSERT INTO biometric_credentials (user_id, device_id, secret_hash) VALUES ('$U','dev-1', repeat('1',64))" >/dev/null && ok "one live credential per device" || bad "insert"
expect_error "a second live one on the same device is refused" "biometric_credentials_device_live" "INSERT INTO biometric_credentials (user_id, device_id, secret_hash) VALUES ('$U','dev-1', repeat('2',64))"
q "UPDATE biometric_credentials SET revoked_at = now() WHERE user_id='$U'; INSERT INTO biometric_credentials (user_id, device_id, secret_hash) VALUES ('$U','dev-1', repeat('3',64))" >/dev/null && ok "after turning it off it can be turned on again" || bad "re-enroll"
check "only hashes are stored" "$(q "SELECT bool_and(length(secret_hash)=64) FROM biometric_credentials")" "t"
check "deleting the account removes them" "$(q "DELETE FROM users WHERE id='$U'; SELECT count(*) FROM biometric_credentials")" "0"
check "setting: lapses after 90 idle days" "$(q "SELECT value::text FROM system_settings WHERE key='auth.biometricMaxIdleDays'")" "90"
echo; echo "profile structure: $pass passed, $fail failed"; [ $fail -eq 0 ]
