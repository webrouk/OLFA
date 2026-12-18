-- v0.32 — Replies to a message; blocking ends every link between two people (also
-- an unmatched chat and a pending re-match); OTP limits from settings; consultation
-- reminders sent once.

-- ── replies ──
ALTER TABLE messages ADD COLUMN reply_to_id uuid REFERENCES messages(id) ON DELETE SET NULL;
CREATE INDEX messages_reply_to_idx ON messages (reply_to_id) WHERE reply_to_id IS NOT NULL;

-- A reply quotes a message of the same conversation, never one from another chat.
CREATE OR REPLACE FUNCTION olfa_message_reply_check() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.reply_to_id IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM messages r WHERE r.id = NEW.reply_to_id AND r.conversation_id = NEW.conversation_id) THEN
    RAISE EXCEPTION 'reply must quote a message of the same conversation' USING ERRCODE = 'P0090';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER messages_reply_check BEFORE INSERT OR UPDATE OF reply_to_id ON messages
  FOR EACH ROW EXECUTE FUNCTION olfa_message_reply_check();

-- ── blocking: whatever path creates the block (block button, report, admin) ──
CREATE OR REPLACE FUNCTION olfa_block_cascade() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE a uuid := LEAST(NEW.blocker_id, NEW.blocked_id); b uuid := GREATEST(NEW.blocker_id, NEW.blocked_id);
BEGIN
  -- an active match AND an unmatched chat both close for good
  UPDATE matches SET status = 'BLOCKED', ended_at = COALESCE(ended_at, now()), ended_by = COALESCE(ended_by, NEW.blocker_id)
   WHERE user_a_id = a AND user_b_id = b AND status IN ('ACTIVE', 'UNMATCHED');
  -- a pending re-match request can no longer be accepted
  UPDATE rematch_requests r SET status = 'DECLINED', responded_at = now()
    FROM conversations c JOIN matches m ON m.id = c.match_id
   WHERE r.conversation_id = c.id AND r.status = 'PENDING' AND m.user_a_id = a AND m.user_b_id = b;
  RETURN NEW;
END $$;
CREATE TRIGGER blocked_users_cascade AFTER INSERT ON blocked_users FOR EACH ROW EXECUTE FUNCTION olfa_block_cascade();

-- ── consultation reminders: each one sent once ──
CREATE TABLE consultation_reminders (
  consultation_id uuid NOT NULL REFERENCES consultations(id) ON DELETE CASCADE,
  kind            varchar(8) NOT NULL CHECK (kind IN ('24h', '1h')),
  sent_at         timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (consultation_id, kind)
);

-- ── settings (admin dashboard → Sign-in codes) ──
INSERT INTO system_settings (key, value, description) VALUES
  ('otp.perPhoneMaxRequests', '3', 'Codes one phone number can request per window'),
  ('otp.perPhoneWindowSeconds', '600', 'Window for the per-phone limit (seconds)'),
  ('otp.perIpMaxRequests', '10', 'Codes one network (IP) or device can request per window'),
  ('otp.perIpWindowSeconds', '3600', 'Window for the per-network / per-device limit (seconds)'),
  ('otp.smsDomain', '"olfa.app"', 'Domain on the last SMS line (@domain #code) for iOS / Android code autofill'),
  ('consultations.reminders', 'true', 'Remind client and counselor 24 h and 1 h before a scheduled session')
ON CONFLICT (key) DO NOTHING;
