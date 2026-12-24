-- ============================================================================
-- UNDO for guest-docs-private.sql
-- Makes the `uploads` Storage folder public again (every file opens again by
-- its address, without signing in), puts back each Storage rule the fix removed
-- (exact copies from storage_rules_backup), and removes the two rules (and the
-- helper function) the fix added. No file and no record is changed. Build 409c keeps working after this.
-- ============================================================================
do $$
declare b record;
begin
  if to_regclass('public.storage_rules_backup') is not null then
    for b in select * from public.storage_rules_backup loop
      execute format('drop policy if exists %I on storage.objects', b.policyname);
      execute format('create policy %I on storage.objects as %s for %s to %s %s %s',
        b.policyname, b.permissive, b.cmd,
        (select string_agg(case when r = 'public' then 'public' else quote_ident(r) end, ', ') from unnest(b.roles) r),
        case when b.qual is not null then 'using (' || b.qual || ')' else '' end,
        case when b.with_check is not null then 'with check (' || b.with_check || ')' else '' end);
    end loop;
  end if;
end $$;

drop policy if exists "members open their company guest documents" on storage.objects;
drop policy if exists "forms upload guest documents" on storage.objects;
drop function if exists public._guest_file_is_mine(text);
update storage.buckets set public = true where id = 'uploads';
drop table if exists public.storage_rules_backup;
