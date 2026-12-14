-- Applied through Supabase MCP. Version returned by list_migrations.
create table public.learner_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  name text not null default '' check (char_length(name) <= 50),
  days integer not null default 3 check (days between 1 and 7),
  minutes integer not null default 15 check (minutes between 5 and 120),
  subjects text[] not null default '{}' check (cardinality(subjects) <= 32),
  completed boolean not null default false
);
alter table public.learner_profiles enable row level security;
revoke all on table public.learner_profiles from anon, authenticated;
grant select, insert, update, delete on table public.learner_profiles to authenticated;
create policy learner_profiles_select_own on public.learner_profiles
  for select to authenticated using ((select auth.uid()) = user_id);
create policy learner_profiles_insert_own on public.learner_profiles
  for insert to authenticated with check ((select auth.uid()) = user_id);
create policy learner_profiles_update_own on public.learner_profiles
  for update to authenticated using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
create policy learner_profiles_delete_own on public.learner_profiles
  for delete to authenticated using ((select auth.uid()) = user_id);
