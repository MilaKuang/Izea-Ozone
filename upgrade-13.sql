-- Repack Ledger update 13: who took the money from each sale.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.
alter table public.cards add column if not exists paid_to text;
