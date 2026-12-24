-- ============================================================================
-- UNDO for org-join-lock.sql — WARNING: THIS REOPENS THE DANGER.
--
-- It puts back the three old rules (any signed-in account may add itself to any
-- company; create a company row; edit its own company row, including the
-- workspace it points at) and the old signup step that lets a new account take
-- over a company with no owner. It removes the invite functions and the invite
-- list (open invites stop working; people who already joined keep their access).
-- It changes no company, member, workspace or form row.
-- ============================================================================

drop policy if exists "user creates own org" on orgs;
create policy "user creates own org" on orgs for insert to authenticated
  with check (owner_id = auth.uid() and status = 'pending');

drop policy if exists "owner updates own profile" on orgs;
create policy "owner updates own profile" on orgs for update to authenticated
  using (owner_id = auth.uid())
  with check (owner_id = auth.uid() and status = (select status from orgs o where o.id = orgs.id));

drop policy if exists "create own membership" on org_members;
create policy "create own membership" on org_members for insert to authenticated
  with check (user_id = auth.uid());

-- The signup step as it was (copied from schema.sql before this change).
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare md jsonb; ws text; oid uuid;
begin
  -- If an org was pre-created for this email (e.g. seeded/migrated by the owner)
  -- and has no owner yet, CLAIM it instead of creating a duplicate: link the new
  -- user as owner and keep the pre-filled company profile as-is.
  select id into oid from orgs where lower(email) = lower(new.email) and owner_id is null limit 1;
  if oid is not null then
    update orgs set owner_id = new.id where id = oid;
    insert into org_members (org_id, user_id, role) values (oid, new.id, 'owner')
      on conflict do nothing;
    return new;
  end if;

  md := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  if coalesce(md->>'company','') = '' then return new; end if;      -- non-company signups: ignore
  ws := trim(both '-' from regexp_replace(lower(md->>'company'), '[^a-z0-9]+', '-', 'g'));
  if ws = '' then ws := 'org'; end if;
  ws := left(ws, 40) || '-' || substr(md5(new.id::text), 1, 4);
  insert into orgs (workspace, company, username, cin, contact_person, phone, email,
                    website, address, domain, logo_url, status, owner_id)
    values (ws, md->>'company', md->>'username', md->>'cin', md->>'contact_person',
            md->>'phone', new.email, md->>'website', md->>'address', md->>'domain',
            md->>'logo_url', 'pending', new.id)
    returning id into oid;
  insert into org_members (org_id, user_id, role) values (oid, new.id, 'owner');
  return new;
end; $$;

drop function if exists public.create_org_invite(text,int);
drop function if exists public.accept_org_invite(text);
drop function if exists public.list_org_team();
drop function if exists public.cancel_org_invite(text);
drop function if exists public.remove_org_member(uuid);
drop function if exists public._owned_org();
drop table if exists public.org_invites;
