-- Consigner portal update 7: a slab whose payout was already locked still sends the consigner
-- a "Sold" notification when its repacker sale is recorded (first time only, not on a re-import).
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
    update public.consign_items set final_value = round(p_value, 2), final_source = p_repacker || ' accepted it', status = 'locked' where id = p_item;
  end if;
  perform set_config('consign.quiet', '0', true);
  if it.status <> 'locked' then
    select * into it from public.consign_items where id = p_item;
    perform public.consign_notify(it.consigner_id, 'locked', 'Sold: ' || coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert),
      'Your payout is locked at ' || '$' || to_char(it.final_payout, 'FM999,990.00') || ' | we will send it soon');
  elsif was_locked and not had_sale then
    -- payout was already locked: still tell the consigner it sold (once, not on a re-import)
    perform public.consign_notify(it.consigner_id, 'locked', 'Sold: ' || coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert),
      'Your $' || to_char(it.final_payout, 'FM999,990.00') || ' payout goes out once ' || p_repacker || ' pays us');
  end if;
end $$;
