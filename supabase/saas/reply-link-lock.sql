-- ============================================================================
-- REPLY LINK LOCK (build 420) — run once in Supabase → SQL Editor, AFTER build 420
-- is live (its reply page asks for the request with the link's code).
--
-- Problem: the reply page (respond.html) showed a request through
-- get_reservation_public(p_rid), which anyone could call. It returns a
-- reservation's tour, dates, location, guide name, guide fee, referral and notes
-- from its number alone, and the number is "R" + the time it was made, so it can
-- be guessed.
--
-- What it changes, in plain words:
--  1. Keeps a copy of the current get_reservation_public(p_rid) (for the undo),
--     then removes it, so a number alone shows nothing.
--  2. Adds get_reservation_public(p_ws, p_rid, p_token): it shows a request only
--     to a link that carries that request's code. The company copy keeps only a
--     fingerprint (SHA-256) of each code, never the code itself. Links made from
--     build 412 on carry a code; older links show "ask for a new link".
--     It looks only in that company's own copy (not only Island Explorer's).
-- It changes no company data and no record.
-- Safe to run more than once. Undo: reply-link-lock-undo.sql
-- ============================================================================

-- 1. a copy of the old function, for the undo (only the first run saves it)
create table if not exists public.reply_link_lock_backup (
  saved_at timestamptz not null default now(),
  def      text        not null
);
alter table public.reply_link_lock_backup enable row level security;
revoke all on table public.reply_link_lock_backup from public, anon, authenticated;
insert into public.reply_link_lock_backup (def)
  select pg_get_functiondef(to_regprocedure('public.get_reservation_public(text)'))
   where to_regprocedure('public.get_reservation_public(text)') is not null
     and not exists (select 1 from public.reply_link_lock_backup);

-- 2. the request is shown only with its link code
create or replace function public.get_reservation_public(p_ws text, p_rid text, p_token text)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare ws jsonb; r jsonb; wsid text; h text;
begin
  if length(coalesce(p_token,'')) < 12 or coalesce(p_rid,'') = '' then return jsonb_build_object('error','not_found'); end if;
  wsid := coalesce(nullif(p_ws,''),'island-explorer');
  if wsid like 'sub\_%' escape '\' or wsid = 'ieo_submissions' then return jsonb_build_object('error','not_found'); end if;
  ws := (select data from public.workspaces where id = wsid and data ? 'tours');
  if ws is null then return jsonb_build_object('error','not_found'); end if;
  h := encode(sha256(convert_to(p_token,'UTF8')),'hex');
  r := (select x from jsonb_array_elements(coalesce(ws->'reservations','[]'::jsonb)) x
         where x->>'id' = p_rid
           and (coalesce(x->>'tokenHash','') = h
                or (jsonb_typeof(x->'tokenHashes') = 'array' and x->'tokenHashes' ? h))
         limit 1);
  if r is null then return jsonb_build_object('error','not_found'); end if;
  return jsonb_build_object('tour',r->'tour','date',r->'date','endDate',r->'endDate',
    'location',r->'location','guideName',r->'guideName','guideFee',r->'guideFee',
    'referral',r->'referral','notes',r->'notes');
end $$;
revoke all on function public.get_reservation_public(text, text, text) from public;
grant execute on function public.get_reservation_public(text, text, text) to anon, authenticated;

-- 3. the number-only lookup goes
drop function if exists public.get_reservation_public(text);

-- Report (one row per company): reply_link_check should say "installed, old lookup
-- removed"; waiting_without_new_link counts requests still waiting for a reply that
-- were sent with an older link (share those again from the console).
select case when to_regprocedure('public.get_reservation_public(text)') is null
            then 'installed, old lookup removed' else 'OLD LOOKUP STILL THERE' end as reply_link_check,
       w.id as workspace,
       count(r.x) as reservations,
       count(r.x) filter (where coalesce(r.x->>'tokenHash','') = ''
                            and lower(coalesce(r.x->>'stage','')) not in ('confirmed','declined')) as waiting_without_new_link
  from public.workspaces w
  left join lateral jsonb_array_elements(coalesce(w.data->'reservations','[]'::jsonb)) r(x) on true
 where w.data ? 'tours' and w.id not like 'sub\_%' escape '\'
 group by w.id order by 2;
