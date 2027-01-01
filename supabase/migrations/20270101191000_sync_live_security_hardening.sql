-- Keep the security hardening applied to the live Family Guild database in source control.
do $$
declare p record;
begin
  for p in
    select schemaname, tablename, policyname
    from pg_policies
    where schemaname='public' and 'public'=any(roles)
  loop
    execute format('alter policy %I on %I.%I to authenticated',p.policyname,p.schemaname,p.tablename);
  end loop;
end $$;

revoke all on function public.complete_quest(uuid) from public,anon;
revoke all on function public.create_family(text,text) from public,anon;
revoke all on function public.is_family_member(uuid) from public,anon;
revoke all on function public.is_family_parent(uuid) from public,anon;
revoke all on function public.join_family(text,text) from public,anon;
revoke all on function public.redeem_market_reward(uuid,text) from public,anon;

grant execute on function public.complete_quest(uuid) to authenticated;
grant execute on function public.create_family(text,text) to authenticated;
grant execute on function public.is_family_member(uuid) to authenticated;
grant execute on function public.is_family_parent(uuid) to authenticated;
grant execute on function public.join_family(text,text) to authenticated;
grant execute on function public.redeem_market_reward(uuid,text) to authenticated;
