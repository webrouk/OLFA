-- v0.59 — Consultations are removed from Meetedia (owner's decision): no counselors,
-- no bookings, reviews, escrow, wallet, payouts, professional plans or professional
-- accounts. The Map tab takes their place (next migration). Pre-launch: there is no
-- real consultation data; whatever test data exists is deleted with the tables.

-- 1. data that points at what is being removed
DELETE FROM conversations WHERE kind = 'CONSULTATION';
DELETE FROM payments WHERE consultation_id IS NOT NULL;
DELETE FROM payments WHERE subscription_id IN (
  SELECT s.id FROM user_subscriptions s JOIN subscription_plans p ON p.id = s.plan_id WHERE p.code IN ('PRO_PLUS','PRO_PREMIUM'));
UPDATE user_subscriptions SET replaced_by = NULL WHERE replaced_by IN (
  SELECT s.id FROM user_subscriptions s JOIN subscription_plans p ON p.id = s.plan_id WHERE p.code IN ('PRO_PLUS','PRO_PREMIUM'));
DELETE FROM user_subscriptions WHERE plan_id IN (SELECT id FROM subscription_plans WHERE code IN ('PRO_PLUS','PRO_PREMIUM'));
DELETE FROM plan_products WHERE plan_id IN (SELECT id FROM subscription_plans WHERE code IN ('PRO_PLUS','PRO_PREMIUM'));
DELETE FROM subscription_plans WHERE code IN ('PRO_PLUS','PRO_PREMIUM');
DELETE FROM feature_entitlements WHERE feature_key IN ('commission_percent','directory_boost','featured_badge','profile_insights');
DELETE FROM notifications WHERE type IN ('CONSULTATION_REQUEST','CONSULTATION_CONFIRMED','CONSULTATION_DECLINED','CONSULTATION_COMPLETED',
  'COUNSELOR_APPROVED','COUNSELOR_REJECTED','INTEGRITY_CASE','WITHDRAWAL_UPDATE','REVIEW_REQUIRED','ESCROW_RELEASED');
DELETE FROM moderation_actions WHERE action IN ('APPROVE_COUNSELOR','REJECT_COUNSELOR','SUSPEND_COUNSELOR');
DELETE FROM banned_identities WHERE kind IN ('LICENSE','PAYOUT');
DELETE FROM case_triage WHERE source = 'DISPUTE';
ALTER TABLE case_triage DROP CONSTRAINT IF EXISTS case_triage_source_check;
ALTER TABLE case_triage ADD CONSTRAINT case_triage_source_check CHECK (source IN ('TICKET','REPORT'));
DELETE FROM faq_entries WHERE question->>'en' ILIKE '%counselor%' OR question->>'en' ILIKE '%consultation%';
DELETE FROM system_settings WHERE key ~ '^(consultations|wallet|escrow|counselor)\.';
DELETE FROM role_permissions WHERE permission_id IN (SELECT id FROM permissions WHERE key IN ('counselors.review','consultations.manage','payouts.manage'));
DELETE FROM permissions WHERE key IN ('counselors.review','consultations.manage','payouts.manage');

-- 2. guards that only existed for professional accounts and plans
DROP TRIGGER IF EXISTS users_account_type_guard ON users;
DROP TRIGGER IF EXISTS user_subscriptions_audience ON user_subscriptions;
DROP TRIGGER IF EXISTS feature_entitlements_commission_guard ON feature_entitlements;
DROP TRIGGER IF EXISTS feature_entitlements_pro_guard ON feature_entitlements;
DROP FUNCTION IF EXISTS olfa_account_type_guard() CASCADE;
DROP FUNCTION IF EXISTS olfa_subscription_audience() CASCADE;
DROP FUNCTION IF EXISTS olfa_commission_guard() CASCADE;
DROP FUNCTION IF EXISTS olfa_pro_feature_guard() CASCADE;
-- professional accounts (test data only) start over as members
UPDATE users SET account_type = NULL WHERE account_type IN ('PSYCHOLOGIST','FAMILY_COUNSELOR');

-- every member profile is a member account
CREATE OR REPLACE FUNCTION olfa_member_profile_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  UPDATE users SET account_type = 'MEMBER' WHERE id = NEW.user_id AND account_type IS NULL;
  RETURN NEW;
END $$;

-- 3. chat functions without the consultation branches
CREATE OR REPLACE FUNCTION olfa_message_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE st match_status;
BEGIN
  SELECT m.status INTO st FROM conversations c LEFT JOIN matches m ON m.id = c.match_id WHERE c.id = NEW.conversation_id;
  IF st IS DISTINCT FROM 'ACTIVE' THEN
    RAISE EXCEPTION 'conversation is closed until the match is restored' USING ERRCODE = 'P0010';
  END IF;
  RETURN NEW;
END $$;

DROP FUNCTION IF EXISTS olfa_conversation_list(uuid, int, timestamptz);
CREATE FUNCTION olfa_conversation_list(p_user uuid, p_limit int, p_now timestamptz DEFAULT now())
RETURNS TABLE (conversation_id uuid, section text, list_position int, locked boolean, expires_at timestamptz, warn boolean, folder text)
LANGUAGE sql STABLE AS $$
  WITH mine AS (
    SELECT c.id, cm.folder, cm.retention_anchor_at, m.status AS match_status, m.ended_at,
           COALESCE(c.last_message_at, c.created_at) AS activity
    FROM conversation_members cm
    JOIN conversations c ON c.id = cm.conversation_id
    JOIN matches m ON m.id = c.match_id
    WHERE cm.user_id = p_user AND m.status IN ('ACTIVE','UNMATCHED')
  ), placed AS (
    SELECT id, CASE WHEN match_status = 'UNMATCHED' THEN 'UNMATCHED' ELSE folder::text END AS section,
      CASE WHEN match_status = 'UNMATCHED' THEN ended_at + make_interval(days => olfa_setting_int('chat.unmatchedRetentionDays', 30))
           WHEN folder = 'ARCHIVE'       THEN retention_anchor_at + make_interval(days => olfa_setting_int('chat.archiveRetentionDays', 30))
           ELSE                               retention_anchor_at + make_interval(days => olfa_setting_int('chat.inboxRetentionDays', 15)) END AS expires_at,
      CASE WHEN match_status = 'UNMATCHED' THEN NULL
           ELSE row_number() OVER (PARTITION BY (match_status = 'UNMATCHED') ORDER BY activity DESC, id) END AS pos,
      folder, activity
    FROM mine
  )
  SELECT id, section, pos::int,
         (section IN ('INBOX','ARCHIVE') AND p_limit >= 0 AND pos > p_limit) AS locked,
         expires_at,
         CASE WHEN section = 'UNMATCHED' THEN false
              WHEN folder = 'ARCHIVE' THEN p_now >= expires_at - make_interval(days => olfa_setting_int('chat.archiveWarnBeforeDays', 7))
              ELSE p_now >= expires_at - make_interval(days => olfa_setting_int('chat.inboxRetentionDays', 15) - olfa_setting_int('chat.inboxWarnAfterDays', 10)) END,
         folder::text
  FROM placed
  ORDER BY section, pos NULLS LAST, activity DESC
$$;

CREATE OR REPLACE FUNCTION olfa_run_retention(p_now timestamptz DEFAULT now())
RETURNS TABLE (action text, conversation_id uuid, user_id uuid) LANGUAGE plpgsql AS $$
DECLARE
  inbox_days int := olfa_setting_int('chat.inboxRetentionDays', 15);
  inbox_warn int := olfa_setting_int('chat.inboxWarnAfterDays', 10);
  arch_days  int := olfa_setting_int('chat.archiveRetentionDays', 30);
  arch_warn  int := olfa_setting_int('chat.archiveWarnBeforeDays', 7);
  unm_days   int := olfa_setting_int('chat.unmatchedRetentionDays', 30);
BEGIN
  -- 1. warnings (once per retention cycle; a new message resets the cycle)
  RETURN QUERY
  WITH due AS (
    UPDATE conversation_members cm SET expiry_warned_at = p_now
    FROM conversations c JOIN matches m ON m.id = c.match_id
    WHERE c.id = cm.conversation_id AND m.status = 'ACTIVE' AND cm.expiry_warned_at IS NULL
      AND ((cm.folder = 'INBOX'   AND p_now >= cm.retention_anchor_at + make_interval(days => inbox_warn))
        OR (cm.folder = 'ARCHIVE' AND p_now >= cm.retention_anchor_at + make_interval(days => arch_days - arch_warn)))
    RETURNING cm.conversation_id, cm.user_id, cm.folder, cm.retention_anchor_at
  ), notified AS (
    INSERT INTO notifications (user_id, type, title_key, body_key, params, data)
    SELECT d.user_id, 'CONVERSATION_EXPIRING', 'push.chat_expiring.title', 'push.chat_expiring.body',
           jsonb_build_object('daysLeft', GREATEST(1, ceil(extract(epoch FROM (d.retention_anchor_at
             + make_interval(days => CASE WHEN d.folder = 'ARCHIVE' THEN arch_days ELSE inbox_days END) - p_now)) / 86400)::int)),
           jsonb_build_object('conversationId', d.conversation_id)
    FROM due d RETURNING 1
  )
  SELECT 'warned', d.conversation_id, d.user_id FROM due d;

  -- 2. expiry of active conversations, per member
  RETURN QUERY
  DELETE FROM conversation_members cm USING conversations c, matches m
  WHERE c.id = cm.conversation_id AND m.id = c.match_id AND m.status = 'ACTIVE'
    AND p_now >= cm.retention_anchor_at + make_interval(days => CASE WHEN cm.folder = 'ARCHIVE' THEN arch_days ELSE inbox_days END)
  RETURNING 'expired', cm.conversation_id, cm.user_id;

  -- 3. unmatched for a month without a re-match → deleted for both
  RETURN QUERY
  DELETE FROM conversations c USING matches m
  WHERE m.id = c.match_id AND m.status = 'UNMATCHED' AND p_now >= m.ended_at + make_interval(days => unm_days)
  RETURNING 'deleted_unmatched', c.id, NULL::uuid;

  -- 4. conversations nobody can see any more
  RETURN QUERY
  DELETE FROM conversations c WHERE NOT EXISTS (SELECT 1 FROM conversation_members cm WHERE cm.conversation_id = c.id)
  RETURNING 'deleted_empty', c.id, NULL::uuid;
END $$;

-- 4. the consultation, counselor, wallet and payout tables (their own triggers go with them)
ALTER TABLE payments DROP CONSTRAINT IF EXISTS payment_single_purpose;
ALTER TABLE payments DROP COLUMN IF EXISTS consultation_id;
ALTER TABLE conversations DROP CONSTRAINT IF EXISTS conversation_owner;
ALTER TABLE conversations DROP COLUMN IF EXISTS consultation_id;
ALTER TABLE banned_identities DROP COLUMN IF EXISTS case_id;
DROP TABLE IF EXISTS consultation_reminders, consultation_reviews, counselor_integrity_signals, counselor_integrity_cases,
  wallet_entries, withdrawals, payout_methods, counselor_time_off, counselor_availability, counselor_schedules,
  counselor_profile_views, counselor_offerings, consultations, counselor_profiles CASCADE;
DROP FUNCTION IF EXISTS olfa_consultation_guard(), olfa_review_guard(), olfa_review_aggregate(), olfa_counselor_profile_guard(),
  olfa_wallet_entries_immutable(), olfa_wallet_debit_guard(), olfa_consultation_wallet(), olfa_withdrawal_guard(),
  olfa_withdrawal_ledger(), olfa_booking_review_gate(), olfa_review_escrow() CASCADE;
DO $$ DECLARE f regprocedure;
BEGIN
  -- any remaining overloads of the removed functions
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
           WHERE n.nspname = 'public' AND p.proname IN ('olfa_wallet_balance','olfa_release_escrow','olfa_auto_release_escrow',
             'olfa_counselor_commission','olfa_consult_chat_expires_at','olfa_consult_ended_at')
  LOOP EXECUTE 'DROP FUNCTION ' || f || ' CASCADE'; END LOOP;
END $$;
ALTER TABLE subscription_plans DROP COLUMN IF EXISTS audience;

-- 5. types
DROP TYPE IF EXISTS consultation_service, consultation_status, counselor_kind, counselor_status, escrow_status,
  payout_method_kind, wallet_entry_kind, withdrawal_status, integrity_case_status, plan_audience;

ALTER TYPE account_type RENAME TO account_type_old;
CREATE TYPE account_type AS ENUM ('MEMBER');
ALTER TABLE users ALTER COLUMN account_type TYPE account_type USING account_type::text::account_type;
DROP TYPE account_type_old;

ALTER TYPE conversation_kind RENAME TO conversation_kind_old;
CREATE TYPE conversation_kind AS ENUM ('MATCH');
ALTER TABLE conversations ALTER COLUMN kind DROP DEFAULT;
ALTER TABLE conversations ALTER COLUMN kind TYPE conversation_kind USING kind::text::conversation_kind;
ALTER TABLE conversations ALTER COLUMN kind SET DEFAULT 'MATCH';
DROP TYPE conversation_kind_old;
ALTER TABLE conversations ADD CONSTRAINT conversation_owner CHECK (match_id IS NOT NULL);

ALTER TABLE subscription_plans DROP CONSTRAINT IF EXISTS subscription_plans_free_active_ck;
ALTER TYPE plan_code RENAME TO plan_code_old;
CREATE TYPE plan_code AS ENUM ('FREE','PLUS','PREMIUM');
ALTER TABLE subscription_plans ALTER COLUMN code TYPE plan_code USING code::text::plan_code;
DROP TYPE plan_code_old;
ALTER TABLE subscription_plans ADD CONSTRAINT subscription_plans_free_active_ck CHECK (code <> 'FREE' OR is_active);

ALTER TYPE ban_identity_kind RENAME TO ban_identity_kind_old;
CREATE TYPE ban_identity_kind AS ENUM ('PHONE','DEVICE');
ALTER TABLE banned_identities ALTER COLUMN kind TYPE ban_identity_kind USING kind::text::ban_identity_kind;
DROP TYPE ban_identity_kind_old;

ALTER TYPE moderation_action_type RENAME TO moderation_action_type_old;
CREATE TYPE moderation_action_type AS ENUM ('APPROVE_PROFILE','REJECT_PROFILE','APPROVE_PHOTO','REJECT_PHOTO','WARN','RESTRICT','SUSPEND','REACTIVATE','DISMISS_REPORT','BAN');
ALTER TABLE moderation_actions ALTER COLUMN action TYPE moderation_action_type USING action::text::moderation_action_type;
DROP TYPE moderation_action_type_old;

ALTER TYPE notification_type RENAME TO notification_type_old;
CREATE TYPE notification_type AS ENUM ('NEW_LIKE','NEW_MATCH','NEW_MESSAGE','VERIFICATION_APPROVED','VERIFICATION_REJECTED','SUBSCRIPTION','SYSTEM',
  'CONVERSATION_EXPIRING','REMATCH_REQUEST','REMATCH_ACCEPTED','NEW_COMPLIMENT','SUPPORT_REPLY','ACCOUNT_RESTRICTED','DAILY_PICKS','NEW_SUGGESTION');
ALTER TABLE notifications ALTER COLUMN type TYPE notification_type USING type::text::notification_type;
DROP TYPE notification_type_old;
