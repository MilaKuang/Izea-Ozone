-- Consigner portal update 5: the last 5 Card Ladder sales (date, where it sold, type, price, link) for each slab.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.
alter table public.consign_price_requests add column if not exists sale_list jsonb;
alter table public.consign_items add column if not exists cl_recent jsonb;

create or replace function public.consign_fill(it public.consign_items) returns public.consign_items
language plpgsql stable security definer set search_path = public as $$
declare r public.consign_rules; c public.consign_catalog; info jsonb; p record; pr record; cl record;
begin
  select * into r from public.consign_rules where id = it.rule_id;
  if r.id is null then raise exception 'Unknown category'; end if;
  it.kind := r.kind;
  if it.status = 'draft' then it.pay_pct := r.pay_pct; end if;
  if r.kind = 'slab' then
    it.grader := upper(coalesce(nullif(trim(it.grader), ''), 'PSA'));
    it.condition := null; it.sku := null; it.product_id := null; it.printing := '';
    if it.grader = 'PSA' and it.cert is not null then
      select pc.info, (select e ->> 'url' from jsonb_array_elements(coalesce(pc.images, '[]')) e
                        order by (e ->> 'front')::boolean desc nulls last limit 1)
        into info, it.image_url from public.psa_cache pc where pc.cert = it.cert;
      if info is not null and (info ->> 'NotFound') = 'true' then
        it.details := info; it.flags := array_remove(it.flags, 'psa_missing');
      elsif info is not null then
        p := public.consign_psa_parse(info);
        it.details := info; it.card_name := p.name; it.set_name := p.set_name; it.card_number := p.num;
        it.grade := p.grade; it.grade_label := p.grade_label; it.language := p.language;
        it.flags := array_remove(it.flags, 'psa_missing');
      elsif not ('psa_missing' = any(it.flags)) then
        it.flags := array_append(it.flags, 'psa_missing');
      end if;
      -- newest Card Ladder answer for this cert (within 3 days)
      select * into pr from public.consign_price_requests q
       where q.cert = it.cert and q.status in ('done', 'notfound') and q.finished_at > now() - interval '3 days'
       order by q.finished_at desc limit 1;
      if pr.id is not null and pr.status = 'done' then
        it.cl_green := pr.cl_green; it.cl_sales := pr.sales; it.cl_at := pr.finished_at; it.cl_recent := pr.sale_list;
        if it.status in ('draft', 'submitted', 'approved') and (it.estimate_value is null or it.estimate_source like 'Card Ladder%') then
          cl := public.consign_cl_value(r, pr.cl_green, pr.sales);
          it.estimate_value := cl.v; it.estimate_source := cl.src; it.estimate_at := pr.finished_at;
        end if;
        it.flags := array_remove(it.flags, 'cl_missing');
      elsif pr.id is not null and pr.status = 'notfound' and not ('cl_missing' = any(it.flags)) then
        it.flags := array_append(it.flags, 'cl_missing');
      end if;
    end if;
  else
    it.grader := null; it.cert := null; it.grade := null; it.grade_label := ''; it.details := null;
    select * into c from public.consign_catalog where sku = it.sku;
    if c.sku is null then raise exception 'Pick the card from the search list'; end if;
    if c.game <> r.game then raise exception 'That card is not in this category' using errcode = 'P0001'; end if;
    it.product_id := c.product_id; it.printing := c.printing; it.card_name := c.name; it.set_name := c.set_name;
    it.card_number := c.number; it.rarity := c.rarity; it.image_url := c.image_url; it.released := c.released;
    it.language := case when c.category_id = 85 then 'Japanese' else 'English' end;
    if it.status in ('draft', 'submitted', 'approved') and (it.estimate_value is null or it.estimate_source like 'TCGplayer%') then
      if r.price_source = 'tcg_low' then
        it.estimate_value := coalesce(c.low, c.market);
        it.estimate_source := case when c.low is not null then 'TCGplayer lowest listing' when c.market is not null then 'TCGplayer market (no listings)' else '' end;
      else
        it.estimate_value := c.market;
        it.estimate_source := case when c.market is not null then 'TCGplayer market (Collectr value set at QC)' else '' end;
      end if;
      it.estimate_at := case when it.estimate_value is null then null else c.priced_at end;
    end if;
  end if;
  return it;
end $$;

create or replace function public.consign_price_done() returns trigger
language plpgsql security definer set search_path = public as $$
declare r public.consign_rules; cl record;
begin
  if new.status not in ('done', 'notfound') or old.status in ('done', 'notfound') then return null; end if;
  perform set_config('consign.trusted', '1', true);
  update public.consign_items set updated_at = now()
   where cert = new.cert and status in ('draft', 'submitted', 'approved');
  if new.purpose = 'qc' and new.item_id is not null and new.status = 'done' then
    select * into r from public.consign_rules where id = (select rule_id from public.consign_items where id = new.item_id);
    cl := public.consign_cl_value(r, new.cl_green, new.sales);
    update public.consign_items set qc_suggest = cl.v, qc_suggest_source = cl.src, qc_suggest_at = now(),
           cl_green = new.cl_green, cl_sales = new.sales, cl_recent = new.sale_list, cl_at = now()
     where id = new.item_id;
  end if;
  perform set_config('consign.trusted', '0', true);
  return null;
end $$;

create or replace function public.consign_evaluate(p_rule text, p_grader text default 'PSA', p_cert text default null,
  p_sku text default null, p_condition text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := public.consign_need_consigner(); it public.consign_items;
begin
  it.id := gen_random_uuid(); it.consigner_id := me; it.rule_id := p_rule; it.status := 'draft'; it.flags := '{}';
  it.grader := p_grader; it.cert := nullif(regexp_replace(coalesce(p_cert, ''), '\D', '', 'g'), '');
  it.sku := p_sku; it.condition := p_condition; it.pay_pct := 0;
  begin
    it := public.consign_fill(it);
  exception when others then
    return jsonb_build_object('eligible', false, 'reason', sqlerrm, 'pending', true);
  end;
  it.ineligible := public.consign_check(it);
  if it.ineligible is null and it.kind = 'slab' and it.grader = 'PSA' then perform public.consign_want_price(it.cert); end if;
  return jsonb_build_object(
    'eligible', it.ineligible is null, 'reason', it.ineligible,
    'value', it.estimate_value, 'source', it.estimate_source, 'pct', it.pay_pct,
    'payout', round(it.estimate_value * it.pay_pct / 100, 2), 'pending', it.estimate_value is null,
    'name', it.card_name, 'set', it.set_name, 'number', it.card_number, 'grade', it.grade, 'grade_label', it.grade_label,
    'language', it.language, 'rarity', it.rarity, 'printing', it.printing, 'image', it.image_url, 'flags', it.flags,
    'cert', it.cert, 'recent', it.cl_recent);
end $$;

notify pgrst, 'reload schema';
