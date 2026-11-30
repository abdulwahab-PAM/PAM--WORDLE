-- ╔════════════════════════════════════════════════════════════════════╗
-- ║  PAM Word Challenge — update v9: reject repeated-digit ID numbers  ║
-- ║  e.g. 0000, 1111, 55555555 are refused at registration.            ║
-- ║  Run once in Supabase → SQL Editor. Safe to run again.             ║
-- ╚════════════════════════════════════════════════════════════════════╝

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
