-- ============================================================================
-- PRIVATE STORAGE FOR UPLOADED INVOICES (Invoices → Saved invoices → Upload).
-- Run once in Supabase → SQL Editor. Safe to re-run. It deletes nothing.
--
-- Creates a PRIVATE bucket `documents`. A signed-in member of a company can
-- add files under their own company's folder (<workspace>/...) and read files
-- in it; nobody else can, and nothing is reachable by a public link. There is
-- no update or delete permission, so a stored invoice can never be overwritten
-- or removed from the console. Files up to 10 MB: PDF, JPG, PNG, WebP.
-- Undo: supabase/saas/invoice-files-undo.sql (removes the permissions only;
-- the bucket and every stored file stay).
-- ============================================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('documents', 'documents', false, 10485760,
        array['application/pdf','image/jpeg','image/png','image/webp'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "members add their company documents" on storage.objects;
create policy "members add their company documents" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'documents'
              and (storage.foldername(name))[1] = public.my_workspace_slug());

drop policy if exists "members read their company documents" on storage.objects;
create policy "members read their company documents" on storage.objects
  for select to authenticated
  using (bucket_id = 'documents'
         and (storage.foldername(name))[1] = public.my_workspace_slug());
