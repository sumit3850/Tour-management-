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
5. Make a ₹1 test payment. Within a minute of the next sync it appears in the
   console: matched to an invoice if the reference says so, otherwise under
   Reminders → Payments.

## How matching works

The console tries, in order:

1. An invoice number (e.g. `IEBT-2026-IN07`) anywhere in the payment's notes,
   reference or description. Guests are asked to mention it on every invoice.
2. The guest's email or phone on an invoice with a balance, where the amount
   equals the deposit to confirm, the pending amount or the full amount
   (within ₹2 for rounding).
3. Otherwise the payment waits in Reminders → Payments. "Match to invoice"
   lists the invoices with a balance; pick one and the same update runs.

Applying a payment adds it to the invoice's deposit (never above the grand
total), stamps the invoice "Deposit received" or "Paid in full", writes the
deposit, pending amount and due date onto the booking and the tour, and moves
the lead to Confirmed.

## Notes

- Razorpay payment pages cannot carry an amount; the UPI "tap to pay" links on
  the invoice do, so those payments match by amount reliably.
- Rotating the lead-capture token (Settings → Lead capture) changes the webhook
  URL too — update it in Razorpay.
- Nothing in the browser can read other companies' payments: the table has no
  client access, and the two RPCs only act within the signed-in user's workspace.
