-- UNDO of records-save.sql (stage 2, part A). Removes the save-one-record
-- function. No data is touched. Run records-lock-undo.sql FIRST if the lock
-- (records-lock.sql) is on, or no browser could save at all.
-- After this, build 408 falls back to its earlier way of saving.
drop function if exists public.ws_save_changes(text, jsonb);
drop function if exists public.ws_find(jsonb, jsonb);
drop function if exists public.ws_find_id(jsonb, text);
