-- v0.55 — the app is now called Meetedia (ميتيديا). Text the database already holds is brought in line;
-- nothing structural changes. Internal identifiers keep their old prefix on purpose (olfa_* functions,
-- the 'OLFA' answer value of consultation reviews, store product ids): renaming them would break
-- stored data, running jobs and products already registered in the stores, and nobody ever sees them.

-- help articles seeded earlier (any the team rewrote since stay as written)
UPDATE faq_entries SET
  question = replace(replace(replace(replace(question::text, 'أُلْفَة', 'ميتيديا'), 'ألفة', 'ميتيديا'), 'OLFA', 'Meetedia'), 'Olfa', 'Meetedia')::jsonb,
  answer   = replace(replace(replace(replace(answer::text,   'أُلْفَة', 'ميتيديا'), 'ألفة', 'ميتيديا'), 'OLFA', 'Meetedia'), 'Olfa', 'Meetedia')::jsonb
WHERE question::text ~ '(أُلْفَة|ألفة|OLFA|Olfa)' OR answer::text ~ '(أُلْفَة|ألفة|OLFA|Olfa)';

-- the domain on the last line of the sign-in SMS (iOS / Android code autofill) is the site's own,
-- unless the team already changed it
UPDATE system_settings SET value = '"sukna.online"'::jsonb WHERE key = 'otp.smsDomain' AND value = '"olfa.app"'::jsonb;
