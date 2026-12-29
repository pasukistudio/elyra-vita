-- Symbol und Farbe einer Aufgabe (Issue #255), wählbar wie bei den Gewohnheiten.
--
--  * Neue Spalten todo_tasks.symbol_name und color_name, Namen wie in der App
--    (SF-Symbol, HabitColor), Längen wie bei habits. Leer heißt automatisch:
--    das Symbol nach dem Namen, die feste Farbe der Aufgaben.
--  * Vorhandene Zeilen bekommen den Standardwert, ohne neue Abgleichnummer
--    und ohne neuen Zeitstempel. Die neue App lädt nach der Migration ohnehin
--    einmal alles neu.
--  * Ältere App-Stände schicken die Spalten nicht mit. Beim Hochladen ändern
--    sich nur geschickte Spalten, die Wahl der anderen bleibt also stehen; ein
--    Auslöser wie bei den Plänen (keep_once_plan) ist nicht nötig.
--  * Teilen (share_list) kopiert Aufgaben und nimmt die Spalten mit. Alle
--    anderen Funktionen ändern nur einzelne Spalten vorhandener Zeilen
--    (abhaken, auslassen, zurücknehmen, Konto löschen, leeren) oder lesen
--    Erledigungen und bleiben, wie sie sind.
--  * Rechte und Zugriffsregeln gelten für die ganze Zeile und bleiben.
--  * Diese Datei gehört VOR die neue App. Ältere App-Stände vertragen sie.
--    Ohne die Spalten läuft die neue App zwar, die Wahl bleibt aber nur auf
--    dem Gerät und geht erst nach der Migration hoch. Bis dahin geht sie
--    verloren, wenn die Liste geteilt wird (share_list legt neue Aufgaben an)
--    oder wenn man sich abmeldet und die lokalen Daten entfernt.

begin;

alter table public.todo_tasks
    add column symbol_name text not null default ''
        constraint todo_tasks_symbol_name check (char_length(symbol_name) <= 100),
    add column color_name text not null default ''
        constraint todo_tasks_color_name check (char_length(color_name) <= 50);

-- Teilen nimmt Symbol und Farbe mit.
create or replace function public.share_list(kind text, source_list uuid, target_household uuid)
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

        insert into public.todo_lists (id, household_id, name, is_archived, counts_points, created_at)
        select new_list, target_household, name, is_archived, counts_points, created_at
        from public.todo_lists where id = source_list;

        insert into public.todo_tasks
            (id, household_id, list_id, title, note, due_date, priority, sort_order,
             is_completed, completed_at, created_at,
             recurrence, interval_days, weekday, weekdays, times_per_period, cooldown_minutes, once,
             points, next_due, reminder_minutes, symbol_name, color_name)
        select gen_random_uuid(), target_household, new_list, title, note, due_date, priority,
               sort_order, is_completed, completed_at, created_at,
               recurrence, interval_days, weekday, weekdays, times_per_period, cooldown_minutes, once,
               points, next_due, reminder_minutes, symbol_name, color_name
        from public.todo_tasks
        where list_id = source_list and deleted_at is null;

        update public.todo_tasks set deleted_at = now()
        where list_id = source_list and deleted_at is null;
        update public.todo_lists set deleted_at = now() where id = source_list;
    end if;

    return new_list;
end;
$$;

-- Rechte wie bisher: nur angemeldet, nie anonym.
revoke all on function public.share_list(text, uuid, uuid) from public, anon;
grant execute on function public.share_list(text, uuid, uuid) to authenticated;

commit;
