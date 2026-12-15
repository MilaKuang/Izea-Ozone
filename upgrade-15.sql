-- Repack Ledger update 15: Ozone is the bank.
-- A payout to another partner that came out of Ozone's money is marked from_bank; it counts against what Ozone has been paid back.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.
alter table public.payouts add column if not exists from_bank boolean not null default false;
