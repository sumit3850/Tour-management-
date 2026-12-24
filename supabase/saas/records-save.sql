-- ============================================================================
-- STAGE 2, PART A of the permanent sync fix: SAVE ONE RECORD AT A TIME.
-- Run once in Supabase → SQL Editor. Safe to re-run. It changes no data by
-- itself and changes nothing for the console until build 408 is live.
--
-- What it adds: one function, ws_save_changes. The console (build 408 and
-- later) calls it instead of uploading its whole copy. It sends only the
-- records that changed on the device:
--   add  a new record (a tour, an invoice, an activity line…)
--   chg  an edited record, together with the record as the device last saw it
--   del  a removed record (the console moves it to the Trash in the same save)
--   set  a changed setting (payments, policies, numbering, rate cards…)
-- The cloud applies each change to the company's cloud copy itself, under a
-- lock, and only if the record in the cloud is still the one the device saw.
-- If another device changed that same record in between, nothing is saved and
-- the console downloads, merges and tries again. A record the device did not
-- mention can never be changed or removed by its save.
--
-- Every existing guard still runs on each save: the previous version is kept
-- (data-safety.sql), a save that would halve a list is refused, out-of-date
-- pages are refused (sync-guard.sql), and the record copy and its per-record
-- history (records.sql) follow each save.
--
-- Only signed-in members of the company can call it, for their own company.
-- Undo: supabase/saas/records-save-undo.sql (removes the function; build 408
-- then falls back to its earlier way of saving until the function is back).
-- ============================================================================

-- Position (from 0) of the first element of a list equal to an item, or null.
create or replace function public.ws_find(p_arr jsonb, p_item jsonb) returns integer
language sql immutable as $$
  select (e.ord - 1)::int from jsonb_array_elements(p_arr) with ordinality as e(v, ord)
   where e.v = p_item order by e.ord limit 1
$$;

-- Position (from 0) of the first record in a list with this id, or null.
create or replace function public.ws_find_id(p_arr jsonb, p_id text) returns integer
language sql immutable as $$
  select (e.ord - 1)::int from jsonb_array_elements(p_arr) with ordinality as e(v, ord)
   where jsonb_typeof(e.v) = 'object' and e.v->>'id' = p_id order by e.ord limit 1
$$;
revoke all on function public.ws_find(jsonb, jsonb) from public, anon, authenticated;
revoke all on function public.ws_find_id(jsonb, text) from public, anon, authenticated;

create or replace function public.ws_save_changes(p_ws text, p_changes jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  w         public.workspaces%rowtype;
  d         jsonb;
  ch        jsonb;
  k         text;
  op        text;
  nid       text;
  arr       jsonb;
  i         integer;
  pos       integer;
  n         integer := 0;
  conflicts jsonb := '[]'::jsonb;
  ts        timestamptz;
begin
  if auth.uid() is null or not exists (
       select 1 from public.orgs o join public.org_members m on m.org_id = o.id
        where m.user_id = auth.uid() and o.workspace = p_ws) then
    raise exception 'Save refused: you are not a member of this company.';
  end if;
  if jsonb_typeof(p_changes) is distinct from 'array' then
    raise exception 'Save refused: no list of changes was sent.';
  end if;

  select * into w from public.workspaces where id = p_ws for update;
  if not found or w.data is null or not (w.data ? 'tours') then
    raise exception 'Save refused: this company has no cloud copy yet.';
  end if;
  d := w.data;

  -- edits and removals first; additions last, in list order
  for ch in
    select e.value from jsonb_array_elements(p_changes) with ordinality as e(value, ord)
     order by (e.value->>'op' = 'add'), coalesce((e.value->>'pos')::int, 0), e.ord
  loop
    k := ch->>'k';
    op := ch->>'op';
    nid := nullif(ch->>'id', '');
    if k is null or k = '' or left(k, 1) = '_' or op is null then
      conflicts := conflicts || jsonb_build_array(coalesce(k, '?'));
      continue;
    end if;

    if op = 'set' then
      if (d->k) is not distinct from (ch->'after') then continue; end if;      -- already so (a retry)
      if (d->k) is distinct from (ch->'before') then                           -- changed elsewhere
        conflicts := conflicts || jsonb_build_array(k);
        continue;
      end if;
      if ch ? 'after' then d := jsonb_set(d, array[k], ch->'after', true); else d := d - k; end if;
      n := n + 1;
      continue;
    end if;

    if op not in ('add', 'chg', 'del') then
      conflicts := conflicts || jsonb_build_array(k);
      continue;
    end if;
    arr := coalesce(d->k, '[]'::jsonb);
    if jsonb_typeof(arr) <> 'array' then
      conflicts := conflicts || jsonb_build_array(k);
      continue;
    end if;

    if op = 'chg' then
      i := public.ws_find(arr, ch->'before');
      if i is null then
        -- already saved (a retry) or changed / removed elsewhere
        if public.ws_find(arr, ch->'after') is null then
          conflicts := conflicts || jsonb_build_array(k || ':' || coalesce(nid, ''));
        end if;
        continue;
      end if;
      arr := jsonb_set(arr, array[i::text], ch->'after');
    elsif op = 'del' then
      i := public.ws_find(arr, ch->'before');
      if i is null then
        -- already removed (a retry), unless the record is there but was edited elsewhere
        if nid is not null and public.ws_find_id(arr, nid) is not null then
          conflicts := conflicts || jsonb_build_array(k || ':' || nid);
        end if;
        continue;
      end if;
      arr := arr - i;
    else
      if nid is not null then
        i := public.ws_find_id(arr, nid);
        if i is not null then
          if (arr->i) is distinct from (ch->'after') then                       -- same id, other content
            conflicts := conflicts || jsonb_build_array(k || ':' || nid);
          end if;
          continue;                                                            -- else already saved
        end if;
      elsif public.ws_find(arr, ch->'after') is not null then
        continue;                                                              -- already saved
      end if;
      pos := greatest(coalesce((ch->>'pos')::int, 0), 0);
      if pos >= jsonb_array_length(arr) then
        arr := arr || jsonb_build_array(ch->'after');
      else
        arr := jsonb_insert(arr, array[pos::text], ch->'after');
      end if;
    end if;
    d := jsonb_set(d, array[k], arr, true);
    n := n + 1;
  end loop;

  -- all or nothing: if any record changed elsewhere, save none of them
  if jsonb_array_length(conflicts) > 0 then
    return jsonb_build_object('ok', false, 'conflicts', conflicts);
  end if;
  if n = 0 then
    return jsonb_build_object('ok', true, 'applied', 0, 'updated_at', w.updated_at);
  end if;
  if coalesce(d->>'_syncv', '') !~ '^[0-9]+$' or (d->>'_syncv')::int < 2 then
    d := jsonb_set(d, '{_syncv}', '2'::jsonb, true);
  end if;
  ts := clock_timestamp();
  update public.workspaces set data = d, updated_at = ts, allow_shrink = false where id = p_ws;
  return jsonb_build_object('ok', true, 'applied', n, 'updated_at', ts);
end $$;
revoke all on function public.ws_save_changes(text, jsonb) from public, anon;
grant execute on function public.ws_save_changes(text, jsonb) to authenticated;
