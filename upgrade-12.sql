-- Repack Ledger update 12: phone notifications for new buys and sales.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.
-- Before running, replace PASTE_NOTIFY_SECRET below with the same secret you save as NOTIFY_SECRET in Edge Functions > Secrets.

create extension if not exists pg_net;

-- each phone that turned notifications on
create table if not exists public.push_subs (
  endpoint    text primary key,
  p256dh      text not null,
  auth        text not null,
  member_name text not null,
  email       text not null,
  created_at  timestamptz not null default now()
);
alter table public.push_subs enable row level security;
drop policy if exists push_subs_own on public.push_subs;
create policy push_subs_own on public.push_subs for all
  using (public.is_member() and email = lower(coalesce(auth.jwt() ->> 'email', '')))
  with check (public.is_member() and email = lower(coalesce(auth.jwt() ->> 'email', '')));

-- events waiting to be sent; only the notify function reads this
create table if not exists public.notify_q (
  id         bigint generated always as identity primary key,
  kind       text not null,
  actor      text,
  item       text,
  amount     numeric(12,2),
  created_at timestamptz not null default now(),
  sent       boolean not null default false
);
alter table public.notify_q enable row level security;

-- where to reach the notify function; nobody can read this from the app
create table if not exists public.notify_cfg (
  id     int primary key default 1 check (id = 1),
  url    text not null,
  secret text not null
);
alter table public.notify_cfg enable row level security;
insert into public.notify_cfg (id, url, secret)
values (1, 'https://cqzvybrykzuqfqjffzqc.supabase.co/functions/v1/notify', 'PASTE_NOTIFY_SECRET')
on conflict (id) do update set url = excluded.url, secret = excluded.secret;

create or replace function public.notify_add(p_kind text, p_actor text, p_item text, p_amount numeric)
returns void language plpgsql security definer set search_path = public as $$
declare c record;
begin
  insert into public.notify_q (kind, actor, item, amount) values (p_kind, p_actor, p_item, p_amount);
  select url, secret into c from public.notify_cfg where id = 1;
  if c.url is not null then
    perform net.http_post(url := c.url, body := '{}'::jsonb,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-notify-secret', c.secret),
      timeout_milliseconds := 20000);
  end if;
exception when others then null; -- a notification problem never blocks saving
end $$;
revoke all on function public.notify_add(text, text, text, numeric) from public, anon, authenticated;

-- new buy
create or replace function public.notify_spend() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'buy' then
    perform public.notify_add('buy', new.created_by, concat_ws(' | ', nullif(new.note, ''), new.partner), new.amount);
  end if;
  return null;
end $$;
drop trigger if exists z_notify on public.spend;
create trigger z_notify after insert on public.spend for each row execute function public.notify_spend();

-- card sold or traded
create or replace function public.notify_card() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.sold and (tg_op = 'INSERT' or not old.sold) then
    perform public.notify_add(coalesce(new.sale_type, 'sold'), new.updated_by, nullif(new.description, ''), new.sold_price);
  end if;
  return null;
end $$;
drop trigger if exists z_notify on public.cards;
create trigger z_notify after insert or update of sold on public.cards for each row execute function public.notify_card();
