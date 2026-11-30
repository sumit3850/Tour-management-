# Hardening — one-time setup (builds 373–376)

Three things to run or switch on in Supabase. Each takes a minute. Nothing
breaks if you do them later: the console keeps working the old way until the
backend is ready and switches over by itself.

## 1. Record-by-record sync (no more "last device wins")

**Why.** Every company's data used to travel as one JSON blob. Two devices
saving in the same hour overwrote each other, and saved invoices and cost
analyses had no table of their own.

**Do.** SQL Editor → paste and run `supabase/saas/per-record-sync.sql`.

It gives every `ieo_*` table a `workspace` column and a `(workspace, id)` key,
adds `ieo_invoice_log` and `ieo_profit_logs`, and sets row-level security so a
signed-in user can only read or write the rows of their own company. Rows
written before the migration are assigned to the only company present.

After that the console syncs tours, bookings, customers, leads, quotations,
invoices, analyses, operations and the rest record by record. A change made on
one phone merges with the other phone's changes (the newer edit of each record
wins) instead of replacing them. Settings (rate cards, billing, policies) still
travel in the blob.

Check: Settings → Cloud → "Per-record database" should read **active** after a
reload.

## 2. Nightly cloud snapshots (restorable backups)

**Why.** The weekly backup file is only written when someone opens the console.

**Do.**
1. Database → Extensions → enable **pg_cron**.
2. SQL Editor → paste and run `supabase/saas/snapshots.sql`.

Every night at 02:30 IST a copy of every company's data is stored in
`workspace_snapshots`; 45 days are kept. In the console, Settings → Backup &
restore → **Show snapshots** lists them, **Take a snapshot now** adds one before
a risky change, and **Restore** puts a copy back (a snapshot of the current
state is taken first, so a restore can itself be undone).

## 3. Sign-in with a one-time code

**Why.** On a borrowed or shared device nobody should type the password.

**Do.** Authentication → Email Templates → *Magic Link*: make sure the body
contains the code placeholder, for example:

```
<p>Your sign-in code is <b>{{ .Token }}</b>. It is valid for a few minutes.</p>
```

The login screen's "Email me a sign-in code" link sends the code; the person
types it and is signed in. Password sign-in keeps working as before.

## What the console does on its own after build 373

- Every invoice figure is a whole rupee (fee, GST split, tax summary, totals).
- Document numbers follow the financial year (April–March): the printed year is
  the year the FY began; the series restarts each 1 April.
- Saved documents no longer carry a copy of the UPI QR image; they reference the
  one kept in Billing. Existing documents are compacted on the first load.
- The console warns when the browser holds more than 3.5 MB, and shows a red
  bar if the browser refuses to save (the cloud copy still gets the change).
