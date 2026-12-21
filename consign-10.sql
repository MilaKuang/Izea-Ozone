-- Consigner portal update 10: announcements (things we're looking for, news) and pay rates per consigner.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

-- ============ pay rate per consigner ============
-- {"<category id>": 90} on a consigner's profile overrides that category's pay % for their new slabs
alter table public.profiles add column if not exists pay_overrides jsonb not null default '{}'::jsonb;

create or replace function public.c_profiles_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.email := lower(new.email);
  if exists (select 1 from public.members where email = new.email) then new.role := 'admin'; end if;
  if tg_op = 'UPDATE' and not public.c_is_admin() and coalesce(auth.role(), '') <> 'service_role'
     and current_setting('consign.trusted', true) is distinct from '1' then
    new.role := old.role; new.active := old.active; new.email := old.email; new.display_name := old.display_name;
    new.archived_at := old.archived_at; new.archived_by := old.archived_by; new.pay_overrides := old.pay_overrides;
  end if;
  if tg_op = 'INSERT' and new.created_by is null then new.created_by := public.c_my_name(); end if;
  return new;
end $$;
revoke all on function public.c_profiles_guard() from public, anon, authenticated;

create or replace function public.consign_fill(it public.consign_items) returns public.consign_items
language plpgsql stable security definer set search_path = public as $$
declare r public.consign_rules; c public.consign_catalog; info jsonb; p record; pr record; cl record;
begin
  select * into r from public.consign_rules where id = it.rule_id;
  if r.id is null then raise exception 'Unknown category'; end if;
  it.kind := r.kind;
  -- a consigner can have their own rate for a category; otherwise the category's rate
  if it.status = 'draft' then
    it.pay_pct := coalesce((select nullif(pf.pay_overrides ->> r.id, '')::numeric from public.profiles pf where pf.id = it.consigner_id), r.pay_pct);
  end if;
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



-- ============ announcements ============
create table if not exists public.consign_announcements (
  id         uuid primary key default gen_random_uuid(),
  kind       text not null default 'wanted' check (kind in ('wanted', 'news')),
  title      text not null,
  body       text not null default '',
  ends_at    timestamptz,
  created_at timestamptz not null default now(),
  created_by text,
  updated_at timestamptz not null default now()
);
create index if not exists consign_announcements_ends on public.consign_announcements (ends_at);
alter table public.consign_announcements enable row level security;
drop policy if exists ann_read on public.consign_announcements;
drop policy if exists ann_admin on public.consign_announcements;
-- consigners see the ones still running; admins see and manage all of them
create policy ann_read on public.consign_announcements for select
  using (public.c_is_admin() or (public.c_is_consigner() and (ends_at is null or ends_at > now())));
create policy ann_admin on public.consign_announcements for all using (public.c_is_admin()) with check (public.c_is_admin());
grant select, insert, update, delete on public.consign_announcements to authenticated;

-- post one, and optionally send it to every consigner's phone
create or replace function public.consign_announce(p_kind text, p_title text, p_body text, p_ends timestamptz, p_notify boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare aid uuid; c record;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'Add a title'; end if;
  insert into public.consign_announcements (kind, title, body, ends_at, created_by)
  values (case when p_kind = 'news' then 'news' else 'wanted' end, trim(p_title), coalesce(trim(p_body), ''), p_ends, public.c_my_name())
  returning id into aid;
  if p_notify then
    for c in select id from public.profiles where role = 'consigner' and active and archived_at is null loop
      perform public.consign_notify(c.id, 'ann-' || aid, case when p_kind = 'news' then '' else 'Looking for: ' end || trim(p_title),
        left(coalesce(trim(p_body), ''), 140), 'partner/?go=home');
    end loop;
  end if;
  return aid;
end $$;
revoke all on function public.consign_announce(text, text, text, timestamptz, boolean) from public, anon;
grant execute on function public.consign_announce(text, text, text, timestamptz, boolean) to authenticated;
