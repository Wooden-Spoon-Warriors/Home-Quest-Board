-- Kitchen foundation: family recipes, ingredients and safe shopping-list provenance.
-- Existing meal plans and shopping items remain compatible.

create table public.recipes (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  instructions text not null default '',
  prep_minutes integer check (prep_minutes is null or prep_minutes >= 0),
  cook_minutes integer check (cook_minutes is null or cook_minutes >= 0),
  servings integer check (servings is null or servings > 0),
  notes text not null default '',
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, family_id)
);

create table public.recipe_ingredients (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  recipe_id uuid not null,
  ingredient_name text not null check (length(trim(ingredient_name)) > 0),
  quantity text not null default '',
  unit text not null default '',
  category text not null default 'Other',
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  constraint recipe_ingredients_recipe_family_fkey
    foreign key (recipe_id, family_id)
    references public.recipes(id, family_id) on delete cascade,
  unique (id, family_id)
);

-- Optional link: existing free-text meals remain valid.
alter table public.meal_plans
  add column recipe_id uuid,
  add constraint meal_plans_recipe_family_fkey
    foreign key (recipe_id, family_id)
    references public.recipes(id, family_id) on delete set null (recipe_id);

-- Distinguish recipe-generated shopping rows from manually added items.
-- This allows later refresh/removal logic to leave manual and checked items alone.
alter table public.shopping_items
  add column is_auto_generated boolean not null default false,
  add column source_recipe_ingredient_id uuid,\n  add constraint shopping_items_source_ingredient_family_fkey\n    foreign key (source_recipe_ingredient_id, family_id)\n    references public.recipe_ingredients(id, family_id)\n    on delete set null (source_recipe_ingredient_id);

create index recipes_family_name_idx on public.recipes(family_id, name);
create index recipe_ingredients_recipe_sort_idx
  on public.recipe_ingredients(recipe_id, sort_order);
create index meal_plans_family_date_idx on public.meal_plans(family_id, meal_date);
create index shopping_items_family_checked_idx
  on public.shopping_items(family_id, checked, created_at);

alter table public.recipes enable row level security;
alter table public.recipe_ingredients enable row level security;

create policy "members manage recipes"
  on public.recipes for all to authenticated
  using (public.is_family_member(family_id))
  with check (public.is_family_member(family_id));

create policy "members manage recipe ingredients"
  on public.recipe_ingredients for all to authenticated
  using (public.is_family_member(family_id))
  with check (public.is_family_member(family_id));

grant select, insert, update, delete on public.recipes to authenticated;
grant select, insert, update, delete on public.recipe_ingredients to authenticated;
grant select, insert, update, delete on public.meal_plans to authenticated;
grant select, insert, update, delete on public.shopping_items to authenticated;

-- Publish recipe changes for the app's live family views.
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public' and tablename = 'recipes'
  ) then
    alter publication supabase_realtime add table public.recipes;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public' and tablename = 'recipe_ingredients'
  ) then
    alter publication supabase_realtime add table public.recipe_ingredients;
  end if;
end $$;

comment on table public.recipes is
  'Family-owned saved recipes used by the Kitchen meal planner.';
comment on table public.recipe_ingredients is
  'Ordered ingredient lines belonging to a family recipe.';
comment on column public.shopping_items.is_auto_generated is
  'True only for recipe-generated shopping rows; false for manually added items.';
comment on column public.shopping_items.source_recipe_ingredient_id is
  'Optional origin ingredient for an automatically generated shopping row.';
