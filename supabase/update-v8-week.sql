-- ╔════════════════════════════════════════════════════════════════════╗
-- ║  PAM Word Challenge — update v8: weekly champions (Sun → Thu)      ║
-- ║  Adds 'cweek' (this week) and 'lweek' (last week) to the board.    ║
-- ║  Run once in Supabase → SQL Editor. Safe to run again.             ║
-- ╚════════════════════════════════════════════════════════════════════╝

-- 4.4 Leaderboard (champions) ───────────────────────────────────────────────
--   p_period: 'today' | 'cweek' (this Sun–Thu) | 'lweek' (last Sun–Thu) | 'week' (7 days) | 'season' | 'all'
--   ID numbers are returned to admins only — players never receive them.
create or replace function public.get_leaderboard(
  p_period text default 'season', p_limit int default 10, p_player_id uuid default null)
returns table (rank bigint, full_name text, id_display text, total_score bigint,
               wins bigint, games bigint, best_time_ms int, is_me boolean)
language sql stable security definer set search_path = public as $$
  with s as (select * from public.app_settings where id = 1),
  -- work week in Kuwait: Sunday → Thursday (on Fri/Sat this is the week that just ended)
  wk as (select ((now() at time zone s.timezone)::date
                 - extract(dow from (now() at time zone s.timezone))::int) as start from s),
  agg as (
    select p.id, p.full_name, p.id_number,
           sum(g.score)::bigint                                   as total_score,
           count(*) filter (where g.status = 'won')               as wins,
           count(*)                                               as games,
           min(g.duration_ms) filter (where g.status = 'won')     as best_time_ms
      from public.games g
      join public.players p on p.id = g.player_id
      cross join s
      cross join wk
     where g.status in ('won','lost')
       and (p_period in ('all','cweek','lweek') or g.started_at >= s.season_start)
       and (p_period <> 'today' or (g.started_at at time zone s.timezone)::date
                                   = (now() at time zone s.timezone)::date)
       and (p_period <> 'week'  or g.started_at >= now() - interval '7 days')
       and (p_period <> 'cweek' or (g.started_at at time zone s.timezone)::date between wk.start and wk.start + 4)
       and (p_period <> 'lweek' or (g.started_at at time zone s.timezone)::date between wk.start - 7 and wk.start - 3)
     group by p.id, p.full_name, p.id_number
    having sum(g.score) > 0
  ),
  ranked as (
    select agg.id, agg.full_name, agg.id_number, agg.total_score, agg.wins, agg.games, agg.best_time_ms,
           row_number() over (
             order by agg.total_score desc, agg.wins desc, agg.best_time_ms asc nulls last,
                      agg.games asc, agg.full_name) as rnk
      from agg
  )
  select r.rnk,
         r.full_name,
         case when public.is_admin() then r.id_number end,
         r.total_score, r.wins, r.games, r.best_time_ms,
         (p_player_id is not null and r.id = p_player_id)
    from ranked r
   where r.rnk <= least(greatest(coalesce(p_limit, 10), 1), 500)
      or r.id = p_player_id
   order by r.rnk;
$$;

create or replace function public.player_rank(p_player_id uuid)
returns int language sql stable security definer set search_path = public as $$
  select l.rank::int from public.get_leaderboard('cweek', 1, p_player_id) l where l.is_me;   -- rank shown after a win = this week's board
$$;
