-- Consigner portal update 14: a slab scanned under the wrong category moves to the right one once PSA details come in.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

-- Runs twice around the item guard: before it for drafts, after it for submitted slabs (the guard keeps their category as is).
-- Approved and later slabs are never moved.
create or replace function public.consign_right_category() returns trigger
language plpgsql security definer set search_path = public as $$
declare r public.consign_rules; alt public.consign_rules; info jsonb; g text; was text;
begin
  was := case when tg_op = 'INSERT' then 'draft' else old.status end;
  if new.cert is null or upper(coalesce(new.grader, 'PSA')) <> 'PSA' then return new; end if;
  if tg_name = 'a_category' and was <> 'draft' then return new; end if;
  if tg_name = 'b_category' and not (was = 'submitted' and new.status = 'submitted') then return new; end if;
  select * into r from public.consign_rules where id = new.rule_id;
  if r.id is null or r.kind <> 'slab' then return new; end if;
  select pc.info into info from public.psa_cache pc where pc.cert = new.cert;
  if info is null or (info ->> 'NotFound') = 'true' then return new; end if;
  g := (public.consign_psa_parse(info)).game;
  if g = r.game then return new; end if;
  select * into alt from public.consign_rules where kind = 'slab' and active and game = g order by sort limit 1;
  if alt.id is null then return new; end if;
  new.rule_id := alt.id;
  new.pay_pct := coalesce((select nullif(pf.pay_overrides ->> alt.id, '')::numeric from public.profiles pf where pf.id = new.consigner_id), alt.pay_pct);
  if tg_name = 'b_category' then
    new := public.consign_fill(new);
    new.ineligible := public.consign_check(new);
  end if;
  return new;
end $$;
revoke all on function public.consign_right_category() from public, anon, authenticated;

drop trigger if exists a_category on public.consign_items;
create trigger a_category before insert or update on public.consign_items for each row execute function public.consign_right_category();
drop trigger if exists b_category on public.consign_items;
create trigger b_category before insert or update on public.consign_items for each row execute function public.consign_right_category();

select 'slabs sort into the right category: on' as done;
