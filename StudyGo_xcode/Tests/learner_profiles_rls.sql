-- Runs against the configured project. Every fixture is rolled back.
begin;
select set_config('studygo.test_user_a', gen_random_uuid()::text, true);
select set_config('studygo.test_user_b', gen_random_uuid()::text, true);
insert into auth.users (id) values
  (current_setting('studygo.test_user_a')::uuid),
  (current_setting('studygo.test_user_b')::uuid);
insert into public.learner_profiles (user_id, name) values
  (current_setting('studygo.test_user_a')::uuid, 'RLS test A'),
  (current_setting('studygo.test_user_b')::uuid, 'RLS test B');
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('studygo.test_user_a'), true);
select set_config('request.jwt.claims', json_build_object('sub', current_setting('studygo.test_user_a'), 'role', 'authenticated')::text, true);
do $$
declare affected integer;
begin
  if (select count(*) from public.learner_profiles) <> 1 then
    raise exception 'RLS: SELECT must expose only the current user';
  end if;
  update public.learner_profiles set name = 'own update' where user_id = auth.uid();
  get diagnostics affected = row_count;
  if affected <> 1 then raise exception 'RLS: own UPDATE failed'; end if;
  update public.learner_profiles set name = 'forbidden' where user_id = current_setting('studygo.test_user_b')::uuid;
  get diagnostics affected = row_count;
  if affected <> 0 then raise exception 'RLS: foreign UPDATE allowed'; end if;
  delete from public.learner_profiles where user_id = current_setting('studygo.test_user_b')::uuid;
  get diagnostics affected = row_count;
  if affected <> 0 then raise exception 'RLS: foreign DELETE allowed'; end if;
  begin
    update public.learner_profiles set user_id = current_setting('studygo.test_user_b')::uuid where user_id = auth.uid();
    raise exception 'RLS: owner reassignment allowed';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.learner_profiles (user_id) values (gen_random_uuid());
    raise exception 'RLS: foreign INSERT allowed';
  exception when insufficient_privilege then null;
  end;
  delete from public.learner_profiles where user_id = auth.uid();
  get diagnostics affected = row_count;
  if affected <> 1 then raise exception 'RLS: own DELETE failed'; end if;
  insert into public.learner_profiles (user_id, name) values (auth.uid(), 'own insert');
end $$;
set local role anon;
do $$ begin
  begin
    perform * from public.learner_profiles;
    raise exception 'RLS: anonymous SELECT allowed';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.learner_profiles (user_id) values (gen_random_uuid());
    raise exception 'RLS: anonymous INSERT allowed';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;
select 'PASS: owner CRUD, foreign isolation, owner reassignment and anonymous denial' as result;
rollback;
