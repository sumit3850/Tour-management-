-- ============================================================================
-- CLOSE THE DATA LEAK IN _login_workspaces() — already run by the owner on
-- 24 Dec 2026 (13:00 IST). Kept here as the record; safe to run again.
-- Undo: login-workspaces-revoke-undo.sql (reopens the leak — read it first).
--
-- What it changes, in plain words:
--   _login_workspaces() (from guide-ops-fix.sql) returns the full company copy
--   (customers, invoices, bookings, driver licence images) of every company. It is
--   only meant to be used inside guide_login, driver_login and driver_trips, which
--   run as the database owner. Like every new database function it could also be
--   called by anyone through the public API. This line takes that away from the
--   public, from visitors (anon) and from signed-in users. The three login
--   functions keep working because they run as the owner.
-- It changes no data.
-- ============================================================================

revoke execute on function public._login_workspaces() from public, anon, authenticated;

-- Check: both should say false.
select has_function_privilege('anon', 'public._login_workspaces()', 'execute')          as anon_can_call,
       has_function_privilege('authenticated', 'public._login_workspaces()', 'execute') as signed_in_can_call;
