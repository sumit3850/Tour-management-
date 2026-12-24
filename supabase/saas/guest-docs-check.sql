-- ============================================================================
-- CHECK ONLY (reads, changes nothing): the `uploads` Storage folder, where the
-- public forms save guest passport / ID / photo files.
-- Run in Supabase -> SQL Editor and send Claude the rows it shows.
-- It lists no file names and no guest data: only folder names, counts and rules.
--   what = bucket          -> each Storage folder and whether it is public
--   what = uploads folder  -> what is inside `uploads`, counted by first folder
--   what = rule            -> every Storage rule; "removed by the fix" marks the
--                             rules guest-docs-private.sql would take away
--                             (they are kept in a backup table for its undo)
--   what = STOP            -> guest-docs-private.sql would stop without changing
--                             anything because of this rule; tell Claude
-- ============================================================================
select 'bucket' as what, id as name, case when public then 'PUBLIC' else 'private' end as detail
  from storage.buckets
union all
select 'uploads folder', split_part(name, '/', 1),
       count(*) || ' files, ' || min(created_at)::date || ' to ' || max(created_at)::date
  from storage.objects where bucket_id = 'uploads' group by split_part(name, '/', 1)
union all
select case when cmd in ('SELECT','ALL') and roles && array['anon','public','authenticated']::name[]
                 and coalesce(qual, '') not ilike '%bucket_id%' then 'STOP' else 'rule' end,
       policyname,
       cmd || ' for ' || array_to_string(roles, ',')
         || case when cmd in ('SELECT','ALL','UPDATE','DELETE')
                  and (coalesce(qual, '') ilike '%''uploads''%' or coalesce(with_check, '') ilike '%''uploads''%')
                  and policyname not in ('members open their company guest documents')
                 then '  -- removed by the fix' else '' end
         || ' | ' || coalesce(qual, '') || coalesce(' | check: ' || with_check, '')
  from pg_policies where schemaname = 'storage' and tablename = 'objects'
order by 1, 2;
