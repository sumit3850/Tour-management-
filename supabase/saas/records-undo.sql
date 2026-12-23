-- UNDO of records.sql (stage 1). Removes the copy step and the record tables.
-- The company cloud copy (workspaces), its history and every other guard stay
-- exactly as they are: in stage 1 the records are only a copy of the cloud copy,
-- so nothing is lost by removing them.
drop trigger if exists workspace_zz_mirror on public.workspaces;
drop function if exists public.workspaces_mirror_trg();
drop function if exists public.mirror_blob_to_records(text, jsonb);
drop function if exists public.ws_record_id(jsonb);
drop table if exists public.ws_record_history;
drop table if exists public.ws_records;
