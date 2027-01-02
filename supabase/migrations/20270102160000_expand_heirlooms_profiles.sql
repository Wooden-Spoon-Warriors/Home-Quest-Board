-- Extend child profiles and add family-shared dated entries for Heirlooms.
alter table public.child_profiles
  add column if not exists clothing_size text not null default '',
  add column if not exists shoe_size text not null default '';

create table if not exists public.child_profile_entries (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  child_profile_id uuid not null references public.child_profiles(id) on delete cascade,
  entry_type text not null default 'memory'
    check (entry_type in ('memory', 'milestone', 'shopping', 'note')),
  title text not null,
  entry_date date,
  details text not null default '',
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now()
);

create index if not exists child_profile_entries_profile_date_idx
  on public.child_profile_entries(child_profile_id, entry_date, created_at);

alter table public.child_profile_entries enable row level security;

drop policy if exists "members manage child profile entries" on public.child_profile_entries;
create policy "members manage child profile entries"
  on public.child_profile_entries
  for all
  using (public.is_family_member(family_id))
  with check (
    public.is_family_member(family_id)
    and exists (
      select 1 from public.child_profiles p
      where p.id = child_profile_id and p.family_id = child_profile_entries.family_id
    )
  );

grant select, insert, update, delete on public.child_profile_entries to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'child_profile_entries'
  ) then
    alter publication supabase_realtime add table public.child_profile_entries;
  end if;
end $$;
