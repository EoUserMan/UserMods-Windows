create table if not exists public.cc_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  friend_id text not null check (char_length(friend_id) between 3 and 64),
  channel_name text not null check (char_length(channel_name) between 2 and 120),
  platform text not null default 'YouTube' check (platform in ('YouTube')),
  subscribers integer not null check (subscribers >= 1000),
  channel_url text not null check (char_length(channel_url) between 8 and 500),
  reason text not null check (char_length(reason) between 10 and 2000),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists cc_requests_user_created_idx on public.cc_requests(user_id, created_at desc);
create index if not exists cc_requests_status_created_idx on public.cc_requests(status, created_at desc);
alter table public.cc_requests enable row level security;
revoke all on public.cc_requests from anon;
grant select, insert on public.cc_requests to authenticated;
drop policy if exists "cc requests submit own" on public.cc_requests;
create policy "cc requests submit own" on public.cc_requests for insert to authenticated
with check ((select auth.uid()) = user_id and status = 'pending' and reviewed_by is null and reviewed_at is null);
drop policy if exists "cc requests owner reads all" on public.cc_requests;
create policy "cc requests owner reads all" on public.cc_requests for select to authenticated
using ((select auth.jwt() -> 'app_metadata' ->> 'role') = 'owner');
create table if not exists public.owner_claims (
  singleton boolean primary key default true check (singleton = true),
  user_id uuid not null references auth.users(id),
  claimed_at timestamptz not null default now()
);
alter table public.owner_claims enable row level security;
revoke all on public.owner_claims from anon, authenticated;

drop policy if exists "cc requests users read own" on public.cc_requests;
create policy "cc requests users read own" on public.cc_requests
for select to authenticated using ((select auth.uid()) = user_id);
