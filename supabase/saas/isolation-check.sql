-- ============================================================================
-- ISOLATION CHECK (read only — changes nothing, needs no undo)
-- ----------------------------------------------------------------------------
-- Shows, from the live database, everything that decides whether a registered
-- company (or anyone with the site's public key) can reach Island Explorer's
-- data. Run it in Supabase -> SQL Editor -> New query -> paste -> Run. Check that
-- every "login" row is you or your staff, and send Claude every other row whose
-- "result" does not start with "ok".
--
--   1. rule     every access rule on the company tables, and whether it is one
--               of the known, checked rules
--   2. table    any company table that has no access rules switched on
--   3. function any database function a visitor or another company's login can
--               call that is not on the checked list
--   4. storage  the three file folders (buckets) and their file rules
--   5. login    every login that can open Island Explorer's data (check each
--               email is yours or your staff's)
-- ============================================================================
with known_rules(name) as (values
  ('org members access their workspace'), ('org members read submissions'),
  ('org members update submissions'), ('org members delete submissions'),
  ('public can submit forms'), ('signed-in users can submit forms'),
  ('members read own org'), ('read own membership'),
  ('members read their own backups'), ('members read their records')),
old_rules(name) as (values ('create own membership'), ('user creates own org'), ('owner updates own profile'), ('anon access')),
known_storage(name) as (values
  ('logo upload'), ('logo public read'),
  ('members add their company documents'), ('members read their company documents'),
  ('forms upload guest documents'), ('members open their company guest documents')),
known_fns(name) as (values
  -- open to visitors on purpose (public forms, apps, departures board)
  ('brand_for_email'), ('get_tour_for_form'), ('get_public_departures'), ('get_public_calendar'),
  ('guide_login'), ('driver_login'), ('driver_trips'), ('submit_app_message'), ('submit_reservation_reply'),
  ('get_reservation_public'),   -- only the code-checked one (p_ws, p_rid, p_token); the number-only one is flagged
  -- check the caller's own company inside
  ('my_org'), ('my_workspace_slug'), ('is_saas_admin'), ('admin_list_orgs'), ('admin_set_org_status'),
  ('admin_delete_org'), ('admin_set_org_subscription'), ('my_lead_source'), ('rotate_lead_source_token'),
  ('set_lead_source'), ('list_payments'), ('mark_payment'), ('snapshot_workspace'),
  ('restore_my_workspace_version'), ('ws_save_changes'), ('claim_doc_number'), ('clear_app_login_lock'),
  ('create_org_invite'), ('accept_org_invite'), ('list_org_team'), ('cancel_org_invite'),
  ('remove_org_member'), ('app_message_check_since'), ('_guest_file_is_mine'))
select * from (
  -- 1. access rules on the company tables
  select 1 as n, 'rule' as what, p.tablename || ': ' || p.policyname as item,
         case when p.policyname in (select name from known_rules) then 'ok (checked rule)'
              when p.policyname = 'anon access' then 'REMOVE: lets anyone with the site key read every company''s data (drop this rule)'
              when p.policyname in (select name from old_rules) then 'REMOVE: lets any login join or change a company (org-join-lock.sql removes it)'
              else 'UNKNOWN rule (' || p.cmd || ' for ' || array_to_string(p.roles, ',') || ') — send this row to Claude' end as result
    from pg_policies p
   where p.schemaname = 'public'
  union all
  -- 2. company tables with no access rules switched on (anyone with the site key could read them)
  select 2, 'table', c.relname,
         case when c.relrowsecurity then 'ok (access rules on)'
              when has_table_privilege('anon', c.oid, 'select') or has_table_privilege('authenticated', c.oid, 'select')
                then 'STOP: no access rules and readable through the site key — send this row to Claude'
              else 'ok (not readable through the site key)' end
    from pg_class c join pg_namespace s on s.oid = c.relnamespace
   where s.nspname = 'public' and c.relkind = 'r'
  union all
  -- 3. functions a visitor or another company's login can call
  select 3, 'function', p.proname,
         case when p.proname = '_login_workspaces' then 'STOP: gives every company''s full data — run login-workspaces-revoke.sql'
              when p.proname = 'get_reservation_public' and pg_get_function_identity_arguments(p.oid) = 'p_rid text'
                then 'REMOVE: shows a reservation (guide fee, notes) to anyone who guesses its number — reply-link-lock.sql removes it'
              else 'UNKNOWN function anyone can call — send this row to Claude' end
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and p.prorettype <> 'trigger'::regtype
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))
     and (p.proname not in (select name from known_fns)
          or (p.proname = 'get_reservation_public' and pg_get_function_identity_arguments(p.oid) = 'p_rid text'))
     and (p.prosecdef or p.proname = '_login_workspaces')
  union all
  -- 4. file folders and file rules
  select 4, 'storage', 'bucket ' || b.id,
         case when b.id = 'logos' then (case when b.public then 'ok (public on purpose: logos)' else 'ok (private)' end)
              when b.public then 'PUBLIC: anyone with a file address can open it — ' || (case when b.id = 'uploads' then 'guest-docs-private.sql makes it private' else 'send this row to Claude' end)
              else 'ok (private)' end
    from storage.buckets b
  union all
  select 4, 'storage', 'file rule: ' || p.policyname,
         case when p.policyname in (select name from known_storage) then 'ok (checked rule)'
              when p.cmd = 'INSERT' then 'ok (add-only: lets files be added; nobody can open them through it)'
              else 'CHECK: ' || p.cmd || ' for ' || array_to_string(p.roles, ',') || ' — guest-docs-private.sql removes rules like this on uploads; send this row to Claude' end
    from pg_policies p
   where p.schemaname = 'storage' and p.tablename = 'objects'
  union all
  -- 5. every login that can open Island Explorer's data
  select 5, 'login', coalesce(u.email, m.user_id::text),
         'role ' || coalesce(m.role, '?') || case when m.user_id = o.owner_id then ' (owner)' else '' end
         || ' — check this is you or your staff'
    from org_members m join orgs o on o.id = m.org_id left join auth.users u on u.id = m.user_id
   where o.workspace = 'island-explorer'
) r
order by n, (result like 'ok%'), item;
