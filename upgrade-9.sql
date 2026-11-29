-- Repack Ledger updates 8 + 9: lots (slabs sold together) and trades (several slabs, cash either way).
-- Run once in Supabase: SQL Editor > New query > paste > Run. Includes upgrade-8, so this is the only file you need. Safe to run more than once.


-- a lot groups slabs sold together; its total and date come from the slabs themselves
create table if not exists public.lots (
  id          uuid primary key default gen_random_uuid(),
  week_id     uuid not null references public.weeks(id) on delete cascade,
  label       text not null default '',
  note        text not null default '',
  created_by  text,
  created_at  timestamptz not null default now(),
  updated_by  text,
  updated_at  timestamptz not null default now()
);
create index if not exists lots_week on public.lots (week_id);

alter table public.lots enable row level security;
drop policy if exists lots_all on public.lots;
create policy lots_all on public.lots for all using (public.is_member()) with check (public.is_member());
grant select, insert, update, delete on public.lots to authenticated;

drop trigger if exists a_stamp on public.lots;
create trigger a_stamp before insert or update on public.lots for each row execute function public.stamp_row();

-- which lot a slab was sold in (cleared if the lot is removed)
alter table public.cards add column if not exists lot_id uuid references public.lots(id) on delete set null;
create index if not exists cards_lot on public.cards (lot_id);

-- photos can belong to a lot
alter table public.attachments add column if not exists lot_id uuid references public.lots(id) on delete cascade;
create index if not exists attachments_lot on public.attachments (lot_id);
do $$
declare c text;
begin
  for c in select conname from pg_constraint
           where conrelid = 'public.attachments'::regclass and contype = 'c'
             and pg_get_constraintdef(oid) ilike '%num_nonnulls%' loop
    execute format('alter table public.attachments drop constraint %I', c);
  end loop;
end $$;
alter table public.attachments add constraint attachments_one_owner
  check (num_nonnulls(card_id, spend_id, payout_id, lot_id) = 1);

-- live updates for lots on every phone
do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'lots') then
    alter publication supabase_realtime add table public.lots;
  end if;
end $$;


-- a lot is either a sale (sold together) or a trade (traded together)
alter table public.lots add column if not exists kind text not null default 'sale';
alter table public.lots drop constraint if exists lots_kind_check;
alter table public.lots add constraint lots_kind_check check (kind in ('sale', 'trade'));

-- trade cash: positive = they added cash, negative = we added cash
alter table public.lots add column if not exists cash numeric(12,2) not null default 0;
-- who put in the cash when we added it, and the spending entry that records it
alter table public.lots add column if not exists paid_by text;
alter table public.lots add column if not exists spend_id uuid references public.spend(id) on delete set null;
