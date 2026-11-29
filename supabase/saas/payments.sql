-- ============================================================================
-- Payments — online payments (Razorpay) landing in the console by themselves
-- Run ONCE in the SaaS project's SQL Editor. Idempotent. Needs lead-intake.sql
-- (my_workspace_slug + lead_sources: the webhook URL carries that same token).
--
-- FLOW
--   Razorpay → razorpay-webhook edge function (?t=<workspace token>)
--            → verifies the X-Razorpay-Signature with RAZORPAY_WEBHOOK_SECRET
--            → inserts one row here (service role; one row per Razorpay payment id)
--   Console  → list_payments() on every sync, matches each new row to an invoice
--              (invoice number in the payment notes / description, else the
--              guest's email or phone plus the amount), writes the deposit onto
--              the invoice, the booking and the tour, then mark_payment('applied').
--              Rows it cannot match show in Reminders → Payments for a manual match.
--
-- SECURITY: no client may read or write the table directly. The two RPCs are
-- security definer and only act within the caller's own workspace.
-- ============================================================================

create table if not exists payments (
  id           uuid primary key default gen_random_uuid(),
  workspace    text not null,
  provider     text not null default 'razorpay',
  provider_id  text unique not null,            -- Razorpay payment id (pay_…) — dedupes retries
  event        text,
  amount       numeric(14,2) not null,          -- rupees
  currency     text default 'INR',
  email        text,
  phone        text,
  reference    text,                            -- what the payer typed / notes.invoice / description
  status       text not null default 'new',    -- new | applied | ignored
  matched_doc  text,                            -- invoice number it was applied to
  payload      jsonb,
  created_at   timestamptz default now(),
  applied_at   timestamptz
);
create index if not exists payments_ws_idx on payments (workspace, status, created_at desc);
alter table payments enable row level security;
revoke all on table payments from anon, authenticated;

-- Payments of the caller's workspace from the last 120 days (new and applied).
create or replace function public.list_payments()
returns jsonb language plpgsql security definer set search_path = public stable as $$
declare ws text; out jsonb;
begin
  ws := public.my_workspace_slug();
  if ws is null then return '[]'::jsonb; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', p.id, 'provider', p.provider, 'provider_id', p.provider_id, 'event', p.event,
      'amount', p.amount, 'currency', p.currency, 'email', p.email, 'phone', p.phone,
      'reference', p.reference, 'status', p.status, 'matched_doc', p.matched_doc,
      'created_at', p.created_at, 'applied_at', p.applied_at) order by p.created_at desc), '[]'::jsonb)
    into out
    from payments p
   where p.workspace = ws and p.created_at > now() - interval '120 days';
  return out;
end; $$;
revoke all on function public.list_payments() from public, anon;
grant execute on function public.list_payments() to authenticated;

-- Mark a payment applied (to an invoice number) or ignored. Own workspace only.
create or replace function public.mark_payment(p_id uuid, p_status text, p_doc text)
returns boolean language plpgsql security definer set search_path = public as $$
declare ws text;
begin
  ws := public.my_workspace_slug();
  if ws is null or p_status not in ('new','applied','ignored') then return false; end if;
  update payments set status = p_status, matched_doc = p_doc,
         applied_at = case when p_status = 'applied' then now() else null end
   where id = p_id and workspace = ws;
  return found;
end; $$;
revoke all on function public.mark_payment(uuid, text, text) from public, anon;
grant execute on function public.mark_payment(uuid, text, text) to authenticated;
