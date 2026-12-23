-- Consigner portal update 15: admins can add a slab to a claim at pickup.
-- When a pickup scan finds a slab the consigner brought but didn't submit, an admin can add it to that claim.
-- It goes in as received (it is in our hands), with the consigner's category rate.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

create or replace function public.consign_admin_add(p_claim uuid, p_cert text, p_rule text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare c public.consign_claims; r public.consign_rules; v_cert text := nullif(regexp_replace(coalesce(p_cert, ''), '\D', '', 'g'), '');
        g text; pct numeric; nid uuid; other record;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  if v_cert is null then raise exception 'Enter a cert number'; end if;
  select * into c from public.consign_claims where id = p_claim;
  if c.id is null then raise exception 'Claim not found'; end if;
  select i.status, p.display_name into other from public.consign_items i join public.profiles p on p.id = i.consigner_id
   where i.cert = v_cert and i.status not in ('denied', 'qc_failed') limit 1;
  if found then raise exception 'Cert % is already in the portal (% | %)', v_cert, other.display_name, other.status; end if;
  -- the category: the one asked for, else the game PSA says it is, else the claim's first slab's
  if p_rule is not null then select * into r from public.consign_rules where id = p_rule; end if;
  if r.id is null then
    select (public.consign_psa_parse(pc.info)).game into g from public.psa_cache pc where pc.cert = v_cert and coalesce(pc.info ->> 'NotFound', '') <> 'true';
    if g is not null then select * into r from public.consign_rules where kind = 'slab' and active and game = g order by sort limit 1; end if;
  end if;
  if r.id is null then
    select ru.* into r from public.consign_items i join public.consign_rules ru on ru.id = i.rule_id where i.claim_id = p_claim and i.kind = 'slab' order by i.seq limit 1;
  end if;
  if r.id is null then select * into r from public.consign_rules where kind = 'slab' and active order by sort limit 1; end if;
  pct := coalesce((select nullif(pf.pay_overrides ->> r.id, '')::numeric from public.profiles pf where pf.id = c.consigner_id), r.pay_pct);
  perform set_config('consign.quiet', '1', true);
  -- in as approved so the Card Ladder estimate fills in, then straight to received
  insert into public.consign_items (claim_id, consigner_id, rule_id, kind, grader, cert, pay_pct, status, status_reason)
  values (p_claim, c.consigner_id, r.id, 'slab', 'PSA', v_cert, pct, 'approved', '')
  returning id into nid;
  update public.consign_items set status = 'received', flags = array_append(array_remove(flags, 'pickup_add'), 'pickup_add') where id = nid;
  perform set_config('consign.quiet', '0', true);
  perform public.consign_want_price(v_cert);
  return nid;
end $$;
revoke all on function public.consign_admin_add(uuid, text, text) from public, anon;
grant execute on function public.consign_admin_add(uuid, text, text) to authenticated;

select 'admins can add slabs at pickup: on' as done;
