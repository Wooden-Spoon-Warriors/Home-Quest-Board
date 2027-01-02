alter table public.adventure_checklist_items
  add column if not exists item_type text not null default 'preparation';

alter table public.adventure_checklist_items
  drop constraint if exists adventure_checklist_items_item_type_check;

alter table public.adventure_checklist_items
  add constraint adventure_checklist_items_item_type_check
  check (item_type in ('preparation', 'packing'));
