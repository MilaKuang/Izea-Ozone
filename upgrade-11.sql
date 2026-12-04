-- Repack Ledger update 11: mark a week settled (everyone owed $0).
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run more than once.
alter table public.weeks add column if not exists settled_at timestamptz;
alter table public.weeks add column if not exists settled_by text;
