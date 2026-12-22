-- Consigner portal update 13: profit paid to Ferex.
-- Ozone holds the money, so Ferex's share of consignment profit is paid out by Ozone.
-- This keeps a list of those payments and Ferex's share %, both admin only.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

alter table public.consign_settings add column if not exists ferex_pct numeric(5,2) not null default 50
  check (ferex_pct between 0 and 100);

create table if not exists public.consign_partner_payouts (
  id         uuid primary key default gen_random_uuid(),
  seq        bigint generated always as identity,
  partner    text not null default 'Ferex' check (partner in ('Ferex')),
  amount     numeric(12,2) not null check (amount > 0),
  paid_date  date not null default ((now() at time zone 'America/Los_Angeles')::date),
  method     text not null default '',
  note       text not null default '',
  created_at timestamptz not null default now(),
  created_by text
);
create index if not exists consign_partner_payouts_date on public.consign_partner_payouts (paid_date desc);

alter table public.consign_partner_payouts enable row level security;
drop policy if exists cpartner_admin on public.consign_partner_payouts;
create policy cpartner_admin on public.consign_partner_payouts for all using (public.c_is_admin()) with check (public.c_is_admin());
grant select, insert, update, delete on public.consign_partner_payouts to authenticated;
