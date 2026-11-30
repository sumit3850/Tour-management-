-- ============================================================================
-- READ-ONLY diagnostic: where does the data still exist? Changes NOTHING.
-- Paste the whole file into Supabase → SQL Editor → Run, then copy the result
-- table (all rows) back to the person helping you.
-- ============================================================================
with blob as (
  select id as workspace, updated_at,
         jsonb_array_length(coalesce(data->'tours','[]'))        as tours,
         jsonb_array_length(coalesce(data->'bookings','[]'))     as bookings,
         jsonb_array_length(coalesce(data->'customers','[]'))    as customers,
         jsonb_array_length(coalesce(data->'invoiceLog','[]'))   as invoices,
         jsonb_array_length(coalesce(data->'quotationLog','[]')) as quotations,
         jsonb_array_length(coalesce(data->'profitLogs','[]'))   as analyses,
         pg_column_size(data) as bytes
    from workspaces where id not like 'sub_%' and data is not null
)
select '1 BLOB (main copy)' as what, workspace, updated_at::text as when_,
       tours, bookings, customers, invoices, quotations, analyses, bytes
  from blob
union all
select '2 RESCUE SNAPSHOT (older incident)', id, updated_at::text,
       jsonb_array_length(coalesce(data->'tours','[]')), jsonb_array_length(coalesce(data->'bookings','[]')),
       jsonb_array_length(coalesce(data->'customers','[]')), jsonb_array_length(coalesce(data->'invoiceLog','[]')),
       jsonb_array_length(coalesce(data->'quotationLog','[]')), jsonb_array_length(coalesce(data->'profitLogs','[]')), pg_column_size(data)
  from workspaces_rescue_snapshot
 where to_regclass('public.workspaces_rescue_snapshot') is not null and id not like 'sub_%' and data is not null
union all
select '3 NIGHTLY SNAPSHOT', workspace, taken_at::text,
       jsonb_array_length(coalesce(data->'tours','[]')), jsonb_array_length(coalesce(data->'bookings','[]')),
       jsonb_array_length(coalesce(data->'customers','[]')), jsonb_array_length(coalesce(data->'invoiceLog','[]')),
       jsonb_array_length(coalesce(data->'quotationLog','[]')), jsonb_array_length(coalesce(data->'profitLogs','[]')), pg_column_size(data)
  from workspace_snapshots
 where to_regclass('public.workspace_snapshots') is not null
union all
select '4 TABLE ieo_tours by workspace', workspace, max(updated_at)::text, count(*), null, null, null, null, null, null
  from ieo_tours where to_regclass('public.ieo_tours') is not null group by workspace
union all
select '5 TABLE ieo_bookings by workspace', workspace, max(updated_at)::text, null, count(*), null, null, null, null, null
  from ieo_bookings where to_regclass('public.ieo_bookings') is not null group by workspace
union all
select '6 TABLE ieo_profit_logs by workspace', workspace, max(updated_at)::text, null, null, null, null, null, count(*), null
  from ieo_profit_logs where to_regclass('public.ieo_profit_logs') is not null group by workspace
union all
select '7 ORGS', workspace, created_at::text, null, null, null, null, null, null, null from orgs
order by 1, 2;
