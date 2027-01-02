-- Link parent-to-parent reward quests to their originating Chronicle event.
alter table public.quests
  add column if not exists source_event_id uuid
  references public.family_events(id) on delete set null;

-- A Chronicle event can create at most one quest, including concurrent requests.
create unique index if not exists quests_one_per_chronicle_event
  on public.quests(source_event_id)
  where source_event_id is not null;
