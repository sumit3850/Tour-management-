-- ============================================================================
-- UNDO for login-workspaces-revoke.sql — WARNING: THIS REOPENS THE DATA LEAK.
--
-- It gives everyone (including visitors who are not signed in) the right to call
-- _login_workspaces() again, which returns every company's full data. Use it only
-- if guide or driver sign-in stops working because of the revoke and there is no
-- other way; then ask for a proper fix the same day and run the revoke again.
-- It changes no data.
-- ============================================================================

grant execute on function public._login_workspaces() to public;

select has_function_privilege('anon', 'public._login_workspaces()', 'execute') as anon_can_call;  -- true = open again
