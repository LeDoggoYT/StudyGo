begin;
select set_config('studygo.a',gen_random_uuid()::text,true),set_config('studygo.b',gen_random_uuid()::text,true),set_config('studygo.deck',gen_random_uuid()::text,true),set_config('studygo.card',gen_random_uuid()::text,true),set_config('studygo.event',gen_random_uuid()::text,true);
insert into auth.users(id) values(current_setting('studygo.a')::uuid),(current_setting('studygo.b')::uuid);
set local role authenticated;
select set_config('request.jwt.claim.sub',current_setting('studygo.a'),true);
do $$
declare d public.study_decks; n integer;
begin
 select * into d from public.save_study_deck(current_setting('studygo.deck')::uuid,'Test',jsonb_build_array(jsonb_build_object('id',current_setting('studygo.card'),'question','A','answer','B'),jsonb_build_object('id',gen_random_uuid(),'question','C','answer','D')),1000);
 select * into d from public.record_study_answer(current_setting('studygo.event')::uuid,d.id,current_setting('studygo.card')::uuid,true,false,'2026-12-12',2000);
 if d.position<>1 then raise exception 'progress not advanced'; end if;
 select * into d from public.record_study_answer(current_setting('studygo.event')::uuid,d.id,current_setting('studygo.card')::uuid,true,false,'2026-12-12',2000);
 if d.position<>1 or (select count(*) from public.study_answers)<>1 then raise exception 'retry counted twice'; end if;
 if (select count(*) from public.study_days)<>1 then raise exception 'day missing'; end if;
 select * into d from public.save_study_deck(d.id,'Edited',d.cards,3000);
 if d.position<>1 or d.created<>1000 or d.last_studied<>2000 then raise exception 'edit overwrote progress'; end if;
end $$;
select set_config('request.jwt.claim.sub',current_setting('studygo.b'),true);
do $$ declare t text; n integer; begin
 foreach t in array array['study_decks','study_days','study_answers'] loop
  execute format('select count(*) from public.%I',t) into n;
  if n<>0 then raise exception 'foreign rows visible: %',t; end if;
  execute format('delete from public.%I',t);
  get diagnostics n=row_count;
  if n<>0 then raise exception 'foreign delete allowed'; end if;
 end loop;
 update public.study_decks set title='Forbidden'; get diagnostics n=row_count;
 if n<>0 then raise exception 'foreign update allowed'; end if;
 begin
  insert into public.study_days(user_id,day) values(current_setting('studygo.a')::uuid,'2026-12-13');
  raise exception 'foreign insert allowed';
 exception when insufficient_privilege then null; end;
 begin
  perform public.record_study_answer(gen_random_uuid(),current_setting('studygo.deck')::uuid,current_setting('studygo.card')::uuid,true,false,'2026-12-12',3000);
  raise exception 'foreign RPC allowed';
 exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub',current_setting('studygo.a'),true);
do $$ begin
 begin
  update public.study_decks set user_id=current_setting('studygo.b')::uuid;
  raise exception 'owner reassignment allowed';
 exception when insufficient_privilege then null; end;
end $$;
set local role anon;
do $$ begin
 begin perform * from public.study_decks; raise exception 'anonymous read allowed'; exception when insufficient_privilege then null; end;
 begin perform public.save_study_deck(gen_random_uuid(),'No','[]',1000); raise exception 'anonymous RPC allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select 'PASS: cloud content isolation, atomic progress, idempotent retry, edit preserves progress, anonymous denial' as result;
rollback;
