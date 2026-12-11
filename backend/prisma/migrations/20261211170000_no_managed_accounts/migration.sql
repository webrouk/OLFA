-- v0.62 — at the owner's request, every account belongs to and is run by its owner.
-- "Who is this account for?" and family-managed accounts (migration
-- 20261126090000, part B) are removed for good: the table, its guard and types.
DROP TRIGGER IF EXISTS account_managers_guard ON account_managers;
DROP FUNCTION IF EXISTS olfa_account_manager_guard();
DROP TABLE IF EXISTS account_managers;
DROP TYPE IF EXISTS managed_phone_holder;
DROP TYPE IF EXISTS managed_relation;
