-- ============================================================================
-- Daily cloud snapshots of every company's data — run ONCE in the SQL Editor.
-- Idempotent. Needs schema.sql (workspaces, orgs, org_members) and the
-- pg_cron extension (Database → Extensions → enable "pg_cron").
--
--   * every night at 21:00 UTC (02:30 IST) the `workspaces` blob of every
--     company is copied into workspace_snapshots
--   * 45 days of snapshots are kept
--   * the console lists a company's own snapshots under Settings → Backup &
--     restore and can restore one (or take one on demand)
-- ============================================================================

create table if not exists workspace_snapshots (
  id         uuid primary key default gen_random_uuid(),
  workspace  text not null,
  taken_at   timestamptz not null default now(),
  note       text,
  data       jsonb not null
);
create index if not exists workspace_snapshots_ws_idx on workspace_snapshots (workspace, taken_at desc);
alter table workspace_snapshots enable row level security;
revoke all on table workspace_snapshots from anon, authenticated;

-- copy every blob; prune anything older than 45 days
create or replace function public.snapshot_all_workspaces(p_note text default 'daily')
returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  insert into workspace_snapshots (workspace, note, data)
    select w.id, p_note, w.data from workspaces w
     where w.data is not null and w.id not like 'sub_%';
  get diagnostics n = row_count;
  delete from workspace_snapshots where taken_at < now() - interval '45 days';
  return n;
end; $$;
revoke all on function public.snapshot_all_workspaces(text) from public, anon, authenticated;

-- the signed-in company's own snapshots (newest first)
create or replace function public.list_snapshots()
returns jsonb language plpgsql security definer set search_path = public stable as $$
declare ws text; out jsonb;
begin
  ws := public.my_workspace_slug();
  if ws is null then return '[]'::jsonb; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'taken_at', s.taken_at, 'note', s.note,
            'bytes', pg_column_size(s.data)) order by s.taken_at desc), '[]'::jsonb)
    into out from workspace_snapshots s where s.workspace = ws;
  return out;
end; $$;
revoke all on function public.list_snapshots() from public, anon;
grant execute on function public.list_snapshots() to authenticated;

create or replace function public.get_snapshot(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public stable as $$
declare ws text; d jsonb;
begin
  ws := public.my_workspace_slug();
  if ws is null then return null; end if;
  select s.data into d from workspace_snapshots s where s.id = p_id and s.workspace = ws;
  return d;
end; $$;
revoke all on function public.get_snapshot(uuid) from public, anon;
grant execute on function public.get_snapshot(uuid) to authenticated;

-- a snapshot on demand (before a risky change)
create or replace function public.take_snapshot(p_note text default 'manual')
returns boolean language plpgsql security definer set search_path = public as $$
declare ws text;
begin
  ws := public.my_workspace_slug();
  if ws is null then return false; end if;
  insert into workspace_snapshots (workspace, note, data)
    select w.id, coalesce(p_note,'manual'), w.data from workspaces w where w.id = ws and w.data is not null;
  return found;
end; $$;
revoke all on function public.take_snapshot(text) from public, anon;
grant execute on function public.take_snapshot(text) to authenticated;

-- nightly job (pg_cron). Re-running this file replaces the job.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'ieo-nightly-snapshot';
    perform cron.schedule('ieo-nightly-snapshot', '0 21 * * *', $j$ select public.snapshot_all_workspaces('daily') $j$);
  else
    raise notice 'pg_cron is not enabled: enable it under Database → Extensions, then run this file again.';
  end if;
end $$;
