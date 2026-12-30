-- PAM Word Challenge — update v13: admin message on the game's home screen
-- Run once in Supabase → SQL Editor. Safe to run again.

alter table public.app_settings add column if not exists home_message_enabled boolean not null default false;
alter table public.app_settings add column if not exists home_message text not null default ''
  check (char_length(home_message) <= 300);
