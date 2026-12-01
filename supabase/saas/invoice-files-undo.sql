-- UNDO of invoice-files.sql — removes the two permissions only. The private
-- `documents` bucket and every stored file stay, so nothing is lost; uploads
-- and viewing from the console simply stop until invoice-files.sql is run again.
drop policy if exists "members add their company documents" on storage.objects;
drop policy if exists "members read their company documents" on storage.objects;
