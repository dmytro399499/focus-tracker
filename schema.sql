-- Фокус-трекер: схема для Supabase (безкоштовний план цілком достатній).
-- Виконати цілком у Supabase Dashboard → SQL Editor → New query → Run.

create table if not exists focus_days (
  user_id uuid not null references auth.users(id) on delete cascade,
  date date not null,
  tasks jsonb not null default '["","",""]',
  task_checks jsonb not null default '[false,false,false]',
  blocks jsonb not null default '{}',
  distractions jsonb not null default '[]',
  notes text not null default '',
  celebrated boolean not null default false,
  focus_done integer not null default 0,
  focus_total integer not null default 0,
  tasks_done integer not null default 0,
  distraction_tags jsonb not null default '{}',
  updated_at timestamptz not null default now(),
  primary key (user_id, date)
);

alter table focus_days enable row level security;

drop policy if exists "users manage their own days" on focus_days;
create policy "users manage their own days" on focus_days
  for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create table if not exists focus_meta (
  user_id uuid primary key references auth.users(id) on delete cascade,
  xp integer not null default 0,
  best_streak integer not null default 0,
  streak_freezes integer not null default 1,
  schedule jsonb not null default '[]',
  updated_at timestamptz not null default now()
);

alter table focus_meta enable row level security;

drop policy if exists "users manage their own meta" on focus_meta;
create policy "users manage their own meta" on focus_meta
  for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- Індекс для швидкого підвантаження історії (теплова карта / стріки).
create index if not exists focus_days_user_date_idx on focus_days (user_id, date desc);
