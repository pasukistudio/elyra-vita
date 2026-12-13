-- Konto löschen (#34). Die App ruft diese Funktion für das eigene Konto auf.
-- Was mit den Daten passiert, regelt der Auslöser before_account_delete:
-- geteilte Haushalte gehen an das dienstälteste Mitglied, alles Persönliche
-- entfällt mit dem Konto. Er wird hier ergänzt, damit auch Zeilen aus früher
-- verlassenen Haushalten erhalten bleiben.
begin;

create or replace function private.before_account_delete() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
    m record;
    t text;
    keeper uuid;
begin
    perform set_config('private.reassign_owner', 'on', true);

    for m in
        select household_id, role from public.household_members
        where user_id = old.id
    loop
        if m.role = 'owner' then
            select user_id into keeper from public.household_members
            where household_id = m.household_id and user_id <> old.id
            order by created_at, id limit 1;

            if keeper is null then
                delete from public.households where id = m.household_id;
                continue;
            end if;

            delete from public.household_members
            where household_id = m.household_id and user_id = old.id;
            update public.household_members set role = 'owner'
            where household_id = m.household_id and user_id = keeper;
        else
            delete from public.household_members
            where household_id = m.household_id and user_id = old.id;
        end if;
    end loop;

    -- Gemeinsame Zeilen gehen an den Besitzer ihres Haushalts, auch die aus
    -- Haushalten, die die Person längst verlassen hat.
    foreach t in array array[
        'shopping_lists','shopping_list_items','shopping_list_history',
        'todo_lists','todo_tasks'
    ] loop
        execute format(
            'update public.%I r set owner_id = m.user_id
             from public.household_members m
             where r.owner_id = $1 and m.household_id = r.household_id
               and m.role = ''owner''', t)
        using old.id;
    end loop;

    perform set_config('private.reassign_owner', 'off', true);
    return old;
end;
$$;

create function public.delete_account() returns void
language plpgsql security definer set search_path = '' as $$
begin
    if auth.uid() is null then
        raise exception 'account required';
    end if;
    delete from auth.users where id = auth.uid();
end;
$$;

revoke all on function public.delete_account() from public, anon;
grant execute on function public.delete_account() to authenticated;

commit;
