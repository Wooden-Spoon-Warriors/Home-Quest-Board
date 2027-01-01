do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'child_profiles'
  ) then
    alter publication supabase_realtime add table public.child_profiles;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'adventure_checklist_items'
  ) then
    alter publication supabase_realtime add table public.adventure_checklist_items;
  end if;
end $$;
