-- v0.61 — "Interested in": women, men or both.
-- Members of any gender can now meet each other (for marriage, a relationship or
-- friendship). Each member says whom they are interested in; Explore then shows
-- about 75 % of that gender and 25 % of the other (WOMEN / MEN), or a random mix
-- of both (BOTH) — see backend/src/domain/gender-mix.ts. It is a balance, not a
-- wall, so the old "opposite gender only" rule goes:
--   * the likes/passes trigger from 20261129090000_opposite_gender_only is dropped;
--   * the Map lists nearby members of every gender.
-- Existing members keep what they had in mind: a man → WOMEN, a woman → MEN.

CREATE TYPE interested_in AS ENUM ('WOMEN','MEN','BOTH');
ALTER TABLE user_preferences ADD COLUMN interested_in interested_in NOT NULL DEFAULT 'BOTH';
UPDATE user_preferences pr
   SET interested_in = CASE p.gender WHEN 'MALE' THEN 'WOMEN' ELSE 'MEN' END::interested_in
  FROM user_profiles p WHERE p.user_id = pr.user_id;

DROP TRIGGER likes_opposite_gender ON likes;
DROP TRIGGER passes_opposite_gender ON passes;
DROP FUNCTION olfa_like_opposite_gender();

-- Discovery (src/modules/matching/sql/candidates.sql) now reads one gender per
-- pool — $2 is the gender wanted, not the viewer's — so the gender-led indexes
-- stay useful.

-- The Map: same eligibility as before, every gender.
CREATE OR REPLACE FUNCTION olfa_map_people(p_viewer uuid, p_radius_km int, p_limit int, p_min_photos int, p_max_age_days int)
RETURNS TABLE (user_id uuid, visibility map_visibility, distance_km float8, latitude float8, longitude float8)
LANGUAGE sql STABLE AS $$
  WITH v AS (
    SELECT p.latitude, p.longitude, p.birth_date, pr.age_min, pr.age_max
    FROM user_profiles p JOIN user_preferences pr ON pr.user_id = p.user_id
    WHERE p.user_id = p_viewer AND p.latitude IS NOT NULL AND p.longitude IS NOT NULL
  )
  SELECT u.id, ps.map_visibility,
         earth_distance(ll_to_earth(v.latitude, v.longitude), ll_to_earth(p.latitude, p.longitude)) / 1000,
         p.latitude, p.longitude
  FROM v
  JOIN user_profiles p ON p.latitude IS NOT NULL AND p.longitude IS NOT NULL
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

-- An old setting nothing read any more ("show the opposite gender only").
DELETE FROM system_settings WHERE key = 'matching.oppositeGenderOnly';

-- Help: who Explore shows (only where the FAQ was already filled by the seed)
INSERT INTO faq_entries (category, sort_order, question, answer)
SELECT v.category::ticket_category, v.sort_order, v.q::jsonb, v.a::jsonb FROM (VALUES
('ACCOUNT', 5,
  '{"ar":"من سأرى في «استكشف»؟","en":"Who will I see in Explore?","fr":"Qui vais-je voir dans Explorer ?","es":"¿A quién veré en Explorar?"}',
  '{"ar":"تختار من تودّ التعرّف عليه: إناث أو ذكور أو الاثنان. إن اخترت الإناث فنحو 3 من كل 4 ملفات تراها لإناث والباقي لذكور، وإن اخترت الذكور فالعكس، وإن اخترت الاثنين يظهر لك الجنسان بترتيب عشوائي. غيّر اختيارك متى شئت من «تفضيلات الشريك».","en":"You choose who you would like to meet: women, men or both. With women, about 3 in 4 profiles you see are women and the rest men; with men, the other way round; with both, women and men are mixed at random. Change it any time in Partner preferences.","fr":"Vous choisissez qui vous aimeriez rencontrer : des femmes, des hommes ou les deux. Avec « femmes », environ 3 profils sur 4 sont des femmes et les autres des hommes ; avec « hommes », l’inverse ; avec « les deux », femmes et hommes sont mélangés au hasard. Modifiable à tout moment dans les préférences.","es":"Tú eliges a quién te gustaría conocer: mujeres, hombres o ambos. Con mujeres, unos 3 de cada 4 perfiles que veas serán de mujeres y el resto de hombres; con hombres, al revés; con ambos, mujeres y hombres se mezclan al azar. Puedes cambiarlo cuando quieras en Preferencias de pareja."}')
) AS v(category, sort_order, q, a)
WHERE EXISTS (SELECT 1 FROM faq_entries) AND NOT EXISTS (SELECT 1 FROM faq_entries f WHERE f.question->>'en' = 'Who will I see in Explore?');
