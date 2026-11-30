-- ============================================================================
-- Per-record sync, workspace-scoped — run ONCE in the SaaS project's SQL Editor.
-- Idempotent. Needs schema.sql (orgs / org_members) to have been run before.
--
-- WHY
--   Until now every company's data travelled as ONE JSON blob in `workspaces`.
--   Two devices saving in the same hour overwrote each other (last writer wins),
--   and the per-record ieo_* tables could not be used by the console because
--   they were not scoped to a company.
--
-- WHAT THIS DOES
--   * every ieo_* table gets a `workspace` column and a (workspace, id) key
--   * row-level security lets a signed-in user read / write only the rows of
--     the company they belong to (same rule as the `workspaces` blob)
--   * two new tables: ieo_invoice_log (saved invoices) and ieo_profit_logs
--     (saved cost based analyses), so documents are records too
--   * the console then syncs record by record: a change on one device merges
--     with the other device's changes instead of replacing them
--
--   Settings (rate cards, billing, policies) still travel in the blob.
-- ============================================================================

do $$
declare
  t text;
  one_ws text;
  n_orgs int;
begin
  select count(*) into n_orgs from orgs;
  select workspace into one_ws from orgs order by created_at asc limit 1;

  foreach t in array array[
    'ieo_tours','ieo_bookings','ieo_customers','ieo_accommodations','ieo_acc_bookings',
    'ieo_leads','ieo_vehicles','ieo_drivers','ieo_ops','ieo_external_guides',
    'ieo_reservations','ieo_operators','ieo_quotation_log','ieo_invoice_log',
    'ieo_profit_logs','ieo_trip_logs'] loop

    execute format('create table if not exists %I (id text not null, workspace text, data jsonb, updated_at timestamptz default now())', t);
    execute format('alter table %I add column if not exists workspace text', t);
    execute format('alter table %I add column if not exists updated_at timestamptz default now()', t);

    -- rows written before this migration belong to the only company there was
    if n_orgs = 1 and one_ws is not null then
      execute format('update %I set workspace = %L where workspace is null', t, one_ws);
    end if;
    execute format('update %I set workspace = ''legacy'' where workspace is null', t);
    execute format('alter table %I alter column workspace set not null', t);

    -- key by (workspace, id): the same id may exist at two companies
    execute format('alter table %I drop constraint if exists %I', t, t || '_pkey');
    execute format('alter table %I add primary key (workspace, id)', t);
    execute format('create index if not exists %I on %I (workspace)', t || '_ws_idx', t);

    -- a company sees only its own rows
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists "team full access" on %I', t);
    execute format('drop policy if exists "org members access their records" on %I', t);
    execute format($p$create policy "org members access their records" on %I for all to authenticated
      using (workspace in (select o.workspace from orgs o join org_members m on m.org_id = o.id where m.user_id = auth.uid()))
      with check (workspace in (select o.workspace from orgs o join org_members m on m.org_id = o.id where m.user_id = auth.uid()))$p$, t);
    execute format('revoke all on table %I from anon', t);
    execute format('grant select, insert, update, delete on table %I to authenticated', t);
  end loop;
end $$;
