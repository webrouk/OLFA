-- v0.34 · 1) a new account is shown to other members only after the team verifies it
--         (before: pending accounts appeared in Explore marked "under review");
--         2) the platform commission on a paid consultation follows the counselor's plan.

-- ═════════════ 1. Pending accounts are hidden ═════════════
CREATE OR REPLACE FUNCTION olfa_candidate_ok(p_viewer uuid, p_cand uuid, p_min_photos int, p_cooldown_h int) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT
        EXISTS (SELECT 1 FROM users mu WHERE mu.id = p_cand AND mu.account_type = 'MEMBER')
    -- shown to others only once the team has verified the account (status ACTIVE + profile review)
    AND EXISTS (SELECT 1 FROM users au WHERE au.id = p_cand AND au.status = 'ACTIVE')
    AND EXISTS (SELECT 1 FROM user_verifications v WHERE v.user_id = p_cand AND v.type = 'PROFILE_REVIEW' AND v.revoked_at IS NULL)
    AND (SELECT count(*) FROM user_photos ph WHERE ph.user_id = p_cand AND ph.status = 'APPROVED' AND ph.deleted_at IS NULL) >= p_min_photos
    AND NOT EXISTS (SELECT 1 FROM user_privacy_settings ps
                    WHERE ps.user_id = p_cand
                      AND (NOT ps.discoverable
                           OR (ps.incognito AND NOT EXISTS (SELECT 1 FROM likes il WHERE il.from_user_id = p_cand AND il.to_user_id = p_viewer))))
    AND NOT EXISTS (SELECT 1 FROM blocked_users b WHERE b.blocker_id = p_viewer AND b.blocked_id = p_cand)
    AND NOT EXISTS (SELECT 1 FROM blocked_users b WHERE b.blocker_id = p_cand AND b.blocked_id = p_viewer)
    AND NOT EXISTS (SELECT 1 FROM likes l WHERE l.from_user_id = p_viewer AND l.to_user_id = p_cand)
    AND NOT EXISTS (SELECT 1 FROM passes x WHERE x.from_user_id = p_viewer AND x.to_user_id = p_cand AND (x.expires_at IS NULL OR x.expires_at > now()))
    AND NOT EXISTS (SELECT 1 FROM matches m WHERE m.user_a_id = LEAST(p_viewer, p_cand) AND m.user_b_id = GREATEST(p_viewer, p_cand))
    AND NOT EXISTS (SELECT 1 FROM discovery_history h
                    WHERE h.viewer_id = p_viewer AND h.candidate_id = p_cand AND h.action = 'SHOWN'
                      AND h.created_at > now() - make_interval(hours => p_cooldown_h))
$$;


-- ═════════════ 2. Commission per counselor plan ═════════════
-- feature commission_percent (0–30) on FREE and the counselor plans; the old
-- setting consultations.platformFeePercent stays the fallback when a plan has none.
CREATE FUNCTION olfa_commission_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE c text; aud plan_audience;
BEGIN
  IF NEW.feature_key <> 'commission_percent' THEN RETURN NEW; END IF;
  SELECT code::text, audience INTO c, aud FROM subscription_plans WHERE id = NEW.plan_id;
  IF aud <> 'PROFESSIONAL' AND c <> 'FREE' THEN
    RAISE EXCEPTION 'the commission belongs to counselor plans' USING ERRCODE = 'P0077';
  END IF;
  IF jsonb_typeof(NEW.value) <> 'number' OR NEW.value::text !~ '^([0-9]|[12][0-9]|30)$' THEN
    RAISE EXCEPTION 'commission_percent must be a whole number 0–30' USING ERRCODE = 'P0077';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER feature_entitlements_commission_guard BEFORE INSERT OR UPDATE ON feature_entitlements
  FOR EACH ROW EXECUTE FUNCTION olfa_commission_guard();

INSERT INTO feature_entitlements (plan_id, feature_key, value)
SELECT p.id, 'commission_percent', v.val::jsonb FROM subscription_plans p
JOIN (VALUES ('FREE', '15'), ('PRO_PLUS', '12'), ('PRO_PREMIUM', '10')) v(code, val) ON v.code = p.code::text
ON CONFLICT (plan_id, feature_key) DO NOTHING;

CREATE OR REPLACE FUNCTION olfa_counselor_commission(p_counselor uuid) RETURNS int
LANGUAGE sql STABLE AS $$
  SELECT LEAST(30, GREATEST(0, COALESCE(
    (SELECT (fe.value #>> '{}')::int
       FROM user_subscriptions s
       JOIN subscription_plans sp ON sp.id = s.plan_id AND sp.code::text LIKE 'PRO\_%'
       JOIN feature_entitlements fe ON fe.plan_id = sp.id AND fe.feature_key = 'commission_percent'
      WHERE s.user_id = p_counselor AND s.status IN ('ACTIVE','GRACE_PERIOD','CANCELLED') AND s.expires_at > now()
      ORDER BY s.expires_at DESC LIMIT 1),
    (SELECT (fe.value #>> '{}')::int FROM feature_entitlements fe JOIN subscription_plans sp ON sp.id = fe.plan_id
      WHERE sp.code = 'FREE' AND fe.feature_key = 'commission_percent'),
    olfa_setting_int('consultations.platformFeePercent', 15))))
$$;

CREATE OR REPLACE FUNCTION olfa_consultation_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE ok boolean; pay payments%ROWTYPE; pct int;
BEGIN
  IF NEW.status = OLD.status THEN NEW.updated_at := now(); RETURN NEW; END IF;
  ok := (OLD.status, NEW.status) IN (
    ('AWAITING_PAYMENT','PAID'), ('AWAITING_PAYMENT','CANCELLED'), ('AWAITING_PAYMENT','EXPIRED'),
    ('PAID','CONFIRMED'), ('PAID','DECLINED'), ('PAID','CANCELLED'), ('PAID','REFUNDED'),
    ('CONFIRMED','COMPLETED'), ('CONFIRMED','CANCELLED'), ('CONFIRMED','REFUNDED'),
    ('DECLINED','REFUNDED'), ('CANCELLED','REFUNDED'), ('COMPLETED','REFUNDED'));
  IF NOT ok THEN
    RAISE EXCEPTION 'invalid consultation transition % -> %', OLD.status, NEW.status USING ERRCODE = 'P0001';
  END IF;
  IF NEW.status = 'PAID' THEN
    SELECT * INTO pay FROM payments WHERE id = NEW.payment_id;
    IF pay.id IS NULL OR pay.status <> 'SUCCEEDED' OR pay.consultation_id <> NEW.id
       OR pay.amount_minor <> NEW.price_minor OR pay.currency <> NEW.currency THEN
      RAISE EXCEPTION 'consultation % is not paid in full', NEW.id USING ERRCODE = 'P0002';
    END IF;
    NEW.paid_at := now();
    pct := olfa_counselor_commission(NEW.counselor_id); -- the counselor's plan (Free 15 · Plus 12 · Premium 10)
    NEW.platform_fee_percent := pct;
    NEW.platform_fee_minor := floor((NEW.price_minor::bigint * pct + 50) / 100);
    NEW.counselor_net_minor := NEW.price_minor - NEW.platform_fee_minor;
    NEW.escrow_status := 'HELD';
  ELSIF NEW.status = 'CONFIRMED' THEN NEW.confirmed_at := now();
  ELSIF NEW.status = 'COMPLETED' THEN NEW.completed_at := now();
  ELSIF NEW.status IN ('CANCELLED','DECLINED','EXPIRED') THEN NEW.cancelled_at := now();
  END IF;
  IF NEW.status = 'REFUNDED' AND NEW.escrow_status IS DISTINCT FROM 'RELEASED' THEN
    NEW.escrow_status := 'REFUNDED';
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END $$;
