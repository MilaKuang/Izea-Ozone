-- Consigner portal update 24: singles from a Collectr CSV, and name or email change requests.
-- Singles: a consigner uploads their Collectr export. It becomes one lot per category (Pokemon, Dragon Ball) in their claim.
-- The Collectr total is only an estimate. At QC an admin enters what the TCGplayer machine counted, and the payout uses that number.
-- Account: a consigner asks for a new name or login email in Profile, an admin approves or denies it.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once. Needs update 21.

-- ============ singles ============
-- the cards in a lot, kept apart so lists stay quick
create table if not exists public.consign_lot_cards (
  item_id    uuid primary key references public.consign_items(id) on delete cascade,
  file       text not null default '',
  cards      jsonb not null,
  created_at timestamptz not null default now()
);
alter table public.consign_lot_cards enable row level security;
drop policy if exists consign_lot_cards_read on public.consign_lot_cards;
create policy consign_lot_cards_read on public.consign_lot_cards for select using (
  public.c_is_admin() or (public.c_is_consigner() and exists (select 1 from public.consign_items i where i.id = item_id and i.consigner_id = auth.uid())));
revoke all on public.consign_lot_cards from public, anon, authenticated;
grant select on public.consign_lot_cards to authenticated;

do $do$
declare d text; n text;
begin
  -- a lot keeps the numbers it came with: nothing is looked up card by card
  d := pg_get_functiondef('public.consign_fill(public.consign_items)'::regprocedure);
  if position('''lot''' in d) = 0 then
    n := replace(d, $q$  else
    it.grader := null; it.cert := null; it.grade := null; it.grade_label := ''; it.details := null;$q$,
    $q$  elsif (it.details ->> 'lot') = 'true' then
    it.grader := null; it.cert := null; it.grade := null; it.grade_label := ''; it.sku := null; it.product_id := null;
  else
    it.grader := null; it.cert := null; it.grade := null; it.grade_label := ''; it.details := null;$q$);
    if n = d then raise exception 'consign_fill looks different than expected, nothing changed'; end if;
    execute n;
  end if;
  -- its cards were checked against the rules when the file was read
  d := pg_get_functiondef('public.consign_check(public.consign_items)'::regprocedure);
  if position('''lot''' in d) = 0 then
    n := replace(d, $q$  if r.kind = 'slab' then$q$, $q$  if r.kind = 'single' and (it.details ->> 'lot') = 'true' then return null; end if;
  if r.kind = 'slab' then$q$);
    if n = d then raise exception 'consign_check looks different than expected, nothing changed'; end if;
    execute n;
  end if;
  -- wording: a lot counts as its cards, and a payout with singles in it says items
  d := pg_get_functiondef('public.consign_submit(uuid,text,text,text)'::regprocedure);
  if position('''count''' in d) = 0 then
    n := replace(d, $q$select coalesce(sum(est_payout), 0) into tot from$q$, $q$select coalesce(sum(est_payout), 0), sum(case when kind = 'single' then coalesce((details ->> 'count')::int, 1) else 1 end) into tot, n from$q$);
    if n = d then raise exception 'consign_submit looks different than expected, nothing changed'; end if;
    execute n;
  end if;
  d := pg_get_functiondef('public.consign_pay(uuid[],numeric,date,text,text,text)'::regprocedure);
  if position('singles lot' in d) = 0 then
    n := replace(d, $q$n || case when n = 1 then ' slab' else ' slabs' end$q$,
      $q$n || case when exists (select 1 from public.consign_items where payout_id = pid and kind = 'single') /* singles lot */ then case when n = 1 then ' item' else ' items' end when n = 1 then ' slab' else ' slabs' end$q$);
    if n = d then raise exception 'consign_pay looks different than expected, nothing changed'; end if;
    execute n;
  end if;
  d := pg_get_functiondef('public.consign_take_back(uuid[],boolean)'::regprocedure);
  if position(' slab''' in d) > 0 then execute replace(d, $q$' slab'$q$, $q$' item'$q$); end if;
end $do$;

-- why a card from the file isn't counted; null = it counts. Uses the same saved rules as everything else (Settings > What we buy)
create or replace function public.consign_single_why(r public.consign_rules, c jsonb) returns text
language plpgsql stable set search_path = public as $$
declare k text; p numeric := nullif(c ->> 'p', '')::numeric; nm text := lower(coalesce(c ->> 'n', '') || ' ' || coalesce(c ->> 'v', '')); ra text := lower(trim(coalesce(c ->> 'r', '')));
begin
  if array_length(r.languages, 1) > 0 and not ((case when (coalesce(c ->> 'c', '') || ' ' || coalesce(c ->> 's', '')) ~* 'japan' then 'Japanese' else 'English' end) = any(r.languages)) then
    return array_to_string(r.languages, ' or ') || ' only'; end if;
  if array_length(r.conditions, 1) > 0 and not (coalesce(c ->> 'k', 'NM') = any(r.conditions)) then
    return (select string_agg(public.consign_cond_name(x), ' or ') from unnest(r.conditions) x) || ' only'; end if;
  for k in select jsonb_object_keys(r.excluded_rarities) loop if ra = lower(k) then return r.excluded_rarities ->> k; end if; end loop;
  for k in select jsonb_object_keys(r.excluded_names) loop if nm like '%' || lower(k) || '%' then return r.excluded_names ->> k; end if; end loop;
  if array_length(r.allowed_rarities, 1) > 0 and ra <> '' and not (ra = any(select lower(x) from unnest(r.allowed_rarities) x))
     and not exists (select 1 from unnest(r.allowed_names) x where nm like '%' || lower(x) || '%') then
    return coalesce(nullif(r.rarity_label, ''), 'Rarity not accepted'); end if;
  if p > 0 and r.min_value > 0 and p < r.min_value then return 'Under the ' || public.consign_money(r.min_value) || ' minimum'; end if;
  if p > 0 and p > r.max_value then return 'Over the ' || public.consign_money(r.max_value) || ' limit'; end if;
  return null;
end $$;
revoke all on function public.consign_single_why(public.consign_rules, jsonb) from public, anon, authenticated;

-- cards: [{c category, s set, n name, u number, r rarity, v variant, k condition, g graded, q how many, p price each}]
-- p_save false only shows what would be added
create or replace function public.consign_add_lot(p_file text, p_cards jsonb, p_save boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := public.consign_need_consigner(); r public.consign_rules; c jsonb; g text; why text; q int; lim int; had int; cid uuid; nid uuid; cat text;
        lots jsonb := '[]'; other jsonb := '{}'; keep jsonb; skip jsonb; seen jsonb; n int; tot numeric; nop int; pct numeric; k text; sig text;
begin
  if jsonb_typeof(p_cards) is distinct from 'array' or jsonb_array_length(p_cards) = 0 then raise exception 'No cards found in that file'; end if;
  if jsonb_array_length(p_cards) > 6000 then raise exception 'That file has over 6,000 rows. Split it into smaller files'; end if;
  if p_save then perform 1 from public.profiles where id = me for update; end if;
  -- sort each card into a category first
  create temp table if not exists consign_lot_tmp (ord int, g text, c jsonb) on commit drop;
  truncate consign_lot_tmp;
  for c, n in select x.value, x.ordinality from jsonb_array_elements(p_cards) with ordinality x loop
    cat := coalesce(c ->> 'c', '') || ' ' || coalesce(c ->> 's', ''); why := null; g := null;
    q := greatest(1, least(999, coalesce((c ->> 'q')::int, 1)));
    if (c ->> 'g')::boolean then why := 'Graded cards: scan these as slabs';
    elsif cat ~* 'dragon\s*ball' then if cat ~* 'fusion' then g := 'dbfw'; else why := 'Dragon Ball Fusion World only'; end if;
    elsif cat ~* 'pok[eé]mon' or coalesce(c ->> 'c', '') = '' then g := 'pokemon';
    else why := 'Not Pokemon or Dragon Ball'; end if;
    if g is not null and not exists (select 1 from public.consign_rules x where x.kind = 'single' and x.game = g and x.active) then
      why := case g when 'pokemon' then 'Pokemon' else 'Dragon Ball' end || ' singles are not being accepted right now'; g := null; end if;
    if g is null then other := jsonb_set(other, array[why], to_jsonb(coalesce((other ->> why)::int, 0) + q));
    else insert into consign_lot_tmp values (n, g, c); end if;
  end loop;

  for r in select * from public.consign_rules where kind = 'single' and active order by sort loop
    keep := '[]'; skip := '{}'; seen := '{}'; n := 0; tot := 0; nop := 0; lim := r.sku_weekly_limit;
    for c in select t.c from consign_lot_tmp t where t.g = r.game order by t.ord loop
      q := greatest(1, least(999, coalesce((c ->> 'q')::int, 1)));
      why := public.consign_single_why(r, c);
      if why is null and lim is not null then
        k := lower(concat_ws('|', c ->> 's', c ->> 'n', c ->> 'u', c ->> 'v')); had := coalesce((seen ->> k)::int, 0);
        if had + q > lim then
          skip := jsonb_set(skip, array['More than ' || lim || ' of the same card'], to_jsonb(coalesce((skip ->> ('More than ' || lim || ' of the same card'))::int, 0) + had + q - greatest(lim, had)));
          q := greatest(0, lim - had);
        end if;
        seen := jsonb_set(seen, array[k], to_jsonb(had + q));
      end if;
      if why is not null then skip := jsonb_set(skip, array[why], to_jsonb(coalesce((skip ->> why)::int, 0) + q));
      elsif q > 0 then
        keep := keep || jsonb_build_array((c - 'g') || jsonb_build_object('q', q)); n := n + q;
        if coalesce(nullif(c ->> 'p', '')::numeric, 0) > 0 then tot := tot + q * round((c ->> 'p')::numeric, 2); else nop := nop + q; end if;
      end if;
    end loop;
    if n = 0 and skip = '{}' then continue; end if;
    pct := coalesce((select nullif(pf.pay_overrides ->> r.id, '')::numeric from public.profiles pf where pf.id = me), r.pay_pct);
    nid := null;
    if p_save and n > 0 then
      sig := md5(keep::text);
      if exists (select 1 from public.consign_items i where i.consigner_id = me and i.rule_id = r.id and i.details ->> 'sig' = sig and i.status not in ('denied', 'qc_failed', 'paid')) then
        raise exception 'You already added these cards to a claim'; end if;
      perform set_config('consign.trusted', '1', true);
      select id into cid from public.consign_claims where consigner_id = me and status = 'draft';
      if cid is null then insert into public.consign_claims (consigner_id) values (me) returning id into cid; end if;
      insert into public.consign_items (claim_id, consigner_id, rule_id, kind, card_name, set_name, details, pay_pct, estimate_value, estimate_source, estimate_at)
      values (cid, me, r.id, 'single', r.name, to_char(n, 'FM999,999') || case when n = 1 then ' card' else ' cards' end,
              jsonb_build_object('lot', true, 'count', n, 'noprice', nop, 'file', left(coalesce(p_file, ''), 120), 'skipped', skip, 'sig', sig), 0,
              nullif(tot, 0), 'Collectr estimate', now()) returning id into nid;
      insert into public.consign_lot_cards (item_id, file, cards) values (nid, left(coalesce(p_file, ''), 120), keep);
      perform set_config('consign.trusted', '0', true);
    end if;
    lots := lots || jsonb_build_array(jsonb_build_object('id', nid, 'rule', r.id, 'name', r.name, 'count', n, 'total', tot, 'noprice', nop, 'pct', pct, 'payout', round(tot * pct / 100, 2), 'skipped', skip));
  end loop;
  return jsonb_build_object('lots', lots, 'other', other);
end $$;
revoke all on function public.consign_add_lot(text, jsonb, boolean) from public, anon;
grant execute on function public.consign_add_lot(text, jsonb, boolean) to authenticated;

-- both singles categories on. If you turn one off in Settings later, running this file again leaves it off
update public.consign_rules set active = true, updated_by = 'Update 24', updated_at = now() where kind = 'single' and not active and updated_by is null;

-- ============ name and email change requests ============
create table if not exists public.consign_account_requests (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  field      text not null check (field in ('name', 'email')),
  was        text not null default '',
  value      text not null,
  status     text not null default 'pending' check (status in ('pending', 'approved', 'denied', 'cancelled')),
  reason     text not null default '',
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  decided_by text
);
create unique index if not exists consign_account_one_open on public.consign_account_requests (user_id, field) where status = 'pending';
alter table public.consign_account_requests enable row level security;
drop policy if exists consign_account_read on public.consign_account_requests;
create policy consign_account_read on public.consign_account_requests for select using (public.c_is_admin() or (public.c_is_consigner() and user_id = auth.uid()));
revoke all on public.consign_account_requests from public, anon, authenticated;
grant select on public.consign_account_requests to authenticated;

create or replace function public.consign_email_problem(p_email text, p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select case
    when p_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then 'Enter a valid email'
    when exists (select 1 from public.members where lower(email) = p_email) or exists (select 1 from auth.users where lower(email) = p_email and id <> p_user) then 'That email can''t be used. Try a different one' end;
$$;
revoke all on function public.consign_email_problem(text, uuid) from public, anon, authenticated;

create or replace function public.consign_request_change(p_field text, p_value text) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := public.consign_need_consigner(); v text := trim(regexp_replace(coalesce(p_value, ''), '\s+', ' ', 'g')); p public.profiles; bad text;
begin
  select * into p from public.profiles where id = me for update;
  if p_field = 'email' then
    v := lower(v); bad := public.consign_email_problem(v, me); if bad is not null then raise exception '%', bad; end if;
    if v = p.email then raise exception 'That is already your email'; end if;
  elsif p_field = 'name' then
    if length(v) < 2 or length(v) > 60 then raise exception 'Enter a name between 2 and 60 characters'; end if;
    if v = p.display_name then raise exception 'That is already your name'; end if;
  else raise exception 'not allowed'; end if;
  update public.consign_account_requests set status = 'cancelled', decided_at = now() where user_id = me and field = p_field and status = 'pending';
  insert into public.consign_account_requests (user_id, field, was, value) values (me, p_field, case p_field when 'email' then p.email else p.display_name end, v);
  perform public.consign_notify(null, 'account', p.display_name || ' asked to change their ' || p_field, 'To ' || v, 'partner/');
end $$;

create or replace function public.consign_cancel_change(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.consign_account_requests set status = 'cancelled', decided_at = now() where id = p_id and user_id = public.consign_need_consigner() and status = 'pending';
  if not found then raise exception 'That request was already answered'; end if;
end $$;

-- approving an email changes the login itself. Their password stays the same
create or replace function public.consign_decide_change(p_id bigint, p_ok boolean, p_reason text default '') returns void
language plpgsql security definer set search_path = public as $$
declare q public.consign_account_requests; bad text;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  select * into q from public.consign_account_requests where id = p_id for update;
  if q.id is null or q.status <> 'pending' then raise exception 'That request was already answered'; end if;
  if not exists (select 1 from public.profiles where id = q.user_id and role = 'consigner') then raise exception 'Consigner not found'; end if;
  if p_ok and q.field = 'email' then
    bad := public.consign_email_problem(q.value, q.user_id); if bad is not null then raise exception 'That email belongs to another login now, so it can''t be used'; end if;
    update auth.users set email = q.value where id = q.user_id;
    update auth.identities set identity_data = identity_data || jsonb_build_object('email', q.value) where user_id = q.user_id and provider = 'email';
    update public.profiles set email = q.value where id = q.user_id;
  elsif p_ok then
    update public.profiles set display_name = q.value where id = q.user_id;
  end if;
  update public.consign_account_requests set status = case when p_ok then 'approved' else 'denied' end, reason = coalesce(trim(p_reason), ''), decided_at = now(), decided_by = public.c_my_name() where id = p_id;
  perform public.consign_notify(q.user_id, 'account', case when p_ok then 'Your ' || q.field || ' was changed' else 'Your ' || q.field || ' change was not approved' end,
    case when p_ok and q.field = 'email' then 'Sign in with ' || q.value || ' from now on. Your password is the same' when p_ok then 'You now show as ' || q.value else coalesce(nullif(trim(p_reason), ''), 'Message us if you have questions') end, 'partner/');
end $$;

do $do$
declare f text;
begin
  foreach f in array array['consign_request_change(text,text)', 'consign_cancel_change(bigint)', 'consign_decide_change(bigint,boolean,text)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon'; execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
  if not has_table_privilege('auth.users', 'UPDATE') or not has_table_privilege('auth.identities', 'UPDATE') then raise exception 'This login can''t change emails. Tell Claude, nothing was changed'; end if;
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'consign_account_requests') then
    alter publication supabase_realtime add table public.consign_account_requests;
  end if;
end $do$;

notify pgrst, 'reload schema';
select 'update 24: on' as done, string_agg(name || ' ' || rtrim(rtrim(pay_pct::text, '0'), '.') || '%', ', ' order by sort) as singles_on from public.consign_rules where kind = 'single' and active;
