-- v0.68: a boost keeps a profile at the top of Explore for one hour (was 30 minutes).
-- Only the untouched default is changed; a value an admin already set stays.
UPDATE system_settings
SET value = '60'::jsonb, description = 'How long one boost keeps a profile at the top of Explore (minutes; default one hour)', updated_at = now()
WHERE key = 'boost.durationMinutes' AND value = '30'::jsonb;
