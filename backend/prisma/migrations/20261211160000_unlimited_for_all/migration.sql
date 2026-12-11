-- v0.62 — at the owner's request:
--   * voice notes, conversations and undo are open to everyone (Free and Premium): -1 = unlimited;
--   * Premium daily likes: 150 (was 300).
-- The dashboard can still edit every value (Subscription management → Features & limits).
UPDATE feature_entitlements fe SET value = '-1'::jsonb
  FROM subscription_plans p
 WHERE p.id = fe.plan_id AND fe.feature_key IN ('voice_notes_per_conversation', 'visible_conversations', 'daily_undos');
UPDATE feature_entitlements fe SET value = '150'::jsonb
  FROM subscription_plans p
 WHERE p.id = fe.plan_id AND p.code = 'PREMIUM' AND fe.feature_key = 'daily_likes';
