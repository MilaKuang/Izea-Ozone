-- Consigner portal update 8: turning a login back on sticks, and consigners can be archived.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

-- archived consigners leave the main list; their claims, payouts and chats stay
alter table public.profiles add column if not exists archived_at timestamptz;
alter table public.profiles add column if not exists archived_by text;

-- the consign-admin function works with the service key, which has no signed-in admin, so its
-- changes to a login (on / off) were being undone here. Let the service key through.
create or replace function public.c_profiles_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.email := lower(new.email);
  if exists (select 1 from public.members where email = new.email) then new.role := 'admin'; end if;
  if tg_op = 'UPDATE' and not public.c_is_admin() and coalesce(auth.role(), '') <> 'service_role'
     and current_setting('consign.trusted', true) is distinct from '1' then
    new.role := old.role; new.active := old.active; new.email := old.email; new.display_name := old.display_name;
    new.archived_at := old.archived_at; new.archived_by := old.archived_by;
  end if;
  if tg_op = 'INSERT' and new.created_by is null then new.created_by := public.c_my_name(); end if;
  return new;
end $$;
revoke all on function public.c_profiles_guard() from public, anon, authenticated;
