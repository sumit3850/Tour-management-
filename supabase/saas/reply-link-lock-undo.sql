-- ============================================================================
-- UNDO for reply-link-lock.sql (run in Supabase → SQL Editor).
--
-- What it changes, in plain words: it puts back the number-only lookup
-- get_reservation_public(p_rid) exactly as it was before (from the copy
-- reply-link-lock.sql kept), callable by anyone again, and removes the
-- code-checked lookup. The reply page of build 420 then falls back to the old
-- lookup by itself. It changes no company data and no record.
-- If no copy was kept (the old lookup did not exist), it only removes the new one.
-- ============================================================================

do $$
declare d text;
begin
  d := (select def from public.reply_link_lock_backup order by saved_at limit 1);
  if d is not null and to_regprocedure('public.get_reservation_public(text)') is null then
    execute d;
    execute 'grant execute on function public.get_reservation_public(text) to anon, authenticated';
  end if;
end $$;
drop function if exists public.get_reservation_public(text, text, text);

-- Report: should show the old lookup back (when a copy was kept).
select case when to_regprocedure('public.get_reservation_public(text)') is not null then 'old lookup back' else 'no old lookup (none was kept)' end as reply_link_undo,
       case when to_regprocedure('public.get_reservation_public(text,text,text)') is null then 'code-checked lookup removed' else 'CODE-CHECKED LOOKUP STILL THERE' end as new_lookup;
-- The copy table stays (it holds only the old function's text); to remove it after
-- a successful undo: drop table public.reply_link_lock_backup;
