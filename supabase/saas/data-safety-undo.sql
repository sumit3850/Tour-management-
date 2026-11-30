-- UNDO of data-safety.sql — removes the guard triggers only.
-- The history table, its kept versions and the restore function stay, so
-- nothing is lost by running this.
drop trigger if exists workspace_guard_upd on public.workspaces;
drop trigger if exists workspace_guard_del on public.workspaces;
