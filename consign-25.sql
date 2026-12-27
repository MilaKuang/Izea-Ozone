-- Consigner portal update 25: when an announcement is sent as a notification, admins get one too, so you know it went out.
-- It says how many consigners it went to and how many of them have notifications turned on.
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

create or replace function public.consign_announce(p_kind text, p_title text, p_body text, p_ends timestamptz, p_notify boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare aid uuid; c record; n int := 0; pushed int; ttl text := case when p_kind = 'news' then '' else 'Looking for: ' end || trim(p_title);
begin
  if not public.c_is_admin() then raise exception 'not allowed'; end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'Add a title'; end if;
  insert into public.consign_announcements (kind, title, body, ends_at, created_by)
  values (case when p_kind = 'news' then 'news' else 'wanted' end, trim(p_title), coalesce(trim(p_body), ''), p_ends, public.c_my_name())
  returning id into aid;
  if p_notify then
    for c in select id from public.profiles where role = 'consigner' and active and archived_at is null loop
      perform public.consign_notify(c.id, 'ann-' || aid, ttl, left(coalesce(trim(p_body), ''), 140), 'partner/?go=home');
      n := n + 1;
    end loop;
    select count(distinct s.user_id) into pushed from public.consign_push_subs s join public.profiles p on p.id = s.user_id
     where p.role = 'consigner' and p.active and p.archived_at is null;
    perform public.consign_notify(null, 'ann-' || aid, 'Announcement sent: ' || ttl,
      'To ' || n || case when n = 1 then ' consigner' else ' consigners' end || ' | ' || pushed || case when pushed = 1 then ' has' else ' have' end || ' notifications on'
        || coalesce(' | ' || nullif(left(trim(p_body), 100), ''), ''), 'partner/');
  end if;
  return aid;
end $$;
revoke all on function public.consign_announce(text, text, text, timestamptz, boolean) from public, anon;
grant execute on function public.consign_announce(text, text, text, timestamptz, boolean) to authenticated;

select 'update 25: on' as done;
