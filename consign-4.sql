-- Consigner portal update 4: the photo taken while scanning is kept as the slab's photo (like the Repack Ledger).
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.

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

select 'scan photos: on' as done;
