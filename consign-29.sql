-- Consigner portal update 29: fixes paying a consigner by wire ("function unnest(jsonb) does not exist").
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once. Needs update 27.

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

select 'update 29: on' as done;
