-- Consigner portal update 6: chat with admins, and consigner profile photos.
-- Run once in Supabase: SQL Editor > New query > paste > Run.
-- Safe to run more than once.

-- ============ profile photos ============
alter table public.profiles add column if not exists avatar_path text;

-- photos live in the private consign-photos bucket under <user id>/avatar-<time>.jpg
create or replace function public.consign_set_avatar(p_path text, p_user uuid default null) returns text
language plpgsql security definer set search_path = public as $$
declare who uuid := coalesce(p_user, auth.uid()); old text;
begin
  if who = auth.uid() then
    if not public.c_is_consigner() then raise exception 'not allowed'; end if;
  elsif not public.c_is_admin() then raise exception 'not allowed';
  end if;
  if p_path is not null and p_path !~ ('^' || who::text || '/avatar-[0-9]+\.jpg$') then raise exception 'bad photo path'; end if;
  select avatar_path into old from public.profiles where id = who and role = 'consigner';
  if not found then raise exception 'no such consigner'; end if;
  update public.profiles set avatar_path = p_path where id = who;
  return old; -- the app deletes the old file
end $$;

-- ============ chat ============
-- one conversation per consigner; every admin sees and answers all of them
create table if not exists public.consign_messages (
  id           bigint generated always as identity primary key,
  consigner_id uuid not null references public.profiles(id) on delete cascade,
  sender_id    uuid not null default auth.uid(),
  from_admin   boolean not null,
  sender_name  text not null default '',
  body         text not null check (length(trim(body)) between 1 and 2000),
  created_at   timestamptz not null default now()
);
create index if not exists consign_messages_thread on public.consign_messages (consigner_id, id);

-- when each person last read each conversation
create table if not exists public.consign_chat_reads (
  user_id      uuid not null default auth.uid(),
  consigner_id uuid not null references public.profiles(id) on delete cascade,
  read_at      timestamptz not null default now(),
  primary key (user_id, consigner_id)
);

create or replace function public.consign_send(p_body text, p_consigner uuid default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare adm boolean := public.c_is_admin(); who uuid; nm text; txt text := trim(coalesce(p_body, '')); mid bigint; snip text;
begin
  if txt = '' then raise exception 'Type a message first'; end if;
  if length(txt) > 2000 then raise exception 'Messages can be up to 2,000 characters'; end if;
  if adm then
    who := p_consigner;
    if who is null or not exists (select 1 from public.profiles where id = who and role = 'consigner') then raise exception 'no such consigner'; end if;
    nm := coalesce(public.c_my_name(), 'Admin');
  elsif public.c_is_consigner() then
    who := auth.uid();
    if p_consigner is not null and p_consigner <> who then raise exception 'not allowed'; end if;
    select coalesce(nullif(display_name, ''), 'Consigner') into nm from public.profiles where id = who;
  else
    raise exception 'not allowed';
  end if;
  insert into public.consign_messages (consigner_id, sender_id, from_admin, sender_name, body)
  values (who, auth.uid(), adm, nm, txt) returning id into mid;
  insert into public.consign_chat_reads (user_id, consigner_id, read_at) values (auth.uid(), who, now())
  on conflict (user_id, consigner_id) do update set read_at = excluded.read_at;
  snip := case when length(txt) > 140 then left(txt, 137) || '...' else txt end;
  -- a kind of its own per message, so pushes are never merged into a "cards updated" summary
  if adm then
    perform public.consign_notify(who, 'chat-' || mid, nm || ' replied', snip, 'partner/?chat=1');
  else
    perform public.consign_notify(null, 'chat-' || mid, 'Message from ' || nm, snip, 'partner/?chat=' || who::text);
  end if;
  return mid;
end $$;

create or replace function public.consign_chat_read(p_consigner uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare who uuid := coalesce(p_consigner, auth.uid());
begin
  if public.c_is_admin() then null;
  elsif public.c_is_consigner() and who = auth.uid() then null;
  else raise exception 'not allowed';
  end if;
  insert into public.consign_chat_reads (user_id, consigner_id, read_at) values (auth.uid(), who, now())
  on conflict (user_id, consigner_id) do update set read_at = excluded.read_at;
end $$;

alter table public.consign_messages   enable row level security;
alter table public.consign_chat_reads enable row level security;
drop policy if exists cmsg_read on public.consign_messages;
create policy cmsg_read on public.consign_messages for select using (public.c_is_admin() or (consigner_id = auth.uid() and public.c_is_consigner()));
drop policy if exists cread_own on public.consign_chat_reads;
create policy cread_own on public.consign_chat_reads for select using (user_id = auth.uid());
-- reading only: messages are sent through consign_send, which checks who is allowed to post where
revoke all on public.consign_messages, public.consign_chat_reads from anon, authenticated;
grant select on public.consign_messages, public.consign_chat_reads to authenticated;

revoke all on function public.consign_set_avatar(text, uuid) from public, anon;
revoke all on function public.consign_send(text, uuid) from public, anon;
revoke all on function public.consign_chat_read(uuid) from public, anon;
grant execute on function public.consign_set_avatar(text, uuid), public.consign_send(text, uuid), public.consign_chat_read(uuid) to authenticated;

do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'consign_messages') then
    alter publication supabase_realtime add table public.consign_messages;
  end if;
end $$;
