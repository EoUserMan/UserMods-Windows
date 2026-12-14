-- UserMods Supabase schema
-- Run this file in Supabase Dashboard -> SQL Editor -> New query.

create extension if not exists pgcrypto;

create table if not exists public.cc_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  friend_id text not null check (char_length(friend_id) between 3 and 80),
  channel_name text not null check (char_length(channel_name) between 1 and 120),
  platform text not null default 'YouTube' check (platform = 'YouTube'),
  subscribers integer not null check (subscribers >= 1000),
  channel_url text not null check (channel_url ~* '^https?://'),
  reason text not null check (char_length(reason) between 1 and 2000),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists cc_requests_user_id_created_at_idx
  on public.cc_requests (user_id, created_at desc);
create index if not exists cc_requests_status_created_at_idx
  on public.cc_requests (status, created_at desc);

alter table public.cc_requests enable row level security;

-- Users may submit only for themselves.
drop policy if exists "Users submit their own CC requests" on public.cc_requests;
create policy "Users submit their own CC requests"
  on public.cc_requests for insert to authenticated
  with check (auth.uid() = user_id and status = 'pending' and reviewed_by is null and reviewed_at is null);

-- Users can read only their own requests. Owner review uses the Edge Function's service role.
drop policy if exists "Users read their own CC requests" on public.cc_requests;
create policy "Users read their own CC requests"
  on public.cc_requests for select to authenticated
  using (auth.uid() = user_id or (auth.jwt() -> 'app_metadata' ->> 'role') = 'owner');

-- No client UPDATE/DELETE policies are created intentionally.
revoke all on public.cc_requests from anon;
grant select, insert on public.cc_requests to authenticated;
