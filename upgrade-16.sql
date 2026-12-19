-- v124: recent Card Ladder sales on ledger slabs (date, where, type, price, link), shown in the card sheet
alter table public.cards add column if not exists cl_recent jsonb;
