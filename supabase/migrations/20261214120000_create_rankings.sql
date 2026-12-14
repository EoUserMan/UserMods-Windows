-- Global UserMods leaderboards. Writes are reserved for a trusted game-event ingestion service.
create table if not exists public.ranking_stats (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null check (char_length(display_name) between 2 and 32),
  matches_played bigint not null default 0 check (matches_played >= 0),
  playtime_seconds bigint not null default 0 check (playtime_seconds >= 0),
  wrong_votes bigint not null default 0 check (wrong_votes >= 0),
  teammate_votes bigint not null default 0 check (teammate_votes >= 0),
  updated_at timestamptz not null default now()
);
create index if not exists ranking_stats_matches_idx on public.ranking_stats (matches_played desc, updated_at desc);
create index if not exists ranking_stats_playtime_idx on public.ranking_stats (playtime_seconds desc, updated_at desc);
create index if not exists ranking_stats_bad_votes_idx on public.ranking_stats ((wrong_votes + teammate_votes) desc, updated_at desc);
alter table public.ranking_stats enable row level security;
drop policy if exists "Anyone can read public ranking stats" on public.ranking_stats;
create policy "Anyone can read public ranking stats" on public.ranking_stats for select to anon, authenticated using (true);
revoke all on public.ranking_stats from anon, authenticated;
grant select on public.ranking_stats to anon, authenticated;
grant all on public.ranking_stats to service_role;
create or replace view public.ranking_leaderboard with (security_invoker = true) as
select user_id, display_name, matches_played, playtime_seconds, wrong_votes, teammate_votes,
       (wrong_votes + teammate_votes) as bad_vote_score, updated_at
from public.ranking_stats;
grant select on public.ranking_leaderboard to anon, authenticated;
