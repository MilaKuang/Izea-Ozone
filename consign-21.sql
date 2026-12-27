-- Consigner portal update 21: consigners can take slabs back while they are still in review.
-- One slab, a few, or a whole claim. Either removed for good, or moved to their new claim so nothing has to be scanned again.
-- Once a slab is approved it stays: admins handle those. Admins get one notification per change, and it is written in the history.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

-- a slab may only change claims while its consigner moves it back to their draft
do $do$
declare d text; n text;
  a text := $q$new.consigner_id := old.consigner_id; new.claim_id := old.claim_id;$q$;
  b text := $q$new.consigner_id := old.consigner_id;
  if not (current_setting('consign.moving', true) = '1' and old.status = 'submitted' and new.status = 'draft') then new.claim_id := old.claim_id; end if;$q$;
begin
  d := pg_get_functiondef('public.consign_items_guard()'::regprocedure);
  if position('consign.moving' in d) = 0 then
    n := replace(d, a, b);
    if n = d then raise exception 'consign_items_guard looks different than expected, nothing changed'; end if;
    execute n;
  end if;
end $do$;

-- p_move: true = to my new claim, false = removed. Returns how many were taken back; slabs that were reviewed meanwhile stay.
create or replace function public.consign_take_back(p_items uuid[], p_move boolean default false) returns int
language plpgsql security definer set search_path = public as $$
declare me uuid := public.consign_need_consigner(); ids uuid[]; from_claims uuid[]; certs jsonb; nos text; cid uuid; n int; who text;
begin
  perform 1 from public.profiles where id = me for update;  -- one change at a time per consigner, like submitting
  select array_agg(id) into ids from (
    select id from public.consign_items where id = any(p_items) and consigner_id = me and status = 'submitted' for update) x;
  n := coalesce(array_length(ids, 1), 0);
  if n = 0 then raise exception 'These slabs were already reviewed. Message us to change them'; end if;
  select array_agg(distinct i.claim_id), jsonb_agg(coalesce(i.cert, i.card_name) order by i.seq), string_agg(distinct '#' || c.seq, ', ')
    into from_claims, certs, nos
    from public.consign_items i join public.consign_claims c on c.id = i.claim_id where i.id = any(ids);
  perform set_config('consign.trusted', '1', true);
  if p_move then
    select id into cid from public.consign_claims where consigner_id = me and status = 'draft';
    if cid is null then insert into public.consign_claims (consigner_id) values (me) returning id into cid; end if;
    perform set_config('consign.moving', '1', true);
    update public.consign_items set status = 'draft', claim_id = cid, week_start = null where id = any(ids);
    perform set_config('consign.moving', '0', true);
  else
    delete from public.consign_items where id = any(ids);
  end if;
  -- a claim with nothing left in it goes away
  delete from public.consign_claims c where c.id = any(from_claims) and c.status = 'submitted'
    and not exists (select 1 from public.consign_items i where i.claim_id = c.id);
  perform set_config('consign.trusted', '0', true);
  insert into public.consign_log (by_name, kind, consigner_id, was, now, detail)
  values (public.consign_log_who(), 'took_back', me, 'Claim ' || nos, case when p_move then 'moved to a new claim' else 'removed' end, jsonb_build_object('certs', certs));
  select display_name into who from public.profiles where id = me;
  perform public.consign_notify(null, 'took_back', who || case when p_move then ' moved ' else ' removed ' end || n || ' slab' || case when n = 1 then '' else 's' end,
    'From claim ' || nos || case when p_move then ' | they are putting them in a new claim' else '' end, 'partner/');
  return n;
end $$;
revoke all on function public.consign_take_back(uuid[], boolean) from public, anon;
grant execute on function public.consign_take_back(uuid[], boolean) to authenticated;

notify pgrst, 'reload schema';
select 'update 21: on' as done;
