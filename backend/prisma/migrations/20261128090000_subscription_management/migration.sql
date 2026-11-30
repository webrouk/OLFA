-- Subscription management from the dashboard.
--  • Plans: a "most popular" highlight and a short tagline per language, shown on
--    the paywall and the plans screen. FREE can't be switched off or sold.
--  • Store products: a reference price (minor units + ISO currency) the dashboard
--    shows and the app uses only when the store price can't be loaded. The price
--    the user pays is always the one App Store / Google Play show at purchase.
--  • Durations: the billing periods the stores offer (1 week … 1 year).
--  • Admin listing of subscriptions by status / expiry.

ALTER TABLE subscription_plans
  ADD COLUMN highlight  boolean NOT NULL DEFAULT false,
  ADD COLUMN tagline_ar varchar(120),
  ADD COLUMN tagline_en varchar(120),
  ADD COLUMN tagline_fr varchar(120),
  ADD COLUMN name_fr    varchar(40);
UPDATE subscription_plans SET name_fr = CASE code::text WHEN 'FREE' THEN 'Gratuit' WHEN 'PRO_PLUS' THEN 'Plus conseillers' WHEN 'PRO_PREMIUM' THEN 'Premium conseillers' ELSE name_en END;
UPDATE subscription_plans SET highlight = true WHERE code IN ('PLUS','PRO_PLUS');
ALTER TABLE subscription_plans ADD CONSTRAINT subscription_plans_free_active_ck CHECK (code <> 'FREE' OR is_active);

ALTER TABLE plan_products
  ADD COLUMN reference_price_minor integer CHECK (reference_price_minor IS NULL OR reference_price_minor BETWEEN 0 AND 100000000),
  ADD COLUMN currency char(3) CHECK (currency IS NULL OR currency ~ '^[A-Z]{3}$'),
  ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now(),
  ADD CONSTRAINT plan_products_price_pair_ck CHECK ((reference_price_minor IS NULL) = (currency IS NULL)),
  ADD CONSTRAINT plan_products_duration_ck CHECK (duration_days IN (7, 30, 60, 90, 180, 365));
CREATE TRIGGER plan_products_updated BEFORE UPDATE ON plan_products FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Store product ids never change once created (the stores don't allow it, and
-- verified purchases point at them).
CREATE FUNCTION olfa_plan_product_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF (SELECT code FROM subscription_plans WHERE id = NEW.plan_id) = 'FREE' THEN
    RAISE EXCEPTION 'the free plan has no store products' USING ERRCODE = 'P0078';
  END IF;
  IF TG_OP = 'UPDATE' AND (NEW.product_id <> OLD.product_id OR NEW.provider <> OLD.provider OR NEW.plan_id <> OLD.plan_id) THEN
    RAISE EXCEPTION 'a store product id, store and plan never change' USING ERRCODE = 'P0078';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER plan_products_guard BEFORE INSERT OR UPDATE ON plan_products FOR EACH ROW EXECUTE FUNCTION olfa_plan_product_guard();

CREATE INDEX user_subscriptions_status_expiry_idx ON user_subscriptions (status, expires_at);
