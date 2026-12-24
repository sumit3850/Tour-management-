-- ============================================================================
-- STAGE 2, PART B of the permanent sync fix: NO MORE WHOLE-COPY UPLOADS.
-- Run in Supabase → SQL Editor ONLY AFTER records-save.sql has run AND every
-- device shows build 408 or later AND "Saved to cloud" has appeared on screen.
-- Safe to re-run. It deletes nothing and changes no data.
--
-- What it does: a browser can no longer replace a company's cloud copy. The
-- only way a browser can change it is records-save.sql's function, which
-- applies single records. A console page still on an older build (406, 407)
-- gets "Whole-copy saves are switched off. Reload the console" and nothing
-- is changed; after a reload it saves normally.
--
-- Still allowed: the database's own functions (one-record saves, restoring a
-- kept version, Back up now), the SQL Editor, and server jobs. A new company's
-- first upload (it has no cloud copy yet) is also still allowed.
-- Form rows (registrations, guide and driver updates) are not affected.
--
-- This only makes a guard stricter. Undo: supabase/saas/records-lock-undo.sql.
-- ============================================================================

-- Runs as the caller ON PURPOSE (no "security definer"): inside the database's own
-- functions the caller is the database owner, from a browser it is anon/authenticated.
create or replace function public.workspace_records_only() returns trigger
language plpgsql as $$
begin
  if OLD.data is distinct from NEW.data
     and OLD.data ? 'tours'
     and current_user in ('anon', 'authenticated') then
    raise exception 'Whole-copy saves are switched off. Reload the console (build 408 or later): it saves one record at a time. The cloud copy is unchanged.';
  end if;
  return NEW;
end $$;
revoke all on function public.workspace_records_only() from public, anon, authenticated;

drop trigger if exists workspace_ab_records_only on public.workspaces;
create trigger workspace_ab_records_only before update on public.workspaces
  for each row execute function public.workspace_records_only();
