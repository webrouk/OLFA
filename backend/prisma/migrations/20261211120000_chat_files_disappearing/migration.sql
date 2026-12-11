-- v0.60 — chats: documents (PDF, Office, text), up to 4 photos at their original size,
-- disappearing messages per conversation, push previews.

-- 1. documents as a third kind of attachment / message
ALTER TYPE attachment_kind ADD VALUE IF NOT EXISTS 'FILE';
ALTER TYPE message_type ADD VALUE IF NOT EXISTS 'FILE';

-- original-size photos and documents: up to 25 MB each; the file name is kept for the bubble
ALTER TABLE message_attachments DROP CONSTRAINT IF EXISTS message_attachments_bytes_check;
ALTER TABLE message_attachments ADD CONSTRAINT message_attachments_bytes_check CHECK (bytes > 0 AND bytes <= 26214400);
ALTER TABLE message_attachments DROP CONSTRAINT IF EXISTS message_attachments_position_check;
ALTER TABLE message_attachments ADD CONSTRAINT message_attachments_position_check CHECK (position BETWEEN 0 AND 3);
ALTER TABLE message_attachments ALTER COLUMN mime TYPE varchar(100);
ALTER TABLE message_attachments ADD COLUMN IF NOT EXISTS file_name varchar(200);
-- a light preview of a photo (≤ 1280 px) next to the original, for the chat bubble
ALTER TABLE message_attachments ADD COLUMN IF NOT EXISTS preview_key varchar(200) UNIQUE;
-- width/height of a 48 MP photo do not fit a smallint
ALTER TABLE message_attachments ALTER COLUMN width TYPE int;
ALTER TABLE message_attachments ALTER COLUMN height TYPE int;

-- At most 4 photos or 4 documents, or exactly one voice note, per message (never mixed).
CREATE OR REPLACE FUNCTION olfa_attachment_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE n int; k text;
BEGIN
  IF NEW.message_id IS NULL THEN RETURN NEW; END IF;
  SELECT count(*), min(kind::text) INTO n, k FROM message_attachments WHERE message_id = NEW.message_id AND id <> NEW.id;
  IF n > 0 AND k <> NEW.kind::text THEN RAISE EXCEPTION 'mixed attachments' USING ERRCODE = 'P0020'; END IF;
  IF NEW.kind::text IN ('IMAGE','FILE') AND n >= 4 THEN RAISE EXCEPTION 'max 4 attachments per message' USING ERRCODE = 'P0020'; END IF;
  IF NEW.kind::text = 'VOICE' AND n >= 1 THEN RAISE EXCEPTION 'one voice note per message' USING ERRCODE = 'P0020'; END IF;
  RETURN NEW;
END $$;

-- the preview object goes to storage clean-up with the original
CREATE OR REPLACE FUNCTION olfa_message_attachment_gc() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO storage_garbage (storage_key) VALUES (OLD.storage_key) ON CONFLICT DO NOTHING;
  IF OLD.preview_key IS NOT NULL THEN
    INSERT INTO storage_garbage (storage_key) VALUES (OLD.preview_key) ON CONFLICT DO NOTHING;
  END IF;
  RETURN OLD;
END $$;
DO $$ DECLARE t text;
BEGIN
  -- the existing AFTER DELETE trigger on message_attachments uses olfa_attachment_gc(); swap it
  FOR t IN SELECT tgname FROM pg_trigger WHERE tgrelid = 'message_attachments'::regclass AND NOT tgisinternal
             AND tgfoid = 'olfa_attachment_gc'::regproc
  LOOP EXECUTE format('DROP TRIGGER %I ON message_attachments', t); END LOOP;
END $$;
CREATE TRIGGER message_attachments_garbage AFTER DELETE ON message_attachments
  FOR EACH ROW EXECUTE FUNCTION olfa_message_attachment_gc();

-- 2. disappearing messages: one timer per conversation, set by either member
ALTER TABLE conversations ADD COLUMN IF NOT EXISTS disappear_seconds int
  CHECK (disappear_seconds IS NULL OR disappear_seconds IN (60, 120, 300, 3600, 86400, 604800));
ALTER TABLE conversations ADD COLUMN IF NOT EXISTS disappear_set_by uuid REFERENCES users(id) ON DELETE SET NULL;
ALTER TABLE conversations ADD COLUMN IF NOT EXISTS disappear_set_at timestamptz;
ALTER TABLE messages ADD COLUMN IF NOT EXISTS expires_at timestamptz;
CREATE INDEX IF NOT EXISTS messages_expires_idx ON messages (expires_at) WHERE expires_at IS NOT NULL;

-- every new message in a chat with a timer gets its deadline from the database clock
-- (the notice that turns the timer on/off itself stays, so both people see the change)
CREATE OR REPLACE FUNCTION olfa_message_expiry() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE s int;
BEGIN
  IF NEW.type::text = 'SYSTEM' THEN RETURN NEW; END IF;
  SELECT disappear_seconds INTO s FROM conversations WHERE id = NEW.conversation_id;
  IF s IS NOT NULL THEN NEW.expires_at := now() + make_interval(secs => s); END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER messages_expiry BEFORE INSERT ON messages FOR EACH ROW EXECUTE FUNCTION olfa_message_expiry();

-- removes expired messages (attachments cascade to storage clean-up); returns how many
CREATE OR REPLACE FUNCTION olfa_purge_expired_messages(p_now timestamptz DEFAULT now(), p_limit int DEFAULT 5000)
RETURNS TABLE (conversation_id uuid, n int) LANGUAGE sql AS $$
  WITH gone AS (
    DELETE FROM messages WHERE id IN (
      SELECT id FROM messages WHERE expires_at IS NOT NULL AND expires_at <= p_now ORDER BY expires_at LIMIT p_limit)
    RETURNING conversation_id
  )
  SELECT conversation_id, count(*)::int FROM gone GROUP BY conversation_id
$$;

-- 3. push previews: the sender's name and the first words of the message (off by default)
ALTER TABLE notification_preferences ADD COLUMN IF NOT EXISTS previews boolean NOT NULL DEFAULT false;

-- 4. settings
INSERT INTO system_settings (key, value, description) VALUES
  ('chat.maxMessageChars', '1500', 'Longest text message, in characters'),
  ('chat.maxAttachmentMb', '25', 'Largest photo or document in a chat, in MB (original size)')
ON CONFLICT (key) DO NOTHING;
