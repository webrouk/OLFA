-- Discovery candidate pool (coarse, index-friendly filters). The matching
-- engine then applies the full MUTUAL hard filters, scores and ranks.
-- $1 viewer id · $2 the gender this pool reads (NULL = any; v0.61 "interested in") · $3 min birth date · $4 max birth date
-- $5 viewer birth date · $6 allowed countries (NULL = any) · $7 min approved photos
-- $8 shown-cooldown hours · $9 pool size · $10/$11 viewer latitude/longitude (NULL = unknown)
-- $12 the searcher's own filters as JSON ('{}' = none)
--
-- Built to stay fast with millions of members: branch A walks the GiST index
-- nearest-first (KNN, user_profiles_knn_idx) and stops at the pool size;
-- branch B covers members without a location (or a viewer without one) by
-- recent activity; branch C adds members boosted right now (see
-- domain/boosts.ts). Per-row checks live in olfa_candidate_ok() (inlined).
-- The searcher's filters (nationality, religion/sect, ethnicity, marital status,
-- education, occupation and its category, city, region, spoken languages,
-- religiosity, height/weight, interests) are applied here,
-- BEFORE the pool limit, so a narrow filter still finds every matching account
-- (gender-led indexes: user_profiles_{nationality,religion,ethnicity,marital,occupation,region,religiosity}_idx;
-- GIN user_profiles_languages_idx).
-- New accounts awaiting review are included (flagged by the API, no photos/bio).
WITH a AS (
  SELECT u.id, u.last_active_at,
         earth_distance(ll_to_earth($10::float8, $11::float8), ll_to_earth(p.latitude, p.longitude)) / 1000 AS distance_km
  FROM user_profiles p
  JOIN users u ON u.id = p.user_id
  JOIN user_preferences pr ON pr.user_id = p.user_id
  WHERE $10::float8 IS NOT NULL
    AND p.latitude IS NOT NULL AND p.longitude IS NOT NULL
    AND u.status = 'ACTIVE' AND u.deleted_at IS NULL AND u.deletion_requested_at IS NULL AND u.frozen_at IS NULL
    AND u.id <> $1::uuid
    AND ($2::gender IS NULL OR p.gender = $2::gender)
    AND p.birth_date BETWEEN $3::date AND $4::date
    AND date_part('year', age(now(), $5::date)) BETWEEN pr.age_min AND pr.age_max
    AND ($6::char(2)[] IS NULL OR p.country_code = ANY ($6::char(2)[]))
    -- the searcher's filters ($12; a missing key = no filter) — written out so the planner uses the indexes
    AND ($12::jsonb->>'nationality' IS NULL OR p.nationality = $12::jsonb->>'nationality')
    AND ($12::jsonb->'maritalStatuses' IS NULL OR p.marital_status::text = ANY (olfa_jsonb_text_array($12::jsonb->'maritalStatuses')))
    AND ($12::jsonb->'educations' IS NULL OR p.education::text = ANY (olfa_jsonb_text_array($12::jsonb->'educations')))
    AND ($12::jsonb->>'occupation' IS NULL OR p.occupation = $12::jsonb->>'occupation')
    AND ($12::jsonb->>'city' IS NULL OR lower(btrim(p.city)) = lower(btrim($12::jsonb->>'city')))
    AND ($12::jsonb->'ethnicities' IS NULL OR p.ethnicity = ANY (olfa_jsonb_text_array($12::jsonb->'ethnicities')))
    AND ($12::jsonb->'regions' IS NULL OR p.region_code = ANY (olfa_jsonb_text_array($12::jsonb->'regions')))
    AND ($12::jsonb->'languages' IS NULL OR p.languages && olfa_jsonb_text_array($12::jsonb->'languages'))
    AND ($12::jsonb->'religiosity' IS NULL OR p.religiosity = ANY (olfa_jsonb_text_array($12::jsonb->'religiosity')))
    AND ($12::jsonb->'occupationCategories' IS NULL OR EXISTS (
          SELECT 1 FROM occupations o WHERE o.key = p.occupation AND o.category_key = ANY (olfa_jsonb_text_array($12::jsonb->'occupationCategories'))))
    AND ($12::jsonb->'religions' IS NULL OR p.religion = ANY (olfa_jsonb_text_array($12::jsonb->'religions')))
    AND ($12::jsonb->'sects' IS NULL OR olfa_religion_accepted(olfa_jsonb_text_array(COALESCE($12::jsonb->'religions', '[]')),
                                                                olfa_jsonb_text_array($12::jsonb->'sects'), p.religion, p.sect))
    AND ($12::jsonb->>'heightMin' IS NULL OR p.height_cm >= ($12::jsonb->>'heightMin')::int)
    AND ($12::jsonb->>'heightMax' IS NULL OR p.height_cm <= ($12::jsonb->>'heightMax')::int)
    AND ($12::jsonb->>'weightMin' IS NULL OR p.weight_kg >= ($12::jsonb->>'weightMin')::int)
    AND ($12::jsonb->>'weightMax' IS NULL OR p.weight_kg <= ($12::jsonb->>'weightMax')::int)
    AND ($12::jsonb->'interests' IS NULL OR EXISTS (
          SELECT 1 FROM user_interests ui JOIN interests i ON i.id = ui.interest_id
          WHERE ui.user_id = p.user_id AND i.key = ANY (olfa_jsonb_text_array($12::jsonb->'interests'))))
    AND olfa_candidate_ok($1::uuid, u.id, $7::int, $8::int)
  ORDER BY ll_to_earth(p.latitude, p.longitude) <-> ll_to_earth($10::float8, $11::float8)
  LIMIT $9::int
), b AS (
  SELECT u.id, u.last_active_at, NULL::float8 AS distance_km
  FROM users u
  JOIN user_profiles p ON p.user_id = u.id
  JOIN user_preferences pr ON pr.user_id = u.id
  WHERE ($10::float8 IS NULL OR p.latitude IS NULL OR p.longitude IS NULL)
    AND u.status = 'ACTIVE' AND u.deleted_at IS NULL AND u.deletion_requested_at IS NULL AND u.frozen_at IS NULL
    AND u.id <> $1::uuid
    AND ($2::gender IS NULL OR p.gender = $2::gender)
    AND p.birth_date BETWEEN $3::date AND $4::date
    AND date_part('year', age(now(), $5::date)) BETWEEN pr.age_min AND pr.age_max
    AND ($6::char(2)[] IS NULL OR p.country_code = ANY ($6::char(2)[]))
    -- the searcher's filters ($12; a missing key = no filter) — written out so the planner uses the indexes
    AND ($12::jsonb->>'nationality' IS NULL OR p.nationality = $12::jsonb->>'nationality')
    AND ($12::jsonb->'maritalStatuses' IS NULL OR p.marital_status::text = ANY (olfa_jsonb_text_array($12::jsonb->'maritalStatuses')))
    AND ($12::jsonb->'educations' IS NULL OR p.education::text = ANY (olfa_jsonb_text_array($12::jsonb->'educations')))
    AND ($12::jsonb->>'occupation' IS NULL OR p.occupation = $12::jsonb->>'occupation')
    AND ($12::jsonb->>'city' IS NULL OR lower(btrim(p.city)) = lower(btrim($12::jsonb->>'city')))
    AND ($12::jsonb->'ethnicities' IS NULL OR p.ethnicity = ANY (olfa_jsonb_text_array($12::jsonb->'ethnicities')))
    AND ($12::jsonb->'regions' IS NULL OR p.region_code = ANY (olfa_jsonb_text_array($12::jsonb->'regions')))
    AND ($12::jsonb->'languages' IS NULL OR p.languages && olfa_jsonb_text_array($12::jsonb->'languages'))
    AND ($12::jsonb->'religiosity' IS NULL OR p.religiosity = ANY (olfa_jsonb_text_array($12::jsonb->'religiosity')))
    AND ($12::jsonb->'occupationCategories' IS NULL OR EXISTS (
          SELECT 1 FROM occupations o WHERE o.key = p.occupation AND o.category_key = ANY (olfa_jsonb_text_array($12::jsonb->'occupationCategories'))))
    AND ($12::jsonb->'religions' IS NULL OR p.religion = ANY (olfa_jsonb_text_array($12::jsonb->'religions')))
    AND ($12::jsonb->'sects' IS NULL OR olfa_religion_accepted(olfa_jsonb_text_array(COALESCE($12::jsonb->'religions', '[]')),
                                                                olfa_jsonb_text_array($12::jsonb->'sects'), p.religion, p.sect))
    AND ($12::jsonb->>'heightMin' IS NULL OR p.height_cm >= ($12::jsonb->>'heightMin')::int)
    AND ($12::jsonb->>'heightMax' IS NULL OR p.height_cm <= ($12::jsonb->>'heightMax')::int)
    AND ($12::jsonb->>'weightMin' IS NULL OR p.weight_kg >= ($12::jsonb->>'weightMin')::int)
    AND ($12::jsonb->>'weightMax' IS NULL OR p.weight_kg <= ($12::jsonb->>'weightMax')::int)
    AND ($12::jsonb->'interests' IS NULL OR EXISTS (
          SELECT 1 FROM user_interests ui JOIN interests i ON i.id = ui.interest_id
          WHERE ui.user_id = p.user_id AND i.key = ANY (olfa_jsonb_text_array($12::jsonb->'interests'))))
    AND olfa_candidate_ok($1::uuid, u.id, $7::int, $8::int)
  ORDER BY u.last_active_at DESC NULLS LAST, u.id
  LIMIT $9::int
), c AS (
  -- boosted right now: joins the pool of every matching viewer (same filters and
  -- checks as above), even when farther than the nearest-first walk reaches
  SELECT u.id, u.last_active_at,
         CASE WHEN $10::float8 IS NOT NULL AND p.latitude IS NOT NULL AND p.longitude IS NOT NULL
              THEN earth_distance(ll_to_earth($10::float8, $11::float8), ll_to_earth(p.latitude, p.longitude)) / 1000 END AS distance_km
  FROM boosts bo
  JOIN users u ON u.id = bo.user_id
  JOIN user_profiles p ON p.user_id = u.id
  JOIN user_preferences pr ON pr.user_id = u.id
  WHERE bo.starts_at <= now() AND bo.ends_at > now()
    AND u.status = 'ACTIVE' AND u.deleted_at IS NULL AND u.deletion_requested_at IS NULL AND u.frozen_at IS NULL
    AND u.id <> $1::uuid
    AND ($2::gender IS NULL OR p.gender = $2::gender)
    AND p.birth_date BETWEEN $3::date AND $4::date
    AND date_part('year', age(now(), $5::date)) BETWEEN pr.age_min AND pr.age_max
    AND ($6::char(2)[] IS NULL OR p.country_code = ANY ($6::char(2)[]))
    -- the searcher's filters ($12; a missing key = no filter) — written out so the planner uses the indexes
    AND ($12::jsonb->>'nationality' IS NULL OR p.nationality = $12::jsonb->>'nationality')
    AND ($12::jsonb->'maritalStatuses' IS NULL OR p.marital_status::text = ANY (olfa_jsonb_text_array($12::jsonb->'maritalStatuses')))
    AND ($12::jsonb->'educations' IS NULL OR p.education::text = ANY (olfa_jsonb_text_array($12::jsonb->'educations')))
    AND ($12::jsonb->>'occupation' IS NULL OR p.occupation = $12::jsonb->>'occupation')
    AND ($12::jsonb->>'city' IS NULL OR lower(btrim(p.city)) = lower(btrim($12::jsonb->>'city')))
    AND ($12::jsonb->'ethnicities' IS NULL OR p.ethnicity = ANY (olfa_jsonb_text_array($12::jsonb->'ethnicities')))
    AND ($12::jsonb->'regions' IS NULL OR p.region_code = ANY (olfa_jsonb_text_array($12::jsonb->'regions')))
    AND ($12::jsonb->'languages' IS NULL OR p.languages && olfa_jsonb_text_array($12::jsonb->'languages'))
    AND ($12::jsonb->'religiosity' IS NULL OR p.religiosity = ANY (olfa_jsonb_text_array($12::jsonb->'religiosity')))
    AND ($12::jsonb->'occupationCategories' IS NULL OR EXISTS (
          SELECT 1 FROM occupations o WHERE o.key = p.occupation AND o.category_key = ANY (olfa_jsonb_text_array($12::jsonb->'occupationCategories'))))
    AND ($12::jsonb->'religions' IS NULL OR p.religion = ANY (olfa_jsonb_text_array($12::jsonb->'religions')))
    AND ($12::jsonb->'sects' IS NULL OR olfa_religion_accepted(olfa_jsonb_text_array(COALESCE($12::jsonb->'religions', '[]')),
                                                                olfa_jsonb_text_array($12::jsonb->'sects'), p.religion, p.sect))
    AND ($12::jsonb->>'heightMin' IS NULL OR p.height_cm >= ($12::jsonb->>'heightMin')::int)
    AND ($12::jsonb->>'heightMax' IS NULL OR p.height_cm <= ($12::jsonb->>'heightMax')::int)
    AND ($12::jsonb->>'weightMin' IS NULL OR p.weight_kg >= ($12::jsonb->>'weightMin')::int)
    AND ($12::jsonb->>'weightMax' IS NULL OR p.weight_kg <= ($12::jsonb->>'weightMax')::int)
    AND ($12::jsonb->'interests' IS NULL OR EXISTS (
          SELECT 1 FROM user_interests ui JOIN interests i ON i.id = ui.interest_id
          WHERE ui.user_id = p.user_id AND i.key = ANY (olfa_jsonb_text_array($12::jsonb->'interests'))))
    AND olfa_candidate_ok($1::uuid, u.id, $7::int, $8::int)
  ORDER BY bo.starts_at, u.id
  LIMIT 50
), pool AS (
  SELECT x.*, EXISTS (SELECT 1 FROM c WHERE c.id = x.id) AS boosted
  FROM (SELECT * FROM a UNION SELECT * FROM b UNION SELECT * FROM c) x
  ORDER BY boosted DESC, distance_km ASC NULLS LAST, last_active_at DESC NULLS LAST, id
  LIMIT $9::int
)
SELECT
  u.id,
  p.display_name, p.birth_date, p.gender, p.country_code, p.city, p.show_location,
  p.marital_status, p.education, p.occupation, p.marriage_timeline,
  p.has_children, p.wants_children, p.smoking, p.willing_to_relocate, p.bio, p.completeness, p.nationality,
  pool.distance_km, pool.boosted, p.height_cm, p.weight_kg, p.religion, p.sect, p.ethnicity, pr.religions AS pref_religions, pr.sects AS pref_sects,
  pr.age_min, pr.age_max, pr.same_country_only, pr.country_codes, pr.cities,
  pr.marital_statuses, pr.education_levels, pr.occupations, pr.wants_children AS pref_wants_children,
  COALESCE((SELECT array_agg(i.key ORDER BY i.key) FROM user_interests ui JOIN interests i ON i.id = ui.interest_id WHERE ui.user_id = u.id), '{}') AS interests,
  -- HIDDEN members (the Map tab's "hidden") are ranked and shown without any distance
  COALESCE((SELECT ps.map_visibility::text FROM user_privacy_settings ps WHERE ps.user_id = u.id), 'NEARBY') AS map_visibility
FROM pool
JOIN users u ON u.id = pool.id
JOIN user_profiles p ON p.user_id = u.id
JOIN user_preferences pr ON pr.user_id = u.id
ORDER BY pool.distance_km ASC NULLS LAST, pool.last_active_at DESC NULLS LAST, u.id
