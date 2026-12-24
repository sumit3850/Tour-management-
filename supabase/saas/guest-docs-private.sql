-- ============================================================================
-- GUEST PASSPORT / ID FILES OPEN ONLY AFTER SIGN-IN — not run yet.
-- Run it only after build 409c is live (409c opens these files with a sign-in
-- link; an older console would show an error instead of the file).
-- First run guest-docs-check.sql and send Claude its rows.
-- Safe to run more than once. Undo: guest-docs-private-undo.sql
--
-- Where the files are: the public forms (register.html — guest registration and
-- the "interest" form) save passport / ID / photo files in the Storage folder
-- (bucket) `uploads`, under forms/. Until 24 Dec 2026 `uploads` was Public, so
-- anyone with a file's address could open it. The owner switched it to private
-- that day (about 13:45 IST); since then the console cannot open these files
-- until this file is run and build 409c is live.
--
-- What it changes, in plain words:
--  1. `uploads` is (or stays) private, so a file's public address does not work.
--     No file is moved, renamed or deleted, and no record is changed.
--  2. A signed-in member of an approved company can open a file only if it is
--     that company's own:
--     - new uploads (build 409c): files in the company's folder forms/<company>/;
--     - older files directly in forms/: a file belongs to Island Explorer if any
--       Island Explorer record or form message contains its address, so only
--       Island Explorer's team can open it, even if another company copies the
--       address into its own records; any other file belongs to the one company
--       whose records contain it.
--     Logins of other registered companies, and logins with no company, open
--     none of Island Explorer's files. The console opens a file with a link that
--     works for 10 minutes.
--  3. The forms can still add files under forms/. Without signing in nobody can
--     list, open, replace or delete files in `uploads`.
--  4. Any older Storage rule for `uploads` that let people read, replace or
--     delete files there is removed. An exact copy of each removed rule is kept
--     in the table storage_rules_backup, and the undo puts them back.
--  It stops without changing anything if a Storage rule lets everyone read
--  every folder (then tell Claude).
-- ============================================================================

do $$
declare p record;
begin
  for p in select policyname from pg_policies
            where schemaname = 'storage' and tablename = 'objects'
              and cmd in ('SELECT','ALL')
              and roles && array['anon','public','authenticated']::name[]
              and coalesce(qual, '') not ilike '%bucket_id%'
  loop
    raise exception 'Stopped, nothing was changed: the Storage rule "%" lets people read files in every folder. Send this message to Claude.', p.policyname;
  end loop;
end $$;

-- 4) keep a copy of each rule that is removed, then remove it
create table if not exists public.storage_rules_backup (
  policyname text primary key,
  cmd        text,
  roles      text[],
  permissive text,
  qual       text,
  with_check text,
  removed_at timestamptz default now()
);
alter table public.storage_rules_backup enable row level security;
revoke all on table public.storage_rules_backup from public, anon, authenticated;

do $$
declare p record;
begin
  for p in select * from pg_policies
            where schemaname = 'storage' and tablename = 'objects'
              and cmd in ('SELECT','ALL','UPDATE','DELETE')
              and (coalesce(qual, '') ilike '%''uploads''%' or coalesce(with_check, '') ilike '%''uploads''%')
              and policyname not in ('members open their company guest documents')
  loop
    insert into public.storage_rules_backup (policyname, cmd, roles, permissive, qual, with_check)
    values (p.policyname, p.cmd, p.roles::text[], p.permissive, p.qual, p.with_check)
    on conflict (policyname) do nothing;
    execute format('drop policy %I on storage.objects', p.policyname);
  end loop;
end $$;

-- 1) the folder becomes private
update storage.buckets set public = false where id = 'uploads';

-- 3) the forms may add files under forms/ (add only)
drop policy if exists "forms upload guest documents" on storage.objects;
create policy "forms upload guest documents" on storage.objects
  for insert to anon, authenticated
  with check (bucket_id = 'uploads' and (storage.foldername(name))[1] = 'forms');

-- 2) a company's signed-in team opens its own guests' files
-- Whose older file (directly in forms/) is it? True only for the caller's own company.
create or replace function public._guest_file_is_mine(p_name text) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare me text := public.my_workspace_slug(); owner text; n int;
begin
  if me is null or coalesce(p_name, '') = '' then return false; end if;
  if exists (select 1 from public.workspaces w
              where (w.id in ('island-explorer', 'ieo_submissions')
                     or (w.id like 'sub\_%' escape '\' and coalesce(w.data->>'workspace', 'island-explorer') = 'island-explorer'))
                and strpos(w.data::text, p_name) > 0) then
    owner := 'island-explorer';
  else
    select count(distinct c), min(c) into n, owner
      from (select case when w.id like 'sub\_%' escape '\' then w.data->>'workspace' else w.id end as c
              from public.workspaces w
             where w.id <> 'ieo_submissions' and strpos(w.data::text, p_name) > 0) s
     where c is not null;
    if n <> 1 then owner := null; end if;
  end if;
  return owner is not null and owner = me;
end $$;
revoke all on function public._guest_file_is_mine(text) from public, anon;
grant execute on function public._guest_file_is_mine(text) to authenticated;

drop policy if exists "members open their company guest documents" on storage.objects;
create policy "members open their company guest documents" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'uploads'
    and public.my_workspace_slug() is not null
    and (storage.foldername(objects.name))[1] = 'forms'
    and (
      (storage.foldername(objects.name))[2] = public.my_workspace_slug()
      or (
        coalesce(array_length(storage.foldername(objects.name), 1), 0) = 1
        and public._guest_file_is_mine(objects.name)
      )
    )
  );

-- ---- Check (read only) ------------------------------------------------------
select 'bucket uploads' as what, case when public then 'PUBLIC (not fixed)' else 'private (fixed)' end as detail
  from storage.buckets where id = 'uploads'
union all
select 'rule kept for uploads', policyname || ' (' || cmd || ')'
  from pg_policies where schemaname = 'storage' and tablename = 'objects'
   and (coalesce(qual, '') ilike '%''uploads''%' or coalesce(with_check, '') ilike '%''uploads''%')
union all
select 'rule removed (copy kept)', policyname || ' (' || cmd || ')' from public.storage_rules_backup;
