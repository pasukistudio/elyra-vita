-- Eine persönliche Liste in einen Haushalt teilen (Issue #33).
--
-- household_id lässt sich nachträglich nicht ändern (siehe stamp_change).
-- Teilen heißt deshalb: Kopie im Haushalt anlegen, die persönliche Liste samt
-- Inhalt als gelöscht markieren. Beides geschieht in einer Transaktion.
--
-- Die Funktion läuft mit den Rechten der aufrufenden Person (kein security
-- definer): die Zugriffsregeln der Tabellen gelten weiter. Die neue Liste und
-- ihre Einträge bekommen neue IDs, damit die persönliche Löschmarkierung die
-- Kopie nicht berührt.
create function public.share_list(kind text, source_list uuid, target_household uuid)
returns uuid
language plpgsql set search_path = '' as $$
declare
    new_list uuid := gen_random_uuid();
    found_id uuid;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if kind not in ('shopping', 'todo') then
        raise exception 'unknown list kind';
    end if;
    if not private.is_member(target_household) then
        raise exception 'not a member of this household';
    end if;

    if kind = 'shopping' then
        select id into found_id from public.shopping_lists
        where id = source_list and owner_id = auth.uid()
          and household_id is null and deleted_at is null
        for update;
        if found_id is null then raise exception 'list not found'; end if;

        insert into public.shopping_lists (id, household_id, name, is_archived, created_at)
        select new_list, target_household, name, is_archived, created_at
        from public.shopping_lists where id = source_list;

        insert into public.shopping_list_items
            (id, household_id, list_id, name, quantity, unit, note, category,
             is_completed, completed_at, sort_order, created_at)
        select gen_random_uuid(), target_household, new_list, name, quantity, unit, note, category,
               is_completed, completed_at, sort_order, created_at
        from public.shopping_list_items
        where list_id = source_list and deleted_at is null;

        insert into public.shopping_list_history
            (id, household_id, list_id, name, category, is_staple, staple_quantity,
             staple_unit, last_used_at, created_at)
        select gen_random_uuid(), target_household, new_list, name, category, is_staple,
               staple_quantity, staple_unit, last_used_at, created_at
        from public.shopping_list_history
        where list_id = source_list and deleted_at is null;

        update public.shopping_list_items set deleted_at = now()
        where list_id = source_list and deleted_at is null;
        update public.shopping_list_history set deleted_at = now()
        where list_id = source_list and deleted_at is null;
        update public.shopping_lists set deleted_at = now() where id = source_list;
    else
        select id into found_id from public.todo_lists
        where id = source_list and owner_id = auth.uid()
          and household_id is null and deleted_at is null
        for update;
        if found_id is null then raise exception 'list not found'; end if;

        insert into public.todo_lists (id, household_id, name, is_archived, created_at)
        select new_list, target_household, name, is_archived, created_at
        from public.todo_lists where id = source_list;

        insert into public.todo_tasks
            (id, household_id, list_id, title, note, due_date, priority, sort_order,
             is_completed, completed_at, created_at)
        select gen_random_uuid(), target_household, new_list, title, note, due_date, priority,
               sort_order, is_completed, completed_at, created_at
        from public.todo_tasks
        where list_id = source_list and deleted_at is null;

        update public.todo_tasks set deleted_at = now()
        where list_id = source_list and deleted_at is null;
        update public.todo_lists set deleted_at = now() where id = source_list;
    end if;

    return new_list;
end;
$$;

revoke all on function public.share_list(text, uuid, uuid) from public, anon;
grant execute on function public.share_list(text, uuid, uuid) to authenticated;
