-- Parent-controlled refund: restore account balance and stock in one transaction.
create or replace function public.refund_market_purchase(purchase_id_input uuid)
returns void language plpgsql security definer set search_path = public as $$
declare p public.market_purchases%rowtype; r public.market_rewards%rowtype;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into p from public.market_purchases where id=purchase_id_input for update;
  if p.id is null then raise exception 'Purchase not found'; end if;
  if not public.is_family_parent(p.family_id) then raise exception 'Only a parent can refund a market purchase'; end if;
  if p.status <> 'redeemed' then raise exception 'This purchase has already been refunded'; end if;
  select * into r from public.market_rewards where id=p.reward_id for update;
  update public.gold_accounts set balance=balance+p.price_paid where id=p.account_id;
  if r.id is not null and r.stock is not null then update public.market_rewards set stock=stock+1 where id=r.id; end if;
  update public.market_purchases set status='refunded',refunded_at=now() where id=p.id;
  insert into public.gold_ledger(family_id,account_id,amount,entry_type,description,related_id,created_by)
    values(p.family_id,p.account_id,p.price_paid,'refund','Refund: '||coalesce(r.title,'Market reward'),p.id,auth.uid());
end; $$;
revoke all on function public.refund_market_purchase(uuid) from public,anon;
grant execute on function public.refund_market_purchase(uuid) to authenticated;
