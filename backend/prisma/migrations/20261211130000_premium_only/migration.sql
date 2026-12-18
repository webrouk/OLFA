-- v0.61 — one paid plan: Premium. Plus is removed (pre-launch: any Plus subscription
-- in test data becomes Premium, Plus products and limits go). Premium is sold monthly,
-- for 3 months and for a year; prices are set per storefront in the store consoles
-- (recommended table: docs/PRICING.md).

-- 1. Plus subscribers keep a paid plan: moved to Premium (same dates)
UPDATE user_subscriptions s SET plan_id = (SELECT id FROM subscription_plans WHERE code = 'PREMIUM')
WHERE s.plan_id = (SELECT id FROM subscription_plans WHERE code = 'PLUS');
DELETE FROM store_product_prices WHERE plan_product_id IN
  (SELECT pp.id FROM plan_products pp JOIN subscription_plans p ON p.id = pp.plan_id WHERE p.code = 'PLUS');
-- payments or subscriptions that point at a Plus product move to the Premium monthly one
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'user_subscriptions' AND column_name = 'plan_product_id') THEN
    UPDATE user_subscriptions SET plan_product_id = NULL
    WHERE plan_product_id IN (SELECT pp.id FROM plan_products pp JOIN subscription_plans p ON p.id = pp.plan_id WHERE p.code = 'PLUS');
  END IF;
END $$;
DELETE FROM plan_products WHERE plan_id = (SELECT id FROM subscription_plans WHERE code = 'PLUS');
DELETE FROM feature_entitlements WHERE plan_id = (SELECT id FROM subscription_plans WHERE code = 'PLUS');
DELETE FROM subscription_plans WHERE code = 'PLUS';

ALTER TABLE subscription_plans DROP CONSTRAINT IF EXISTS subscription_plans_free_active_ck;
ALTER TYPE plan_code RENAME TO plan_code_old;
CREATE TYPE plan_code AS ENUM ('FREE','PREMIUM');
ALTER TABLE subscription_plans ALTER COLUMN code TYPE plan_code USING code::text::plan_code;
DROP TYPE plan_code_old;
ALTER TABLE subscription_plans ADD CONSTRAINT subscription_plans_free_active_ck CHECK (code <> 'FREE' OR is_active);

-- 2. Premium: the only paid plan, so it is the highlighted one, with limits that make it
--    clearly worth it without inviting spam (src/domain/plan-tiers.ts)
UPDATE subscription_plans SET highlight = (code = 'PREMIUM'), sort_order = CASE code WHEN 'FREE' THEN 0 ELSE 1 END;
INSERT INTO feature_entitlements (plan_id, feature_key, value)
SELECT p.id, v.k, v.val::jsonb FROM subscription_plans p
JOIN (VALUES
  ('daily_likes','300'), ('daily_messages','50'), ('daily_undos','30'), ('monthly_compliments','30'),
  ('visible_conversations','-1'), ('voice_notes_per_conversation','-1'), ('boost_interval_hours','24'), ('daily_exposure','150'),
  ('advanced_filters','true'), ('search_outside_country','true'), ('see_who_liked_you','true'), ('see_profile_viewers','true'),
  ('incognito','true'), ('priority_visibility','true'), ('show_ads','false')
) v(k, val) ON p.code = 'PREMIUM'
ON CONFLICT (plan_id, feature_key) DO UPDATE SET value = EXCLUDED.value;

-- 3. Premium products: 1 month, 3 months, 12 months, in both stores
--    (reference price in AED for the dashboard; each storefront's real price comes from the stores)
INSERT INTO plan_products (plan_id, provider, product_id, duration_days, reference_price_minor, currency, base_country)
SELECT p.id, v.provider::payment_provider, v.product_id, v.days, v.minor, 'AED', 'AE'
FROM (VALUES
  ('APPLE','olfa.premium.monthly',30,5499), ('APPLE','olfa.premium.quarterly',90,12999), ('APPLE','olfa.premium.yearly',365,32999),
  ('GOOGLE','olfa_premium',30,5499), ('GOOGLE','olfa_premium_quarterly',90,12999), ('GOOGLE','olfa_premium_yearly',365,32999)
) v(provider, product_id, days, minor)
JOIN subscription_plans p ON p.code = 'PREMIUM'
ON CONFLICT (provider, product_id) DO UPDATE SET duration_days = EXCLUDED.duration_days, reference_price_minor = EXCLUDED.reference_price_minor,
  currency = EXCLUDED.currency, base_country = EXCLUDED.base_country, is_active = true;
