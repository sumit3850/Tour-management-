-- UNDO of sync-guard.sql — removes the sync guard trigger and its function.
-- Nothing else changes; data-safety.sql (history and shrink guard) stays.
drop trigger if exists workspace_aa_syncv on public.workspaces;
drop function if exists public.workspace_syncv_guard();
