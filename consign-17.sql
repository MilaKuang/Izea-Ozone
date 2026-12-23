-- Consigner portal update 17: a permanent record of every status, price and payout change.
-- Undoing a payout used to erase it. Now the undo is written down too, with who did it and when.
-- Nothing in this list can be edited or deleted from the app. Admins only.
-- Also: two people can't record a payout for the same slabs at the same moment.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

create table if not exists public.consign_log (
  id           bigint generated always as identity primary key,
  at           timestamptz not null default clock_timestamp(),
  by_name      text not null default 'System',
  kind         text not null,
  item_id      uuid,
  payout_id    uuid,
  consigner_id uuid,
  was          text,
  now          text,
  amount       numeric(12,2),
  detail       jsonb
);
create index if not exists consign_log_item on public.consign_log (item_id, at desc);
create index if not exists consign_log_kind on public.consign_log (kind, at desc);

-- read only, for admins
alter table public.consign_log enable row level security;
drop policy if exists clog_read on public.consign_log;
create policy clog_read on public.consign_log for select using (public.c_is_admin());
revoke all on public.consign_log from public, anon, authenticated;
grant select on public.consign_log to authenticated;

create or replace function public.consign_log_fixed() returns trigger language plpgsql as $$
begin raise exception 'The history can only be added to'; end $$;
drop trigger if exists a_fixed on public.consign_log;
create trigger a_fixed before update or delete on public.consign_log for each row execute function public.consign_log_fixed();

create or replace function public.consign_log_who() returns text
language plpgsql stable security definer set search_path = public as $$
declare n text;
begin
  begin n := public.c_my_name(); exception when others then n := null; end;
  return coalesce(nullif(n, ''), 'System');
end $$;

-- slabs
create or replace function public.consign_log_item() returns trigger
language plpgsql security definer set search_path = public as $$
declare w text := public.consign_log_who();
begin
  if new.status is distinct from old.status then
    insert into public.consign_log (by_name, kind, item_id, consigner_id, was, now, payout_id)
    values (w, 'status', new.id, new.consigner_id, old.status, new.status, coalesce(new.payout_id, old.payout_id));
  end if;
  if new.estimate_value is distinct from old.estimate_value and new.status <> 'draft' then
    insert into public.consign_log (by_name, kind, item_id, consigner_id, was, now) values (w, 'estimate', new.id, new.consigner_id, old.estimate_value::text, new.estimate_value::text);
  end if;
  if new.qc_value is distinct from old.qc_value then
    insert into public.consign_log (by_name, kind, item_id, consigner_id, was, now) values (w, 'qc_price', new.id, new.consigner_id, old.qc_value::text, new.qc_value::text);
  end if;
  if new.final_value is distinct from old.final_value then
    insert into public.consign_log (by_name, kind, item_id, consigner_id, was, now) values (w, 'consigner_value', new.id, new.consigner_id, old.final_value::text, new.final_value::text);
  end if;
  return null;
end $$;
drop trigger if exists y_log on public.consign_items;
create trigger y_log after update on public.consign_items for each row execute function public.consign_log_item();

-- payouts to consigners: the whole record is kept, even after an undo or an edit
create or replace function public.consign_log_payout() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    insert into public.consign_log (by_name, kind, payout_id, consigner_id, amount, detail)
    values (public.consign_log_who(), 'payout', new.id, new.consigner_id, new.amount, to_jsonb(new));
  elsif tg_op = 'DELETE' then
    insert into public.consign_log (by_name, kind, payout_id, consigner_id, amount, detail)
    values (public.consign_log_who(), 'payout_undone', old.id, old.consigner_id, old.amount, to_jsonb(old));
  elsif new.amount is distinct from old.amount then
    insert into public.consign_log (by_name, kind, payout_id, consigner_id, was, now, amount, detail)
    values (public.consign_log_who(), 'payout', new.id, new.consigner_id, old.amount::text, new.amount::text, new.amount, to_jsonb(old));
  end if;
  return null;
end $$;
drop trigger if exists y_log on public.consign_payouts;
create trigger y_log after insert or update or delete on public.consign_payouts for each row execute function public.consign_log_payout();

-- payments to Ferex
create or replace function public.consign_log_ferex() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    insert into public.consign_log (by_name, kind, amount, detail) values (public.consign_log_who(), 'ferex', new.amount, to_jsonb(new));
  else
    insert into public.consign_log (by_name, kind, amount, detail) values (public.consign_log_who(), 'ferex_undone', old.amount, to_jsonb(old));
  end if;
  return null;
end $$;
drop trigger if exists y_log on public.consign_partner_payouts;
create trigger y_log after insert or delete on public.consign_partner_payouts for each row execute function public.consign_log_ferex();

revoke all on function public.consign_log_who(), public.consign_log_item(), public.consign_log_payout(), public.consign_log_ferex(), public.consign_log_fixed() from public, anon, authenticated;

-- recording a payout holds its slabs until it's done, so a second tap or a second person gets
-- "Only items with a locked payout can be paid" instead of a second payout
do $do$
declare d text; n text;
  a1 text := $q$  select min(consigner_id::text)::uuid, min(week_start), min(claim_id::text)::uuid into c, w, cl from public.consign_items where id = any(p_items);$q$;
  b1 text := $q$  perform 1 from public.consign_items where id = any(p_items) order by id for update;$q$;
begin
  d := pg_get_functiondef('public.consign_pay(uuid[],numeric,date,text,text,text)'::regprocedure);
  if position('for update' in d) = 0 then
    n := replace(d, a1, b1 || chr(10) || a1);
    if n = d then raise exception 'consign_pay looks different than expected, nothing changed'; end if;
    execute n;
  end if;
end $do$;

notify pgrst, 'reload schema';
select 'change history: on' as done;
