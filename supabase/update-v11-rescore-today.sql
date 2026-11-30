-- PAM Word Challenge — update v11: re-score TODAY's games with the fair formula
-- (mistakes + time + hint only — no word-length bonus).
-- Run AFTER update-v10-fair-score.sql. Run once in Supabase → SQL Editor.
-- Only today's (Kuwait time) WON games are changed; older days are untouched.

-- 1) Preview: old score vs new score (nothing is changed by this part)
with s as (select * from public.app_settings where id = 1),
calc as (
  select g.id, p.full_name, g.answer, g.score as old_score,
         greatest(50,
           greatest(200, 1000 - (coalesce(array_length(g.guesses,1),1) - 1) * 150)
           + case when g.time_limit > 0
                  then round(500 * greatest(0, g.time_limit - g.duration_ms/1000.0) / g.time_limit)
                  else round(500 * greatest(0, 300 - g.duration_ms/1000.0) / 300) end
           + case when g.hint_used then -s.hint_penalty else 0 end)::int as new_score
  from public.games g join public.players p on p.id = g.player_id, s
  where g.status = 'won'
    and (g.started_at at time zone s.timezone)::date = (now() at time zone s.timezone)::date
)
select full_name, answer, old_score, new_score from calc order by full_name;

-- 2) Apply
with s as (select * from public.app_settings where id = 1)
update public.games g
   set score_detail = jsonb_build_object(
         'base',  greatest(200, 1000 - (coalesce(array_length(g.guesses,1),1) - 1) * 150),
         'speed', case when g.time_limit > 0
                       then round(500 * greatest(0, g.time_limit - g.duration_ms/1000.0) / g.time_limit)
                       else round(500 * greatest(0, 300 - g.duration_ms/1000.0) / 300) end,
         'hint',  case when g.hint_used then -s.hint_penalty else 0 end),
       score = greatest(50,
           greatest(200, 1000 - (coalesce(array_length(g.guesses,1),1) - 1) * 150)
           + case when g.time_limit > 0
                  then round(500 * greatest(0, g.time_limit - g.duration_ms/1000.0) / g.time_limit)
                  else round(500 * greatest(0, 300 - g.duration_ms/1000.0) / 300) end
           + case when g.hint_used then -s.hint_penalty else 0 end)::int
  from s
 where g.status = 'won'
   and (g.started_at at time zone s.timezone)::date = (now() at time zone s.timezone)::date;

update public.games set score_detail = score_detail || jsonb_build_object('total', score)
 where status = 'won' and score_detail is not null and not (score_detail ? 'total');
