-- Consigner portal update 3: a slab can be submitted again once its earlier claim is finished (paid, denied or returned).
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once. (consign.sql already includes this.)

drop index if exists public.consign_cert_once;
create unique index consign_cert_once on public.consign_items (cert)
  where cert is not null and status not in ('draft', 'denied', 'qc_failed', 'paid');

create or replace function public.consign_check(it public.consign_items) returns text
language plpgsql stable security definer set search_path = public as $$
declare r public.consign_rules; k text; v numeric; n int; wk date; txt text; ok boolean; p record;
begin
  select * into r from public.consign_rules where id = it.rule_id;
  if not r.active then return r.name || ' are not being accepted right now'; end if;
  if r.kind = 'slab' then
    if not (it.grader = any(r.graders)) then return array_to_string(r.graders, ', ') || ' only'; end if;
    if it.cert is null then return 'Enter the cert number'; end if;
    if exists (select 1 from public.consign_items x where x.cert = it.cert and x.id <> it.id
               and x.status not in ('draft', 'denied', 'qc_failed', 'paid')) then
      return 'This cert is already in a claim that is not finished yet';
    end if;
    if exists (select 1 from public.consign_items x where x.cert = it.cert and x.id <> it.id
               and x.status = 'draft' and x.consigner_id = it.consigner_id) then
      return 'This cert is already in your claim';
    end if;
    if it.details is not null and (it.details ->> 'NotFound') = 'true' then
      return 'PSA has no slab with cert ' || it.cert || '. Check the number';
    end if;
    if it.details is not null then
      p := public.consign_psa_parse(it.details);
      if p.game <> r.game then
        return 'This slab is not a ' || case r.game when 'pokemon' then 'Pokemon' else 'Dragon Ball' end || ' card';
      end if;
      txt := upper(coalesce(it.details ->> 'Brand', '') || ' ' || coalesce(it.details ->> 'Variety', '') || ' ' || coalesce(it.details ->> 'Title', ''));
      for k in select jsonb_object_keys(r.excluded_sets) loop
        if txt like '%' || upper(k) || '%' then return r.excluded_sets ->> k; end if;
      end loop;
      if array_length(r.required_sets, 1) > 0 then
        select bool_or(txt like '%' || upper(x) || '%') into ok from unnest(r.required_sets) x;
        if not ok then return coalesce(nullif(r.required_label, ''), 'Set not accepted'); end if;
      end if;
      if r.min_grade is not null and (it.grade is null or it.grade < r.min_grade) then
        return it.grader || ' ' || rtrim(rtrim(r.min_grade::text, '0'), '.') || ' or higher only';
      end if;
      if array_length(r.languages, 1) > 0 and not (it.language = any(r.languages)) then
        return array_to_string(r.languages, ' or ') || ' only';
      end if;
    end if;
  else
    if it.sku is null then return 'Pick the card from the search list'; end if;
    if r.min_release is not null and it.released is not null and it.released < r.min_release then
      return coalesce(nullif(r.release_label, ''), 'Set too old') || ' only';
    end if;
    if array_length(r.languages, 1) > 0 and not (it.language = any(r.languages)) then
      return array_to_string(r.languages, ' or ') || ' only';
    end if;
    if array_length(r.conditions, 1) > 0 and not (coalesce(it.condition, '') = any(r.conditions)) then
      return (select string_agg(public.consign_cond_name(x), ' or ') from unnest(r.conditions) x) || ' only';
    end if;
    for k in select jsonb_object_keys(r.excluded_rarities) loop
      if lower(it.rarity) = lower(k) then return r.excluded_rarities ->> k; end if;
    end loop;
    for k in select jsonb_object_keys(r.excluded_names) loop
      if lower(it.card_name) like '%' || lower(k) || '%' then return r.excluded_names ->> k; end if;
    end loop;
    if array_length(r.allowed_rarities, 1) > 0 then
      ok := lower(it.rarity) = any(select lower(x) from unnest(r.allowed_rarities) x)
            or exists (select 1 from unnest(r.allowed_names) x where lower(it.card_name) like '%' || lower(x) || '%');
      if not ok then return coalesce(nullif(r.rarity_label, ''), 'Rarity not accepted'); end if;
    end if;
    if r.sku_weekly_limit is not null then
      wk := coalesce(it.week_start, public.consign_week_of(now()));
      select count(*) into n from public.consign_items x
       where x.consigner_id = it.consigner_id and x.sku = it.sku and x.id <> it.id
         and ((x.status not in ('draft', 'denied', 'qc_failed') and x.week_start = wk) or x.status = 'draft');
      if n >= r.sku_weekly_limit then
        return 'Weekly limit of ' || r.sku_weekly_limit || ' reached for this card';
      end if;
    end if;
  end if;
  v := coalesce(it.final_value, it.qc_value, it.estimate_value);
  if v is not null then
    if r.min_value is not null and r.min_value > 0 and v < r.min_value then return 'Under the ' || public.consign_money(r.min_value) || ' minimum'; end if;
    if r.max_value is not null and v > r.max_value then return 'Over the ' || public.consign_money(r.max_value) || ' limit'; end if;
  end if;
  return null;
end $$;

select 'resubmit after finish: on' as done;
