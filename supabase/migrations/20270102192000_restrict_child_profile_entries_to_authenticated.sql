-- Match the Heirlooms policy role to the authenticated-only access model.
-- RLS remains family-scoped; this removes the unnecessary public policy scope.
alter policy "members manage child profile entries"
  on public.child_profile_entries
  to authenticated;
