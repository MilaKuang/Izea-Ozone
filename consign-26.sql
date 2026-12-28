-- Consigner portal update 26: Pokemon and Dragon Ball slab estimates follow the same rule as the payout.
-- Under $250: Card Ladder green. $250 and up: lowest of the last 3 Card Ladder sales (green if there are no sales).
-- Slabs in a new claim or still in review are updated now if Card Ladder was run in the last 3 days, the rest at their next run.
-- Slabs at QC, locked or paid are not touched.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

do $do$
begin
  update public.consign_rules set price_source = 'cl_tiered', tier_threshold = coalesce(tier_threshold, 250) where id in ('pkmn_slab', 'dbfw_slab');
  perform set_config('consign.trusted', '1', true);
  perform set_config('consign.hush', '1', true);  -- no notifications for this
  update public.consign_items set updated_at = now() where rule_id in ('pkmn_slab', 'dbfw_slab') and status in ('draft', 'submitted');
  perform set_config('consign.trusted', '0', true);
  perform set_config('consign.hush', '0', true);
end $do$;

select 'update 26: on' as done, name, tier_threshold as last_3_sales_from from public.consign_rules where id in ('pkmn_slab', 'dbfw_slab');
