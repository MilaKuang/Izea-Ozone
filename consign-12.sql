-- Consigner portal update 12: markdowns.
-- The QC price is the consigner's value. When a repacker takes a slab, the consigner's locked value is that
-- QC price (marked down or not); the repacker's own value stays in consign_sales, which only admins can read.
-- Admins can also change a slab's consigner value until it is paid (consign_set_value).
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
    update public.consign_items set qc_value = coalesce(qc_value, round(p_value, 2)), qc_source = case when qc_value is null then p_repacker else qc_source end,
           status = 'qc_passed' where id = p_item;
  end if;
  if it.status <> 'locked' then
    -- the consigner is paid on the QC price (which may be marked down), not on the repacker's value
    update public.consign_items set final_value = coalesce(qc_value, round(p_value, 2)), final_source = p_repacker || ' accepted it', status = 'locked' where id = p_item;
  end if;
  perform set_config('consign.quiet', '0', true);
  if it.status <> 'locked' then
    select * into it from public.consign_items where id = p_item;
    perform public.consign_notify(it.consigner_id, 'locked', 'Sold: ' || coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert),
      'Your payout is locked at ' || '$' || to_char(it.final_payout, 'FM999,990.00') || ' | we will send it soon');
  elsif was_locked and not had_sale then
    perform public.consign_notify(it.consigner_id, 'locked', 'Sold: ' || coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert),
      'Your $' || to_char(it.final_payout, 'FM999,990.00') || ' payout goes out once ' || p_repacker || ' pays us');
  end if;
end $$;

-- change the consigner's value on a slab that passed QC or is locked, any time before it is paid.
-- A locked slab stays locked; no notification is sent for the change.
create or replace function public.consign_set_value(p_item uuid, p_value numeric) returns void
language plpgsql security definer set search_path = public as $$
declare it public.consign_items; src text;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  if p_value is null or p_value <= 0 then raise exception 'Enter a value'; end if;
  select * into it from public.consign_items where id = p_item for update;
  if it.id is null then raise exception 'Slab not found'; end if;
  if it.status = 'paid' then raise exception 'This slab is already paid out'; end if;
  if it.status not in ('received', 'qc_passed', 'locked') then raise exception 'Set the estimate instead: this slab is %', it.status; end if;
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
grant execute on function public.consign_set_value(uuid, numeric) to authenticated;
