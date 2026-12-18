-- v0.59 — The Map tab (in place of consultations).
-- Each member chooses how they appear to people near them:
--   HIDDEN — not on the map, not in "Nearby", and no distance on their profile;
--   NEARBY — listed among the nearest with a rounded distance, never as a point on the map;
--   MAP    — also a point on the map, placed in an approximate area (~2 km), never the real spot.
-- Existing members keep what "show my city" meant for distance: off → HIDDEN.

CREATE TYPE map_visibility AS ENUM ('HIDDEN','NEARBY','MAP');
ALTER TABLE user_privacy_settings ADD COLUMN map_visibility map_visibility NOT NULL DEFAULT 'NEARBY';
UPDATE user_privacy_settings ps SET map_visibility = 'HIDDEN'
FROM user_profiles p WHERE p.user_id = ps.user_id AND NOT p.show_location;

INSERT INTO system_settings (key, value, description) VALUES
  ('map.radiusKm', '50', 'The map and the Nearby list show members within this distance of the viewer'),
  ('map.maxPeople', '150', 'At most this many members on one map view (nearest first)'),
  ('map.cellKm', '2', 'Points on the map are placed in an area of about this size, never at the stored position'),
  ('map.maxLocationAgeDays', '30', 'Members whose location is older than this are not on the map or in Nearby')
ON CONFLICT (key) DO NOTHING;

-- Members near the viewer who chose NEARBY or MAP, nearest first. Same eligibility as
-- Explore (olfa_candidate_ok: reviewed, not blocked either way, not hidden from
-- discovery, not already liked, passed or matched), opposite gender, mutual age
-- preferences, never incognito, location reported recently. Coordinates leave this
-- function only to be generalised by the API (domain/people-map.ts).
CREATE FUNCTION olfa_map_people(p_viewer uuid, p_radius_km int, p_limit int, p_min_photos int, p_max_age_days int)
RETURNS TABLE (user_id uuid, visibility map_visibility, distance_km float8, latitude float8, longitude float8)
LANGUAGE sql STABLE AS $$
  WITH v AS (
    SELECT p.latitude, p.longitude, p.gender, p.birth_date, pr.age_min, pr.age_max
    FROM user_profiles p JOIN user_preferences pr ON pr.user_id = p.user_id
    WHERE p.user_id = p_viewer AND p.latitude IS NOT NULL AND p.longitude IS NOT NULL
  )
  SELECT u.id, ps.map_visibility,
         earth_distance(ll_to_earth(v.latitude, v.longitude), ll_to_earth(p.latitude, p.longitude)) / 1000,
         p.latitude, p.longitude
  FROM v
  JOIN user_profiles p ON p.latitude IS NOT NULL AND p.longitude IS NOT NULL AND p.gender <> v.gender
  JOIN users u ON u.id = p.user_id
  JOIN user_preferences cpr ON cpr.user_id = p.user_id
  JOIN user_privacy_settings ps ON ps.user_id = p.user_id
  WHERE u.id <> p_viewer
    AND ps.map_visibility IN ('NEARBY','MAP') AND NOT ps.incognito AND ps.discoverable
    AND u.status = 'ACTIVE' AND u.deleted_at IS NULL AND u.deletion_requested_at IS NULL AND u.frozen_at IS NULL
    AND p.location_updated_at > now() - make_interval(days => p_max_age_days)
    AND date_part('year', age(now(), p.birth_date)) BETWEEN v.age_min AND v.age_max
    AND date_part('year', age(now(), v.birth_date)) BETWEEN cpr.age_min AND cpr.age_max
    AND earth_box(ll_to_earth(v.latitude, v.longitude), p_radius_km * 1000) @> ll_to_earth(p.latitude, p.longitude)
    AND earth_distance(ll_to_earth(v.latitude, v.longitude), ll_to_earth(p.latitude, p.longitude)) <= p_radius_km * 1000
    AND olfa_candidate_ok(p_viewer, u.id, p_min_photos, 0)
  ORDER BY ll_to_earth(p.latitude, p.longitude) <-> ll_to_earth(v.latitude, v.longitude)
  LIMIT p_limit
$$;

-- Help: how the map shows people (only where the FAQ was already filled by the seed)
INSERT INTO faq_entries (category, sort_order, question, answer)
SELECT v.category::ticket_category, v.sort_order, v.q::jsonb, v.a::jsonb FROM (VALUES
('ACCOUNT', 4,
  '{"ar":"من يرى مكاني على الخريطة؟","en":"Who can see where I am on the Map?","fr":"Qui peut voir où je suis sur la carte ?"}',
  '{"ar":"أنت تختار من الخريطة أو من «الخصوصية»: مخفي (لا تظهر على الخريطة ولا في «بالقرب» ولا تظهر مسافتك)، أو ضمن الأقرب فقط (يظهر بُعدك التقريبي دون نقطة على الخريطة)، أو على الخريطة (نقطة في منطقة تقريبية بحجم كيلومترين تقريبًا، وليست مكانك الحقيقي أبدًا). لا يظهر موقعك الدقيق لأحد.","en":"You choose, on the Map or in Privacy: Hidden (not on the map, not in Nearby, no distance on your profile), Nearby only (your approximate distance shows, never a point on the map), or On the map (a point in an approximate area of about 2 km — never your real spot). Nobody ever sees your exact location.","fr":"Vous choisissez, sur la carte ou dans Confidentialité : Masqué (ni sur la carte, ni dans « À proximité », sans distance sur votre profil), À proximité seulement (votre distance approximative s’affiche, jamais un point sur la carte) ou Sur la carte (un point dans une zone approximative d’environ 2 km — jamais votre position réelle). Personne ne voit jamais votre position exacte."}')
) AS v(category, sort_order, q, a)
WHERE EXISTS (SELECT 1 FROM faq_entries) AND NOT EXISTS (SELECT 1 FROM faq_entries f WHERE f.question->>'en' = 'Who can see where I am on the Map?');
