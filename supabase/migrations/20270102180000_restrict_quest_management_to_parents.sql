-- Keep quests visible to every family member, but restrict direct
-- creation, editing and cancellation to parents. Quest completion remains
-- available through the complete_quest security-definer RPC.
drop policy if exists "members manage quests" on public.quests;
drop policy if exists "members read quests" on public.quests;
drop policy if exists "parents manage quests" on public.quests;

create policy "members read quests"
  on public.quests for select
  using (public.is_family_member(family_id));

create policy "parents manage quests"
  on public.quests for all
  using (public.is_family_parent(family_id))
  with check (public.is_family_parent(family_id));
