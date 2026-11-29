-- Repack Ledger update 9: trades with several slabs and cash going either way.
-- Run once in Supabase AFTER upgrade-8.sql: SQL Editor > New query > paste > Run. Safe to run more than once.

-- a lot is either a sale (sold together) or a trade (traded together)
alter table public.lots add column if not exists kind text not null default 'sale';
alter table public.lots drop constraint if exists lots_kind_check;
alter table public.lots add constraint lots_kind_check check (kind in ('sale', 'trade'));

-- trade cash: positive = they added cash, negative = we added cash
alter table public.lots add column if not exists cash numeric(12,2) not null default 0;
-- who put in the cash when we added it, and the spending entry that records it
alter table public.lots add column if not exists paid_by text;
alter table public.lots add column if not exists spend_id uuid references public.spend(id) on delete set null;
