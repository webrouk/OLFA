-- v0.66: a shared location, contact card or bank account details is its own
-- message type (the JSON body is sealed at rest like every message body).
ALTER TYPE message_type ADD VALUE IF NOT EXISTS 'LOCATION';
ALTER TYPE message_type ADD VALUE IF NOT EXISTS 'CONTACT';
ALTER TYPE message_type ADD VALUE IF NOT EXISTS 'BANK';
