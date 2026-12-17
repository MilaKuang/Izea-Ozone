-- Consigner portal (partner/). A separate area from the repack ledger: its own logins, weeks, numbers and payouts.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.
-- Needs the repack ledger's setup.sql and upgrade.sql (members list and psa_cache) to be in place already.
-- Before running, replace PASTE_NOTIFY_SECRET near the bottom with your NOTIFY_SECRET (the same one upgrade-12.sql uses).

create schema if not exists extensions;
create extension if not exists pg_trgm with schema extensions;

-- ============ who is who ============
-- admins are the repack ledger members list (Alex, Mila, Izea); consigners have a profile with role consigner
create table if not exists public.profiles (
  id            uuid primary key references auth.users(id) on delete cascade,
  email         text not null unique check (email = lower(email)),
  role          text not null default 'consigner' check (role in ('admin', 'consigner')),
  display_name  text not null default '',
  active        boolean not null default true,
  payout_type   text check (payout_type in ('venmo', 'zelle', 'cashapp', 'paypal', 'cash', 'other')),
  payout_handle text not null default '',
  phone         text not null default '',
  created_at    timestamptz not null default now(),
  created_by    text
);

create or replace function public.c_is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_member();
$$;

create or replace function public.c_is_consigner() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles p
                 where p.id = auth.uid() and p.role = 'consigner' and p.active)
         and not public.is_member();
$$;

create or replace function public.c_my_name() returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select name from public.members where email = lower(coalesce(auth.jwt() ->> 'email', ''))),
    (select nullif(display_name, '') from public.profiles where id = auth.uid()),
    'Unknown');
$$;

-- the role on a profile can only be changed by an admin, and a members email is always an admin
create or replace function public.c_profiles_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.email := lower(new.email);
  if exists (select 1 from public.members where email = new.email) then new.role := 'admin'; end if;
  if tg_op = 'UPDATE' and not public.c_is_admin() and current_setting('consign.trusted', true) is distinct from '1' then
    new.role := old.role; new.active := old.active; new.email := old.email; new.display_name := old.display_name;
  end if;
  if tg_op = 'INSERT' and new.created_by is null then new.created_by := public.c_my_name(); end if;
  return new;
end $$;
drop trigger if exists a_guard on public.profiles;
create trigger a_guard before insert or update on public.profiles for each row execute function public.c_profiles_guard();

-- the three admins get profiles too (used for names and payout methods, never for access)
insert into public.profiles (id, email, role, display_name)
select u.id, lower(u.email), 'admin', m.name
  from auth.users u join public.members m on m.email = lower(u.email)
on conflict (id) do nothing;

-- ============ settings for the consigner area ============
create table if not exists public.consign_settings (
  id            int primary key default 1 check (id = 1),
  reset_day     int not null default 5 check (reset_day between 0 and 6),
  psa_daily_cap int not null default 20 check (psa_daily_cap >= 0),
  updated_at    timestamptz not null default now(),
  updated_by    text
);
insert into public.consign_settings (id, reset_day)
select 1, coalesce((select reset_day from public.settings where id = 1), 5)
on conflict (id) do nothing;

-- the week a moment belongs to: the most recent reset day (Pacific time) on or before it
create or replace function public.consign_week_of(p_ts timestamptz default now()) returns date
language sql stable security definer set search_path = public as $$
  select d - ((extract(dow from d)::int - s.reset_day + 7) % 7)
    from (select (p_ts at time zone 'America/Los_Angeles')::date as d) x,
         public.consign_settings s where s.id = 1;
$$;

-- ============ buy categories (editable) ============
create table if not exists public.consign_rules (
  id                text primary key,
  name              text not null,
  kind              text not null check (kind in ('slab', 'single')),
  game              text not null check (game in ('pokemon', 'dbfw')),
  pay_pct           numeric(5,2) not null check (pay_pct > 0 and pay_pct <= 100),
  active            boolean not null default true,
  sort              int not null default 0,
  graders           text[] not null default '{PSA}',
  min_grade         numeric(3,1),
  languages         text[] not null default '{}',
  min_value         numeric(12,2),
  max_value         numeric(12,2),
  price_source      text not null check (price_source in ('cl_tiered', 'cl_green', 'tcg_market', 'tcg_low')),
  tier_threshold    numeric(12,2),
  min_release       date,
  release_label     text not null default '',
  conditions        text[] not null default '{}',
  allowed_rarities  text[] not null default '{}',
  allowed_names     text[] not null default '{}',
  rarity_label      text not null default '',
  excluded_rarities jsonb not null default '{}',
  excluded_names    jsonb not null default '{}',
  required_sets     text[] not null default '{}',
  required_label    text not null default '',
  excluded_sets     jsonb not null default '{}',
  sku_weekly_limit  int check (sku_weekly_limit > 0),
  payout_note       text not null default '',
  updated_at        timestamptz not null default now(),
  updated_by        text
);

insert into public.consign_rules
  (id, name, kind, game, pay_pct, sort, graders, min_grade, languages, min_value, max_value, price_source, tier_threshold,
   min_release, release_label, conditions, allowed_rarities, allowed_names, rarity_label, excluded_rarities, excluded_names,
   required_sets, required_label, excluded_sets, sku_weekly_limit, payout_note)
values
  ('pkmn_slab', 'Pokemon slabs', 'slab', 'pokemon', 87, 1, '{PSA}', 7, '{English,Japanese}', null, null, 'cl_tiered', 250,
   null, '', '{}', '{}', '{}', '', '{}', '{}',
   '{}', '', '{}', null, 'Expected payout 2-3 days after delivery'),
  ('pkmn_single', 'Pokemon singles', 'single', 'pokemon', 85, 2, '{}', null, '{English}', 15, 100, 'tcg_market', null,
   '2020-02-07', 'Sword & Shield era or newer', '{NM}', '{}', '{}', '',
   '{"Hyper Rare": "Gold cards not accepted", "Mega Hyper Rare": "Gold cards not accepted", "Secret Rare": "Gold and rainbow rare cards not accepted"}',
   '{"stamp": "Stamped cards not accepted", "prerelease": "Stamped cards not accepted", "staff": "Stamped cards not accepted", "rainbow": "Rainbow rare cards not accepted"}',
   '{}', '', '{}', 3, ''),
  ('dbfw_single', 'Dragon Ball singles', 'single', 'dbfw', 83, 3, '{}', null, '{}', 0, 60, 'tcg_low', null,
   null, '', '{NM}', '{Rare,Super Rare,Secret Rare}', '{alternate art,alt art,parallel}', 'Alt arts, SCR, SR and R only', '{}', '{}',
   '{}', '', '{}', null, ''),
  ('dbfw_slab', 'Dragon Ball slabs', 'slab', 'dbfw', 85, 4, '{PSA}', 7, '{}', null, 500, 'cl_green', null,
   null, '', '{}', '{}', '{}', '', '{}', '{}',
   '{fusion world}', 'Fusion World only', '{"masters": "Masters cards not accepted"}', null, '')
on conflict (id) do nothing;
-- slabs only for now: singles stay off until the singles screens and catalog are turned on
update public.consign_rules set active = false where kind = 'single' and updated_by is null;

-- ============ card catalog for singles (TCGplayer data from tcgcsv.com, refreshed daily) ============
create table if not exists public.consign_catalog_groups (
  group_id      int primary key,
  category_id   int not null,
  name          text not null,
  abbr          text not null default '',
  published     date,
  modified      timestamptz,
  synced_at     timestamptz,
  product_count int not null default 0
);

create table if not exists public.consign_catalog (
  sku         text primary key,          -- TCGplayer product ID + printing, e.g. 512345:Holofoil
  product_id  bigint not null,
  printing    text not null default 'Normal',
  category_id int not null,
  game        text not null check (game in ('pokemon', 'dbfw')),
  group_id    int not null,
  set_name    text not null default '',
  set_code    text not null default '',
  released    date,
  name        text not null,
  number      text not null default '',
  rarity      text not null default '',
  image_url   text,
  url         text,
  market      numeric(12,2),
  low         numeric(12,2),
  priced_at   timestamptz,
  search      text generated always as (lower(name || ' ' || set_name || ' ' || set_code || ' ' || number || ' ' || rarity)) stored
);
create index if not exists consign_catalog_search on public.consign_catalog using gin (search extensions.gin_trgm_ops);
create index if not exists consign_catalog_game on public.consign_catalog (game);

-- ============ claims, items and payouts ============
create table if not exists public.consign_claims (
  id           uuid primary key default gen_random_uuid(),
  seq          bigint generated always as identity,
  consigner_id uuid not null references public.profiles(id) on delete cascade,
  status       text not null default 'draft' check (status in ('draft', 'submitted')),
  week_start   date,
  delivery     text check (delivery in ('ship', 'dropoff')),
  tracking     text not null default '',
  note         text not null default '',
  submitted_at timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create unique index if not exists consign_one_draft on public.consign_claims (consigner_id) where status = 'draft';
create index if not exists consign_claims_week on public.consign_claims (week_start);

create table if not exists public.consign_payouts (
  id           uuid primary key default gen_random_uuid(),
  seq          bigint generated always as identity,
  consigner_id uuid not null references public.profiles(id) on delete cascade,
  week_start   date not null,
  amount       numeric(12,2) not null check (amount >= 0),
  paid_date    date not null,
  paid_by      text not null default 'Ozone' check (paid_by in ('Ozone', 'Ferex')),
  method       text not null default '',
  note         text not null default '',
  created_at   timestamptz not null default now(),
  created_by   text
);
create index if not exists consign_payouts_week on public.consign_payouts (week_start);

create table if not exists public.consign_items (
  id             uuid primary key default gen_random_uuid(),
  seq            bigint generated always as identity,
  claim_id       uuid not null references public.consign_claims(id) on delete cascade,
  consigner_id   uuid not null references public.profiles(id) on delete cascade,
  rule_id        text not null references public.consign_rules(id),
  kind           text not null check (kind in ('slab', 'single')),
  status         text not null default 'draft'
                 check (status in ('draft', 'submitted', 'approved', 'denied', 'received', 'qc_passed', 'qc_failed', 'locked', 'paid')),
  status_at      timestamptz not null default now(),
  status_reason  text not null default '',
  week_start     date,
  -- what the card is
  grader         text,
  cert           text check (cert ~ '^[0-9]{6,10}$'),
  grade          numeric(3,1),
  grade_label    text not null default '',
  language       text not null default '',
  card_name      text not null default '',
  set_name       text not null default '',
  card_number    text not null default '',
  rarity         text not null default '',
  printing       text not null default '',
  condition      text check (condition in ('NM', 'LP', 'MP', 'HP', 'DMG')),
  released       date,
  sku            text,
  product_id     bigint,
  image_url      text,
  details        jsonb,
  -- money: each price snapshot keeps its source and time
  pay_pct        numeric(5,2) not null,
  estimate_value numeric(12,2),
  estimate_source text not null default '',
  estimate_at    timestamptz,
  qc_value       numeric(12,2),
  qc_source      text not null default '',
  qc_at          timestamptz,
  qc_by          text,
  qc_suggest     numeric(12,2),
  qc_suggest_source text not null default '',
  qc_suggest_at  timestamptz,
  final_value    numeric(12,2),
  final_source   text not null default '',
  final_at       timestamptz,
  final_by       text,
  est_payout     numeric(12,2) generated always as (round(estimate_value * pay_pct / 100, 2)) stored,
  qc_payout      numeric(12,2) generated always as (round(qc_value * pay_pct / 100, 2)) stored,
  final_payout   numeric(12,2) generated always as (round(final_value * pay_pct / 100, 2)) stored,
  cl_green       numeric(12,2),
  cl_sales       numeric(12,2)[],
  cl_at          timestamptz,
  ineligible     text,          -- the rule it fails right now; null = passes
  flags          text[] not null default '{}',
  payout_id      uuid references public.consign_payouts(id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  updated_by     text
);
create index if not exists consign_items_claim on public.consign_items (claim_id);
create index if not exists consign_items_consigner_week on public.consign_items (consigner_id, week_start);
create index if not exists consign_items_status on public.consign_items (status);
create index if not exists consign_items_sku on public.consign_items (consigner_id, sku, week_start);
-- a PSA cert can only be in one live claim across every consigner; once a claim is finished
-- (paid, denied or returned at QC) the same slab can be submitted again, e.g. after it is bought back
drop index if exists public.consign_cert_once;
create unique index consign_cert_once on public.consign_items (cert)
  where cert is not null and status not in ('draft', 'denied', 'qc_failed', 'paid');

-- ============ Card Ladder request queue (worked by pricer.py) ============
create table if not exists public.consign_price_requests (
  id           bigint generated always as identity primary key,
  cert         text not null,
  purpose      text not null default 'estimate' check (purpose in ('estimate', 'qc')),
  item_id      uuid references public.consign_items(id) on delete cascade,
  status       text not null default 'pending' check (status in ('pending', 'working', 'done', 'notfound', 'error')),
  cl_green     numeric(12,2),
  sales        numeric(12,2)[],
  profile      text,
  message      text,
  requested_at timestamptz not null default now(),
  started_at   timestamptz,
  finished_at  timestamptz,
  worker       text
);
create unique index if not exists consign_price_one_open on public.consign_price_requests (cert, purpose) where status in ('pending', 'working');
create index if not exists consign_price_cert on public.consign_price_requests (cert, finished_at desc);

-- PSA lookups made by consigners (for the daily cap); only the psa-lookup function writes here
create table if not exists public.consign_psa_log (
  id      bigint generated always as identity primary key,
  user_id uuid not null,
  cert    text not null,
  ts      timestamptz not null default now()
);
create index if not exists consign_psa_log_user on public.consign_psa_log (user_id, ts);

-- ============ pricing and rule checks ============
create or replace function public.consign_money(n numeric) returns text
language sql immutable as $$ select '$' || to_char(n, 'FM999,999,990') $$;

create or replace function public.consign_cond_name(c text) returns text
language sql immutable as $$
  select case c when 'NM' then 'Near Mint' when 'LP' then 'Lightly Played' when 'MP' then 'Moderately Played'
                when 'HP' then 'Heavily Played' when 'DMG' then 'Damaged' else c end
$$;

-- Card Ladder value by the category's rule: under the threshold the green value, at or above it the lowest of the last 3 sales
create or replace function public.consign_cl_value(r public.consign_rules, p_green numeric, p_sales numeric[], out v numeric, out src text)
language plpgsql immutable as $$
declare last3 numeric[];
begin
  v := null; src := '';
  if p_green is null then return; end if;
  if r.price_source = 'cl_tiered' and r.tier_threshold is not null and p_green >= r.tier_threshold then
    last3 := p_sales[1:3];
    if coalesce(array_length(last3, 1), 0) > 0 then
      select min(x) into v from unnest(last3) x;
      src := 'Card Ladder: lowest of last ' || array_length(last3, 1) || ' sales';
      return;
    end if;
    v := p_green; src := 'Card Ladder green value (no recent sales)'; return;
  end if;
  v := p_green; src := 'Card Ladder green value';
end $$;

-- what a PSA slab is, from the PSA lookup cache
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

-- fill in an item from trusted sources (PSA cache, catalog, Card Ladder results): never from what the phone sent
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

-- the first rule an item fails, worded for the consigner; null when it passes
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

-- ask the pricer computer for Card Ladder values when there is no recent answer
create or replace function public.consign_want_price(p_cert text, p_purpose text default 'estimate', p_item uuid default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_cert is null then return; end if;
  if p_purpose = 'estimate' and exists (select 1 from public.consign_price_requests
       where cert = p_cert and (status in ('pending', 'working') or (status in ('done', 'notfound') and finished_at > now() - interval '24 hours'))) then
    return;
  end if;
  insert into public.consign_price_requests (cert, purpose, item_id) values (p_cert, p_purpose, p_item)
  on conflict (cert, purpose) where status in ('pending', 'working') do nothing;
end $$;

-- ============ item guard: who may change what, and in what order ============
create or replace function public.consign_items_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare trusted boolean := current_setting('consign.trusted', true) = '1';
        admin boolean := public.c_is_admin();
        n text := public.c_my_name();
        ok text[];
begin
  if not (trusted or admin) then raise exception 'not allowed'; end if;
  if tg_op = 'INSERT' then
    new.status := case when admin and not trusted then new.status else 'draft' end;
    new := public.consign_fill(new);
    new.ineligible := public.consign_check(new);
    new.updated_by := n; new.status_at := now();
    return new;
  end if;

  -- status moves allowed (forward, plus one step back to undo)
  if new.status is distinct from old.status then
    ok := case old.status
      when 'draft'     then '{submitted}'
      when 'submitted' then '{approved,denied,draft}'
      when 'approved'  then '{received,denied,submitted}'
      when 'denied'    then '{submitted}'
      when 'received'  then '{qc_passed,qc_failed,approved}'
      when 'qc_passed' then '{locked,qc_failed,received}'
      when 'qc_failed' then '{received}'
      when 'locked'    then '{paid,qc_passed}'
      when 'paid'      then '{locked}'
    end;
    if not (new.status = any(ok)) then raise exception 'Cannot move an item from % to %', old.status, new.status; end if;
    if new.status = 'denied' and coalesce(trim(new.status_reason), '') = '' then raise exception 'Add a reason for denying'; end if;
    if new.status = 'qc_failed' and coalesce(trim(new.status_reason), '') = '' then raise exception 'Add a reason for the QC fail'; end if;
    if new.status in ('approved', 'received', 'qc_passed', 'locked', 'paid', 'submitted') and old.status in ('denied', 'qc_failed') then
      new.status_reason := '';
    end if;
    if new.status = 'qc_passed' then
      if new.qc_value is null then raise exception 'Enter the QC price first'; end if;
      new.qc_at := coalesce(new.qc_at, now()); new.qc_by := coalesce(new.qc_by, n);
    end if;
    if new.status = 'locked' then
      new.final_value := coalesce(new.final_value, new.qc_value);
      if new.final_value is null then raise exception 'Enter the final price first'; end if;
      new.final_source := coalesce(nullif(new.final_source, ''), new.qc_source, '');
      new.final_at := now(); new.final_by := n;
    end if;
    if old.status = 'locked' and new.status = 'qc_passed' then
      new.final_value := null; new.final_source := ''; new.final_at := null; new.final_by := null;
    end if;
    if new.status = 'paid' and new.payout_id is null then raise exception 'Record the payout to mark items paid'; end if;
    if old.status = 'paid' then new.payout_id := null; end if;
    new.status_at := now();
  end if;

  -- the locked buyout cannot change while locked or paid
  if old.status in ('locked', 'paid') and new.status in ('locked', 'paid') and new.final_value is distinct from old.final_value then
    raise exception 'The buyout is locked. Unlock it first to change it';
  end if;
  -- snapshots get their times
  if new.qc_value is distinct from old.qc_value then new.qc_at := now(); new.qc_by := n; end if;
  if new.estimate_value is distinct from old.estimate_value and new.estimate_at is not distinct from old.estimate_at then new.estimate_at := now(); end if;
  -- never change who or what it is after it is in
  new.consigner_id := old.consigner_id; new.claim_id := old.claim_id; new.kind := old.kind; new.seq := old.seq;
  if old.status <> 'draft' then new.rule_id := old.rule_id; new.cert := old.cert; new.sku := old.sku; new.pay_pct := old.pay_pct; end if;

  new := public.consign_fill(new);
  new.ineligible := public.consign_check(new);
  if new.status = 'submitted' and old.status = 'draft' and new.ineligible is not null then
    raise exception '%: %', coalesce(nullif(new.card_name, ''), 'Cert ' || new.cert, 'A card'), new.ineligible;
  end if;
  new.updated_by := n; new.updated_at := now();
  return new;
end $$;
drop trigger if exists a_guard on public.consign_items;
create trigger a_guard before insert or update on public.consign_items for each row execute function public.consign_items_guard();

create or replace function public.consign_claims_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not (current_setting('consign.trusted', true) = '1' or public.c_is_admin()) then raise exception 'not allowed'; end if;
  if tg_op = 'UPDATE' then new.consigner_id := old.consigner_id; new.seq := old.seq; end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists a_guard on public.consign_claims;
create trigger a_guard before insert or update on public.consign_claims for each row execute function public.consign_claims_guard();

-- a Card Ladder answer updates every live item with that cert, and fills in the QC suggestion when asked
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
           cl_green = new.cl_green, cl_sales = new.sales, cl_at = now()
     where id = new.item_id;
  end if;
  perform set_config('consign.trusted', '0', true);
  return null;
end $$;
drop trigger if exists z_done on public.consign_price_requests;
create trigger z_done after update of status on public.consign_price_requests for each row execute function public.consign_price_done();

-- new catalog prices refresh estimates of singles not yet approved
create or replace function public.consign_catalog_refresh() returns void
language plpgsql security definer set search_path = public as $$
begin
  perform set_config('consign.trusted', '1', true);
  update public.consign_items set updated_at = now() where kind = 'single' and status in ('draft', 'submitted');
  perform set_config('consign.trusted', '0', true);
end $$;
revoke all on function public.consign_catalog_refresh() from public, anon, authenticated;
grant execute on function public.consign_catalog_refresh() to service_role;

-- ============ what the consigner app calls ============
create or replace function public.consign_need_consigner() returns uuid
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.c_is_consigner() then raise exception 'not allowed'; end if;
  return auth.uid();
end $$;

-- check a card against the rules without saving it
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
    'cert', it.cert);
end $$;

-- what we already know about a cert (from the PSA cache), so the app can pick the category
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

-- add a card to my draft claim (made if needed); refuses cards that fail a rule
create or replace function public.consign_add(p_rule text, p_grader text default 'PSA', p_cert text default null,
  p_sku text default null, p_condition text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare me uuid := public.consign_need_consigner(); cid uuid; it public.consign_items; nid uuid;
begin
  perform set_config('consign.trusted', '1', true);
  select id into cid from public.consign_claims where consigner_id = me and status = 'draft';
  if cid is null then insert into public.consign_claims (consigner_id) values (me) returning id into cid; end if;
  insert into public.consign_items (claim_id, consigner_id, rule_id, kind, grader, cert, sku, condition, pay_pct)
  values (cid, me, p_rule, 'single', p_grader, nullif(regexp_replace(coalesce(p_cert, ''), '\D', '', 'g'), ''), p_sku, p_condition, 0)
  returning * into it;
  if it.ineligible is not null then raise exception '%', it.ineligible; end if;
  if it.kind = 'slab' and it.grader = 'PSA' then perform public.consign_want_price(it.cert); end if;
  perform set_config('consign.trusted', '0', true);
  return it.id;
end $$;

create or replace function public.consign_remove(p_item uuid) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := public.consign_need_consigner();
begin
  delete from public.consign_items where id = p_item and consigner_id = me and status = 'draft';
  if not found then raise exception 'Only cards in your draft claim can be removed'; end if;
end $$;

create or replace function public.consign_set_condition(p_item uuid, p_condition text) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := public.consign_need_consigner();
begin
  perform set_config('consign.trusted', '1', true);
  update public.consign_items set condition = p_condition where id = p_item and consigner_id = me and status = 'draft';
  perform set_config('consign.trusted', '0', true);
end $$;

-- submit my draft claim: every card is checked again, cert and weekly limits included
create or replace function public.consign_submit(p_claim uuid, p_delivery text, p_tracking text default '', p_note text default '') returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := public.consign_need_consigner(); wk date := public.consign_week_of(now()); i record; n int := 0; tot numeric := 0;
        who text;
begin
  perform 1 from public.profiles where id = me for update;  -- one submit at a time per consigner, so weekly limits hold
  if not exists (select 1 from public.consign_claims where id = p_claim and consigner_id = me and status = 'draft') then
    raise exception 'This claim was already submitted';
  end if;
  if p_delivery not in ('ship', 'dropoff') then raise exception 'Pick Ship or Drop-off'; end if;
  perform set_config('consign.trusted', '1', true);
  for i in select id from public.consign_items where claim_id = p_claim order by seq loop
    update public.consign_items set status = 'submitted', week_start = wk where id = i.id;
    perform public.consign_want_price(x.cert) from public.consign_items x
      where x.id = i.id and x.kind = 'slab' and x.estimate_value is null and x.cert is not null;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'Add at least one card first'; end if;
  update public.consign_claims
     set status = 'submitted', week_start = wk, delivery = p_delivery, tracking = coalesce(trim(p_tracking), ''),
         note = coalesce(trim(p_note), ''), submitted_at = now()
   where id = p_claim;
  perform set_config('consign.trusted', '0', true);
  select coalesce(sum(est_payout), 0) into tot from public.consign_items where claim_id = p_claim;
  select display_name into who from public.profiles where id = me;
  perform public.consign_notify(null, 'submitted', who || ' submitted a claim',
    n || ' card' || case when n = 1 then '' else 's' end || ' | about ' || public.consign_money(tot) || ' estimated', 'partner/');
end $$;

-- tracking number can be added after submitting
create or replace function public.consign_set_tracking(p_claim uuid, p_tracking text) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := public.consign_need_consigner();
begin
  perform set_config('consign.trusted', '1', true);
  update public.consign_claims set tracking = coalesce(trim(p_tracking), '') where id = p_claim and consigner_id = me;
  perform set_config('consign.trusted', '0', true);
end $$;

create or replace function public.consign_save_profile(p_type text, p_handle text, p_phone text default '') returns void
language plpgsql security definer set search_path = public as $$
begin
  if not (public.c_is_consigner() or public.c_is_admin()) then raise exception 'not allowed'; end if;
  update public.profiles set payout_type = nullif(p_type, ''), payout_handle = coalesce(trim(p_handle), ''), phone = coalesce(trim(p_phone), '')
   where id = auth.uid();
end $$;

-- singles search for the add-a-card screen
create or replace function public.consign_search(p_q text, p_game text, p_limit int default 40) returns setof public.consign_catalog
language plpgsql stable security definer set search_path = public, extensions as $$
declare q text := lower(trim(coalesce(p_q, '')));
begin
  if not (public.c_is_consigner() or public.c_is_admin()) then raise exception 'not allowed'; end if;
  if length(q) < 2 then return; end if;
  return query
    select c.* from public.consign_catalog c
     where c.game = p_game
       and not exists (select 1 from regexp_split_to_table(q, '\s+') t where t <> '' and position(t in c.search) = 0)
     order by similarity(c.search, q) desc, c.market desc nulls last
     limit least(greatest(p_limit, 1), 80);
end $$;

-- ============ admin actions ============
-- pay a consigner for locked items (one week at a time)
create or replace function public.consign_pay(p_items uuid[], p_amount numeric, p_date date, p_paid_by text,
  p_method text default '', p_note text default '') returns uuid
language plpgsql security definer set search_path = public as $$
declare c uuid; w date; pid uuid;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  if coalesce(array_length(p_items, 1), 0) = 0 then raise exception 'Pick the items you paid for'; end if;
  select min(consigner_id::text)::uuid, min(week_start) into c, w from public.consign_items where id = any(p_items);
  if (select count(distinct consigner_id) from public.consign_items where id = any(p_items)) <> 1 then raise exception 'Pick items from one consigner'; end if;
  if (select count(distinct week_start) from public.consign_items where id = any(p_items)) <> 1 then raise exception 'Pick items from one week'; end if;
  if exists (select 1 from public.consign_items where id = any(p_items) and status <> 'locked') then raise exception 'Only items with a locked payout can be paid'; end if;
  if p_amount is null or p_amount < 0 then raise exception 'Enter the amount paid'; end if;
  insert into public.consign_payouts (consigner_id, week_start, amount, paid_date, paid_by, method, note, created_by)
  values (c, w, round(p_amount, 2), coalesce(p_date, (now() at time zone 'America/Los_Angeles')::date), coalesce(p_paid_by, 'Ozone'),
          coalesce(p_method, ''), coalesce(p_note, ''), public.c_my_name())
  returning id into pid;
  update public.consign_items set status = 'paid', payout_id = pid where id = any(p_items);
  perform public.consign_notify(c, 'paid', 'Paid ' || '$' || to_char(round(p_amount, 2), 'FM999,999,990.00'),
    (select count(*) || case when count(*) = 1 then ' card' else ' cards' end from public.consign_items where payout_id = pid)
      || coalesce(' via ' || nullif(p_method, ''), ''), 'partner/');
  return pid;
end $$;

create or replace function public.consign_unpay(p_payout uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  update public.consign_items set status = 'locked' where payout_id = p_payout and status = 'paid';
  delete from public.consign_payouts where id = p_payout;
end $$;

-- ============ repacker sales (admins only: what we got paid, so the profit stays private) ============
create table if not exists public.consign_sales (
  item_id    uuid primary key references public.consign_items(id) on delete cascade,
  repacker   text not null,
  value      numeric(12,2) not null check (value >= 0),     -- the repacker's listed value for the slab
  pct        numeric(5,2) not null check (pct > 0 and pct <= 100),  -- what the repacker pays us, % of value
  amount     numeric(12,2) generated always as (round(value * pct / 100, 2)) stored,
  sold_date  date not null,
  file_name  text not null default '',
  created_at timestamptz not null default now(),
  created_by text
);

-- a repacker accepted a consigned slab (from their CSV): QC passes if it had not, and the buyout locks at the repacker's value
create or replace function public.consign_record_sale(p_item uuid, p_repacker text, p_value numeric, p_pct numeric,
  p_date date default null, p_file text default '') returns void
language plpgsql security definer set search_path = public as $$
declare it public.consign_items; was_locked boolean; had_sale boolean;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  select * into it from public.consign_items where id = p_item for update;
  if it.id is null then raise exception 'Slab not found'; end if;
  was_locked := it.status = 'locked';
  select exists (select 1 from public.consign_sales where item_id = p_item) into had_sale;
  if it.status not in ('approved', 'received', 'qc_passed', 'locked') then
    raise exception '% is % and cannot be marked sold', coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert), it.status;
  end if;
  if p_value is null or p_value < 0 then raise exception 'Missing the repacker value for cert %', it.cert; end if;
  insert into public.consign_sales (item_id, repacker, value, pct, sold_date, file_name, created_by)
  values (p_item, p_repacker, round(p_value, 2), p_pct, coalesce(p_date, (now() at time zone 'America/Los_Angeles')::date), coalesce(p_file, ''), public.c_my_name())
  on conflict (item_id) do update set repacker = excluded.repacker, value = excluded.value, pct = excluded.pct, sold_date = excluded.sold_date, file_name = excluded.file_name;
  perform set_config('consign.quiet', '1', true);  -- one "payout locked" message instead of three
  if it.status = 'approved' then update public.consign_items set status = 'received' where id = p_item; end if;
  if it.status in ('approved', 'received') then
    update public.consign_items set qc_value = coalesce(qc_value, round(p_value, 2)), qc_source = case when qc_value is null then p_repacker else qc_source end,
           status = 'qc_passed' where id = p_item;
  end if;
  if it.status <> 'locked' then
    update public.consign_items set final_value = round(p_value, 2), final_source = p_repacker || ' accepted it', status = 'locked' where id = p_item;
  end if;
  perform set_config('consign.quiet', '0', true);
  if it.status <> 'locked' then
    select * into it from public.consign_items where id = p_item;
    perform public.consign_notify(it.consigner_id, 'locked', 'Sold: ' || coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert),
      'Your payout is locked at ' || '$' || to_char(it.final_payout, 'FM999,990.00') || ' | we will send it soon');
  elsif was_locked and not had_sale then
    -- payout was already locked: still tell the consigner it sold (once, not on a re-import)
    perform public.consign_notify(it.consigner_id, 'locked', 'Sold: ' || coalesce(nullif(it.card_name, ''), 'Cert ' || it.cert),
      'Your $' || to_char(it.final_payout, 'FM999,990.00') || ' payout goes out once ' || p_repacker || ' pays us');
  end if;
end $$;

-- ============ notifications ============
create table if not exists public.consign_push_subs (
  endpoint   text primary key,
  p256dh     text not null,
  auth       text not null,
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.consign_notify_q (
  id         bigint generated always as identity primary key,
  user_id    uuid,                  -- consigner to tell; null = admins
  kind       text not null,
  title      text not null,
  body       text not null default '',
  url        text not null default 'partner/',
  created_at timestamptz not null default now(),
  sent       boolean not null default false
);

create table if not exists public.consign_notify_cfg (
  id     int primary key default 1 check (id = 1),
  url    text not null,
  secret text not null
);
insert into public.consign_notify_cfg (id, url, secret)
values (1, 'https://cqzvybrykzuqfqjffzqc.supabase.co/functions/v1/consign-notify', 'PASTE_NOTIFY_SECRET')
on conflict (id) do update set url = excluded.url, secret = excluded.secret
  where excluded.secret <> 'PASTE_NOTIFY_SECRET';

create or replace function public.consign_notify(p_user uuid, p_kind text, p_title text, p_body text, p_url text default 'partner/') returns void
language plpgsql security definer set search_path = public as $$
declare c record;
begin
  insert into public.consign_notify_q (user_id, kind, title, body, url) values (p_user, p_kind, p_title, coalesce(p_body, ''), p_url);
  select url, secret into c from public.consign_notify_cfg where id = 1;
  if c.url is not null then
    perform net.http_post(url := c.url, body := '{}'::jsonb,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-notify-secret', c.secret),
      timeout_milliseconds := 20000);
  end if;
exception when others then null; -- a notification problem never blocks saving
end $$;

create or replace function public.consign_items_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare nm text := coalesce(nullif(new.card_name, ''), 'Cert ' || new.cert, 'Your card');
begin
  if new.status is not distinct from old.status then return null; end if;
  if current_setting('consign.quiet', true) = '1' then return null; end if;
  if new.status = 'approved' then
    perform public.consign_notify(new.consigner_id, 'approved', 'Approved: ' || nm,
      coalesce('Estimated buyout ' || '$' || to_char(new.est_payout, 'FM999,990.00') || ' | send it in when ready', 'Send it in when ready'));
  elsif new.status = 'denied' then
    perform public.consign_notify(new.consigner_id, 'denied', 'Not accepted: ' || nm, new.status_reason);
  elsif new.status = 'qc_passed' then
    perform public.consign_notify(new.consigner_id, 'qc', 'QC passed: ' || nm,
      'Repriced buyout ' || '$' || to_char(new.qc_payout, 'FM999,990.00') || ' (' || trim(to_char(new.pay_pct, 'FM990.##')) || '% of ' || '$' || to_char(new.qc_value, 'FM999,990.00') || ')');
  elsif new.status = 'qc_failed' then
    perform public.consign_notify(new.consigner_id, 'qc', 'QC failed: ' || nm, 'Returning it to you | ' || new.status_reason);
  elsif new.status = 'locked' then
    perform public.consign_notify(new.consigner_id, 'locked', 'Payout locked: ' || nm,
      '$' || to_char(new.final_payout, 'FM999,990.00') || ' | you will be paid this amount');
  end if;
  return null;
end $$;
drop trigger if exists z_notify on public.consign_items;
create trigger z_notify after update of status on public.consign_items for each row execute function public.consign_items_notify();

-- ============ security ============
alter table public.profiles               enable row level security;
alter table public.consign_settings       enable row level security;
alter table public.consign_rules          enable row level security;
alter table public.consign_catalog        enable row level security;
alter table public.consign_catalog_groups enable row level security;
alter table public.consign_claims         enable row level security;
alter table public.consign_items          enable row level security;
alter table public.consign_payouts        enable row level security;
alter table public.consign_price_requests enable row level security;
alter table public.consign_psa_log        enable row level security;
alter table public.consign_push_subs      enable row level security;
alter table public.consign_notify_q       enable row level security;
alter table public.consign_notify_cfg     enable row level security;

drop policy if exists profiles_read  on public.profiles;
drop policy if exists profiles_admin on public.profiles;
create policy profiles_read  on public.profiles for select using (public.c_is_admin() or (id = auth.uid() and public.c_is_consigner()));
create policy profiles_admin on public.profiles for all using (public.c_is_admin()) with check (public.c_is_admin());

drop policy if exists cset_admin on public.consign_settings;
create policy cset_admin on public.consign_settings for all using (public.c_is_admin()) with check (public.c_is_admin());

drop policy if exists crules_read  on public.consign_rules;
drop policy if exists crules_admin on public.consign_rules;
create policy crules_read  on public.consign_rules for select using (public.c_is_admin() or (active and public.c_is_consigner()));
create policy crules_admin on public.consign_rules for all using (public.c_is_admin()) with check (public.c_is_admin());

drop policy if exists ccat_read on public.consign_catalog;
create policy ccat_read on public.consign_catalog for select using (public.c_is_admin() or public.c_is_consigner());
drop policy if exists ccatg_read on public.consign_catalog_groups;
create policy ccatg_read on public.consign_catalog_groups for select using (public.c_is_admin());

drop policy if exists cclaims_read  on public.consign_claims;
drop policy if exists cclaims_admin on public.consign_claims;
create policy cclaims_read  on public.consign_claims for select using (public.c_is_admin() or (consigner_id = auth.uid() and public.c_is_consigner()));
create policy cclaims_admin on public.consign_claims for all using (public.c_is_admin()) with check (public.c_is_admin());

drop policy if exists citems_read  on public.consign_items;
drop policy if exists citems_admin on public.consign_items;
create policy citems_read  on public.consign_items for select using (public.c_is_admin() or (consigner_id = auth.uid() and public.c_is_consigner()));
create policy citems_admin on public.consign_items for all using (public.c_is_admin()) with check (public.c_is_admin());

drop policy if exists cpay_read  on public.consign_payouts;
drop policy if exists cpay_admin on public.consign_payouts;
create policy cpay_read  on public.consign_payouts for select using (public.c_is_admin() or (consigner_id = auth.uid() and public.c_is_consigner()));
create policy cpay_admin on public.consign_payouts for all using (public.c_is_admin()) with check (public.c_is_admin());

alter table public.consign_sales enable row level security;
drop policy if exists csales_admin on public.consign_sales;
create policy csales_admin on public.consign_sales for all using (public.c_is_admin()) with check (public.c_is_admin());

drop policy if exists cprice_admin on public.consign_price_requests;
create policy cprice_admin on public.consign_price_requests for all using (public.c_is_admin()) with check (public.c_is_admin());

drop policy if exists cpush_own on public.consign_push_subs;
create policy cpush_own on public.consign_push_subs for all
  using (user_id = auth.uid() and (public.c_is_consigner() or public.c_is_admin()))
  with check (user_id = auth.uid() and (public.c_is_consigner() or public.c_is_admin()));
-- consign_psa_log, consign_notify_q and consign_notify_cfg have no policies: only the server can use them

grant select, insert, update, delete on public.profiles, public.consign_settings, public.consign_rules, public.consign_claims,
  public.consign_items, public.consign_payouts, public.consign_price_requests, public.consign_push_subs, public.consign_sales to authenticated;
grant select on public.consign_catalog, public.consign_catalog_groups to authenticated;

-- only signed-in people can call the app functions; internal helpers are not callable from the app
revoke all on function public.consign_fill(public.consign_items) from public, anon, authenticated;
revoke all on function public.consign_check(public.consign_items) from public, anon, authenticated;
revoke all on function public.consign_want_price(text, text, uuid) from public, anon, authenticated;
revoke all on function public.consign_notify(uuid, text, text, text, text) from public, anon, authenticated;
revoke all on function public.consign_items_guard() from public, anon, authenticated;
revoke all on function public.consign_claims_guard() from public, anon, authenticated;
revoke all on function public.consign_price_done() from public, anon, authenticated;
revoke all on function public.consign_items_notify() from public, anon, authenticated;
revoke all on function public.c_profiles_guard() from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array[
    'consign_evaluate(text,text,text,text,text)', 'consign_add(text,text,text,text,text)', 'consign_remove(uuid)',
    'consign_set_condition(uuid,text)', 'consign_submit(uuid,text,text,text)', 'consign_set_tracking(uuid,text)',
    'consign_save_profile(text,text,text)', 'consign_search(text,text,int)', 'consign_pay(uuid[],numeric,date,text,text,text)',
    'consign_unpay(uuid)', 'consign_peek(text)', 'consign_record_sale(uuid,text,numeric,numeric,date,text)', 'consign_week_of(timestamptz)', 'c_is_admin()', 'c_is_consigner()', 'c_my_name()', 'consign_need_consigner()'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;

-- ============ photos taken while scanning ============
alter table public.consign_items add column if not exists photo_path text;
alter table public.consign_items add column if not exists photo_at timestamptz;

-- private photo storage: each consigner can only add and see photos in their own folder; admins see all
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('consign-photos', 'consign-photos', false, 8388608, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

drop policy if exists consign_photos_read   on storage.objects;
drop policy if exists consign_photos_insert on storage.objects;
drop policy if exists consign_photos_delete on storage.objects;
create policy consign_photos_read on storage.objects for select using (
  bucket_id = 'consign-photos' and (public.c_is_admin() or (public.c_is_consigner() and (storage.foldername(name))[1] = auth.uid()::text)));
create policy consign_photos_insert on storage.objects for insert with check (
  bucket_id = 'consign-photos' and (public.c_is_admin() or (public.c_is_consigner() and (storage.foldername(name))[1] = auth.uid()::text)));
create policy consign_photos_delete on storage.objects for delete using (
  bucket_id = 'consign-photos' and (public.c_is_admin() or (public.c_is_consigner() and (storage.foldername(name))[1] = auth.uid()::text)));

-- attach a photo to a slab: consigners only to their own slabs still in their claim, and only from their own folder
create or replace function public.consign_set_photo(p_item uuid, p_path text) returns void
language plpgsql security definer set search_path = public as $$
declare it public.consign_items;
begin
  select * into it from public.consign_items where id = p_item;
  if it.id is null then raise exception 'Slab not found'; end if;
  if public.c_is_admin() then
    null;
  elsif public.c_is_consigner() and it.consigner_id = auth.uid() and it.status = 'draft'
        and split_part(coalesce(p_path, ''), '/', 1) = auth.uid()::text then
    null;
  else
    raise exception 'not allowed';
  end if;
  perform set_config('consign.trusted', '1', true);
  update public.consign_items set photo_path = nullif(p_path, ''), photo_at = case when coalesce(p_path, '') = '' then null else now() end where id = p_item;
  perform set_config('consign.trusted', '0', true);
end $$;
revoke all on function public.consign_set_photo(uuid, text) from public, anon;
grant execute on function public.consign_set_photo(uuid, text) to authenticated;


-- ============ live updates ============
do $$
declare t text;
begin
  foreach t in array array['consign_items', 'consign_claims', 'consign_payouts', 'consign_rules', 'profiles', 'consign_sales'] loop
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute 'alter publication supabase_realtime add table public.' || t;
    end if;
  end loop;
end $$;
