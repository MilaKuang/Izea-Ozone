-- Repack Ledger update 14: sales make payouts.
-- Each sold card can point at the payout that holds its money; payouts the app makes from sales are marked auto.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.
alter table public.cards add column if not exists payout_id uuid references public.payouts(id) on delete set null;
alter table public.payouts add column if not exists auto boolean not null default false;
create index if not exists cards_payout_id_idx on public.cards(payout_id);
