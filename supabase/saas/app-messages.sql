-- ============================================================================
-- CHECKED APP MESSAGES (build 412) — run once in Supabase → SQL Editor.
-- Undo: app-messages-undo.sql
--
-- What it changes, in plain words:
--   * Guide and driver apps can send their status updates and trip logs through a
--     new function that first checks the guide's or driver's phone number and code
--     (the same check as signing in) and that the operation is theirs. Messages that
--     pass are stored under ids starting "sub_v_" ("checked").
--   * Reservation reply pages opened from a link that carries the reservation's
--     secret code can send the reply through a second function that checks that code
--     (the reservation stores only a fingerprint of the code).
--   * Nobody else can create a "sub_v_" row: the two public "submit a form" rules are
--     made stricter so plain inserts can no longer use that prefix. Every other form
--     (registrations, website leads, feedback) is accepted exactly as before.
--   * A one-row table records when this file was installed. Consoles on build 412 or
--     later then apply only checked messages by themselves; unchecked ones wait in the
--     Inbox for the owner to Apply or Dismiss.
-- It does not change, move or delete any existing row, and it does not touch the
-- company cloud copy.
-- ============================================================================

create table if not exists public.app_msg_settings (
  id int primary key default 1 check (id = 1),
  installed_at timestamptz not null default now()
);
alter table public.app_msg_settings enable row level security;
revoke all on table public.app_msg_settings from public, anon, authenticated;
insert into public.app_msg_settings (id) values (1) on conflict (id) do nothing;

-- When checking started (the console reads this; returns nothing before install).
create or replace function public.app_message_check_since()
returns timestamptz
language sql stable security definer set search_path = public as $$
  select installed_at from public.app_msg_settings where id = 1
$$;
revoke all on function public.app_message_check_since() from public, anon;
grant execute on function public.app_message_check_since() to authenticated;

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

-- A guide's or driver's status update / trip log / trip-delete request, checked.
create or replace function public.submit_app_message(p_phone text, p_code text, p_rec jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  ph text; w record; who jsonb; kind text; wsid text; ws jsonb; nm text; typ text; mid text;
  opid text; op jsonb; d jsonb; rec jsonb; lk jsonb;
begin
  if p_rec is null or jsonb_typeof(p_rec) <> 'object' then return jsonb_build_object('ok',false,'error','bad_message'); end if;
  if pg_column_size(p_rec) > 20000 then return jsonb_build_object('ok',false,'error','too_big'); end if;
  typ := p_rec->>'type';
  if typ is null or typ not in ('op_status_update','driver_trip_log','driver_trip_delete') then
    return jsonb_build_object('ok',false,'error','bad_type');
  end if;
  mid := p_rec->>'id';
  if mid is null or mid !~ '^S[0-9A-Za-z]{6,40}$' then return jsonb_build_object('ok',false,'error','bad_id'); end if;
  ph := regexp_replace(coalesce(p_phone,''),'\D','','g');
  if length(ph) < 6 or coalesce(p_code,'') = '' then return jsonb_build_object('ok',false,'error','no_match'); end if;
  lk := _app_login_gate(right(ph,10)); if lk is not null then return jsonb_build_object('ok',false) || lk; end if;

  -- find the person exactly as guide_login / driver_login do (last 10 digits + code)
  for w in select x.id, x.data from public.workspaces x
            where x.id not like 'sub\_%' escape '\' and x.id <> 'ieo_submissions'
              and (x.id = 'island-explorer' or exists (select 1 from orgs o where o.workspace = x.id))
            order by (x.id = 'island-explorer') desc, x.updated_at desc loop
    who := (select jsonb_build_object('name', g->>'name') from jsonb_array_elements(coalesce(w.data->'externalGuides','[]'::jsonb)) g
             where right(regexp_replace(coalesce(g->>'phone',''),'\D','','g'),10) = right(ph,10) and _app_code_match(g, p_code) limit 1);
    if who is not null then kind := 'guide'; end if;
    if who is null then
      who := (select jsonb_build_object('name', g->>'name') from jsonb_array_elements(coalesce(w.data->'operators','[]'::jsonb)) g
               where right(regexp_replace(coalesce(g->>'phone',''),'\D','','g'),10) = right(ph,10) and _app_code_match(g, p_code)
                 and lower(coalesce(g->>'role','')) = 'guide' limit 1);
      if who is not null then kind := 'guide'; end if;
    end if;
    if who is null then
      who := (select jsonb_build_object('name', g->>'name') from jsonb_array_elements(coalesce(w.data->'drivers','[]'::jsonb)) g
               where right(regexp_replace(coalesce(g->>'phone',''),'\D','','g'),10) = right(ph,10) and _app_code_match(g, p_code) limit 1);
      if who is not null then kind := 'driver'; end if;
    end if;
    if who is null then
      who := (select jsonb_build_object('name', g->>'name') from jsonb_array_elements(coalesce(w.data->'operators','[]'::jsonb)) g
               where right(regexp_replace(coalesce(g->>'phone',''),'\D','','g'),10) = right(ph,10) and _app_code_match(g, p_code)
                 and lower(coalesce(g->>'role','')) = 'driver' limit 1);
      if who is not null then kind := 'driver'; end if;
    end if;
    if who is not null then wsid := w.id; ws := w.data; exit; end if;
  end loop;
  if who is null then return _app_login_fail(right(ph,10), p_code, jsonb_build_object('ok',false,'error','no_match')); end if;
  perform _app_login_ok(right(ph,10));
  nm := who->>'name';
  d := coalesce(p_rec->'data','{}'::jsonb);
  if jsonb_typeof(d) <> 'object' then return jsonb_build_object('ok',false,'error','bad_message'); end if;

  if typ = 'op_status_update' then
    opid := d->>'opId';
    op := (select x from jsonb_array_elements(coalesce(ws->'ops','[]'::jsonb)) x where x->>'id' = opid limit 1);
    if op is null then return jsonb_build_object('ok',false,'error','unknown_operation'); end if;
    if kind = 'guide' then
      if not (lower(trim(coalesce(op->>'guide',''))) = lower(trim(nm))
              or exists (select 1 from jsonb_array_elements(coalesce(op->'guides','[]'::jsonb)) g where lower(trim(coalesce(g->>'name',''))) = lower(trim(nm)))) then
        return jsonb_build_object('ok',false,'error','not_your_operation');
      end if;
      d := (d - 'driver' - 'segKey') || jsonb_build_object('guide', nm);
    else
      if not (lower(trim(coalesce(op->>'driver',''))) = lower(trim(nm))
              or exists (select 1 from jsonb_array_elements(coalesce(op->'legs','[]'::jsonb)) l where lower(trim(coalesce(l->>'driver',''))) = lower(trim(nm)))) then
        return jsonb_build_object('ok',false,'error','not_your_operation');
      end if;
      d := (d - 'guide') || jsonb_build_object('driver', nm);
    end if;
  elsif kind <> 'driver' then
    return jsonb_build_object('ok',false,'error','drivers_only');
  end if;

  rec := (p_rec - 'verified' - 'verifiedBy' - '_rowid')
         || jsonb_build_object('name', nm, 'workspace', wsid, 'data', d, 'verified', true, 'verifiedBy', kind);
  insert into public.workspaces (id, data, updated_at) values ('sub_v_' || mid, rec, now())
    on conflict (id) do nothing;
  return jsonb_build_object('ok', true, 'id', 'sub_v_' || mid);
end;
$$;
revoke all on function public.submit_app_message(text, text, jsonb) from public;
grant execute on function public.submit_app_message(text, text, jsonb) to anon, authenticated;

-- A reply from a reservation link that carries the reservation's secret code.
create or replace function public.submit_reservation_reply(p_ws text, p_rid text, p_token text, p_response text, p_by text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare ws jsonb; r jsonb; mid text; wsid text; rec jsonb; nowt timestamptz := clock_timestamp();
begin
  if coalesce(p_response,'') not in ('review','accepted','declined') then return jsonb_build_object('ok',false,'error','bad_response'); end if;
  if length(coalesce(p_token,'')) < 12 then return jsonb_build_object('ok',false,'error','no_match'); end if;
  wsid := coalesce(nullif(p_ws,''),'island-explorer');
  ws := (select data from public.workspaces where id = wsid and data ? 'tours');
  if ws is null then return jsonb_build_object('ok',false,'error','no_match'); end if;
  -- the reservation keeps only a fingerprint (SHA-256) of its link code, never the code itself
  r := (select x from jsonb_array_elements(coalesce(ws->'reservations','[]'::jsonb)) x
         where x->>'id' = p_rid
           and (coalesce(x->>'tokenHash','') = encode(sha256(convert_to(p_token,'UTF8')),'hex')
                -- build 420: a link sent earlier from another device keeps working
                or (jsonb_typeof(x->'tokenHashes') = 'array' and x->'tokenHashes' ? encode(sha256(convert_to(p_token,'UTF8')),'hex')))
         limit 1);
  if r is null then return jsonb_build_object('ok',false,'error','no_match'); end if;
  mid := 'S' || floor(extract(epoch from nowt) * 1000)::bigint || lpad(floor(random() * 100000)::int::text, 5, '0');
  rec := jsonb_build_object('id', mid, 'type', 'reservation_response', 'status', 'new',
           'name', left(coalesce(p_by,''), 120),
           'created_at', to_char(nowt at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
           'workspace', wsid, 'verified', true, 'verifiedBy', 'link',
           'data', jsonb_build_object('rid', p_rid, 'response', p_response, 'by', left(coalesce(p_by,''), 120)));
  insert into public.workspaces (id, data, updated_at) values ('sub_v_' || mid, rec, nowt);
  return jsonb_build_object('ok', true, 'id', 'sub_v_' || mid);
end;
$$;
revoke all on function public.submit_reservation_reply(text, text, text, text, text) from public;
grant execute on function public.submit_reservation_reply(text, text, text, text, text) to anon, authenticated;

-- Plain inserts may no longer use the "checked" prefix (stricter; everything else unchanged).
drop policy if exists "public can submit forms" on public.workspaces;
create policy "public can submit forms" on public.workspaces for insert to anon
  with check (id like 'sub\_%' escape '\' and id not like 'sub\_v\_%' escape '\');
drop policy if exists "signed-in users can submit forms" on public.workspaces;
create policy "signed-in users can submit forms" on public.workspaces for insert to authenticated
  with check (id like 'sub\_%' escape '\' and id not like 'sub\_v\_%' escape '\');

-- Report: should say installed, with the time.
select 'installed' as app_message_check, installed_at from public.app_msg_settings;
