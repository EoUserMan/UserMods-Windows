-- Store the Among Us account/profile avatar URL shown beside each ranking name.
alter table public.ranking_stats
  add column if not exists avatar_url text;

alter table public.ranking_stats
  drop constraint if exists ranking_stats_avatar_url_https;

alter table public.ranking_stats
  add constraint ranking_stats_avatar_url_https
  check (avatar_url is null or avatar_url like 'https://%');

drop view if exists public.ranking_leaderboard;
create view public.ranking_leaderboard
with (security_invoker = true) as
select
  user_id,
  display_name,
  matches_played,
  playtime_seconds,
  wrong_votes,
  teammate_votes,
  (wrong_votes + teammate_votes) as bad_vote_score,
  updated_at,
  avatar_url
from public.ranking_stats;

grant select on public.ranking_leaderboard to anon, authenticated;
