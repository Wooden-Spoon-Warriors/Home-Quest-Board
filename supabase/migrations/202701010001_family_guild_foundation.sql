-- The Family Guild: shared family foundation
-- Apply this file in the Supabase SQL Editor.

create extension if not exists pgcrypto;

create table if not exists public.families (
  id uuid primary key default gen_random_uuid(),
  name text not null default 'The Family Guild',
  invite_code text not null unique default upper(substr(encode(gen_random_bytes(8), 'hex'), 1, 10)),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table if not exists public.family_members (
  family_id uuid not null references public.families(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  display_name text not null,
  role text not null default 'parent' check (role in ('parent', 'child')),
  created_at timestamptz not null default now(),
  primary key (family_id, user_id)
);

create or replace function public.is_family_member(target_family uuid)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.family_members
    where family_id = target_family and user_id = auth.uid()
  );
$$;

create or replace function public.is_family_parent(target_family uuid)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.family_members
    where family_id = target_family and user_id = auth.uid() and role = 'parent'
  );
$$;

create table if not exists public.child_profiles (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  name text not null,
  date_of_birth date,
  notes text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists public.family_events (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  title text not null,
  starts_at timestamptz,
  ends_at timestamptz,
  all_day boolean not null default false,
  person text not null default 'Everyone',
  category text not null default 'other',
  location text not null default '',
  notes text not null default '',
  reminder_minutes integer,
  google_event_id text,
  created_by uuid not null references auth.users(id),
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table if not exists public.quests (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  title text not null,
  description text not null default '',
  assigned_to uuid references auth.users(id) on delete set null,
  due_at timestamptz,
  difficulty text not null default 'normal' check (difficulty in ('easy','normal','hard','epic')),
  gold_reward integer not null default 0 check (gold_reward >= 0),
  xp_reward integer not null default 0 check (xp_reward >= 0),
  gold_destination text not null default 'personal' check (gold_destination in ('personal','guild')),
  status text not null default 'open' check (status in ('open','completed','cancelled')),
  completed_at timestamptz,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create table if not exists public.gold_accounts (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  owner_user_id uuid references auth.users(id) on delete cascade,
  account_type text not null check (account_type in ('personal','guild')),
  balance integer not null default 0 check (balance >= 0),
  created_at timestamptz not null default now(),
  check ((account_type = 'personal' and owner_user_id is not null) or
         (account_type = 'guild' and owner_user_id is null))
);

create unique index if not exists one_personal_gold_account
  on public.gold_accounts(family_id, owner_user_id) where account_type = 'personal';
create unique index if not exists one_guild_gold_account
  on public.gold_accounts(family_id) where account_type = 'guild';

create table if not exists public.gold_ledger (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  account_id uuid not null references public.gold_accounts(id) on delete restrict,
  amount integer not null,
  entry_type text not null check (entry_type in ('quest_reward','market_purchase','refund','contribution','adjustment')),
  description text not null,
  related_id uuid,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create table if not exists public.market_rewards (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  title text not null,
  description text not null default '',
  price integer not null check (price > 0),
  target text not null default 'both' check (target in ('mum','dad','both')),
  stock integer,
  available boolean not null default true,
  expires_at timestamptz,
  image_url text,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create table if not exists public.market_purchases (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  reward_id uuid not null references public.market_rewards(id) on delete restrict,
  buyer_id uuid not null references auth.users(id),
  account_id uuid not null references public.gold_accounts(id),
  price_paid integer not null check (price_paid > 0),
  status text not null default 'redeemed' check (status in ('redeemed','refunded')),
  purchased_at timestamptz not null default now(),
  refunded_at timestamptz
);

create table if not exists public.meal_plans (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  meal_date date not null,
  meal_name text not null,
  notes text not null default '',
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  unique (family_id, meal_date)
);

create table if not exists public.shopping_items (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  name text not null,
  quantity text not null default '',
  category text not null default 'Other',
  checked boolean not null default false,
  meal_plan_id uuid references public.meal_plans(id) on delete set null,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create table if not exists public.adventures (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  title text not null,
  adventure_type text not null default 'idea',
  starts_on date,
  ends_on date,
  location text not null default '',
  notes text not null default '',
  booking_url text not null default '',
  estimated_cost numeric(10,2),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create table if not exists public.adventure_checklist_items (
  id uuid primary key default gen_random_uuid(),
  adventure_id uuid not null references public.adventures(id) on delete cascade,
  title text not null,
  checked boolean not null default false,
  sort_order integer not null default 0
);

-- Enable row-level security on all family data.
alter table public.families enable row level security;
alter table public.family_members enable row level security;
alter table public.child_profiles enable row level security;
alter table public.family_events enable row level security;
alter table public.quests enable row level security;
alter table public.gold_accounts enable row level security;
alter table public.gold_ledger enable row level security;
alter table public.market_rewards enable row level security;
alter table public.market_purchases enable row level security;
alter table public.meal_plans enable row level security;
alter table public.shopping_items enable row level security;
alter table public.adventures enable row level security;
alter table public.adventure_checklist_items enable row level security;

-- Members can read their own family and its membership list.
drop policy if exists "members read families" on public.families;
create policy "members read families" on public.families for select using (public.is_family_member(id));
drop policy if exists "authenticated users create family" on public.families;
create policy "authenticated users create family" on public.families for insert to authenticated with check (created_by = auth.uid());
drop policy if exists "parents update family" on public.families;
create policy "parents update family" on public.families for update using (public.is_family_parent(id)) with check (public.is_family_parent(id));

drop policy if exists "members read membership" on public.family_members;
create policy "members read membership" on public.family_members for select using (public.is_family_member(family_id));
drop policy if exists "users join as themselves" on public.family_members;
create policy "users join as themselves" on public.family_members for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "parents manage membership" on public.family_members;
create policy "parents manage membership" on public.family_members for delete using (public.is_family_parent(family_id));

-- Standard family-scoped access policies.
drop policy if exists "members manage child profiles" on public.child_profiles;
create policy "members manage child profiles" on public.child_profiles for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
drop policy if exists "members manage events" on public.family_events;
create policy "members manage events" on public.family_events for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
drop policy if exists "members manage quests" on public.quests;
create policy "members manage quests" on public.quests for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
drop policy if exists "members read gold accounts" on public.gold_accounts;
create policy "members read gold accounts" on public.gold_accounts for select using (public.is_family_member(family_id));
drop policy if exists "members read gold ledger" on public.gold_ledger;
create policy "members read gold ledger" on public.gold_ledger for select using (public.is_family_member(family_id));
drop policy if exists "members manage rewards" on public.market_rewards;
create policy "members manage rewards" on public.market_rewards for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
drop policy if exists "members read purchases" on public.market_purchases;
create policy "members read purchases" on public.market_purchases for select using (public.is_family_member(family_id));
drop policy if exists "members manage meals" on public.meal_plans;
create policy "members manage meals" on public.meal_plans for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
drop policy if exists "members manage shopping" on public.shopping_items;
create policy "members manage shopping" on public.shopping_items for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
drop policy if exists "members manage adventures" on public.adventures;
create policy "members manage adventures" on public.adventures for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
drop policy if exists "members manage adventure checklist" on public.adventure_checklist_items;
create policy "members manage adventure checklist" on public.adventure_checklist_items for all
  using (exists (select 1 from public.adventures a where a.id = adventure_id and public.is_family_member(a.family_id)))
  with check (exists (select 1 from public.adventures a where a.id = adventure_id and public.is_family_member(a.family_id)));

-- Realtime is used by both phones to see shared changes promptly.
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'family_events') then
    alter publication supabase_realtime add table public.family_events;
  end if;
end $$;
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'quests') then
    alter publication supabase_realtime add table public.quests;
  end if;
end $$;
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'gold_accounts') then
    alter publication supabase_realtime add table public.gold_accounts;
  end if;
end $$;
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'gold_ledger') then
    alter publication supabase_realtime add table public.gold_ledger;
  end if;
end $$;
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'market_rewards') then
    alter publication supabase_realtime add table public.market_rewards;
  end if;
end $$;
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'market_purchases') then
    alter publication supabase_realtime add table public.market_purchases;
  end if;
end $$;
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'meal_plans') then
    alter publication supabase_realtime add table public.meal_plans;
  end if;
end $$;
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'shopping_items') then
    alter publication supabase_realtime add table public.shopping_items;
  end if;
end $$;
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'adventures') then
    alter publication supabase_realtime add table public.adventures;
  end if;
end $$;


-- XP belongs to each family member and is never spendable.
alter table public.family_members
  add column if not exists lifetime_xp integer not null default 0 check (lifetime_xp >= 0);

-- Family creation and joining must go through these functions so users cannot
-- add themselves to a family merely by guessing its UUID.
drop policy if exists "users join as themselves" on public.family_members;

create or replace function public.create_family(family_name text, member_name text)
returns uuid
language plpgsql security definer
set search_path = public
as $$
declare new_family uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  insert into public.families(name, created_by)
    values (coalesce(nullif(trim(family_name), ''), 'The Family Guild'), auth.uid())
    returning id into new_family;
  insert into public.family_members(family_id, user_id, display_name, role)
    values (new_family, auth.uid(), coalesce(nullif(trim(member_name), ''), 'Parent'), 'parent');
  insert into public.gold_accounts(family_id, owner_user_id, account_type)
    values (new_family, auth.uid(), 'personal');
  insert into public.gold_accounts(family_id, owner_user_id, account_type)
    values (new_family, null, 'guild');
  return new_family;
end;
$$;

create or replace function public.join_family(invite_code_input text, member_name text)
returns uuid
language plpgsql security definer
set search_path = public
as $$
declare target_family uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select id into target_family from public.families
    where invite_code = upper(trim(invite_code_input));
  if target_family is null then raise exception 'That invite code was not recognised'; end if;
  insert into public.family_members(family_id, user_id, display_name, role)
    values (target_family, auth.uid(), coalesce(nullif(trim(member_name), ''), 'Parent'), 'parent')
    on conflict (family_id, user_id) do nothing;
  insert into public.gold_accounts(family_id, owner_user_id, account_type)
    values (target_family, auth.uid(), 'personal')
    on conflict do nothing;
  return target_family;
end;
$$;

create or replace function public.complete_quest(quest_id_input uuid)
returns void
language plpgsql security definer
set search_path = public
as $$
declare
  q public.quests%rowtype;
  target_account uuid;
  recipient uuid;
begin
  select * into q from public.quests where id = quest_id_input for update;
  if q.id is null then raise exception 'Quest not found'; end if;
  if not public.is_family_member(q.family_id) then raise exception 'Not a member of this family'; end if;
  if q.status <> 'open' then raise exception 'This quest is no longer open'; end if;
  recipient := coalesce(q.assigned_to, auth.uid());
  if not exists (select 1 from public.family_members where family_id = q.family_id and user_id = recipient) then
    raise exception 'The assigned member is not part of this family';
  end if;
  if recipient <> auth.uid() and not public.is_family_parent(q.family_id) then
    raise exception 'Only the assigned member or a parent can complete this quest';
  end if;

  update public.quests set status = 'completed', completed_at = now()
    where id = q.id;
  update public.family_members
    set lifetime_xp = lifetime_xp + q.xp_reward
    where family_id = q.family_id and user_id = recipient;

  if q.gold_destination = 'guild' then
    select id into target_account from public.gold_accounts
      where family_id = q.family_id and account_type = 'guild' for update;
  else
    insert into public.gold_accounts(family_id, owner_user_id, account_type)
      values (q.family_id, recipient, 'personal') on conflict do nothing;
    select id into target_account from public.gold_accounts
      where family_id = q.family_id and owner_user_id = recipient and account_type = 'personal' for update;
  end if;

  if q.gold_reward > 0 then
    update public.gold_accounts set balance = balance + q.gold_reward where id = target_account;
    insert into public.gold_ledger(family_id, account_id, amount, entry_type, description, related_id, created_by)
      values (q.family_id, target_account, q.gold_reward, 'quest_reward', q.title, q.id, auth.uid());
  end if;
end;
$$;

create or replace function public.redeem_market_reward(reward_id_input uuid, account_type_input text default 'personal')
returns uuid
language plpgsql security definer
set search_path = public
as $$
declare
  reward public.market_rewards%rowtype;
  target_account uuid;
  purchase uuid;
begin
  if account_type_input not in ('personal','guild') then raise exception 'Invalid account type'; end if;
  select * into reward from public.market_rewards where id = reward_id_input for update;
  if reward.id is null or not public.is_family_member(reward.family_id) then
    raise exception 'Reward not found';
  end if;
  if not reward.available or (reward.expires_at is not null and reward.expires_at <= now()) then
    raise exception 'This reward is unavailable';
  end if;
  if reward.target <> 'both' and not exists (
    select 1 from public.family_members fm
    where fm.family_id = reward.family_id and fm.user_id = auth.uid()
      and lower(fm.display_name) = reward.target
  ) then raise exception 'This reward is not listed for your account'; end if;
  if reward.stock is not null and reward.stock < 1 then raise exception 'Out of stock'; end if;

  if account_type_input = 'guild' then
    select id into target_account from public.gold_accounts
      where family_id = reward.family_id and account_type = 'guild' for update;
  else
    insert into public.gold_accounts(family_id, owner_user_id, account_type)
      values (reward.family_id, auth.uid(), 'personal') on conflict do nothing;
    select id into target_account from public.gold_accounts
      where family_id = reward.family_id and owner_user_id = auth.uid() and account_type = 'personal' for update;
  end if;
  if target_account is null then raise exception 'Gold account not found'; end if;
  if coalesce((select balance from public.gold_accounts where id = target_account), 0) < reward.price then
    raise exception 'Not enough gold';
  end if;

  update public.gold_accounts set balance = balance - reward.price where id = target_account;
  if reward.stock is not null then
    update public.market_rewards set stock = stock - 1 where id = reward.id;
  end if;
  insert into public.market_purchases(family_id, reward_id, buyer_id, account_id, price_paid)
    values (reward.family_id, reward.id, auth.uid(), target_account, reward.price)
    returning id into purchase;
  insert into public.gold_ledger(family_id, account_id, amount, entry_type, description, related_id, created_by)
    values (reward.family_id, target_account, -reward.price, 'market_purchase', reward.title, purchase, auth.uid());
  return purchase;
end;
$$;

grant execute on function public.create_family(text, text) to authenticated;
grant execute on function public.join_family(text, text) to authenticated;
grant execute on function public.complete_quest(uuid) to authenticated;
grant execute on function public.redeem_market_reward(uuid, text) to authenticated;

-- Supabase table privileges are separate from row-level security policies.
-- These grants let authenticated clients access the tables; RLS still controls
-- which rows each family member can read or change.
grant usage on schema public to authenticated;
grant select, insert, update, delete on table
  public.families,
  public.family_members,
  public.child_profiles,
  public.family_events,
  public.quests,
  public.gold_accounts,
  public.gold_ledger,
  public.market_rewards,
  public.market_purchases,
  public.meal_plans,
  public.shopping_items,
  public.adventures,
  public.adventure_checklist_items
to authenticated;



-- Restrict writes that must go through transactional RPCs.
drop policy if exists "members manage quests" on public.quests;
drop policy if exists "members read quests" on public.quests;
create policy "members read quests" on public.quests for select using (public.is_family_member(family_id));
drop policy if exists "parents create quests" on public.quests;
create policy "parents create quests" on public.quests for insert with check (public.is_family_parent(family_id) and created_by = auth.uid());
drop policy if exists "parents edit open quests" on public.quests;
create policy "parents edit open quests" on public.quests for update
  using (public.is_family_parent(family_id) and status = 'open')
  with check (public.is_family_parent(family_id) and status = 'open');
drop policy if exists "parents delete open quests" on public.quests;
create policy "parents delete open quests" on public.quests for delete
  using (public.is_family_parent(family_id) and status = 'open');

drop policy if exists "members manage rewards" on public.market_rewards;
drop policy if exists "members read rewards" on public.market_rewards;
create policy "members read rewards" on public.market_rewards for select using (public.is_family_member(family_id));
drop policy if exists "parents create rewards" on public.market_rewards;
create policy "parents create rewards" on public.market_rewards for insert
  with check (public.is_family_parent(family_id) and created_by = auth.uid());
drop policy if exists "parents edit rewards" on public.market_rewards;
create policy "parents edit rewards" on public.market_rewards for update
  using (public.is_family_parent(family_id)) with check (public.is_family_parent(family_id));
drop policy if exists "parents delete rewards" on public.market_rewards;
create policy "parents delete rewards" on public.market_rewards for delete
  using (public.is_family_parent(family_id));
