-- Korrektur zu 20261202100000: Die Schreibregel verlangte, dass der Besitzer
-- eines Datensatzes die angemeldete Person ist. Das verbot Haushaltsmitgliedern,
-- Einträge der anderen zu bearbeiten. Jetzt gilt der Besitzer nur beim
-- Anlegen (per Trigger); Bearbeiten richtet sich allein nach dem Bereich.

begin;

create or replace function private.stamp_change() returns trigger
language plpgsql security definer set search_path = '' as $$
declare scope uuid := coalesce(new.household_id, new.owner_id);
begin
    if tg_op = 'INSERT' then
        -- Angelegt wird nur im eigenen Namen (auth.uid() ist leer bei
        -- Wartungsarbeiten mit dem Servicekonto).
        if auth.uid() is not null and new.owner_id is distinct from auth.uid() then
            raise exception 'rows can only be created for yourself';
        end if;
    else
        -- Besitzer und Bereich bleiben, wie sie angelegt wurden.
        if new.owner_id is distinct from old.owner_id
           or new.household_id is distinct from old.household_id then
            raise exception 'owner and household cannot be changed';
        end if;
        -- Gelöschtes bleibt gelöscht.
        if old.deleted_at is not null then
            new.deleted_at := old.deleted_at;
        end if;
    end if;

    -- Die gesperrte Zählerzeile sorgt dafür, dass Nummern in der
    -- Reihenfolge sichtbar werden, in der sie vergeben wurden.
    insert into private.change_counters as c (scope_id, seq)
    values (scope, 1)
    on conflict (scope_id) do update set seq = c.seq + 1
    returning c.seq into new.change_seq;
    return new;
end;
$$;

do $$
declare t text;
begin
    foreach t in array array[
        'shopping_lists','shopping_list_items','shopping_list_history',
        'todo_lists','todo_tasks'
    ] loop
        execute format('drop policy "own scope" on public.%I', t);
        execute format(
            'create policy "own scope" on public.%I for all to authenticated
             using (private.can_use(owner_id, household_id))
             with check (private.has_account() and private.can_use(owner_id, household_id))', t);
    end loop;
end;
$$;

commit;
