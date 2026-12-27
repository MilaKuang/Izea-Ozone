-- Consigner portal update 22: consigners no longer see which repacker took a slab.
-- The price source reads "Set when it sold", and Sold messages say "once we're paid". Only wording changes, never a price or a payout.
-- Admins still see the repacker on every sale. Needs updates 19 and 20.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

do $do$
declare d text; n text;
begin
  d := pg_get_functiondef('public.consign_record_sale(uuid,text,numeric,numeric,date,text)'::regprocedure);
  if position('accepted it' in d) > 0 or position('once LastPack pays us' in d) > 0 then
    n := replace(d, $q$p_repacker || ' accepted it'$q$, $q$'Set when it sold'$q$);
    n := replace(n, $q$once LastPack pays us$q$, $q$once we are paid for it$q$);
    n := replace(n, $q$' payout goes out once ' || p_repacker || ' pays us'$q$, $q$' payout goes out once we are paid for it'$q$);
    if position('accepted it' in n) > 0 or position('pays us' in n) > 0 then raise exception 'consign_record_sale looks different than expected, nothing changed'; end if;
    execute n;
  end if;
  d := pg_get_functiondef((select oid from pg_proc where proname = 'consign_dropoff_many' and pronamespace = 'public'::regnamespace));
  if position('once LastPack pays us' in d) > 0 then
    execute replace(d, 'paid once LastPack pays us', 'paid once we are paid for them');
  end if;

  -- slabs already sold: same wording
  alter table public.consign_items disable trigger user;
  update public.consign_items set final_source = 'Set when it sold' where final_source ~* '(lastpack|triumph)';
  update public.consign_items set qc_source = 'Set when it sold' where qc_source ~* '^(lastpack|triumph)';
  alter table public.consign_items enable trigger user;
end $do$;

select 'update 22: on' as done, count(*) as slabs_still_naming_a_repacker from public.consign_items
where concat_ws(' ', estimate_source, qc_source, final_source) ~* '(lastpack|triumph)';
