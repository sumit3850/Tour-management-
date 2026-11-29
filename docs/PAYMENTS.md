> **Not active in the console at present.** The automatic matching, the
> Settings card and the Reminders entries were taken out in build 358 at the
> operator's request: payments are marked by hand on the invoice with
> **Deposit received** / **Paid in full**, and the invoice keeps its Pay online
> (Razorpay link) buttons. The backend files below stay in the repository for
> the day it is wanted again.

# Online payments landing by themselves (Razorpay → console)

When a guest pays through your Razorpay page or UPI link, the console can mark
the invoice paid and update the booking without anyone typing the figure.

```
guest pays on Razorpay ──► Razorpay webhook ──► razorpay-webhook edge function
                                                 (signature checked, workspace from ?t=)
                                                 ──► payments table (one row per payment)
console sync (every pull) ◄──────────────────────┘
  ──► match to an invoice: invoice number in the notes / description,
      else the guest's email or phone + the amount (deposit, pending or full)
  ──► invoice: deposit received (or paid in full) · booking: deposit, pending, due
  ──► Money due, Reminders and Analytics follow
  ──► no match? it shows under Reminders → Payments with a "Match to invoice" button
```

## One-time setup (about 10 minutes)

1. **SQL** — in the Supabase SQL editor run `supabase/saas/payments.sql`
   (needs `lead-intake.sql` to have been run before; it reuses the workspace token).
2. **Secret** — pick a long random string and store it:
   `supabase secrets set RAZORPAY_WEBHOOK_SECRET=<your string>`
3. **Deploy** — `supabase functions deploy razorpay-webhook --no-verify-jwt`
4. **Razorpay** — Dashboard → Settings → Webhooks → Add:
   - URL: the one shown in the console under **Settings → Online payments**
     (`https://<project>.supabase.co/functions/v1/razorpay-webhook?t=<token>`)
   - Secret: the same string as in step 2
   - Events: `payment.captured` and `payment_link.paid`
5. In the console press **Settings → Online payments → Check connection**. It
   ticks off the URL, the payments table, the deployed function, the secret and
   the workspace token, and says which step is missing.
6. Make a ₹1 test payment **through the Razorpay payment page or a Razorpay
   payment link** (not by scanning the UPI QR on an invoice — that goes straight
   to your bank and Razorpay never sees it). Within a minute of the next sync
   it appears in the console: on the invoice of the guest whose email / phone
   the payment carries, otherwise under Reminders → Payments.

## How matching works

The console tries, in order:

1. An invoice number (e.g. `IEBT-2026-IN07`) anywhere in the payment's notes,
   reference or description. Guests are asked to mention it on every invoice.
2. The guest's email or phone (as typed on the Razorpay page) on an invoice
   with a balance. One open invoice for that guest → the payment lands there
   whatever the amount (a ₹1 test included). Several → the amount has to
   equal the deposit to confirm, the pending amount or the full amount of
   exactly one of them (within ₹2 for rounding).
3. Otherwise the payment waits in Reminders → Payments. "Match to invoice"
   lists the invoices with a balance; pick one and the same update runs.

Applying a payment adds it to the invoice's deposit (never above the grand
total), stamps the invoice "Deposit received" or "Paid in full", writes the
deposit, pending amount and due date onto the booking and the tour, and moves
the lead to Confirmed.

## Notes

- The UPI QR and "tap to pay" links on an invoice are direct bank transfers:
  they never pass through Razorpay, so they cannot arrive by webhook. Mark
  those with **Deposit received** / **Paid in full** on the invoice. To have
  UPI payments land automatically, create the QR in Razorpay (Razorpay QR
  codes fire `payment.captured` / `qr_code.credited`) and print that one.
- "Check connection" in Settings → Online payments calls the function with a
  GET and reports what is missing; the Razorpay webhook delivery log shows the
  function's answer to each event (401 = secret differs, 403 = URL token).
- Rotating the lead-capture token (Settings → Lead capture) changes the webhook
  URL too — update it in Razorpay.
- Nothing in the browser can read other companies' payments: the table has no
  client access, and the two RPCs only act within the signed-in user's workspace.
