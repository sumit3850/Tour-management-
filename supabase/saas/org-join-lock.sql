-- ============================================================================
-- JOINING A COMPANY NEEDS AN INVITE FROM ITS OWNER — not run yet.
-- Run once in Supabase Studio > SQL Editor. Safe to run more than once.
-- Undo: org-join-lock-undo.sql
--
-- The danger it closes: any signed-in account (anyone can make one) could add
-- itself to any company (a row in org_members) by naming the company's id, and
-- then read and change that company's whole data. It could also create a second
-- company row pointed at a form message or the old form archive, join it, and
-- read the guest's details. And signing up with the email of a company that has
-- no owner made that account the owner.
--
-- What it changes, in plain words:
--  1. Nobody can add themselves to a company any more. The only ways in are the
--     signup step (a new company and its owner) and an invite made by the owner.
--  2. Company rows can no longer be created or edited straight from a browser.
--     No page of the console does this today. Signup creates the company inside
--     the database, and admin.html uses its own admin-only functions; both keep
--     working.
--  3. Signing up with the email of a company that has no owner no longer takes
--     that company over. (This was only for the first set-up of Island Explorer,
--     which is done.)
--  4. New: invites. The owner makes a one-time invite on team.html (optionally
--     tied to one email). It expires after 7 days and works once. The invite
--     code is never stored, only its fingerprint (SHA-256). The owner can also
--     see everyone who has access, cancel an invite and remove a team member.
--
-- It changes no data: no company, member, workspace or form row is added,
-- changed or removed. Read the check at the end: it lists who has access today.
-- ============================================================================

-- 1 + 2. Remove the rules that let a browser add members or create/edit companies.
drop policy if exists "create own membership" on org_members;
drop policy if exists "user creates own org" on orgs;
drop policy if exists "owner updates own profile" on orgs;

-- 3. The signup step, without the "take over a company with no owner" part.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare md jsonb; ws text; oid uuid;
begin
  md := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  if coalesce(md->>'company','') = '' then return new; end if;      -- staff / invite sign-ups: no company of their own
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

-- 4. Invites.
create table if not exists public.org_invites (
  code_hash  text primary key,                 -- SHA-256 of the invite code (the code itself is never stored)
  org_id     uuid not null references public.orgs(id) on delete cascade,
  email      text,                             -- if set, only this email can use it
  role       text not null default 'staff',
  created_by uuid,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  used_by    uuid,
  used_at    timestamptz
);
alter table public.org_invites enable row level security;   -- no policies: only the functions below use it
revoke all on table public.org_invites from anon, authenticated;

-- The caller's company, if they are its owner and it is approved.
create or replace function public._owned_org()
returns uuid language sql stable security definer set search_path = public as $$
  select o.id from orgs o
   where o.owner_id = auth.uid() and o.status = 'approved'
   order by o.created_at asc limit 1;
$$;
revoke execute on function public._owned_org() from public, anon, authenticated;

create or replace function public.create_org_invite(p_email text default null, p_days int default 7)
returns jsonb language plpgsql security definer set search_path = public as $$
declare oid uuid := _owned_org(); em text; code text; d int;
begin
  if oid is null then return jsonb_build_object('error','not_owner'); end if;
  em := nullif(lower(trim(coalesce(p_email,''))), '');
  if em is not null and em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then return jsonb_build_object('error','bad_email'); end if;
  if (select count(*) from org_invites where org_id = oid and used_at is null and expires_at > now()) >= 20 then
    return jsonb_build_object('error','too_many_open_invites');
  end if;
  d := least(greatest(coalesce(p_days,7),1),30);
  code := replace(gen_random_uuid()::text, '-', '');
  insert into org_invites (code_hash, org_id, email, role, created_by, expires_at)
    values (encode(sha256(convert_to(code,'UTF8')),'hex'), oid, em, 'staff', auth.uid(), now() + make_interval(days => d));
  return jsonb_build_object('ok', true, 'code', code, 'email', em, 'expires_at', now() + make_interval(days => d),
                            'company', (select company from orgs where id = oid));
end $$;

create or replace function public.accept_org_invite(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); h text; inv org_invites%rowtype; em text; co text;
begin
  if uid is null then return jsonb_build_object('error','not_signed_in'); end if;
  h := encode(sha256(convert_to(trim(coalesce(p_code,'')),'UTF8')),'hex');
  select * into inv from org_invites where code_hash = h for update;
  if inv.code_hash is null then return jsonb_build_object('error','no_invite'); end if;
  co := (select company from orgs where id = inv.org_id);
  if exists (select 1 from org_members where org_id = inv.org_id and user_id = uid) then
    return jsonb_build_object('ok', true, 'company', co, 'already', true);
  end if;
  if inv.used_at is not null then return jsonb_build_object('error','used'); end if;
  if inv.expires_at < now() then return jsonb_build_object('error','expired'); end if;
  em := lower((select email from auth.users where id = uid));
  if inv.email is not null and inv.email is distinct from em then return jsonb_build_object('error','other_email'); end if;
  if exists (select 1 from org_members where user_id = uid) then return jsonb_build_object('error','in_other_company'); end if;
  if not exists (select 1 from orgs where id = inv.org_id and status = 'approved') then return jsonb_build_object('error','company_not_active'); end if;
  insert into org_members (org_id, user_id, role) values (inv.org_id, uid, inv.role) on conflict do nothing;
  update org_invites set used_by = uid, used_at = now() where code_hash = h;
  return jsonb_build_object('ok', true, 'company', co);
end $$;

create or replace function public.list_org_team()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare oid uuid := _owned_org();
begin
  if oid is null then return jsonb_build_object('error','not_owner'); end if;
  return jsonb_build_object(
    'company', (select company from orgs where id = oid),
    'members', coalesce((select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'email', u.email, 'role', m.role,
                                 'owner', (m.user_id = o.owner_id)) order by (m.user_id = o.owner_id) desc, u.email)
                           from org_members m join orgs o on o.id = m.org_id left join auth.users u on u.id = m.user_id
                          where m.org_id = oid), '[]'::jsonb),
    'invites', coalesce((select jsonb_agg(jsonb_build_object('id', left(i.code_hash,12), 'email', i.email,
                                 'created_at', i.created_at, 'expires_at', i.expires_at) order by i.created_at desc)
                           from org_invites i where i.org_id = oid and i.used_at is null and i.expires_at > now()), '[]'::jsonb));
end $$;

create or replace function public.cancel_org_invite(p_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare oid uuid := _owned_org(); n int;
begin
  if oid is null then return jsonb_build_object('error','not_owner'); end if;
  delete from org_invites where org_id = oid and used_at is null and left(code_hash,12) = coalesce(p_id,'');
  get diagnostics n = row_count;
  return jsonb_build_object('ok', n > 0);
end $$;

create or replace function public.remove_org_member(p_user uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare oid uuid := _owned_org(); n int;
begin
  if oid is null then return jsonb_build_object('error','not_owner'); end if;
  if p_user = (select owner_id from orgs where id = oid) then return jsonb_build_object('error','is_owner'); end if;
  delete from org_members where org_id = oid and user_id = p_user;
  get diagnostics n = row_count;
  return jsonb_build_object('ok', n > 0);
end $$;

revoke execute on function public.create_org_invite(text,int) from public, anon;
revoke execute on function public.accept_org_invite(text)     from public, anon;
revoke execute on function public.list_org_team()             from public, anon;
revoke execute on function public.cancel_org_invite(text)     from public, anon;
revoke execute on function public.remove_org_member(uuid)     from public, anon;
grant  execute on function public.create_org_invite(text,int) to authenticated;
grant  execute on function public.accept_org_invite(text)     to authenticated;
grant  execute on function public.list_org_team()             to authenticated;
grant  execute on function public.cancel_org_invite(text)     to authenticated;
grant  execute on function public.remove_org_member(uuid)     to authenticated;

-- ---- Check (read only): who has access to each company today ----------------
-- Every line is one login with access. Look for any email you do not know.
select o.company, o.workspace, o.status, u.email, m.role,
       (m.user_id = o.owner_id) as is_owner
  from org_members m join orgs o on o.id = m.org_id left join auth.users u on u.id = m.user_id
 order by o.company, is_owner desc, u.email;
