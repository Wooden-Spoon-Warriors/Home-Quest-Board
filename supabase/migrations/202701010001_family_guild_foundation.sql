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
create policy "members read families" on public.families for select using (public.is_family_member(id));
create policy "authenticated users create family" on public.families for insert to authenticated with check (created_by = auth.uid());
create policy "parents update family" on public.families for update using (public.is_family_parent(id)) with check (public.is_family_parent(id));

create policy "members read membership" on public.family_members for select using (public.is_family_member(family_id));
create policy "users join as themselves" on public.family_members for insert to authenticated with check (user_id = auth.uid());
create policy "parents manage membership" on public.family_members for delete using (public.is_family_parent(family_id));

-- Standard family-scoped access policies.
create policy "members manage child profiles" on public.child_profiles for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
create policy "members manage events" on public.family_events for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
create policy "members manage quests" on public.quests for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
create policy "members read gold accounts" on public.gold_accounts for select using (public.is_family_member(family_id));
create policy "members read gold ledger" on public.gold_ledger for select using (public.is_family_member(family_id));
create policy "members manage rewards" on public.market_rewards for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
create policy "members read purchases" on public.market_purchases for select using (public.is_family_member(family_id));
create policy "members manage meals" on public.meal_plans for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
create policy "members manage shopping" on public.shopping_items for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
create policy "members manage adventures" on public.adventures for all using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
create policy "members manage adventure checklist" on public.adventure_checklist_items for all
  using (exists (select 1 from public.adventures a where a.id = adventure_id and public.is_family_member(a.family_id)))
  with check (exists (select 1 from public.adventures a where a.id = adventure_id and public.is_family_member(a.family_id)));

-- Realtime is used by both phones to see shared changes promptly.
alter publication supabase_realtime add table public.family_events;
alter publication supabase_realtime add table public.quests;
alter publication supabase_realtime add table public.gold_accounts;
alter publication supabase_realtime add table public.gold_ledger;
alter publication supabase_realtime add table public.market_rewards;
alter publication supabase_realtime add table public.market_purchases;
alter publication supabase_realtime add table public.meal_plans;
alter publication supabase_realtime add table public.shopping_items;
alter publication supabase_realtime add table public.adventures;
