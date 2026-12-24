-- UNDO of records-lock.sql (stage 2, part B). Browsers may again upload a
-- whole cloud copy (the earlier guards still apply). No data is touched.
drop trigger if exists workspace_ab_records_only on public.workspaces;
drop function if exists public.workspace_records_only();
