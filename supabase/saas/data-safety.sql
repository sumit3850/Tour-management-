-- ============================================================================
-- DATA SAFETY GUARD for the console's cloud copy (the `workspaces` table).
-- Run once in Supabase → SQL Editor. Safe to re-run. It deletes nothing.
--
-- Rule 1 — nothing is ever lost: before any change to a company's cloud copy,
--          the previous version is kept in `workspace_history` (not reachable
--          from the browser). Versions are kept for 60 days; within six hours of
--          each other only the newest is kept unless the record counts changed.
-- Rule 2 — no client can shrink the data: a save that would drop tours,
--          bookings, customers, operations, quotations, invoices, cost analyses
--          or leads below half of what the cloud copy holds (when it holds
--          three or more) is refused with a clear error, whatever the console
--          build says. Deleting records one by one in the console still works.
--          The owner can lift the rule for ONE save by setting allow_shrink.
-- Rule 3 — a company's cloud copy row cannot be deleted through the API.
-- To go back to an earlier version: see restore_workspace_version at the end.
-- Rule 4 — the console's Settings → Data & backups page lists the kept versions
--          (members of the company only), keeps a manual copy on "Back up now",
--          and lets the company owner restore one (the current copy is kept first).
-- Undo: supabase/saas/data-safety-undo.sql (keeps the history table).
-- ============================================================================

alter table public.workspaces add column if not exists allow_shrink boolean not null default false;

create table if not exists public.workspace_history (
  id          bigserial primary key,
  workspace_id text        not null,
  data        jsonb       not null,
  updated_at  timestamptz,
  saved_at    timestamptz not null default now(),
  counts      jsonb       not null,
  kind        text        not null default 'auto',   -- auto | manual | before-restore
  bytes       integer
);
alter table public.workspace_history add column if not exists kind  text not null default 'auto';
alter table public.workspace_history add column if not exists bytes integer;
create index if not exists workspace_history_ws_saved on public.workspace_history (workspace_id, saved_at desc);
alter table public.workspace_history enable row level security;
revoke all on table public.workspace_history from anon, authenticated;

create or replace function public.workspace_counts(d jsonb) returns jsonb
language sql immutable as $$
  select jsonb_build_object(
    'tours',        jsonb_array_length(coalesce(case when jsonb_typeof(d->'tours')='array' then d->'tours' end,'[]'::jsonb)),
    'bookings',     jsonb_array_length(coalesce(case when jsonb_typeof(d->'bookings')='array' then d->'bookings' end,'[]'::jsonb)),
    'customers',    jsonb_array_length(coalesce(case when jsonb_typeof(d->'customers')='array' then d->'customers' end,'[]'::jsonb)),
    'ops',          jsonb_array_length(coalesce(case when jsonb_typeof(d->'ops')='array' then d->'ops' end,'[]'::jsonb)),
    'quotationLog', jsonb_array_length(coalesce(case when jsonb_typeof(d->'quotationLog')='array' then d->'quotationLog' end,'[]'::jsonb)),
    'invoiceLog',   jsonb_array_length(coalesce(case when jsonb_typeof(d->'invoiceLog')='array' then d->'invoiceLog' end,'[]'::jsonb)),
    'profitLogs',   jsonb_array_length(coalesce(case when jsonb_typeof(d->'profitLogs')='array' then d->'profitLogs' end,'[]'::jsonb)),
    'leads',        jsonb_array_length(coalesce(case when jsonb_typeof(d->'leads')='array' then d->'leads' end,'[]'::jsonb)))
$$;

create or replace function public.workspace_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  k text; old_n int; new_n int;
  oldc jsonb; newc jsonb; last_saved timestamptz; last_counts jsonb;
begin
  if TG_OP = 'DELETE' then
    if OLD.data ? 'tours' then
      raise exception 'Data guard: the cloud copy of workspace % cannot be deleted through the API.', OLD.id;
    end if;
    return OLD;
  end if;

  if OLD.data is not distinct from NEW.data then
    return NEW;  -- a settings-only change (e.g. the owner setting allow_shrink) passes untouched
  end if;

  -- only company cloud copies (they carry a tours list); form rows are skipped
  if not (OLD.data ? 'tours') then
    return NEW;
  end if;

  oldc := public.workspace_counts(OLD.data);
  newc := public.workspace_counts(NEW.data);

  -- Rule 1: keep the previous version
  select saved_at, counts into last_saved, last_counts
    from public.workspace_history where workspace_id = OLD.id and kind = 'auto' order by saved_at desc limit 1;
  if last_saved is null or last_saved < now() - interval '6 hours' or last_counts is distinct from oldc then
    insert into public.workspace_history (workspace_id, data, updated_at, counts, kind, bytes)
      values (OLD.id, OLD.data, OLD.updated_at, oldc, 'auto', pg_column_size(OLD.data));
  else
    update public.workspace_history set data = OLD.data, updated_at = OLD.updated_at, saved_at = now(), counts = oldc, bytes = pg_column_size(OLD.data)
      where id = (select id from public.workspace_history where workspace_id = OLD.id and kind = 'auto' order by saved_at desc limit 1);
  end if;
  delete from public.workspace_history where workspace_id = OLD.id and saved_at < now() - interval '60 days';

  -- Rule 2: refuse a save that shrinks a list
  if not coalesce(NEW.allow_shrink, false) then
    for k in select jsonb_object_keys(oldc) loop
      old_n := (oldc ->> k)::int;
      new_n := (newc ->> k)::int;
      if old_n >= 3 and new_n < ceil(old_n / 2.0) then
        raise exception 'Data guard: this save was refused because % would drop from % to % records. The cloud copy is unchanged. Delete records one at a time in the console, or (owner only) set allow_shrink = true on the workspace row for one save.', k, old_n, new_n;
      end if;
    end loop;
  end if;

  NEW.allow_shrink := false;  -- the permission is for one save only
  return NEW;
end $$;

drop trigger if exists workspace_guard_upd on public.workspaces;
create trigger workspace_guard_upd before update on public.workspaces
  for each row execute function public.workspace_guard();
drop trigger if exists workspace_guard_del on public.workspaces;
create trigger workspace_guard_del before delete on public.workspaces
  for each row execute function public.workspace_guard();

-- ---------------------------------------------------------------------------
-- Owner tools (run in the SQL Editor; not callable from the browser)
-- ---------------------------------------------------------------------------
-- List the kept versions of the Island Explorer cloud copy:
--   select id, saved_at, updated_at, counts from public.workspace_history
--     where workspace_id = 'island-explorer' order by saved_at desc;
-- Put one back (the current copy is kept in the history first):
--   select public.restore_workspace_version(<id from the list above>);
create or replace function public.restore_workspace_version(p_id bigint) returns text
language plpgsql security definer set search_path = public as $$
declare h record;
begin
  select * into h from public.workspace_history where id = p_id;
  if h is null then return 'no such version'; end if;
  insert into public.workspace_history (workspace_id, data, updated_at, counts, kind, bytes)
    select w.id, w.data, w.updated_at, public.workspace_counts(w.data), 'before-restore', pg_column_size(w.data)
      from public.workspaces w where w.id = h.workspace_id;
  update public.workspaces set allow_shrink = true where id = h.workspace_id;
  update public.workspaces set data = h.data, updated_at = now() where id = h.workspace_id;
  return 'restored ' || h.workspace_id || ' to the version saved ' || h.saved_at::text || ' with counts ' || h.counts::text;
end $$;
revoke all on function public.restore_workspace_version(bigint) from public, anon, authenticated;
revoke all on function public.workspace_counts(jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Console access (Settings → Data & backups). Signed-in members of a company
-- see only their own company's versions; Back up now keeps a manual copy;
-- Restore is for the company owner and keeps the current copy first.
-- ---------------------------------------------------------------------------
grant select on table public.workspace_history to authenticated;
drop policy if exists "members read their own backups" on public.workspace_history;
create policy "members read their own backups" on public.workspace_history
  for select to authenticated using (workspace_id = public.my_workspace_slug());

create or replace function public.snapshot_workspace() returns bigint
language plpgsql security definer set search_path = public as $$
declare ws text; nid bigint;
begin
  ws := public.my_workspace_slug();
  if ws is null then raise exception 'Not a member of an approved company.'; end if;
  insert into public.workspace_history (workspace_id, data, updated_at, counts, kind, bytes)
    select w.id, w.data, w.updated_at, public.workspace_counts(w.data), 'manual', pg_column_size(w.data)
      from public.workspaces w where w.id = ws
    returning id into nid;
  return nid;
end $$;
revoke all on function public.snapshot_workspace() from public, anon;
grant execute on function public.snapshot_workspace() to authenticated;

create or replace function public.restore_my_workspace_version(p_id bigint) returns text
language plpgsql security definer set search_path = public as $$
declare ws text; h record;
begin
  ws := public.my_workspace_slug();
  if ws is null then raise exception 'Not a member of an approved company.'; end if;
  if not exists (select 1 from orgs o where o.workspace = ws and o.owner_id = auth.uid()) then
    raise exception 'Only the company owner can restore a backup.';
  end if;
  select * into h from public.workspace_history where id = p_id and workspace_id = ws;
  if h is null then raise exception 'No such backup for your company.'; end if;
  return public.restore_workspace_version(p_id);
end $$;
revoke all on function public.restore_my_workspace_version(bigint) from public, anon;
grant execute on function public.restore_my_workspace_version(bigint) to authenticated;
