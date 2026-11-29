-- Repack Ledger update 10: singles (raw cards) next to slabs, and which buy a card came from.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

-- slab (graded, has a cert) or single (raw card)
alter table public.cards add column if not exists kind text not null default 'slab';
alter table public.cards drop constraint if exists cards_kind_check;
alter table public.cards add constraint cards_kind_check check (kind in ('slab', 'single'));

-- condition of a single: NM, LP, MP, HP, DMG
alter table public.cards add column if not exists cond text;

-- the buy (a spend entry) a card came from; the buy stays the cost, cards are not given a share of it
alter table public.cards add column if not exists buy_id uuid references public.spend(id) on delete set null;
create index if not exists cards_buy on public.cards (buy_id);
