-- ============================================================================
-- ONE NUMBER PER DOCUMENT (build 413) — run once in Supabase → SQL Editor.
-- Undo: doc-numbers-undo.sql
--
-- What it changes, in plain words:
--   * Adds a small list of "numbers being given out right now" and one function,
--     claim_doc_number. When an invoice or proforma is generated, the console asks
--     the cloud for its number first. The cloud checks every invoice in the company
--     copy, every invoice in the Trash, and numbers handed out to other devices in
--     the last 3 days. If the number is free it is kept for that document; if not,
--     the console takes the next free one before anything is saved.
--   * Quotations and edited numbers are checked the same way after saving; a clash
--     only raises a warning, it never renumbers anything.
--   * Only signed-in members of the company can ask. Entries older than 30 days in
--     the new list are cleared (they are only reservations, never business records).
-- It does not change, move or delete any invoice, quotation or other record, and it
-- does not touch the company cloud copy.
-- ============================================================================

create table if not exists public.doc_number_claims (
  ws          text not null,
  kind        text not null,
  number_key  text not null,
  number      text not null,
  docid       text not null,
  claimed_by  uuid,
  claimed_at  timestamptz not null default now(),
  primary key (ws, kind, number_key)
);
alter table public.doc_number_claims enable row level security;
revoke all on table public.doc_number_claims from public, anon, authenticated;

create or replace function public.claim_doc_number(p_ws text, p_kind text, p_docid text, p_number text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare d jsonb; coll text; fld text; nk text; hit jsonb; used jsonb;
begin
  if auth.uid() is null or not exists (
       select 1 from public.orgs o join public.org_members m on m.org_id = o.id
        where m.user_id = auth.uid() and o.workspace = p_ws) then
    return jsonb_build_object('ok', false, 'error', 'not_member');
  end if;
  if coalesce(p_kind,'') not in ('invoice','quotation') then
    return jsonb_build_object('ok', false, 'error', 'bad_kind');
  end if;
  nk := upper(regexp_replace(coalesce(p_number,''), '\s', '', 'g'));
  if length(nk) < 2 or length(nk) > 40 or length(coalesce(p_docid,'')) < 1 or length(p_docid) > 80 then
    return jsonb_build_object('ok', false, 'error', 'bad_number');
  end if;
  coll := case p_kind when 'invoice' then 'invoiceLog' else 'quotationLog' end;
  fld  := case p_kind when 'invoice' then 'invid' else 'qid' end;

  -- one claim at a time per company and kind of document
  perform pg_advisory_xact_lock(hashtext('docno:' || p_ws || ':' || p_kind));
  delete from public.doc_number_claims where claimed_at < now() - interval '30 days';

  select data into d from public.workspaces where id = p_ws;
  if d is null then return jsonb_build_object('ok', false, 'error', 'no_cloud_copy'); end if;

  with recs as (
    select r->>fld as no, coalesce(r->>'claimKey','') as ck, coalesce(r->>'id','') as rid,
           coalesce(nullif(r->>'guest',''), nullif(r->>'title',''), r->>'tour', '') as who
      from jsonb_array_elements(coalesce(d->coll, '[]'::jsonb)) r
    union all
    select t->'data'->>fld, coalesce(t->'data'->>'claimKey',''), coalesce(t->'data'->>'id',''),
           'in the Trash: ' || coalesce(t->>'label','')
      from jsonb_array_elements(coalesce(d->'trash', '[]'::jsonb)) t
     where t->>'kind' = p_kind
    union all
    select c.number, c.docid, c.docid, 'a new document being made on another device'
      from public.doc_number_claims c
     where c.ws = p_ws and c.kind = p_kind and c.claimed_at > now() - interval '3 days'
  ), others as (
    select * from recs where no is not null and ck <> p_docid and rid <> p_docid
  )
  select (select jsonb_build_object('who', o.who) from others o
           where upper(regexp_replace(o.no, '\s', '', 'g')) = nk limit 1),
         coalesce((select jsonb_agg(distinct o.no) from others o), '[]'::jsonb)
    into hit, used;

  if hit is not null then
    return jsonb_build_object('ok', false, 'taken', true, 'by', hit->>'who', 'used', used);
  end if;

  delete from public.doc_number_claims where ws = p_ws and kind = p_kind and docid = p_docid;
  insert into public.doc_number_claims (ws, kind, number_key, number, docid, claimed_by)
       values (p_ws, p_kind, nk, p_number, p_docid, auth.uid())
  on conflict (ws, kind, number_key) do update
       set number = excluded.number, docid = excluded.docid,
           claimed_by = excluded.claimed_by, claimed_at = now();
  return jsonb_build_object('ok', true, 'number', p_number);
end;
$$;
revoke all on function public.claim_doc_number(text, text, text, text) from public, anon;
grant execute on function public.claim_doc_number(text, text, text, text) to authenticated;

-- Report: should say installed.
select 'installed' as doc_number_check,
       (select count(*) from public.doc_number_claims) as numbers_reserved;
