create table public.study_decks (
 user_id uuid not null references auth.users(id) on delete cascade,
 id uuid not null,
 title text not null check (char_length(title) between 1 and 500),
 cards jsonb not null check (jsonb_typeof(cards)='array' and jsonb_array_length(cards) between 1 and 10000),
 created double precision not null,
 last_studied double precision,
 position integer not null default 0 check(position>=0),
 primary key(user_id,id)
);
create table public.study_days (
 user_id uuid not null references auth.users(id) on delete cascade,
 day date not null,
 primary key(user_id,day)
);
create table public.study_answers (
 user_id uuid not null references auth.users(id) on delete cascade,
 id uuid not null,
 deck_id uuid not null,
 card_id uuid not null,
 correct boolean not null,
 testing boolean not null,
 answered_at double precision not null,
 primary key(user_id,id),
 foreign key(user_id,deck_id) references public.study_decks(user_id,id) on delete cascade
);
create index study_answers_deck on public.study_answers(user_id,deck_id);
alter table public.study_decks enable row level security;
alter table public.study_days enable row level security;
alter table public.study_answers enable row level security;
revoke all on public.study_decks,public.study_days,public.study_answers from anon,authenticated;
grant select,insert,update,delete on public.study_decks,public.study_days,public.study_answers to authenticated;
create policy study_decks_owner on public.study_decks for all to authenticated using((select auth.uid())=user_id) with check((select auth.uid())=user_id);
create policy study_days_owner on public.study_days for all to authenticated using((select auth.uid())=user_id) with check((select auth.uid())=user_id);
create policy study_answers_owner on public.study_answers for all to authenticated using((select auth.uid())=user_id) with check((select auth.uid())=user_id);
create function public.save_study_deck(p_id uuid,p_title text,p_cards jsonb,p_created double precision)
returns public.study_decks language plpgsql security invoker set search_path='' as $$
declare result public.study_decks;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 insert into public.study_decks(user_id,id,title,cards,created) values(auth.uid(),p_id,p_title,p_cards,p_created)
 on conflict(user_id,id) do update set title=excluded.title,cards=excluded.cards,
 position=public.study_decks.position % jsonb_array_length(excluded.cards)
 returning * into result;
 return result;
end $$;
create function public.record_study_answer(p_id uuid,p_deck_id uuid,p_card_id uuid,p_correct boolean,p_testing boolean,p_day date,p_answered_at double precision)
returns public.study_decks language plpgsql security invoker set search_path='' as $$
declare result public.study_decks; inserted_id uuid;
begin
 select * into result from public.study_decks where user_id=auth.uid() and id=p_deck_id for update;
 if not found then raise exception 'Deck unavailable' using errcode='42501'; end if;
 if not exists(select 1 from jsonb_array_elements(result.cards) card where (card->>'id')::uuid=p_card_id) then
 raise exception 'Card changed; reload deck' using errcode='22023'; end if;
 insert into public.study_answers(user_id,id,deck_id,card_id,correct,testing,answered_at)
 values(auth.uid(),p_id,p_deck_id,p_card_id,p_correct,p_testing,p_answered_at)
 on conflict(user_id,id) do nothing returning id into inserted_id;
 if inserted_id is not null then
  insert into public.study_days(user_id,day) values(auth.uid(),p_day) on conflict do nothing;
  update public.study_decks set last_studied=greatest(coalesce(last_studied,p_answered_at),p_answered_at),
  position=case when p_testing then position else (position+1)%jsonb_array_length(cards) end
  where user_id=auth.uid() and id=p_deck_id returning * into result;
 end if;
 return result;
end $$;
revoke all on function public.save_study_deck(uuid,text,jsonb,double precision) from public,anon;
revoke all on function public.record_study_answer(uuid,uuid,uuid,boolean,boolean,date,double precision) from public,anon;
grant execute on function public.save_study_deck(uuid,text,jsonb,double precision) to authenticated;
grant execute on function public.record_study_answer(uuid,uuid,uuid,boolean,boolean,date,double precision) to authenticated;
