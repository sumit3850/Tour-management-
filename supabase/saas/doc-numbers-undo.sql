-- ============================================================================
-- UNDO for doc-numbers.sql (build 413) — run in Supabase → SQL Editor.
--
-- Removes the number-check function and its list of reserved numbers. No invoice,
-- quotation or other record is touched. Consoles on build 413+ then go back to
-- numbering from the device's own folder, as builds up to 412 do.
-- ============================================================================

drop function if exists public.claim_doc_number(text, text, text, text);
drop table if exists public.doc_number_claims;

select 'removed' as doc_number_check;
