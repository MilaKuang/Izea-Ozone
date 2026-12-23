-- Consigner portal update 16: a slab received before its Card Ladder price arrives still gets its market value.
-- Before, the estimate only filled in up to Approved, so slabs received early stayed on "Pending".
-- Only fills an empty value: a received slab that already has one keeps it.
-- Edits the live functions in place, so nothing from earlier updates is lost.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

do $do$
declare d text; n text;
  a1 text := $q$if it.status in ('draft', 'submitted', 'approved') and (it.estimate_value is null or it.estimate_source like 'Card Ladder%') then$q$;
  b1 text := $q$if (it.status in ('draft', 'submitted', 'approved') and (it.estimate_value is null or it.estimate_source like 'Card Ladder%')) or (it.status = 'received' and it.estimate_value is null) then$q$;
  a2 text := $q$where cert = new.cert and status in ('draft', 'submitted', 'approved')$q$;
  b2 text := $q$where cert = new.cert and (status in ('draft', 'submitted', 'approved') or (status = 'received' and estimate_value is null))$q$;
begin
  d := pg_get_functiondef('public.consign_fill(public.consign_items)'::regprocedure);
  if position(b1 in d) = 0 then
    n := replace(d, a1, b1);
    if n = d then raise exception 'consign_fill looks different than expected, nothing changed'; end if;
    execute n;
  end if;
  d := pg_get_functiondef('public.consign_price_done()'::regprocedure);
  if position(b2 in d) = 0 then
    n := replace(d, a2, b2);
    if n = d then raise exception 'consign_price_done looks different than expected, nothing changed'; end if;
    execute n;
  end if;
end $do$;

select 'received slabs get their market value when the price arrives: on' as done;
