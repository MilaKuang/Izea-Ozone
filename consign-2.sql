-- Consigner portal update 2: PSA details come from psacard.com cert pages (read by pricer.py), not the PSA API.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once. (consign.sql already includes this.)

create or replace function public.consign_psa_parse(info jsonb, out name text, out set_name text, out num text,
  out grade numeric, out grade_label text, out language text, out game text)
language plpgsql immutable as $$
declare brand text := upper(coalesce(info ->> 'Brand', '') || ' ' || coalesce(info ->> 'Category', '') || ' ' || coalesce(info ->> 'Title', ''));
        g text := coalesce(nullif(info ->> 'CardGrade', ''), info ->> 'GradeDescription', '');
        m text[];
begin
  if coalesce(info ->> 'Title', '') <> '' and coalesce(info ->> 'Subject', '') = '' then
    -- psacard.com cert page title: "2023 POKEMON SVP EN-SV BLACK STAR PROMO #085 PIKACHU WITH GREY FELT HAT"
    m := regexp_match(info ->> 'Title', '^\s*(\d{4})?\s*(.*?)\s+#(\S+)\s+(.+?)\s*$');
    if m is not null then
      name := m[4]; set_name := trim(concat_ws(' ', m[1], m[2])); num := m[3];
    else
      name := info ->> 'Title'; set_name := ''; num := '';
    end if;
  else
    name := trim(concat_ws(' ', nullif(info ->> 'Subject', ''), nullif(info ->> 'Variety', '')));
    set_name := trim(concat_ws(' ', nullif(info ->> 'Year', ''), nullif(info ->> 'Brand', '')));
    num := coalesce(info ->> 'CardNumber', '');
  end if;
  grade_label := g;
  grade := nullif(substring(g from '([0-9]+(\.[05])?)\s*$'), '')::numeric;
  language := case
    when brand ~ 'JAPANESE' then 'Japanese' when brand ~ 'CHINESE' then 'Chinese' when brand ~ 'KOREAN' then 'Korean'
    when brand ~ 'FRENCH' then 'French' when brand ~ 'GERMAN' then 'German' when brand ~ 'ITALIAN' then 'Italian'
    when brand ~ 'SPANISH' then 'Spanish' when brand ~ 'PORTUGUESE' then 'Portuguese' when brand ~ 'INDONESIAN' then 'Indonesian'
    when brand ~ 'THAI' then 'Thai' else 'English' end;
  game := case when brand ~ 'POKEMON|POKÉMON' then 'pokemon' when brand ~ 'DRAGON BALL' then 'dbfw' else 'other' end;
end $$;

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
        it.cl_green := pr.cl_green; it.cl_sales := pr.sales; it.cl_at := pr.finished_at;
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
               and x.status not in ('draft', 'denied', 'qc_failed')) then
      return 'This cert has already been submitted';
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

create or replace function public.consign_peek(p_cert text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare info jsonb; p record;
begin
  if not (public.c_is_consigner() or public.c_is_admin()) then raise exception 'not allowed'; end if;
  select pc.info into info from public.psa_cache pc where pc.cert = regexp_replace(coalesce(p_cert, ''), '\D', '', 'g');
  if info is null then return jsonb_build_object('known', false); end if;
  if (info ->> 'NotFound') = 'true' then return jsonb_build_object('known', true, 'notfound', true); end if;
  p := public.consign_psa_parse(info);
  return jsonb_build_object('known', true, 'game', p.game, 'name', p.name, 'set', p.set_name, 'grade', p.grade, 'language', p.language);
end $$;

revoke all on function public.consign_peek(text) from public, anon;
grant execute on function public.consign_peek(text) to authenticated;
revoke all on function public.consign_fill(public.consign_items) from public, anon, authenticated;
revoke all on function public.consign_check(public.consign_items) from public, anon, authenticated;

-- shows whether the notify secret was filled in (true = still the placeholder: notifications will not send)
select (secret = 'PASTE_NOTIFY_SECRET') as notify_secret_missing from public.consign_notify_cfg;
