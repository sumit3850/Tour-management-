-- UNDO of data-safety.sql — removes the guard triggers and the console's
-- backup functions only. The history table, its kept versions and the owner's
-- restore_workspace_version() (SQL Editor only) stay, so nothing is lost.
drop trigger if exists workspace_guard_upd on public.workspaces;
drop trigger if exists workspace_guard_del on public.workspaces;
drop function if exists public.restore_my_workspace_version(bigint);
drop function if exists public.snapshot_workspace();
drop policy if exists "members read their own backups" on public.workspace_history;
revoke select on table public.workspace_history from authenticated;
