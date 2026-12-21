-- Consigner portal update 11: admins can archive finished claims (they leave the Claims list, money records stay).
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.
alter table public.consign_claims add column if not exists archived_at timestamptz;
alter table public.consign_claims add column if not exists archived_by text;
