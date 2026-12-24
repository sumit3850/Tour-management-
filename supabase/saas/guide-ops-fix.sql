-- ============================================================================
-- GUIDE / DRIVER APP FIX — run once on the SaaS project (Supabase Studio > SQL Editor).
--
-- Problem: the SaaS migration (schema.sql) locked the old per-record mirror
-- tables (ieo_ops, ieo_external_guides, ieo_drivers, …). The console can no
-- longer write to them, so they froze at the migration date — but guide_login,
-- driver_login and driver_trips still READ them first whenever they exist, so
-- guides and drivers were served that frozen copy: no new tours, no operation
-- filed under an additional guide, nothing changed since the migration.
--
-- Phone numbers match on their last 10 digits, so a stored '+91 …' or a typed
-- country code never blocks a sign-in.
-- (Written with `var := (select …)` assignments rather than `select … into var`:
--  the Supabase SQL editor's auto-RLS helper mistakes the latter for CREATE TABLE
--  and injects an ALTER TABLE into the function body, breaking it.)
-- Fix: the three login functions now read ONLY the live workspace blob (the one
-- thing the console writes), find the guide / driver across every company's
-- workspace row by phone + code, and return that workspace id so the apps tag
-- their status updates correctly. Idempotent — safe to re-run.
-- Undo: guide-ops-fix-undo.sql (puts the three sign-in functions back as they
-- were before build 419; run login-codes-undo.sql first if that file was run).
-- ============================================================================

-- Which workspace rows may serve a login: rows registered to a company, plus
-- the original island-explorer row; never inbox submissions.
create or replace function public._login_workspaces()
returns table(id text, data jsonb)
language sql security definer set search_path = public as $$
  select w.id, w.data from workspaces w
   where w.id not like 'sub\_%' escape '\'
     and w.id <> 'ieo_submissions'
     and (w.id = 'island-explorer' or exists (select 1 from orgs o where o.workspace = w.id))
   order by (w.id = 'island-explorer') desc, w.updated_at desc;
$$;
-- Only the login functions below (which run as the database owner) may use this list.
-- A new function can be called by anyone through the public API unless this is revoked,
-- and this one returns every company's full data. Revoked by the owner on 24 Dec 2026
-- (see login-workspaces-revoke.sql); kept here so re-running this file never reopens it.
revoke execute on function public._login_workspaces() from public, anon, authenticated;

-- ---- Sign-in checks, plugged in (login-codes.sql) ---------------------------
-- The sign-in functions below check a code and record a wrong one through four
-- small helpers. Here they are created in their plain form (exact code match, no
-- limit on tries) ONLY if they do not exist yet; login-codes.sql replaces them
-- with the stricter form (a pause after repeated wrong codes, an old code still
-- accepted for a short time after it was replaced). Re-running this file never
-- replaces the stricter form.
do $$
begin
  if to_regprocedure('public._app_code_match(jsonb,text)') is null then
    create function public._app_code_match(x jsonb, p_code text) returns boolean
      language sql stable as $f$ select coalesce(p_code,'') <> '' and coalesce(x->>'code','') = p_code $f$;
  end if;
  if to_regprocedure('public._app_login_gate(text)') is null then
    create function public._app_login_gate(p_key text) returns jsonb
      language sql stable as $f$ select null::jsonb $f$;
  end if;
  if to_regprocedure('public._app_login_fail(text,text,jsonb)') is null then
    create function public._app_login_fail(p_key text, p_code text, p_err jsonb) returns jsonb
      language sql as $f$ select p_err $f$;
  end if;
  if to_regprocedure('public._app_login_ok(text)') is null then
    create function public._app_login_ok(p_key text) returns void
      language sql as $f$ select $f$;
  end if;
end $$;
revoke execute on function public._app_code_match(jsonb,text)       from public, anon, authenticated;
revoke execute on function public._app_login_gate(text)             from public, anon, authenticated;
revoke execute on function public._app_login_fail(text,text,jsonb)  from public, anon, authenticated;
revoke execute on function public._app_login_ok(text)               from public, anon, authenticated;

create or replace function public.guide_login(p_phone text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  w record; ws jsonb; wsid text; g jsonb; gname text; ops jsonb; vehs jsonb; drvs jsonb; ph text; lk jsonb;
begin
  ph := regexp_replace(coalesce(p_phone,''),'\D','','g');
  if length(ph) < 4 or coalesce(p_code,'') = '' then return jsonb_build_object('error','no_match'); end if;
  lk := _app_login_gate(right(ph,10)); if lk is not null then return lk; end if;
  for w in select * from _login_workspaces() loop
    g := (select (x - 'documents' - 'idDoc' - 'licenseDoc' - 'prevCode' - 'prevCodeUntil') from jsonb_array_elements(coalesce(w.data->'externalGuides','[]'::jsonb)) x
     where right(regexp_replace(coalesce(x->>'phone',''),'\D','','g'),10) = right(ph,10)
       and _app_code_match(x, p_code)
     limit 1);
    if g is null then
      g := (select jsonb_build_object('name',x->>'name','phone',x->>'phone','code',x->>'code') from jsonb_array_elements(coalesce(w.data->'operators','[]'::jsonb)) x
       where right(regexp_replace(coalesce(x->>'phone',''),'\D','','g'),10) = right(ph,10)
         and _app_code_match(x, p_code)
         and lower(coalesce(x->>'role','')) = 'guide'
       limit 1);
    end if;
    if g is not null then ws := w.data; wsid := w.id; exit; end if;
  end loop;
  if g is null then return _app_login_fail(right(ph,10), p_code, jsonb_build_object('error','no_match')); end if;
  perform _app_login_ok(right(ph,10));
  gname := lower(trim(g->>'name'));
  -- Every operation filed under this guide (the console files one copy per
  -- guide on the job), plus any older record that lists them as an extra guide.
  ops := (select coalesce(jsonb_agg(o),'[]'::jsonb) from jsonb_array_elements(coalesce(ws->'ops','[]'::jsonb)) o
   where lower(trim(coalesce(o->>'guide',''))) = gname
      or (coalesce(o->>'shadowOf','') = ''
          and exists (select 1 from jsonb_array_elements(coalesce(o->'guides','[]'::jsonb)) gg
                       where lower(trim(coalesce(gg->>'name',''))) = gname)
          and not exists (select 1 from jsonb_array_elements(coalesce(ws->'ops','[]'::jsonb)) sh
                           where sh->>'shadowOf' = o->>'id' and lower(trim(coalesce(sh->>'guide',''))) = gname)));
  vehs := (select coalesce(jsonb_agg(jsonb_build_object('name',v->>'name','reg',v->>'reg','driver',v->>'driver')),'[]'::jsonb) from jsonb_array_elements(coalesce(ws->'vehicles','[]'::jsonb)) v
   where lower(trim(coalesce(v->>'name',''))) in (
      select lower(trim(coalesce(x->>'veh',''))) from jsonb_array_elements(ops) x
      union
      select lower(trim(coalesce(l->>'veh',''))) from jsonb_array_elements(ops) x, jsonb_array_elements(coalesce(x->'legs','[]'::jsonb)) l));
  drvs := (select coalesce(jsonb_agg(jsonb_build_object('name',d->>'name','phone',d->>'phone')),'[]'::jsonb) from jsonb_array_elements(coalesce(ws->'drivers','[]'::jsonb)) d
   where lower(trim(coalesce(d->>'name',''))) in (
      select lower(trim(coalesce(x->>'driver',''))) from jsonb_array_elements(ops) x
      union
      select lower(trim(coalesce(l->>'driver',''))) from jsonb_array_elements(ops) x, jsonb_array_elements(coalesce(x->'legs','[]'::jsonb)) l));
  return jsonb_build_object('guide',g,'ops',ops,'vehicles',vehs,'drivers',drvs,'workspace',wsid);
end;
$$;
grant execute on function public.guide_login(text,text) to anon, authenticated;

create or replace function public.driver_login(p_phone text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  w record; ws jsonb; wsid text; d jsonb; dname text; ops jsonb; vehs jsonb; ph text; lk jsonb;
begin
  ph := regexp_replace(coalesce(p_phone,''),'\D','','g');
  if length(ph) < 4 or coalesce(p_code,'') = '' then return jsonb_build_object('error','no_match'); end if;
  lk := _app_login_gate(right(ph,10)); if lk is not null then return lk; end if;
  for w in select * from _login_workspaces() loop
    d := (select (x - 'documents' - 'idDoc' - 'licenseDoc' - 'prevCode' - 'prevCodeUntil') from jsonb_array_elements(coalesce(w.data->'drivers','[]'::jsonb)) x
     where right(regexp_replace(coalesce(x->>'phone',''),'\D','','g'),10) = right(ph,10)
       and _app_code_match(x, p_code)
     limit 1);
    if d is null then
      d := (select jsonb_build_object('name',x->>'name','phone',x->>'phone','code',x->>'code','veh','') from jsonb_array_elements(coalesce(w.data->'operators','[]'::jsonb)) x
       where right(regexp_replace(coalesce(x->>'phone',''),'\D','','g'),10) = right(ph,10)
         and _app_code_match(x, p_code)
         and lower(coalesce(x->>'role','')) = 'driver'
       limit 1);
    end if;
    if d is not null then ws := w.data; wsid := w.id; exit; end if;
  end loop;
  if d is null then return _app_login_fail(right(ph,10), p_code, jsonb_build_object('error','no_match')); end if;
  perform _app_login_ok(right(ph,10));
  dname := lower(trim(d->>'name'));
  ops := (select coalesce(jsonb_agg(o),'[]'::jsonb) from jsonb_array_elements(coalesce(ws->'ops','[]'::jsonb)) o
   where coalesce(o->>'shadowOf','') = ''
     and (lower(trim(coalesce(o->>'driver',''))) = dname
          or exists (select 1 from jsonb_array_elements(coalesce(o->'legs','[]'::jsonb)) l where lower(trim(coalesce(l->>'driver',''))) = dname)));
  vehs := (select coalesce(jsonb_agg(jsonb_build_object('name',v->>'name','reg',v->>'reg')),'[]'::jsonb) from jsonb_array_elements(coalesce(ws->'vehicles','[]'::jsonb)) v
   where lower(trim(coalesce(v->>'driver',''))) = dname);
  return jsonb_build_object('driver',d,'ops',ops,'vehicles',vehs,'workspace',wsid);
end;
$$;
grant execute on function public.driver_login(text,text) to anon, authenticated;

create or replace function public.driver_trips(p_phone text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  w record; ws jsonb; d jsonb; dname text; trips jsonb; ph text; lk jsonb;
begin
  ph := regexp_replace(coalesce(p_phone,''),'\D','','g');
  if length(ph) < 4 or coalesce(p_code,'') = '' then return jsonb_build_object('error','no_match'); end if;
  lk := _app_login_gate(right(ph,10)); if lk is not null then return lk; end if;
  for w in select * from _login_workspaces() loop
    d := (select x from jsonb_array_elements(coalesce(w.data->'drivers','[]'::jsonb)) x
     where right(regexp_replace(coalesce(x->>'phone',''),'\D','','g'),10) = right(ph,10) and _app_code_match(x, p_code) limit 1);
    if d is null then
      d := (select jsonb_build_object('name',x->>'name','phone',x->>'phone','code',x->>'code') from jsonb_array_elements(coalesce(w.data->'operators','[]'::jsonb)) x
       where right(regexp_replace(coalesce(x->>'phone',''),'\D','','g'),10) = right(ph,10) and _app_code_match(x, p_code)
         and lower(coalesce(x->>'role','')) = 'driver' limit 1);
    end if;
    if d is not null then ws := w.data; exit; end if;
  end loop;
  if d is null then return _app_login_fail(right(ph,10), p_code, jsonb_build_object('error','no_match')); end if;
  perform _app_login_ok(right(ph,10));
  dname := lower(trim(d->>'name'));
  trips := (select coalesce(jsonb_agg(t),'[]'::jsonb) from jsonb_array_elements(coalesce(ws->'trips','[]'::jsonb)) t
   where lower(trim(coalesce(t->>'driver',''))) = dname);
  return jsonb_build_object('trips',trips);
end;
$$;
grant execute on function public.driver_trips(text,text) to anon, authenticated;

-- ---- Report: what each guide will now see (read this result) ---------------
select w.id as workspace,
       g->>'name' as guide,
       (select count(*) from jsonb_array_elements(coalesce(w.data->'ops','[]'::jsonb)) o
         where lower(trim(coalesce(o->>'guide',''))) = lower(trim(g->>'name'))) as operations_served
  from _login_workspaces() w, jsonb_array_elements(coalesce(w.data->'externalGuides','[]'::jsonb)) g
 order by 1, 2;
