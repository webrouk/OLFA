-- v0.56 — the product's own domain is meetedia.com (bought next; the site still answers on sukna.online
-- until then). The last line of the sign-in SMS ("@meetedia.com #123456", for iOS / Android code
-- autofill) must be the domain the app is associated with, so the old defaults move; a domain the team
-- chose itself stays.
UPDATE system_settings SET value = '"meetedia.com"'::jsonb
 WHERE key = 'otp.smsDomain' AND value IN ('"olfa.app"'::jsonb, '"sukna.online"'::jsonb);
