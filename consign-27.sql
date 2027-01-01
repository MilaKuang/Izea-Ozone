-- Consigner portal update 27: wire is a payout method, and every wire puts a $25 fee in the repack ledger.
-- The fee goes in the open week as spend by whoever sent the wire (Ozone or Ferex). Undoing the payout takes the fee back out.
-- Consigners only see "Wire" as the method, never the fee.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

alter table public.profiles drop constraint if exists profiles_payout_type_check;
alter table public.profiles add constraint profiles_payout_type_check
  check (payout_type in ('venmo', 'zelle', 'cashapp', 'paypal', 'wire', 'cash', 'other'));

alter table public.spend add column if not exists consign_payout_id uuid references public.consign_payouts(id) on delete cascade;
create unique index if not exists spend_consign_payout on public.spend (consign_payout_id) where consign_payout_id is not null;

create or replace function public.consign_wire_fee() returns trigger
language plpgsql security definer set search_path = public as $$
declare wk uuid; who text;
begin
  if new.method !~* '^\s*wire' or current_setting('consign.nofee', true) = '1' then return null; end if;
  select id into wk from public.weeks where closed is not true order by start_date desc limit 1;
  if wk is null then raise exception 'The repack ledger has no open week to put the wire fee in'; end if;
  select x into who from public.settings s, jsonb_array_elements_text(to_jsonb(s.partners)) x where lower(x) = lower(new.paid_by) limit 1;
  insert into public.spend (week_id, partner, amount, entry_date, note, consign_payout_id)
  values (wk, coalesce(who, new.paid_by), 25, new.paid_date,
          'Wire fee | ' || coalesce((select display_name from public.profiles where id = new.consigner_id), 'consigner')
            || coalesce(' claim #' || (select seq from public.consign_claims where id = new.claim_id), ''), new.id);
  return null;
end $$;
revoke all on function public.consign_wire_fee() from public, anon, authenticated;
drop trigger if exists x_wire_fee on public.consign_payouts;
create trigger x_wire_fee after insert on public.consign_payouts for each row execute function public.consign_wire_fee();

-- one wire that covers a second claim: same as consign_pay, without another fee
create or replace function public.consign_pay_nofee(p_items uuid[], p_amount numeric, p_date date, p_paid_by text,
  p_method text default '', p_note text default '') returns uuid
language plpgsql security definer set search_path = public as $$
declare pid uuid;
begin
  perform set_config('consign.nofee', '1', true);
  pid := public.consign_pay(p_items, p_amount, p_date, p_paid_by, p_method, p_note);
  perform set_config('consign.nofee', '0', true);
  return pid;
end $$;
revoke all on function public.consign_pay_nofee(uuid[], numeric, date, text, text, text) from public, anon;
grant execute on function public.consign_pay_nofee(uuid[], numeric, date, text, text, text) to authenticated;

notify pgrst, 'reload schema';
select 'update 27: on' as done;
