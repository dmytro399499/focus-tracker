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
  pct integer not null default 0,
  focus_done integer not null default 0,
  focus_total integer not null default 0,
  tasks_done integer not null default 0,
  distraction_tags jsonb not null default '{}',
  mit_index integer,
  mit_done boolean not null default false,
  distraction_count integer not null default 0,
  session_minutes integer not null default 0,
  updated_at timestamptz not null default now(),
  primary key (user_id, date)
);

-- Безпечно виконати повторно на вже існуючій таблиці (наприклад, після
-- оновлення трекера) — додає лише ті колонки, яких ще немає, дані не чіпає.
alter table focus_days add column if not exists pct integer not null default 0;
alter table focus_days add column if not exists mit_index integer;
alter table focus_days add column if not exists mit_done boolean not null default false;
alter table focus_days add column if not exists distraction_count integer not null default 0;
alter table focus_days add column if not exists session_minutes integer not null default 0;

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
  flags jsonb not null default '{}',
  mit_best_streak integer not null default 0,
  matrix jsonb not null default '{"do":[],"plan":[],"delegate":[],"drop":[]}',
  updated_at timestamptz not null default now()
);

alter table focus_meta add column if not exists flags jsonb not null default '{}';
alter table focus_meta add column if not exists mit_best_streak integer not null default 0;
alter table focus_meta add column if not exists matrix jsonb not null default '{"do":[],"plan":[],"delegate":[],"drop":[]}';

alter table focus_meta enable row level security;

drop policy if exists "users manage their own meta" on focus_meta;
create policy "users manage their own meta" on focus_meta
  for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- Індекс для швидкого підвантаження історії (теплова карта / стріки).
create index if not exists focus_days_user_date_idx on focus_days (user_id, date desc);

-- Web Push підписки (телефон/браузер), використовуються для push-нагадувань
-- про блоки розкладу, навіть коли застосунок закритий.
create table if not exists push_subscriptions (
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null,
  p256dh text not null,
  auth text not null,
  created_at timestamptz not null default now(),
  primary key (user_id, endpoint)
);

alter table push_subscriptions enable row level security;

drop policy if exists "users manage their own push subs" on push_subscriptions;
create policy "users manage their own push subs" on push_subscriptions
  for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- Щохвилинний "тік": пінгує Edge Function push-scheduler, яка сама
-- дивиться, чий блок розкладу починається саме зараз, і шле push тим,
-- хто підписаний. Потребує:
--   1) увімкнених розширень pg_cron і pg_net (Database → Extensions);
--   2) задеплоєної функції push-scheduler (supabase/functions/push-scheduler);
--   3) секретів функції VAPID_PUBLIC_KEY / VAPID_PRIVATE_KEY / VAPID_SUBJECT
--      (Edge Functions → push-scheduler → Secrets) — приватний VAPID-ключ
--      НІКОЛИ не кладеться сюди, в SQL, чи в репозиторій;
--   4) вимкненого "Enforce JWT verification" на самій функції, бо її
--      викликає cron, а не залогінений юзер.
create extension if not exists pg_cron;
create extension if not exists pg_net;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'focus-tracker-push-tick') then
    perform cron.unschedule('focus-tracker-push-tick');
  end if;
end $$;

select cron.schedule(
  'focus-tracker-push-tick',
  '* * * * *',
  $$
  select net.http_post(
    url := 'https://etmuhwmyeycbjoriawae.supabase.co/functions/v1/push-scheduler',
    headers := '{"Content-Type": "application/json", "Authorization": "Bearer sb_publishable_i9Rd94FgN6zOSxLH1lAUKQ_o-faTNf2"}'::jsonb,
    body := '{}'::jsonb
  );
  $$
);
