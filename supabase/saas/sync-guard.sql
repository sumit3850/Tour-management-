-- ============================================================================
-- SYNC GUARD (build 406) for the console's cloud copy (the `workspaces` table).
-- Run once in Supabase → SQL Editor, AFTER build 406 is live. Safe to re-run.
-- It changes no data and deletes nothing.
--
-- What it does: a console page that is still running build 405 or older (for
-- example a tab or phone app left open for days) can no longer overwrite the
-- company's cloud copy. Those builds upload their whole copy without merging;
-- build 406 merges first and marks its uploads with "_syncv": 2. An upload from
-- the browser without that mark is refused with a message asking to reload the
-- page. The cloud copy stays as it was.
--
-- Not affected: form submissions (rows without a tours list), the owner's
-- restore of a kept version (it sets allow_shrink first), and anything run from
-- the SQL Editor or a server function (no browser sign-in role).
-- Undo: supabase/saas/sync-guard-undo.sql
-- ============================================================================

create or replace function public.workspace_syncv_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  role_name text;
  v text;
begin
  if OLD.data is not distinct from NEW.data then
    return NEW;                                   -- settings-only change
  end if;
  if not (OLD.data ? 'tours') then
    return NEW;                                   -- form rows are not company cloud copies
  end if;
  if coalesce(NEW.allow_shrink, false) then
    return NEW;                                   -- the owner's restore of a kept version
  end if;
  role_name := coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '');
  if role_name not in ('anon', 'authenticated') then
    return NEW;                                   -- SQL Editor / server functions
  end if;
  v := NEW.data ->> '_syncv';
  if v is null or v !~ '^[0-9]+$' or v::int < 2 then
    raise exception 'Sync guard: this console page is out of date. Reload the page (it then runs build 406 or later) and try again. The cloud copy is unchanged.';
  end if;
  return NEW;
end $$;

-- "aa" so it runs before workspace_guard_upd (which clears allow_shrink)
drop trigger if exists workspace_aa_syncv on public.workspaces;
create trigger workspace_aa_syncv before update on public.workspaces
  for each row execute function public.workspace_syncv_guard();
