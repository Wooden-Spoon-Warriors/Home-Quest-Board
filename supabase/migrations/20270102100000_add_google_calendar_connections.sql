-- Google Calendar connections are managed exclusively by the Edge Function.
-- Refresh tokens are encrypted before storage and are never exposed to app clients.
create table if not exists public.google_calendar_connections (
  family_id uuid not null references public.families(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  google_email text not null,
  calendar_id text not null default 'primary',
  refresh_token_ciphertext text not null,
  refresh_token_iv text not null,
  connected_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (family_id, user_id)
);

alter table public.google_calendar_connections enable row level security;
revoke all on table public.google_calendar_connections from anon, authenticated;
grant all on table public.google_calendar_connections to service_role;

comment on table public.google_calendar_connections is
  'Server-managed Google Calendar connections. OAuth refresh tokens are AES-GCM encrypted by the google-calendar-connect Edge Function.';
