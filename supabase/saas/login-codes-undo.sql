-- ============================================================================
-- UNDO for login-codes.sql
--
-- Puts the sign-in checks back to their plain form: exact code match, no pause
-- after wrong codes (unlimited guesses again), and a replaced (old) code stops
-- working at once. Removes the pause list and the console's "lift a pause"
-- function. It changes no company data and no code.
-- (The updated guide-ops-fix.sql / app-messages.sql stay; with the plain checks
--  they behave exactly as before login-codes.sql.)
-- ============================================================================

create or replace function public._app_code_match(x jsonb, p_code text) returns boolean
  language sql stable as $f$ select coalesce(p_code,'') <> '' and coalesce(x->>'code','') = p_code $f$;
create or replace function public._app_login_gate(p_key text) returns jsonb
  language sql stable as $f$ select null::jsonb $f$;
create or replace function public._app_login_fail(p_key text, p_code text, p_err jsonb) returns jsonb
  language sql as $f$ select p_err $f$;
create or replace function public._app_login_ok(p_key text) returns void
  language sql as $f$ select $f$;
alter function public._app_login_gate(text) security invoker;
alter function public._app_login_fail(text,text,jsonb) security invoker;
alter function public._app_login_ok(text) security invoker;
revoke execute on function public._app_code_match(jsonb,text)       from public, anon, authenticated;
revoke execute on function public._app_login_gate(text)             from public, anon, authenticated;
revoke execute on function public._app_login_fail(text,text,jsonb)  from public, anon, authenticated;
revoke execute on function public._app_login_ok(text)               from public, anon, authenticated;

drop function if exists public.clear_app_login_lock(text);
drop table if exists public.app_login_fails;
