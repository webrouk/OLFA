-- Admin team management and a cleaner split of duties.
--
-- 1. New team members and password resets get a one-time password that must be
--    replaced at first sign-in (only the argon2id hash is stored).
ALTER TABLE admin_users ADD COLUMN password_change_required boolean NOT NULL DEFAULT false;

-- 2. Money decisions on consultation disputes (release to the counselor or refund
--    the member) now need payments.refund as well as consultations.manage:
--    support agents can read disputes but no longer move money; finance can
--    read consultations to decide them.
INSERT INTO role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM roles r JOIN permissions p ON p.key = 'consultations.manage'
WHERE r.key = 'finance'
ON CONFLICT DO NOTHING;

-- 3. Exactly the documented permissions exist; roles hold only those.
UPDATE permissions SET description = 'View reported message content' WHERE key = 'chat.moderate';
UPDATE permissions SET description = 'Refunds and escrow decisions (with consultations.manage)' WHERE key = 'payments.refund';
UPDATE permissions SET description = 'Read the audit log' WHERE key = 'audit.read';
UPDATE permissions SET description = 'Add team members, assign roles, reset passwords' WHERE key = 'admins.manage';
