create function public.append_study_cards(p_id uuid, p_cards jsonb)
returns public.study_decks language plpgsql security invoker set search_path = '' as $$
declare
    deck public.study_decks;
    added jsonb;
begin
    select * into strict deck from public.study_decks
        where user_id = auth.uid() and id = p_id for update;
    select jsonb_agg(item order by ord) into added
        from jsonb_array_elements(p_cards) with ordinality as incoming(item, ord)
        where not exists (select 1 from jsonb_array_elements(deck.cards) existing
                          where existing->>'id' = item->>'id');
    if added is not null then
        update public.study_decks set cards = cards || added
            where user_id = auth.uid() and id = p_id returning * into deck;
    end if;
    return deck;
end;
$$;
revoke all on function public.append_study_cards(uuid,jsonb) from public,anon;
grant execute on function public.append_study_cards(uuid,jsonb) to authenticated;
