-- Consigner portal update 28: walk-ins. Someone drops off slabs and singles once, with no email and no login.
-- An admin scans their slabs and adds their singles. They go in as received, at the percent agreed on the spot.
-- After that they move through QC, LastPack and payouts like anyone else's.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once. Needs updates 24 and 27.

-- ============ a profile without a login ============
alter table public.profiles add column if not exists walk_in boolean not null default false;
alter table public.profiles alter column email drop not null;
alter table public.profiles drop constraint if exists profiles_email_or_walkin;
alter table public.profiles add constraint profiles_email_or_walkin check (walk_in or email is not null);
-- every profile that isn't a walk-in still has to belong to a login, and still goes away with it
alter table public.profiles add column if not exists login_id uuid
  generated always as (case when walk_in then null else id end) stored references auth.users(id) on delete cascade;
do $do$
declare k text;
begin
  for k in select c.conname from pg_constraint c where c.conrelid = 'public.profiles'::regclass and c.contype = 'f' and c.confrelid = 'auth.users'::regclass
     and c.conkey = array[(select attnum from pg_attribute where attrelid = 'public.profiles'::regclass and attname = 'id')] loop
    execute format('alter table public.profiles drop constraint %I', k);
  end loop;
end $do$;

-- what was agreed at the counter: {pay_by, note, by}. Shown on the receipt
alter table public.consign_claims add column if not exists terms jsonb;

-- ============ their singles ============
-- sorts a Collectr file into Pokemon and Dragon Ball. Walk-in cards outside our usual rules are kept unless p_strict, and counted in "outside"
create or replace function public.consign_walkin_sort(p_cards jsonb, p_strict boolean) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r public.consign_rules; c jsonb; cat text; g text; why text; q int; o int; had int; n int; tot numeric; nop int; k text;
        keep jsonb; outside jsonb; seen jsonb; lots jsonb := '[]'; other jsonb := '{}';
begin
  if jsonb_typeof(p_cards) is distinct from 'array' or jsonb_array_length(p_cards) = 0 then raise exception 'No cards found in that file'; end if;
  if jsonb_array_length(p_cards) > 6000 then raise exception 'That file has over 6,000 rows. Split it into smaller files'; end if;
  for r in select * from public.consign_rules where kind = 'single' and active order by sort loop
    keep := '[]'; outside := '{}'; seen := '{}'; n := 0; tot := 0; nop := 0;
    for c in select x.value from jsonb_array_elements(p_cards) with ordinality x order by x.ordinality loop
      cat := coalesce(c ->> 'c', '') || ' ' || coalesce(c ->> 's', '');
      g := case when (c ->> 'g')::boolean then null when cat ~* 'dragon\s*ball' then case when cat ~* 'fusion' then 'dbfw' end
                when cat ~* 'pok[eé]mon' or coalesce(c ->> 'c', '') = '' then 'pokemon' end;
      if g is distinct from r.game then continue; end if;
      q := greatest(1, least(999, coalesce((c ->> 'q')::int, 1))); o := 0;
      why := public.consign_single_why(r, c);
      if why is not null then o := q;
      elsif r.sku_weekly_limit is not null then
        k := lower(concat_ws('|', c ->> 's', c ->> 'n', c ->> 'u', c ->> 'v')); had := coalesce((seen ->> k)::int, 0);
        o := greatest(0, least(q, had + q - r.sku_weekly_limit)); why := 'More than ' || r.sku_weekly_limit || ' of the same card';
        seen := jsonb_set(seen, array[k], to_jsonb(had + q));
      end if;
      if o > 0 then outside := jsonb_set(outside, array[why], to_jsonb(coalesce((outside ->> why)::int, 0) + o)); end if;
      if p_strict then q := q - o; end if;
      if q > 0 then
        keep := keep || jsonb_build_array((c - 'g') || jsonb_build_object('q', q)); n := n + q;
        if coalesce(nullif(c ->> 'p', '')::numeric, 0) > 0 then tot := tot + q * round((c ->> 'p')::numeric, 2); else nop := nop + q; end if;
      end if;
    end loop;
    if n > 0 or outside <> '{}' then
      lots := lots || jsonb_build_array(jsonb_build_object('rule', r.id, 'name', r.name, 'count', n, 'total', tot, 'noprice', nop, 'outside', outside, 'cards', keep)); end if;
  end loop;
  -- what can't go in a singles lot at all
  for c in select x.value from jsonb_array_elements(p_cards) x loop
    cat := coalesce(c ->> 'c', '') || ' ' || coalesce(c ->> 's', ''); why := null; g := null;
    if (c ->> 'g')::boolean then why := 'Graded cards: scan these as slabs';
    elsif cat ~* 'dragon\s*ball' then if cat ~* 'fusion' then g := 'dbfw'; else why := 'Dragon Ball Fusion World only'; end if;
    elsif cat ~* 'pok[eé]mon' or coalesce(c ->> 'c', '') = '' then g := 'pokemon'; else why := 'Not Pokemon or Dragon Ball'; end if;
    if g is not null and not exists (select 1 from public.consign_rules x where x.kind = 'single' and x.active and x.game = g) then
      why := case g when 'pokemon' then 'Pokemon' else 'Dragon Ball' end || ' singles are turned off in Settings'; end if;
    if why is not null then other := jsonb_set(other, array[why], to_jsonb(coalesce((other ->> why)::int, 0) + greatest(1, least(999, coalesce((c ->> 'q')::int, 1))))); end if;
  end loop;
  return jsonb_build_object('lots', lots, 'other', other);
end $$;
revoke all on function public.consign_walkin_sort(jsonb, boolean) from public, anon, authenticated;

-- what a file would add, without saving anything
create or replace function public.consign_walkin_check(p_cards jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare a jsonb; b jsonb;
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  a := public.consign_walkin_sort(p_cards, false); b := public.consign_walkin_sort(p_cards, true);
  return jsonb_build_object('other', a -> 'other',
    'all',    (select coalesce(jsonb_agg(x - 'cards'), '[]') from jsonb_array_elements(a -> 'lots') x),
    'strict', (select coalesce(jsonb_agg(x - 'cards'), '[]') from jsonb_array_elements(b -> 'lots') x));
end $$;

-- ============ take it all in, in one go: either everything is saved or nothing is ============
-- p_key:     made by the app, so a retry after a lost connection can't add it twice
-- p_who:     {id (someone who came before) or null, name, phone, payout_type, payout_handle, slab_pct, single_pct (blank = our normal rate)}
-- p_slabs:   [{cert, rule}]
-- p_singles: {file, cards, strict} for a Collectr file, or {counts: {"<category>": how many}} when they were only counted
-- p_terms:   {pay_by, note}
create or replace function public.consign_walkin(p_key uuid, p_who jsonb, p_slabs jsonb, p_singles jsonb, p_terms jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare pid uuid := nullif(p_who ->> 'id', '')::uuid; nm text := trim(regexp_replace(coalesce(p_who ->> 'name', ''), '\s+', ' ', 'g')); o jsonb; r public.consign_rules; k text; pct numeric;
        s jsonb; v_cert text; certs text[] := '{}'; other record; nid uuid; l jsonb; lots jsonb := '[]'; n_slab int := 0; n_single int := 0; cnt int; ct record; wk date := public.consign_week_of(now());
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  if p_key is null then raise exception 'Something went wrong. Close this and open it again'; end if;
  if exists (select 1 from public.consign_claims where id = p_key) then return p_key; end if;
  if length(nm) < 2 or length(nm) > 60 then raise exception 'Enter their name'; end if;
  foreach k in array array['slab_pct', 'single_pct'] loop
    if nullif(p_who ->> k, '') is not null and not ((p_who ->> k)::numeric > 0 and (p_who ->> k)::numeric <= 100) then raise exception 'Percents are between 1 and 100'; end if;
  end loop;

  -- who they are
  if pid is not null then
    select pay_overrides into o from public.profiles where id = pid and role = 'consigner' and walk_in for update;
    if not found then raise exception 'That person has a login now, or is gone. Pick New person'; end if;
  else pid := gen_random_uuid(); o := '{}'; end if;
  for r in select * from public.consign_rules loop
    pct := nullif(p_who ->> (r.kind || '_pct'), '')::numeric;
    o := case when pct is null then o - r.id else jsonb_set(o, array[r.id], to_jsonb(round(pct, 2))) end;
  end loop;
  insert into public.profiles (id, email, role, display_name, phone, payout_type, payout_handle, pay_overrides, walk_in)
  values (pid, null, 'consigner', nm, coalesce(trim(p_who ->> 'phone'), ''), nullif(p_who ->> 'payout_type', ''), coalesce(trim(p_who ->> 'payout_handle'), ''), o, true)
  on conflict (id) do update set display_name = excluded.display_name, phone = excluded.phone, payout_type = excluded.payout_type,
    payout_handle = excluded.payout_handle, pay_overrides = excluded.pay_overrides, archived_at = null, archived_by = null;

  insert into public.consign_claims (id, consigner_id, status, week_start, delivery, submitted_at, terms)
  values (p_key, pid, 'submitted', wk, 'dropoff', now(),
          jsonb_build_object('pay_by', nullif(p_terms ->> 'pay_by', '')::date, 'note', left(coalesce(trim(p_terms ->> 'note'), ''), 600), 'by', public.c_my_name()));
  perform set_config('consign.quiet', '1', true);

  -- slabs
  for s in select x.value from jsonb_array_elements(coalesce(nullif(p_slabs, 'null'), '[]')) with ordinality x order by x.ordinality loop
    v_cert := regexp_replace(coalesce(s ->> 'cert', ''), '\D', '', 'g');
    if v_cert !~ '^[0-9]{6,10}$' then raise exception 'Cert % is not a PSA cert number', v_cert; end if;
    if v_cert = any(certs) then continue; end if;
    select i.status, p.display_name into other from public.consign_items i join public.profiles p on p.id = i.consigner_id
     where i.cert = v_cert and i.status not in ('draft', 'denied', 'qc_failed', 'paid') limit 1;
    if found then raise exception 'Cert % is already in the portal (%). Take it off the list first', v_cert, other.display_name; end if;
    select * into r from public.consign_rules where id = s ->> 'rule' and kind = 'slab';
    if r.id is null then select * into r from public.consign_rules where kind = 'slab' and active order by sort limit 1; end if;
    if r.id is null then raise exception 'Slabs are turned off in Settings'; end if;
    -- in as approved so a recent Card Ladder price fills in, then straight to received
    insert into public.consign_items (claim_id, consigner_id, week_start, rule_id, kind, grader, cert, pay_pct, status)
    values (p_key, pid, wk, r.id, 'slab', 'PSA', v_cert, coalesce(nullif(o ->> r.id, '')::numeric, r.pay_pct), 'approved') returning id into nid;
    update public.consign_items set status = 'received' where id = nid;
    perform public.consign_want_price(v_cert, 'qc', nid);
    certs := certs || v_cert; n_slab := n_slab + 1;
  end loop;

  -- singles
  if jsonb_typeof(p_singles -> 'cards') = 'array' then
    lots := public.consign_walkin_sort(p_singles -> 'cards', coalesce((p_singles ->> 'strict')::boolean, false)) -> 'lots';
  elsif jsonb_typeof(p_singles -> 'counts') = 'object' then
    for ct in select key, value from jsonb_each_text(p_singles -> 'counts') loop
      cnt := nullif(regexp_replace(coalesce(ct.value, ''), '\D', '', 'g'), '')::int;
      if cnt > 0 then lots := lots || jsonb_build_array(jsonb_build_object('rule', ct.key, 'count', least(cnt, 100000))); end if;
    end loop;
  end if;
  for l in select x.value from jsonb_array_elements(lots) x loop
    cnt := (l ->> 'count')::int; if cnt = 0 then continue; end if;
    select * into r from public.consign_rules where id = l ->> 'rule' and kind = 'single';
    if r.id is null then raise exception 'Unknown singles category'; end if;
    insert into public.consign_items (claim_id, consigner_id, week_start, rule_id, kind, card_name, set_name, details, pay_pct, estimate_value, estimate_source, estimate_at, status)
    values (p_key, pid, wk, r.id, 'single', r.name, to_char(cnt, 'FM999,999') || case when cnt = 1 then ' card' else ' cards' end,
            jsonb_build_object('lot', true, 'count', cnt, 'noprice', coalesce((l ->> 'noprice')::int, 0), 'file', left(coalesce(p_singles ->> 'file', ''), 120), 'hand', not (l ? 'cards'), 'skipped', '{}'::jsonb),
            coalesce(nullif(o ->> r.id, '')::numeric, r.pay_pct), nullif((l ->> 'total')::numeric, 0), case when l ? 'cards' then 'Collectr estimate' else '' end, now(), 'approved') returning id into nid;
    if l ? 'cards' then insert into public.consign_lot_cards (item_id, file, cards) values (nid, left(coalesce(p_singles ->> 'file', ''), 120), l -> 'cards'); end if;
    update public.consign_items set status = 'received' where id = nid;
    n_single := n_single + cnt;
  end loop;
  perform set_config('consign.quiet', '0', true);

  if n_slab + n_single = 0 then raise exception 'Add at least one slab or some singles'; end if;
  perform public.consign_notify(null, 'walkin', 'Walk-in: ' || nm,
    concat_ws(' and ', case when n_slab > 0 then n_slab || case when n_slab = 1 then ' slab' else ' slabs' end end,
      case when n_single > 0 then to_char(n_single, 'FM999,999') || case when n_single = 1 then ' single' else ' singles' end end) || ' | taken in by ' || public.c_my_name(), 'partner/');
  return p_key;
end $$;

do $do$
declare f text; d text; n text; w text := $q$role = 'consigner' and active and archived_at is null$q$;
begin
  foreach f in array array['consign_walkin_check(jsonb)', 'consign_walkin(uuid,jsonb,jsonb,jsonb,jsonb)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon'; execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
  -- a slab added at pickup has no week of its own, so paying it alone failed: use its claim's week
  d := pg_get_functiondef('public.consign_pay(uuid[],numeric,date,text,text,text)'::regprocedure);
  if position('coalesce(w, ' in d) = 0 then
    n := replace(d, 'values (c, w, cl,', 'values (c, coalesce(w, (select week_start from public.consign_claims where id = cl), public.consign_week_of(now())), cl,');
    if n = d then raise exception 'consign_pay looks different than expected, nothing changed'; end if;
    execute n;
  end if;
  -- announcements only count people who can get them
  d := pg_get_functiondef('public.consign_announce(text,text,text,timestamptz,boolean)'::regprocedure);
  if position('walk_in' in d) = 0 then n := replace(d, w, w || ' and not walk_in'); if n <> d then execute n; end if; end if;
end $do$;

notify pgrst, 'reload schema';
select 'update 28: on' as done;
