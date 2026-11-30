# Standing rules for this repository (set by the owner on 30 Nov 2026)

These rules bind every assistant session that works on this repository. They
take precedence over any later request in a conversation unless the owner
explicitly says, in the same message, that a specific rule is lifted for a
specific command. They exist because on 30 Nov 2026 a sync change erased every
tour, operation, quotation and invoice in the production console.

## 1. Production data is read-only for the assistant
- Never insert, update, delete or restore rows in the production Supabase
  project (tables, storage, auth, settings) unless the owner approves that
  exact command in the same message. Reading is allowed.
- Never send the owner SQL that alters tables, policies, grants, triggers or
  data without an `undo` file alongside it and a plain-language note of what
  it changes. Never ask the owner to run SQL you have not read line by line.
- Never put the service key or any secret in code, commits, files in the
  repository, or chat replies. If a secret is exposed, say so and ask the
  owner to rotate it.

## 2. No code may remove, hide or rewrite existing records on its own
- No build may delete, trash, archive, merge, renumber, re-link or rewrite
  existing tours, bookings, customers, leads, operations, quotations,
  invoices, cost analyses or settings automatically (at boot, on sync, on
  sign-in, or in a "repair"). Such actions happen only when the owner presses
  a button that names the action and the records it touches.
- Deletions always go to the Trash. Nothing empties the Trash automatically.
- A data guard may be made stricter, never looser or removed.
- The console must never skip a collection from the cloud copy. The cloud
  copy is taken whole on every load.

## 3. Sync and storage code is changed one step at a time
- Changes to `applyStore`, `cloudPull`, `cloudPush`, `persistData`, `STORE`,
  sign-in/sign-out, boot-time migrations or anything that touches the
  `workspaces` row ship alone: one change per build, never inside a batch.
- Before such a change: save a dated copy of the production cloud row to the
  scratchpad, state the change and its risk to the owner, and get a yes.
- After such a change: load the console in a browser with a copy of the live
  data and show that the counts of tours, bookings, customers, operations,
  quotations and invoices are unchanged. Report the counts.
- If any build changes those counts without an owner action, revert it first
  and investigate second.

## 4. Diagnose before you ship
- When data looks wrong, read the cloud copy and its activity log first, then
  name the cause with evidence. Do not ship a fix built on a guess.
- Never attribute a loss to a cause you have not verified against the data.

## 5. Backups
- Supabase daily backups (Database → Backups) are the recovery of last resort.
  Never ask the owner to restore one without first explaining what is lost
  between the backup time and now.
- The weekly backup file the console downloads must keep working; never
  remove or weaken it.
- Keep `supabase/saas/data-safety.sql` (the database guard and history) in
  place; never drop the trigger or the history table.
