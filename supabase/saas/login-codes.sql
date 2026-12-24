-- ============================================================================
-- GUIDE AND DRIVER APP CODES: A PAUSE AFTER WRONG CODES — not run yet.
-- Run in Supabase Studio > SQL Editor AFTER guide-ops-fix.sql has been run again
-- (it was updated; this file checks that and stops with a message if not).
-- If build 412's app-messages.sql was already run, run that file again first too.
-- Safe to run more than once. Undo: login-codes-undo.sql
--
-- What it changes, in plain words:
--  * After 5 different wrong codes for one phone number within 24 hours, sign-in
--    for that number pauses for 15 minutes. Each further different wrong code
--    doubles the pause (30 min, 1 h, 2 h …, at most 24 h). During a pause even the
--    right code is refused, so the pause cannot be used to keep guessing. A
--    correct sign-in clears the count.
--  * The same wrong code typed or sent again is not counted again, so a phone
--    that still has an old code saved cannot lock its owner out.
--  * When the owner gives someone a new code in the console, the old code keeps
--    working until the date the console stores with it (14 days). An app that
--    signs in with the old code in that time is given the new code and keeps it,
--    so people who open their app need to do nothing. After that date, the old
--    code gets the answer "your code has changed" (and is not counted as a guess).
--  * The same rules apply to the guide app, the driver app, the driver trip list
--    and build 412's checked messages, with one shared count per phone number.
--  * A signed-in console user can lift a pause for a phone number of one of their
--    own guides, drivers or team (button in the console).
--  * A new table app_login_fails holds, per phone number, only: the number of
--    different wrong codes, when counting started, the pause end, and short
--    fingerprints (not the codes) of the last 20 wrong codes. Rows older than
--    two days with no active pause are removed by the next wrong sign-in.
-- It changes no company data and no existing code.
-- ============================================================================

do $$
begin
  if position('_app_code_match' in coalesce((select prosrc from pg_proc where oid = to_regprocedure('public.guide_login(text,text)')),'')) = 0 then
    raise exception 'First run guide-ops-fix.sql again (it was updated), then run this file.';
  end if;
  if to_regprocedure('public.submit_app_message(text,text,jsonb)') is not null
     and position('_app_code_match' in (select prosrc from pg_proc where oid = to_regprocedure('public.submit_app_message(text,text,jsonb)'))) = 0 then
    raise exception 'First run app-messages.sql again (it was updated), then run this file.';
  end if;
end $$;

create table if not exists public.app_login_fails (
  phone10      text primary key,           -- last 10 digits of the phone number typed
  fails        int not null default 0,     -- different wrong codes since first_at
  first_at     timestamptz not null default now(),
  locked_until timestamptz,
  bad          text[] not null default '{}'  -- 16-character fingerprints of recent wrong codes
);
alter table public.app_login_fails enable row level security;  -- no policies: only the functions use it
revoke all on table public.app_login_fails from anon, authenticated;

-- A code matches the current one, or the previous one until its end date.
create or replace function public._app_code_match(x jsonb, p_code text) returns boolean
language sql stable as $f$
  select coalesce(p_code,'') <> ''
     and (coalesce(x->>'code','') = p_code
          or (coalesce(x->>'prevCode','') = p_code
              and coalesce(x->>'prevCodeUntil','') ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}'
              and (x->>'prevCodeUntil')::timestamptz > now()))
$f$;

-- Is sign-in paused for this number?
create or replace function public._app_login_gate(p_key text) returns jsonb
language sql stable security definer set search_path = public as $f$
  select jsonb_build_object('error','locked','until',locked_until)
    from app_login_fails where phone10 = p_key and locked_until > now()
$f$;

-- Record a wrong code and say what to tell the app.
create or replace function public._app_login_fail(p_key text, p_code text, p_err jsonb) returns jsonb
language plpgsql security definer set search_path = public as $f$
declare r app_login_fails%rowtype; h text; found_row boolean;
begin
  -- an old code that was replaced: say so, never count it
  if coalesce(p_code,'') <> '' and exists (
       select 1 from _login_workspaces() w,
              lateral (select x from jsonb_array_elements(coalesce(w.data->'externalGuides','[]'::jsonb)) x
                       union all select x from jsonb_array_elements(coalesce(w.data->'drivers','[]'::jsonb)) x
                       union all select x from jsonb_array_elements(coalesce(w.data->'operators','[]'::jsonb)) x) t
        where right(regexp_replace(coalesce(t.x->>'phone',''),'\D','','g'),10) = p_key
          and coalesce(t.x->>'prevCode','') = p_code) then
    return p_err || jsonb_build_object('error','code_changed');
  end if;
  h := left(encode(sha256(convert_to(coalesce(p_code,''),'UTF8')),'hex'),16);
  delete from app_login_fails where first_at < now() - interval '2 days' and coalesce(locked_until, first_at) < now() - interval '1 day';
  select * into r from app_login_fails where phone10 = p_key for update;
  found_row := found;
  if not found_row then
    insert into app_login_fails (phone10, fails, first_at, bad) values (p_key, 1, now(), array[h]);
    return p_err || jsonb_build_object('tries_left', 4);
  end if;
  if r.first_at < now() - interval '24 hours' and coalesce(r.locked_until, r.first_at) < now() then
    r.fails := 0; r.bad := '{}'; r.first_at := now(); r.locked_until := null;
  end if;
  if not (h = any(r.bad)) then
    r.fails := r.fails + 1;
    r.bad := (array[h] || r.bad)[1:20];
    if r.fails >= 5 then
      r.locked_until := now() + least(interval '15 minutes' * power(2, r.fails - 5), interval '24 hours');
    end if;
  end if;
  update app_login_fails set fails = r.fails, first_at = r.first_at, bad = r.bad, locked_until = r.locked_until
   where phone10 = p_key;
  if r.locked_until > now() then return p_err || jsonb_build_object('error','locked','until',r.locked_until); end if;
  return p_err || jsonb_build_object('tries_left', greatest(0, 5 - r.fails));
end $f$;

-- A right code clears the count.
create or replace function public._app_login_ok(p_key text) returns void
language sql security definer set search_path = public as $f$
  delete from app_login_fails where phone10 = p_key
$f$;

revoke execute on function public._app_code_match(jsonb,text)       from public, anon, authenticated;
revoke execute on function public._app_login_gate(text)             from public, anon, authenticated;
revoke execute on function public._app_login_fail(text,text,jsonb)  from public, anon, authenticated;
revoke execute on function public._app_login_ok(text)               from public, anon, authenticated;

-- Console button: lift a pause for one of your own guides, drivers or team.
create or replace function public.clear_app_login_lock(p_phone text) returns jsonb
language plpgsql security definer set search_path = public as $f$
declare k text := right(regexp_replace(coalesce(p_phone,''),'\D','','g'),10); ws text := my_workspace_slug(); n int;
begin
  if ws is null then return jsonb_build_object('error','not_member'); end if;
  if length(k) < 6 then return jsonb_build_object('error','bad_phone'); end if;
  if not exists (
       select 1 from workspaces w,
              lateral (select x from jsonb_array_elements(coalesce(w.data->'externalGuides','[]'::jsonb)) x
                       union all select x from jsonb_array_elements(coalesce(w.data->'drivers','[]'::jsonb)) x
                       union all select x from jsonb_array_elements(coalesce(w.data->'operators','[]'::jsonb)) x) t
        where w.id = ws and right(regexp_replace(coalesce(t.x->>'phone',''),'\D','','g'),10) = k) then
    return jsonb_build_object('error','not_your_team');
  end if;
  -- A number that is also on another company's list cannot be unpaused from any console:
  -- otherwise a company could add someone else's number to its own list and lift the pause
  -- again and again while guessing that person's code. The pause still ends by itself.
  if exists (
       select 1 from workspaces w,
              lateral (select x from jsonb_array_elements(coalesce(w.data->'externalGuides','[]'::jsonb)) x
                       union all select x from jsonb_array_elements(coalesce(w.data->'drivers','[]'::jsonb)) x
                       union all select x from jsonb_array_elements(coalesce(w.data->'operators','[]'::jsonb)) x) t
        where w.id <> ws and w.id not like 'sub\_%' escape '\' and w.id <> 'ieo_submissions'
          and right(regexp_replace(coalesce(t.x->>'phone',''),'\D','','g'),10) = k) then
    return jsonb_build_object('error','other_company');
  end if;
  delete from app_login_fails where phone10 = k;
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'was_paused', n > 0);
end $f$;
revoke execute on function public.clear_app_login_lock(text) from public, anon;
grant  execute on function public.clear_app_login_lock(text) to authenticated;

-- ---- Check (read only): phone numbers with wrong codes right now --------------
select phone10, fails, first_at, locked_until from public.app_login_fails order by first_at desc;
