-- Consigner portal update 20 (run update 19 first).
-- 1. Prices checked from Drop off stay with admins until the slab is locked. Before, the new Card Ladder price and sales showed
--    up in the consigner's portal as soon as the check finished, and slabs not marked received yet got a new estimate.
-- 2. Locking a consigner's slabs sends them one notification with the total, however many slabs there are.
-- Edits the live functions in place, so nothing from earlier updates is lost.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

-- ============ 1. quiet price checks ============
alter table public.consign_price_requests add column if not exists quiet boolean not null default false;

create table if not exists public.consign_drop_checks (
  item_id  uuid primary key references public.consign_items(id) on delete cascade,
  cl_green numeric(12,2),
  sales    numeric(12,2)[],
  recent   jsonb,
  at       timestamptz not null default now()
);
alter table public.consign_drop_checks enable row level security;
drop policy if exists consign_drop_checks_admin on public.consign_drop_checks;
create policy consign_drop_checks_admin on public.consign_drop_checks for all using (public.c_is_admin()) with check (public.c_is_admin());
revoke all on public.consign_drop_checks from public, anon;
grant select, insert, update, delete on public.consign_drop_checks to authenticated;

do $do$
declare d text; n text; x record;
begin
  for x in select * from (values
    -- a finished quiet check only goes on the admins' list
    ('public.consign_price_done()', $q$  perform set_config('consign.trusted', '1', true);$q$,
     $q$  if new.quiet then
    if new.status = 'done' and new.item_id is not null then
      insert into public.consign_drop_checks (item_id, cl_green, sales, recent, at) values (new.item_id, new.cl_green, new.sales, new.sale_list, now())
      on conflict (item_id) do update set cl_green = excluded.cl_green, sales = excluded.sales, recent = excluded.recent, at = excluded.at;
    end if;
    return null;
  end if;
  perform set_config('consign.trusted', '1', true);$q$, 'new.quiet'),
    -- and no later edit of the slab picks it up
    ('public.consign_fill(public.consign_items)', $q$where q.cert = it.cert and q.status in$q$, $q$where q.cert = it.cert and not q.quiet and q.status in$q$, 'not q.quiet'),
    -- a new claim for the same cert still gets its own price
    ('public.consign_want_price(text,text,uuid)', $q$where cert = p_cert and (status in$q$, $q$where cert = p_cert and not quiet and (status in$q$, 'not quiet'),
    -- several slabs locked together: their own messages are held back
    ('public.consign_notify(uuid,text,text,text,text)', $q$  insert into public.consign_notify_q$q$, $q$  if current_setting('consign.hush', true) = '1' then return; end if;
  insert into public.consign_notify_q$q$, 'consign.hush')
  ) v(fn, a, b, mark) loop
    d := pg_get_functiondef(x.fn::regprocedure);
    if position(x.mark in d) = 0 then
      n := replace(d, x.a, x.b);
      if n = d then raise exception '% looks different than expected, nothing changed', x.fn; end if;
      execute n;
    end if;
  end loop;
end $do$;

-- ============ 2. one lock, one message ============
-- p_rows: [{"item": id, "value": LastPack's price, "date": day, "consigner_value": n or null, "basis": text}]
-- A slab that fails is reported back and doesn't stop the others.
create or replace function public.consign_dropoff_many(p_rows jsonb, p_pct numeric, p_file text default '') returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; it public.consign_items; c public.consign_drop_checks; res text; told boolean; ok jsonb := '[]'; bad jsonb := '[]'; t jsonb := '{}'; k text;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  for r in select * from jsonb_array_elements(p_rows) loop
    begin
      perform set_config('consign.hush', '1', true);
      select not exists (select 1 from public.consign_sales where item_id = (r ->> 'item')::uuid) into told;
      res := public.consign_dropoff((r ->> 'item')::uuid, (r ->> 'value')::numeric, p_pct, (r ->> 'date')::date, p_file,
                                    (r ->> 'consigner_value')::numeric, coalesce(r ->> 'basis', ''));
      -- the price we checked shows from now on
      select * into c from public.consign_drop_checks where item_id = (r ->> 'item')::uuid;
      if c.item_id is not null and res = 'locked' then
        update public.consign_price_requests set quiet = false where item_id = c.item_id and quiet and status = 'done';
        update public.consign_items set cl_green = c.cl_green, cl_sales = c.sales, cl_recent = c.recent, cl_at = c.at where id = c.item_id;
        delete from public.consign_drop_checks where item_id = c.item_id;
      end if;
      ok := ok || (r -> 'item');
      if res = 'locked' or (res = 'recorded' and told) then
        select * into it from public.consign_items where id = (r ->> 'item')::uuid;
        k := it.consigner_id::text;
        t := jsonb_set(t, array[k], jsonb_build_object('n', coalesce((t -> k ->> 'n')::int, 0) + 1, 'sum', coalesce((t -> k ->> 'sum')::numeric, 0) + it.final_payout,
               'name', coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert)));
      end if;
    exception when others then
      bad := bad || jsonb_build_object('item', r -> 'item', 'error', sqlerrm);
    end;
  end loop;
  perform set_config('consign.hush', '0', true);
  perform set_config('consign.quiet', '0', true);
  for k in select jsonb_object_keys(t) loop
    perform public.consign_notify(k::uuid, 'locked',
      'Sold: ' || case when (t -> k ->> 'n')::int = 1 then t -> k ->> 'name' else (t -> k ->> 'n') || ' slabs' end,
      case when (t -> k ->> 'n')::int = 1 then 'Your payout is locked at $' else 'Your payouts are locked, $' end
        || to_char((t -> k ->> 'sum')::numeric, 'FM999,999,990.00') || case when (t -> k ->> 'n')::int = 1 then '' else ' in total' end || ' | paid once LastPack pays us');
  end loop;
  return jsonb_build_object('ok', ok, 'bad', bad);
end $$;
revoke all on function public.consign_dropoff_many(jsonb, numeric, text) from public, anon;
grant execute on function public.consign_dropoff_many(jsonb, numeric, text) to authenticated;

notify pgrst, 'reload schema';
select 'update 20: on' as done;
