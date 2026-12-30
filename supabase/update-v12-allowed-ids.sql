-- PAM Word Challenge — update v12: only official IDs may play from 1 Jan 2027
-- Run once in Supabase → SQL Editor. Safe to run again.
-- Then run the PRIVATE ids file (kept outside the project, never upload it to GitHub).

-- Official ID list (fingerprint IDs). Readable by admins only — never by players.
create table if not exists public.allowed_ids (
  id_number  text primary key check (id_number ~ '^\d{1,20}$'),
  created_at timestamptz not null default now()
);
alter table public.app_settings add column if not exists ids_enforced_from date default date '2027-01-01';
alter table public.app_settings add column if not exists ids_check_enabled boolean not null default true;
alter table public.allowed_ids enable row level security;
drop policy if exists "admin_all_allowed_ids" on public.allowed_ids;
create policy "admin_all_allowed_ids" on public.allowed_ids
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- allow 3-digit IDs (some official IDs are 3 digits)
update public.app_settings set id_min_length = 3 where id = 1 and id_min_length > 3;

create or replace function public.register_player(p_full_name text, p_id_number text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  s       public.app_settings;
  p       public.players;
  v_name  text := btrim(regexp_replace(coalesce(p_full_name, ''), '\s+', ' ', 'g'));
  v_id    text := regexp_replace(coalesce(p_id_number, ''), '\D', '', 'g');
  v_today int;
begin
  select * into s from public.app_settings where id = 1;
  if char_length(v_name) < 3 or char_length(v_name) > 80 then raise exception 'INVALID_NAME'; end if;
  if char_length(v_id) < s.id_min_length or char_length(v_id) > s.id_max_length then
    raise exception 'INVALID_ID';
  end if;
  -- reject a single digit repeated (0000, 1111, 55555555 …)
  if v_id ~ '^(\d)\1*$' then
    raise exception 'WEAK_ID';
  end if;
  -- when ids_check_enabled, from ids_enforced_from (1 Jan 2027) only IDs in allowed_ids may play (leading zeros ignored)
  if s.ids_check_enabled and s.ids_enforced_from is not null
     and (now() at time zone s.timezone)::date >= s.ids_enforced_from
     and not exists (select 1 from public.allowed_ids a
                      where ltrim(a.id_number, '0') = ltrim(v_id, '0')) then
    raise exception 'ID_NOT_ALLOWED';
  end if;

  insert into public.players (full_name, id_number) values (v_name, v_id)
  on conflict (id_number) do update
     set full_name = excluded.full_name, last_seen_at = now()
  returning * into p;

  select count(*) into v_today from public.games
   where player_id = p.id
     and (started_at at time zone s.timezone)::date = (now() at time zone s.timezone)::date;

  return jsonb_build_object(
    'player_id',   p.id,
    'full_name',   p.full_name,
    'plays_today', v_today,
    'plays_left',  case when s.plays_per_day > 0 then greatest(0, s.plays_per_day - v_today) end);
end $$;
