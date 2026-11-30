-- PAM Word Challenge — update v10: fair scoring
-- Points depend ONLY on wrong guesses, time and hint — not on word length.
-- Run once in Supabase → SQL Editor. Safe to run again.

create or replace function public.submit_guess(p_game_id uuid, p_guess text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  s         public.app_settings;
  g         public.games;
  v_guess   text := public.normalize_word(p_guess);
  v_len     int;
  v_res     text[];
  v_attempt int;
  v_elapsed numeric;
  v_status  text;
  v_score   int := 0;
  v_detail  jsonb;
  v_base int; v_speed int; v_hint int;
  v_rank    int;
  v_dur     int;
begin
  select * into s from public.app_settings where id = 1;
  select * into g from public.games where id = p_game_id for update;
  if not found then raise exception 'GAME_NOT_FOUND'; end if;
  if g.status <> 'playing' then raise exception 'GAME_OVER'; end if;

  v_len     := char_length(g.answer);
  v_elapsed := extract(epoch from now() - g.started_at);
  v_dur     := (v_elapsed * 1000)::int;

  -- server-side time limit (+5 s network grace)
  if g.time_limit > 0 and v_elapsed > g.time_limit + 5 then
    update public.games
       set status = 'lost', end_reason = 'timeout', finished_at = now(), duration_ms = v_dur
     where id = g.id;
    return jsonb_build_object('status', 'lost', 'reason', 'timeout', 'word', g.answer,
                              'attempt', coalesce(array_length(g.guesses, 1), 0),
                              'score', 0, 'duration_ms', v_dur);
  end if;

  if char_length(v_guess) <> v_len then raise exception 'INVALID_LENGTH'; end if;
  if (g.lang = 'en' and v_guess !~ '^[a-z]+$')
     or (g.lang = 'ar' and v_guess !~ '^[ء-ي]+$') then
    raise exception 'INVALID_CHARS';
  end if;
  -- reject words that do not exist (does NOT cost an attempt)
  if s.require_known_words
     and v_guess <> g.answer
     and not exists (select 1 from public.words      where word = v_guess and lang = g.lang)
     and not exists (select 1 from public.dictionary where word = v_guess and lang = g.lang) then
    raise exception 'NOT_IN_LIST';
  end if;

  v_res     := public.evaluate_guess(v_guess, g.answer);
  v_attempt := coalesce(array_length(g.guesses, 1), 0) + 1;

  v_status := case when v_guess = g.answer           then 'won'
                   when v_attempt >= g.max_attempts then 'lost'
                   else 'playing' end;

  if v_status = 'won' then
    v_base  := greatest(200, 1000 - (v_attempt - 1) * 150);
    -- fair scoring: mistakes + time + hint only (word length does NOT affect points)
    v_speed := case when g.time_limit > 0
                    then round(500 * greatest(0, g.time_limit - v_elapsed) / g.time_limit)
                    else round(500 * greatest(0, 300 - v_elapsed) / 300) end;
    v_hint  := case when g.hint_used then -s.hint_penalty else 0 end;
    v_score := greatest(50, v_base + v_speed + v_hint);
    v_detail := jsonb_build_object('base', v_base, 'speed', v_speed,
                                   'hint', v_hint, 'total', v_score);
  end if;

  update public.games
     set guesses      = array_append(guesses, v_guess),
         status       = v_status,
         end_reason   = case v_status when 'won' then 'solved' when 'lost' then 'attempts' end,
         score        = v_score,
         score_detail = v_detail,
         finished_at  = case when v_status <> 'playing' then now() end,
         duration_ms  = case when v_status <> 'playing' then v_dur end
   where id = g.id;

  if v_status = 'won' then v_rank := public.player_rank(g.player_id); end if;

  return jsonb_build_object(
    'result',       to_jsonb(v_res),
    'status',       v_status,
    'attempt',      v_attempt,
    'max_attempts', g.max_attempts,
    'score',        v_score,
    'detail',       v_detail,
    'word',         case when v_status <> 'playing' then g.answer end,
    'rank',         v_rank,
    'duration_ms',  case when v_status <> 'playing' then v_dur end);
end $$;
