-- ============================================================================
-- COMPANY LOGOS MUST BE REAL IMAGE ADDRESSES — not run yet (optional; admin.html
-- is already safe on its own). Safe to run more than once.
-- Undo: org-logo-check-undo.sql
--
-- What it changes, in plain words:
--   When a company is created at signup, or its logo address is changed, the
--   database keeps the logo only if it is an https:// web address without quote
--   marks or brackets, or an embedded PNG / JPG / GIF / WebP picture. Anything else
--   (javascript:, HTML, quote marks that could break out into code) is saved as
--   empty, and the console shows its default logo. Signup itself never fails
--   because of the logo.
--   Existing companies are NOT changed. The check at the end lists any company
--   whose saved logo would not pass; tell Claude if it lists one.
-- ============================================================================

create or replace function public.orgs_logo_guard() returns trigger
language plpgsql as $$
begin
  if new.logo_url is not null and not (
       new.logo_url ~* '^https://[^[:space:]"''<>`\\()]+$'
    or new.logo_url ~* '^data:image/(png|jpe?g|gif|webp);base64,[A-Za-z0-9+/=]+$') then
    new.logo_url := null;
  end if;
  return new;
end $$;

drop trigger if exists orgs_logo_guard on public.orgs;
create trigger orgs_logo_guard before insert or update of logo_url on public.orgs
  for each row execute function public.orgs_logo_guard();

-- ---- Check (read only): saved logos that would not pass --------------------
select company, workspace, left(logo_url, 120) as logo_start
  from public.orgs
 where logo_url is not null and not (
       logo_url ~* '^https://[^[:space:]"''<>`\\()]+$'
    or logo_url ~* '^data:image/(png|jpe?g|gif|webp);base64,[A-Za-z0-9+/=]+$');
