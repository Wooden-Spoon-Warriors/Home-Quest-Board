-- Family-level Google Calendar sync state and event metadata.
-- All OAuth credentials, sync cursors, conflicts and tombstones remain server-only.

create table if not exists public.family_google_calendar_state (
  family_id uuid primary key references public.families(id) on delete cascade,
  calendar_id text,
  calendar_name text not null default 'The Family Guild',
  calendar_owner_user_id uuid references auth.users(id) on delete set null,
  calendar_owner_google_email text,
  sync_token text,
  last_synced_at timestamptz,
  sync_lock_until timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.google_calendar_connections
  alter column calendar_id drop not null,
  alter column calendar_id drop default;

update public.google_calendar_connections set calendar_id = null;

alter table public.family_events
  add column if not exists google_etag text,
  add column if not exists google_updated_at timestamptz,
  add column if not exists google_synced_at timestamptz,
  add column if not exists google_sync_error text;

create index if not exists family_events_google_event_idx
  on public.family_events(family_id, google_event_id) where google_event_id is not null;

create table if not exists public.google_calendar_event_tombstones (
  id bigint generated always as identity primary key,
  family_id uuid not null references public.families(id) on delete cascade,
  family_event_id uuid not null,
  google_event_id text,
  local_snapshot jsonb not null,
  created_at timestamptz not null default now()
);

create index if not exists google_calendar_event_tombstones_family_idx
  on public.google_calendar_event_tombstones(family_id, created_at);

create table if not exists public.google_calendar_sync_conflicts (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  family_event_id uuid not null,
  local_snapshot jsonb not null,
  google_snapshot jsonb not null,
  detected_at timestamptz not null default now(),
  resolved_at timestamptz,
  resolution text
);

create index if not exists google_calendar_sync_conflicts_unresolved_idx
  on public.google_calendar_sync_conflicts(family_id, detected_at) where resolved_at is null;

alter table public.family_google_calendar_state enable row level security;
alter table public.google_calendar_event_tombstones enable row level security;
alter table public.google_calendar_sync_conflicts enable row level security;

revoke all on table public.family_google_calendar_state from anon, authenticated;
revoke all on table public.google_calendar_event_tombstones from anon, authenticated;
revoke all on table public.google_calendar_sync_conflicts from anon, authenticated;
grant all on table public.family_google_calendar_state to service_role;
grant all on table public.google_calendar_event_tombstones to service_role;
grant all on table public.google_calendar_sync_conflicts to service_role;

-- The sync Edge Function uses the service role to read and maintain family events.
grant select, insert, update, delete on table public.family_events to service_role;
grant select on table public.family_members to service_role;
grant usage, select on sequence public.google_calendar_event_tombstones_id_seq to service_role;

create schema if not exists family_guild_private;
revoke all on schema family_guild_private from public, anon, authenticated, service_role;
grant usage on schema family_guild_private to postgres;

create or replace function family_guild_private.capture_family_event_google_tombstone()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if old.google_event_id is not null then
    insert into public.google_calendar_event_tombstones
      (family_id, family_event_id, google_event_id, local_snapshot)
    values (old.family_id, old.id, old.google_event_id, to_jsonb(old));
  end if;
  return old;
end;
$$;

revoke all on function family_guild_private.capture_family_event_google_tombstone() from public, anon, authenticated;

drop trigger if exists family_events_google_tombstone on public.family_events;
create trigger family_events_google_tombstone
  before delete on public.family_events
  for each row execute function family_guild_private.capture_family_event_google_tombstone();

comment on table public.family_google_calendar_state is
  'Server-only canonical shared Google Calendar ID and incremental sync cursor per family.';
comment on table public.google_calendar_event_tombstones is
  'Server-only outbound deletion queue for events removed from the Family Guild.';
comment on table public.google_calendar_sync_conflicts is
  'Server-only snapshots of simultaneous local and Google Calendar edits.';



-- Track actual event-content edits separately from sync metadata writes.
-- A sync-applied content change advances updated_at and google_synced_at together;
-- a family edit advances only updated_at, so even sub-second edits are detected.
create or replace function public.set_family_event_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $set_updated_at$
begin
  if tg_op = 'INSERT' then
    new.updated_at = now();
    if new.google_synced_at is not null then
      new.google_synced_at = new.updated_at;
    end if;
    return new;
  end if;

  if row(
    new.title, new.starts_at, new.ends_at, new.all_day, new.person,
    new.category, new.location, new.notes, new.reminder_minutes
  ) is distinct from row(
    old.title, old.starts_at, old.ends_at, old.all_day, old.person,
    old.category, old.location, old.notes, old.reminder_minutes
  ) then
    new.updated_at = now();
    if new.google_synced_at is not null
       and new.google_synced_at is distinct from old.google_synced_at then
      new.google_synced_at = new.updated_at;
    end if;
  elsif new.google_synced_at is not null
        and new.google_synced_at is distinct from old.google_synced_at then
    -- For metadata-only sync writes, anchor the marker to the database's
    -- existing content timestamp rather than an Edge Function server clock.
    new.google_synced_at = old.updated_at;
  end if;
  return new;
end;
$set_updated_at$;

drop trigger if exists family_events_set_updated_at on public.family_events;
create trigger family_events_set_updated_at
  before insert or update on public.family_events
  for each row execute function public.set_family_event_updated_at();

-- Atomic family-level sync lease prevents overlapping cron/app sync requests.
create or replace function public.acquire_family_google_calendar_sync_lock(
  p_family_id uuid,
  p_lock_until timestamptz
)
returns boolean
language plpgsql
security invoker
set search_path = ''
as $$
declare
  acquired boolean := false;
begin
  insert into public.family_google_calendar_state (family_id, sync_lock_until)
  values (p_family_id, p_lock_until)
  on conflict (family_id) do update
    set sync_lock_until = excluded.sync_lock_until,
        updated_at = now()
    where public.family_google_calendar_state.sync_lock_until is null
       or public.family_google_calendar_state.sync_lock_until < now()
  returning true into acquired;
  return coalesce(acquired, false);
end;
$$;

revoke all on function public.acquire_family_google_calendar_sync_lock(uuid, timestamptz)
  from public, anon, authenticated;
grant execute on function public.acquire_family_google_calendar_sync_lock(uuid, timestamptz)
  to service_role;
