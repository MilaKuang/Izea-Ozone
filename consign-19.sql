-- Consigner portal update 19. Includes all of update 18, so this is the only one to run.
--
-- Drop off from LastPack (was update 18)
-- One step per slab: set the consigner's value, record what LastPack took it at, lock the payout, send one "Sold" message.
-- A slab that is already locked keeps its value; only LastPack's price is recorded. Paid slabs are left alone.
-- The consigner's value can never be above what LastPack took the slab at, from any screen.
-- Consigners are never told when their value is LastPack's own price: the source they see says "Set when it sold".
--
-- New in 19
-- 1. Adding a slab at pickup no longer fails with "Cannot move an item from draft to received".
-- 2. Slabs sent to LastPack are remembered for all of us, so Drop off can list the ones LastPack never logged.
-- 3. Values typed in Drop off are saved for all of us, not just on one phone.
-- 4. LastPack's payments to us. Consigner payouts wait until the payment for their slabs is logged.
--    All three lists are admins only: consigners can't read them.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

create or replace function public.consign_record_sale(p_item uuid, p_repacker text, p_value numeric, p_pct numeric,
  p_date date default null, p_file text default '') returns void
language plpgsql security definer set search_path = public as $$
declare it public.consign_items; was_locked boolean; had_sale boolean;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  select * into it from public.consign_items where id = p_item for update;
  if it.id is null then raise exception 'Slab not found'; end if;
  was_locked := it.status = 'locked';
  select exists (select 1 from public.consign_sales where item_id = p_item) into had_sale;
  if it.status not in ('approved', 'received', 'qc_passed', 'locked') then
    raise exception '% is % and cannot be marked sold', coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert), it.status;
  end if;
  if p_value is null or p_value < 0 then raise exception 'Missing the repacker value for cert %', it.cert; end if;
  insert into public.consign_sales (item_id, repacker, value, pct, sold_date, file_name, created_by)
  values (p_item, p_repacker, round(p_value, 2), p_pct, coalesce(p_date, (now() at time zone 'America/Los_Angeles')::date), coalesce(p_file, ''), public.c_my_name())
  on conflict (item_id) do update set repacker = excluded.repacker, value = excluded.value, pct = excluded.pct, sold_date = excluded.sold_date, file_name = excluded.file_name;
  perform set_config('consign.quiet', '1', true);  -- one "payout locked" message instead of three
  if it.status = 'approved' then update public.consign_items set status = 'received' where id = p_item; end if;
  if it.status in ('approved', 'received') then
    update public.consign_items set qc_value = coalesce(qc_value, round(p_value, 2)), qc_source = case when qc_value is null then 'Set when it sold' else qc_source end,
           status = 'qc_passed' where id = p_item;
  end if;
  -- the consigner's value is never above what LastPack took the slab at
  if it.status <> 'locked' and p_repacker ilike 'lastpack' then
    update public.consign_items set qc_value = round(p_value, 2), qc_source = 'Set when it sold' where id = p_item and qc_value > round(p_value, 2);
  end if;
  if it.status <> 'locked' then
    -- the consigner is paid on the QC price (which may be marked down), not on the repacker's value
    update public.consign_items set final_value = coalesce(qc_value, round(p_value, 2)), final_source = p_repacker || ' accepted it', status = 'locked' where id = p_item;
  end if;
  perform set_config('consign.quiet', '0', true);
  if it.status <> 'locked' then
    select * into it from public.consign_items where id = p_item;
    perform public.consign_notify(it.consigner_id, 'locked', 'Sold: ' || coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert),
      'Your payout is locked at ' || '$' || to_char(it.final_payout, 'FM999,990.00') || case when p_repacker ilike 'lastpack' then ' | it goes out once LastPack pays us' else ' | we will send it soon' end);
  elsif was_locked and not had_sale then
    perform public.consign_notify(it.consigner_id, 'locked', 'Sold: ' || coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert),
      'Your $' || to_char(it.final_payout, 'FM999,990.00') || ' payout goes out once ' || p_repacker || ' pays us');
  end if;
end $$;

-- changing a value later follows the same limit
create or replace function public.consign_set_value(p_item uuid, p_value numeric) returns void
language plpgsql security definer set search_path = public as $$
declare it public.consign_items; src text; lp numeric;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  if p_value is null or p_value <= 0 then raise exception 'Enter a value'; end if;
  select * into it from public.consign_items where id = p_item for update;
  if it.id is null then raise exception 'Slab not found'; end if;
  if it.status = 'paid' then raise exception 'This slab is already paid out'; end if;
  if it.status not in ('received', 'qc_passed', 'locked') then raise exception 'Set the estimate instead: this slab is %', it.status; end if;
  select value into lp from public.consign_sales where item_id = p_item and repacker ilike 'lastpack';
  if round(p_value, 2) > lp then raise exception 'LastPack took this at $%, so the consigner value can''t be higher', to_char(lp, 'FM999,999,990.00'); end if;
  perform set_config('consign.quiet', '1', true);
  if it.status = 'locked' then
    src := it.final_source;
    update public.consign_items set status = 'qc_passed' where id = p_item;
    update public.consign_items set qc_value = round(p_value, 2), qc_source = 'Set by ' || public.c_my_name() where id = p_item;
    update public.consign_items set status = 'locked', final_source = src where id = p_item;
  else
    update public.consign_items set qc_value = round(p_value, 2), qc_source = 'Set by ' || public.c_my_name() where id = p_item;
  end if;
  perform set_config('consign.quiet', '0', true);
end $$;

create or replace function public.consign_dropoff(p_item uuid, p_value numeric, p_pct numeric, p_date date,
  p_file text default '', p_consigner_value numeric default null, p_basis text default '') returns text
language plpgsql security definer set search_path = public as $$
declare it public.consign_items; nm text;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  select * into it from public.consign_items where id = p_item for update;
  if it.id is null then raise exception 'Slab not found'; end if;
  nm := coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert);
  if it.status = 'paid' then return 'paid'; end if;
  if p_value is null or p_value <= 0 then raise exception 'Missing LastPack''s price for %', nm; end if;

  if it.status = 'locked' then
    perform public.consign_record_sale(p_item, 'LastPack', p_value, p_pct, p_date, p_file);
    return 'recorded';
  end if;

  if it.status not in ('approved', 'received', 'qc_passed') then raise exception '% is % and cannot be marked sold', nm, it.status; end if;
  if p_consigner_value is null or p_consigner_value <= 0 then raise exception 'Enter the consigner value for %', nm; end if;

  perform set_config('consign.quiet', '1', true);
  if it.status = 'approved' then update public.consign_items set status = 'received' where id = p_item; end if;
  update public.consign_items set qc_value = round(least(p_consigner_value, p_value), 2), qc_source = case when p_consigner_value >= p_value then 'Set when it sold'
                          else coalesce(nullif(trim(p_basis), ''), 'Set by ' || public.c_my_name()) end where id = p_item;
  perform set_config('consign.quiet', '0', true);
  -- locks at the value set above and sends the consigner one message
  perform public.consign_record_sale(p_item, 'LastPack', p_value, p_pct, p_date, p_file);
  return 'locked';
end $$;
revoke all on function public.consign_dropoff(uuid, numeric, numeric, date, text, numeric, text) from public, anon;
grant execute on function public.consign_dropoff(uuid, numeric, numeric, date, text, numeric, text) to authenticated;

-- slabs sold before this update: same wording. Only the label changes, never a price
do $do$
begin
  alter table public.consign_items disable trigger user;
  update public.consign_items set qc_source = 'Set when it sold' where qc_source ilike any (array['lastpack', 'triumph']);
  alter table public.consign_items enable trigger user;
end $do$;

-- what each repacker pays us, in the ledger's members-only settings table. Consigners can't read it and it isn't in the code.
-- Filled in from the newest sale recorded for each repacker; anything missing is asked for in the app.
alter table public.settings add column if not exists repacker_rates jsonb not null default '{}'::jsonb;
select set_config('app.skip_audit', '1', false);
update public.settings set repacker_rates = coalesce((select jsonb_object_agg(x.repacker, x.pct) from
  (select distinct on (repacker) repacker, pct from public.consign_sales order by repacker, created_at desc) x), '{}'::jsonb)
 where id = 1 and repacker_rates = '{}'::jsonb;
select set_config('app.skip_audit', '0', false);

-- ============ 1. adding a slab at pickup ============
-- In a fresh database session the "trusted" flag is empty instead of off, and the new slab was saved as a draft.
-- Edits the live function in place, so nothing from earlier updates is lost.
do $do$
declare d text; n text;
  a text := $q$when admin and not trusted then new.status else 'draft' end$q$;
  b text := $q$when admin and not coalesce(trusted, false) then new.status else 'draft' end$q$;
begin
  d := pg_get_functiondef('public.consign_items_guard()'::regprocedure);
  if position(b in d) = 0 then
    n := replace(d, a, b);
    if n = d then raise exception 'consign_items_guard looks different than expected, nothing changed'; end if;
    execute n;
  end if;
end $do$;

-- ============ 2. what we sent to LastPack ============
create table if not exists public.repacker_sent (
  id       uuid primary key default gen_random_uuid(),
  cert     text not null unique,
  repacker text not null default 'LastPack',
  sent_on  date not null default (now() at time zone 'America/Los_Angeles')::date,
  name     text not null default '',
  who      text not null default '',
  value    numeric(12,2),
  by_name  text not null default '',
  at       timestamptz not null default now()
);

-- ============ 3. values typed in Drop off, until the slab is locked ============
create table if not exists public.consign_drop_prices (
  item_id uuid primary key references public.consign_items(id) on delete cascade,
  value   numeric(12,2) not null check (value > 0),
  by_name text not null default '',
  at      timestamptz not null default now()
);

-- ============ 4. what LastPack paid us ============
-- certs: every slab the payment covers, with the day LastPack took it: {"12345678": "2026-12-23"}
do $do$
declare fresh boolean := to_regclass('public.repacker_payments') is null;
begin
  create table if not exists public.repacker_payments (
    id         uuid primary key default gen_random_uuid(),
    repacker   text not null default 'LastPack',
    amount     numeric(12,2) not null check (amount >= 0),
    owed       numeric(12,2) not null default 0,
    paid_on    date not null default (now() at time zone 'America/Los_Angeles')::date,
    slabs      int not null default 0,
    certs      jsonb not null default '{}'::jsonb,
    note       text not null default '',
    created_by text not null default '',
    created_at timestamptz not null default now()
  );
  -- slabs we already paid consigners for were paid by LastPack first, so they start out as covered
  if fresh then
    insert into public.repacker_payments (amount, owed, paid_on, slabs, certs, note, created_by)
    select sum(s.amount), sum(s.amount), max(s.sold_date), count(*), jsonb_object_agg(i.cert, s.sold_date), 'Already paid out to consigners before this update', 'System'
      from public.consign_sales s join public.consign_items i on i.id = s.item_id
     where s.repacker ilike 'lastpack' and i.status = 'paid' and i.cert is not null and s.sold_date is not null
    having count(*) > 0;
  end if;
end $do$;

-- admins only, all three
do $do$
declare t text;
begin
  foreach t in array array['repacker_sent', 'consign_drop_prices', 'repacker_payments'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t || '_admin', t);
    execute format('create policy %I on public.%I for all using (public.c_is_admin()) with check (public.c_is_admin())', t || '_admin', t);
    execute format('revoke all on public.%I from public, anon', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
       and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $do$;

notify pgrst, 'reload schema';
select 'update 19: on' as done;
