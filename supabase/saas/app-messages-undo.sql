-- ============================================================================
-- UNDO for app-messages.sql (build 412) — run in Supabase → SQL Editor.
--
-- Puts the two "submit a form" rules back exactly as schema.sql and fix-inbox.sql
-- made them, and removes the two checking functions and the one-row settings
-- table. Messages already stored (including "sub_v_" ones) are kept as they are.
-- After this, consoles on build 412+ go back to applying every message by itself,
-- as builds 410/411 do, and the apps go back to plain inserts.
-- ============================================================================

drop policy if exists "public can submit forms" on public.workspaces;
create policy "public can submit forms" on public.workspaces for insert to anon
  with check (id like 'sub\_%' escape '\');
drop policy if exists "signed-in users can submit forms" on public.workspaces;
create policy "signed-in users can submit forms" on public.workspaces for insert to authenticated
  with check (id like 'sub\_%' escape '\');

drop function if exists public.submit_reservation_reply(text, text, text, text, text);
drop function if exists public.submit_app_message(text, text, jsonb);
drop function if exists public.app_message_check_since();
drop table if exists public.app_msg_settings;

select 'removed' as app_message_check;
