-- v0.33 — Member plans as a ladder (Free generous at launch · Plus the middle · Premium clearly
-- the best), a welcome period for new Free accounts, and every member feature editable in the
-- dashboard. Values mirror src/domain/plan-tiers.ts; admins can change them later.
WITH v(code, key, value) AS (VALUES
  ('FREE','daily_likes','25'),
  ('FREE','daily_messages','3'),
  ('FREE','daily_undos','1'),
  ('FREE','monthly_compliments','5'),
  ('FREE','visible_conversations','10'),
  ('FREE','voice_notes_per_conversation','15'),
  ('FREE','boost_interval_hours','48'),
  ('FREE','daily_exposure','60'),
  ('FREE','advanced_filters','false'),
  ('FREE','search_outside_country','false'),
  ('FREE','see_who_liked_you','false'),
  ('FREE','see_profile_viewers','false'),
  ('FREE','incognito','false'),
  ('FREE','priority_visibility','false'),
  ('PLUS','daily_likes','100'),
  ('PLUS','daily_messages','10'),
  ('PLUS','daily_undos','5'),
  ('PLUS','monthly_compliments','15'),
  ('PLUS','visible_conversations','30'),
  ('PLUS','voice_notes_per_conversation','50'),
  ('PLUS','boost_interval_hours','24'),
  ('PLUS','daily_exposure','90'),
  ('PLUS','advanced_filters','true'),
  ('PLUS','search_outside_country','true'),
  ('PLUS','see_who_liked_you','true'),
  ('PLUS','see_profile_viewers','false'),
  ('PLUS','incognito','false'),
  ('PLUS','priority_visibility','false'),
  ('PREMIUM','daily_likes','500'),
  ('PREMIUM','daily_messages','40'),
  ('PREMIUM','daily_undos','50'),
  ('PREMIUM','monthly_compliments','40'),
  ('PREMIUM','visible_conversations','-1'),
  ('PREMIUM','voice_notes_per_conversation','-1'),
  ('PREMIUM','boost_interval_hours','8'),
  ('PREMIUM','daily_exposure','150'),
  ('PREMIUM','advanced_filters','true'),
  ('PREMIUM','search_outside_country','true'),
  ('PREMIUM','see_who_liked_you','true'),
  ('PREMIUM','see_profile_viewers','true'),
  ('PREMIUM','incognito','true'),
  ('PREMIUM','priority_visibility','true')
)
INSERT INTO feature_entitlements (plan_id, feature_key, value)
SELECT p.id, v.key, v.value::jsonb FROM v JOIN subscription_plans p ON p.code = v.code::plan_code
ON CONFLICT (plan_id, feature_key) DO UPDATE SET value = EXCLUDED.value;

-- New Free accounts: higher daily limits for their first 14 days (dashboard → Subscription management).
INSERT INTO system_settings (key, value, description) VALUES
  ('plans.freeWelcome', '{"days":14,"daily_likes":50,"daily_messages":5,"daily_undos":3,"monthly_compliments":8}', 'Welcome period for new Free accounts: days and the raised daily limits')
ON CONFLICT (key) DO NOTHING;
