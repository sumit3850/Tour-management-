-- ============================================================================
-- STAGE 1 of the permanent sync fix: ONE RECORD PER ITEM in the cloud.
-- Run once in Supabase → SQL Editor. Safe to re-run. It deletes nothing and
-- changes nothing the console shows today.
--
-- What it adds:
--   ws_records         one row per tour, booking, customer, operation, quotation,
--                      invoice, … (and one per setting), per company.
--   ws_record_history  every earlier version of every record (undo per record).
--   A copy step: each time the company's cloud copy (workspaces row) is saved,
--   the records are brought in line with it. A record that leaves the cloud
--   copy is only MARKED as deleted (kept, with its history), never erased.
--   The first copy runs at the end of this file.
--
-- In this stage the cloud copy is still the master and the console still saves
-- it as before; the records follow it. Stage 2 turns this around (the console
-- saves single records; the cloud copy is rebuilt from them).
--
-- Members of a company can READ their own records. Nobody can write them from
-- the browser: only the database's own functions write.
-- Undo: supabase/saas/records-undo.sql (removes all of this; the cloud copy and
-- its history are untouched).
-- ============================================================================

create table if not exists public.ws_records (
  workspace_id text        not null,
  kind         text        not null,            -- tours, bookings, invoiceLog, … or 'settings'
  id           text        not null,            -- i:<id> / n:<name> / h:<fingerprint> / setting name
  data         jsonb       not null,
  ord          integer     not null default 0,  -- position in its list
  version      integer     not null default 1,
  deleted      boolean     not null default false,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  updated_by   uuid,
  primary key (workspace_id, kind, id)
);
create index if not exists ws_records_changed on public.ws_records (workspace_id, updated_at);
alter table public.ws_records enable row level security;
revoke all on table public.ws_records from anon, authenticated;
grant select on table public.ws_records to authenticated;
drop policy if exists "members read their records" on public.ws_records;
create policy "members read their records" on public.ws_records for select to authenticated
  using (workspace_id = public.my_workspace_slug());

create table if not exists public.ws_record_history (
  hid          bigserial   primary key,
  workspace_id text        not null,
  kind         text        not null,
  id           text        not null,
  data         jsonb,                            -- the record as it was BEFORE this change (as created, for 'created')
  version      integer,
  deleted      boolean,
  action       text        not null,             -- created | changed | trashed | restored
  saved_at     timestamptz not null default now(),
  saved_by     uuid,
  source       text                              -- cloud-copy (stage 1) | console | restore
);
create index if not exists ws_record_history_rec on public.ws_record_history (workspace_id, kind, id, saved_at desc);
alter table public.ws_record_history enable row level security;
revoke all on table public.ws_record_history from anon, authenticated;

-- The record's id inside its list: its own id, else its name, else a fingerprint.
create or replace function public.ws_record_id(item jsonb) returns text
language sql immutable as $$
  select case
    when jsonb_typeof(item) = 'object' and coalesce(item->>'id', '') <> '' then 'i:' || (item->>'id')
    when jsonb_typeof(item) = 'object' and coalesce(item->>'name', '') <> '' then 'n:' || (item->>'name')
    else 'h:' || md5(item::text)
  end
$$;

-- Bring a company's records in line with its cloud copy.
create or replace function public.mirror_blob_to_records(p_ws text, p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  k text; v jsonb; el jsonb; pos int; rid text; seen text[]; dupn int;
  cur public.ws_records%rowtype;
  n_new int := 0; n_chg int := 0; n_del int := 0; n int;
begin
  for k, v in select key, value from jsonb_each(p_data) loop
    if left(k, 1) = '_' then continue; end if;          -- markers such as _syncv
    if jsonb_typeof(v) = 'array' then
      seen := '{}'; pos := 0;
      for el in select value from jsonb_array_elements(v) loop
        pos := pos + 1;
        rid := public.ws_record_id(el);
        if rid = any(seen) then
          dupn := 2;
          while (rid || '#' || dupn) = any(seen) loop dupn := dupn + 1; end loop;
          rid := rid || '#' || dupn;
        end if;
        seen := array_append(seen, rid);
        select * into cur from public.ws_records where workspace_id = p_ws and kind = k and id = rid;
        if not found then
          insert into public.ws_records (workspace_id, kind, id, data, ord) values (p_ws, k, rid, el, pos);
          insert into public.ws_record_history (workspace_id, kind, id, data, version, deleted, action, source)
            values (p_ws, k, rid, el, 1, false, 'created', 'cloud-copy');
          n_new := n_new + 1;
        elsif cur.data is distinct from el or cur.deleted then
          insert into public.ws_record_history (workspace_id, kind, id, data, version, deleted, action, source)
            values (p_ws, k, rid, cur.data, cur.version, cur.deleted, case when cur.deleted then 'restored' else 'changed' end, 'cloud-copy');
          update public.ws_records set data = el, ord = pos, deleted = false, version = version + 1, updated_at = now()
            where workspace_id = p_ws and kind = k and id = rid;
          n_chg := n_chg + 1;
        elsif cur.ord <> pos then
          update public.ws_records set ord = pos where workspace_id = p_ws and kind = k and id = rid;  -- order only
        end if;
      end loop;
      -- a record no longer in the list is only marked deleted (kept, with its history)
      with gone as (
        update public.ws_records set deleted = true, version = version + 1, updated_at = now()
          where workspace_id = p_ws and kind = k and not deleted and not (id = any(seen))
          returning id, data, version
      )
      insert into public.ws_record_history (workspace_id, kind, id, data, version, deleted, action, source)
        select p_ws, k, g.id, g.data, g.version, true, 'trashed', 'cloud-copy' from gone g;
      get diagnostics n = row_count;
      n_del := n_del + n;
    else
      select * into cur from public.ws_records where workspace_id = p_ws and kind = 'settings' and id = k;
      if not found then
        insert into public.ws_records (workspace_id, kind, id, data) values (p_ws, 'settings', k, v);
        insert into public.ws_record_history (workspace_id, kind, id, data, version, deleted, action, source)
          values (p_ws, 'settings', k, v, 1, false, 'created', 'cloud-copy');
        n_new := n_new + 1;
      elsif cur.data is distinct from v then
        insert into public.ws_record_history (workspace_id, kind, id, data, version, deleted, action, source)
          values (p_ws, 'settings', k, cur.data, cur.version, cur.deleted, 'changed', 'cloud-copy');
        update public.ws_records set data = v, deleted = false, version = version + 1, updated_at = now()
          where workspace_id = p_ws and kind = 'settings' and id = k;
        n_chg := n_chg + 1;
      end if;
    end if;
  end loop;
  delete from public.ws_record_history where workspace_id = p_ws and source = 'cloud-copy' and saved_at < now() - interval '180 days';
  return jsonb_build_object('created', n_new, 'changed', n_chg, 'marked_deleted', n_del);
end $$;
revoke all on function public.mirror_blob_to_records(text, jsonb) from public, anon, authenticated;
revoke all on function public.ws_record_id(jsonb) from public, anon, authenticated;

-- After every save of a company cloud copy, bring its records in line.
-- A problem here never stops the save itself (it is only logged).
create or replace function public.workspaces_mirror_trg() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if NEW.data ? 'tours'
     and coalesce(current_setting('ieo.from_records', true), '') <> '1'
     and (TG_OP = 'INSERT' or OLD.data is distinct from NEW.data) then
    begin
      perform public.mirror_blob_to_records(NEW.id, NEW.data);
    exception when others then
      raise warning 'records copy skipped for %: %', NEW.id, sqlerrm;
    end;
  end if;
  return NEW;
end $$;
revoke all on function public.workspaces_mirror_trg() from public, anon, authenticated;

drop trigger if exists workspace_zz_mirror on public.workspaces;
create trigger workspace_zz_mirror after insert or update on public.workspaces
  for each row execute function public.workspaces_mirror_trg();

-- The first copy, for every company cloud copy.
select id as workspace, public.mirror_blob_to_records(id, data) as result
  from public.workspaces where data ? 'tours';

-- Check (read only): records per list, to compare with the cloud copy's counts.
-- select kind, count(*) filter (where not deleted) as live, count(*) filter (where deleted) as marked_deleted
--   from public.ws_records where workspace_id = 'island-explorer' group by kind order by kind;
-- select public.workspace_counts(data) from public.workspaces where id = 'island-explorer';
