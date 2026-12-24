-- ============================================================================
-- UNDO for org-logo-check.sql
-- Removes the logo check: any logo address is saved again as typed at signup.
-- It changes no company row. (admin.html stays safe on its own.)
-- ============================================================================
drop trigger if exists orgs_logo_guard on public.orgs;
drop function if exists public.orgs_logo_guard();
