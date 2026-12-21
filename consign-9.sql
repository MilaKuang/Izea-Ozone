-- Consigner portal update 9: payouts are made per claim instead of per week.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

alter table public.consign_payouts add column if not exists claim_id uuid references public.consign_claims(id) on delete set null;
create index if not exists consign_payouts_claim on public.consign_payouts (claim_id);

-- older payouts: link the claim when all of the payout's slabs came from one claim
update public.consign_payouts p set claim_id = x.claim_id
from (select payout_id, min(claim_id::text)::uuid as claim_id from public.consign_items
      where payout_id is not null group by payout_id having count(distinct claim_id) = 1) x
where p.id = x.payout_id and p.claim_id is null;

-- pay slabs from one claim (one consigner); the payout is filed under that claim
create or replace function public.consign_pay(p_items uuid[], p_amount numeric, p_date date, p_paid_by text,
  p_method text default '', p_note text default '') returns uuid
language plpgsql security definer set search_path = public as $$
declare c uuid; w date; cl uuid; n int; pid uuid;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  if coalesce(array_length(p_items, 1), 0) = 0 then raise exception 'Pick the items you paid for'; end if;
  select min(consigner_id::text)::uuid, min(week_start), min(claim_id::text)::uuid into c, w, cl from public.consign_items where id = any(p_items);
  if (select count(distinct consigner_id) from public.consign_items where id = any(p_items)) <> 1 then raise exception 'Pick items from one consigner'; end if;
  if (select count(distinct claim_id) from public.consign_items where id = any(p_items)) <> 1 then raise exception 'Pick items from one claim'; end if;
  if exists (select 1 from public.consign_items where id = any(p_items) and status <> 'locked') then raise exception 'Only items with a locked payout can be paid'; end if;
  if p_amount is null or p_amount < 0 then raise exception 'Enter the amount paid'; end if;
  insert into public.consign_payouts (consigner_id, week_start, claim_id, amount, paid_date, paid_by, method, note, created_by)
  values (c, w, cl, round(p_amount, 2), coalesce(p_date, (now() at time zone 'America/Los_Angeles')::date), coalesce(p_paid_by, 'Ozone'),
          coalesce(p_method, ''), coalesce(p_note, ''), public.c_my_name())
  returning id into pid;
  update public.consign_items set status = 'paid', payout_id = pid where id = any(p_items);
  select count(*) into n from public.consign_items where payout_id = pid;
  perform public.consign_notify(c, 'paid', 'Paid ' || '$' || to_char(round(p_amount, 2), 'FM999,999,990.00'),
    'Claim #' || (select seq from public.consign_claims where id = cl) || ' | ' || n || case when n = 1 then ' slab' else ' slabs' end
      || coalesce(' via ' || nullif(p_method, ''), ''), 'partner/');
  return pid;
end $$;
