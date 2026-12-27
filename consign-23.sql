-- Consigner portal update 23: LastPack's file is shared, so a drop one admin loads shows on every admin's phone.
-- Every file loaded is kept, with who loaded it and when. Admins only: consigners can't read any of it.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

create table if not exists public.consign_drop_files (
  id       bigint generated always as identity primary key,
  at       timestamptz not null default now(),
  by_name  text not null default public.c_my_name(),
  file     text not null default '',
  rows     jsonb not null check (jsonb_typeof(rows) = 'array' and jsonb_array_length(rows) between 1 and 20000)
);
create index if not exists consign_drop_files_at on public.consign_drop_files (at desc);

-- a phone with a fast clock can't make its file look newer than ones loaded later
create or replace function public.consign_drop_files_at() returns trigger language plpgsql set search_path = public as $$
begin new.at := least(coalesce(new.at, now()), now()); return new; end $$;
drop trigger if exists consign_drop_files_at on public.consign_drop_files;
create trigger consign_drop_files_at before insert on public.consign_drop_files for each row execute function public.consign_drop_files_at();

alter table public.consign_drop_files enable row level security;
drop policy if exists consign_drop_files_read on public.consign_drop_files;
create policy consign_drop_files_read on public.consign_drop_files for select using (public.c_is_admin());
drop policy if exists consign_drop_files_add on public.consign_drop_files;
create policy consign_drop_files_add on public.consign_drop_files for insert with check (public.c_is_admin());
revoke all on public.consign_drop_files from public, anon, authenticated;
grant select on public.consign_drop_files to authenticated;
grant insert (at, file, rows) on public.consign_drop_files to authenticated;  -- the name comes from the login, never from the phone

do $do$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'consign_drop_files') then
    alter publication supabase_realtime add table public.consign_drop_files;
  end if;
end $do$;

notify pgrst, 'reload schema';
select 'update 23: on' as done;
