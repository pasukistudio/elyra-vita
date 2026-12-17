-- Mehrere Wochentage je wiederkehrender Aufgabe (Haushaltspunkte), z. B.
-- Montag, Donnerstag und Samstag. Nach dem Abhaken ist der nächste gewählte
-- Tag fällig.
--
--  * Neue Spalte todo_tasks.weekdays: Bitmaske der Tage, Bit 0 = Montag …
--    Bit 6 = Sonntag (1 = Mo, 2 = Di, 4 = Mi, … 64 = So). Gesetzt genau bei
--    Aufgaben mit Wochentag.
--  * weekday bleibt für ältere App-Stände, die nur einen Tag kennen: Er ist
--    immer der erste gewählte Tag der Woche (ab Montag) und ändert sich
--    nur mit der Auswahl, nie beim Abhaken. Eine ältere App, die eine Aufgabe
--    hochlädt, ohne den Wochentag zu ändern, lässt die Auswahl deshalb stehen.
--    Ändert sie den Wochentag, gilt danach nur noch dieser eine Tag.
--  * Einen Tag früher abhaken geht nur, wenn der Tag davor selbst kein
--    gewählter Tag ist. Sonst würde bei Tagen direkt hintereinander (Mo und Di)
--    die Runde von morgen heute abgehakt, obwohl heute selbst eine Runde ist.

begin;

alter table public.todo_tasks
    add column weekdays integer check (weekdays between 1 and 127);

-- Bestehende Aufgaben bekommen ihren einen Tag als Auswahl. Ohne neue
-- Abgleichnummer und ohne neuen Zeitstempel: Für ältere App-Stände ändert sich
-- nichts, und neue laden beim Umstieg ohnehin alles einmal neu.
alter table public.todo_tasks disable trigger stamp_change;
alter table public.todo_tasks disable trigger touch_updated_at;
update public.todo_tasks set weekdays = 1 << (weekday - 1) where weekday is not null;
-- Die aufgeschobenen Prüfungen jetzt, sonst lässt sich die Tabelle nicht weiter ändern.
set constraints all immediate;
alter table public.todo_tasks enable trigger stamp_change;
alter table public.todo_tasks enable trigger touch_updated_at;

-- weekday ist immer der erste Tag der Auswahl.
alter table public.todo_tasks
    add constraint todo_tasks_weekdays_match check (
        weekdays is null
        or (weekday is not null
            and (weekdays >> (weekday - 1)) & 1 = 1
            and weekdays & ((1 << (weekday - 1)) - 1) = 0));

-- Hält weekday und weekdays zusammen, egal welcher App-Stand schreibt.
create function private.align_weekdays() returns trigger
language plpgsql set search_path = '' as $$
declare
    day integer;
begin
    if tg_op = 'UPDATE'
       and new.weekdays is not distinct from old.weekdays
       and new.weekday is distinct from old.weekday then
        -- Ein älterer App-Stand kennt nur einen Tag und hat ihn geändert.
        new.weekdays := case when new.weekday between 1 and 7 then 1 << (new.weekday - 1) end;
    elsif new.weekdays between 1 and 127 then
        -- Die Auswahl gilt; der Wochentag folgt ihr (erster gewählter Tag).
        -- Eine ungültige Auswahl lehnt die Prüfung der Spalte ab.
        new.weekday := null;
        for day in 1 .. 7 loop
            if (new.weekdays >> (day - 1)) & 1 = 1 then
                new.weekday := day;
                exit;
            end if;
        end loop;
    elsif new.weekdays is null and new.weekday between 1 and 7 then
        -- Neu angelegt von einem älteren App-Stand: ein Tag.
        new.weekdays := 1 << (new.weekday - 1);
    end if;
    return new;
end;
$$;

-- Heißt bewusst so, dass er vor keep_next_due läuft (Reihenfolge nach Namen).
create trigger align_weekdays before insert or update on public.todo_tasks
for each row execute function private.align_weekdays();

-- Wie bisher, dazu zählt eine neue Auswahl der Tage als neuer Plan.
create or replace function private.keep_next_due() returns trigger
language plpgsql set search_path = '' as $$
begin
    if new.next_due is distinct from old.next_due
       and old.recurrence <> 'none'
       and new.recurrence = old.recurrence
       and new.interval_days = old.interval_days
       and new.weekday is not distinct from old.weekday
       and new.weekdays is not distinct from old.weekdays
       -- Gilt nur innerhalb der Funktionen unten; Clients können das nicht setzen.
       and coalesce(current_setting('private.set_next_due', true), '') <> 'on'
    then
        new.next_due := old.next_due;
    end if;
    return new;
end;
$$;

create or replace function public.complete_task(
    completion_id uuid, task uuid, expected_due date, done_on date)
returns public.task_completions
language plpgsql security definer set search_path = '' set timezone = 'UTC' as $$
declare
    t public.todo_tasks;
    result public.task_completions;
    following date;
    early integer;
    days integer;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if completion_id is null or task is null or expected_due is null or done_on is null then
        raise exception 'missing argument';
    end if;

    -- Die Zeile sperren: Von zwei gleichzeitigen Haken gewinnt der erste.
    select * into t from public.todo_tasks
    where id = task and household_id is not null
    for update;

    -- Derselbe Aufruf noch einmal (Antwort ging verloren).
    select * into result from public.task_completions c where c.id = completion_id;
    if found then
        if result.task_id <> task or result.user_id is distinct from auth.uid()
           or not private.is_member(result.household_id) then
            raise exception 'completion id already used';
        end if;
        if result.deleted_at is not null then
            raise exception 'completion was undone';
        end if;
        return result;
    end if;

    if t.id is null or t.deleted_at is not null or not private.is_member(t.household_id) then
        raise exception 'task not found';
    end if;

    if t.recurrence = 'none' or not exists (
        select 1 from public.todo_lists l
        where l.id = t.list_id and l.counts_points and l.deleted_at is null
    ) then
        raise exception 'task does not count points';
    end if;
    -- done_on ist der Tag auf dem Gerät: Zeitzonen und kurze Zeit ohne Netz
    -- sind erlaubt, Nachtragen über Tage nicht.
    if done_on < current_date - 2 or done_on > current_date + 1 then
        raise exception 'date out of range';
    end if;
    if exists (
        select 1 from public.task_completions c
        where c.task_id = task and c.deleted_at is null
          and (c.due_on = expected_due or c.done_on = complete_task.done_on)
    ) then
        raise exception 'already done';
    end if;
    if t.next_due <> expected_due then
        raise exception 'schedule changed';
    end if;

    days := coalesce(t.weekdays, 1 << (t.weekday - 1));
    -- Einen Tag früher geht, außer bei Aufgaben im Abstand von ein, zwei Tagen
    -- und wenn der Tag davor selbst ein gewählter Wochentag ist.
    early := case
        when t.recurrence = 'interval' and t.interval_days < 3 then 0
        when t.recurrence = 'weekly'
             and (days >> (extract(isodow from t.next_due - 1)::integer - 1)) & 1 = 1 then 0
        else 1
    end;
    if done_on < t.next_due - early then
        raise exception 'not due yet';
    end if;

    if t.recurrence = 'interval' then
        following := done_on + t.interval_days;
    else
        -- Der nächste gewählte Tag nach dem Erledigen (oder nach der
        -- Fälligkeit, wenn früher erledigt).
        following := greatest(done_on, t.next_due) + 1;
        while (days >> (extract(isodow from following)::integer - 1)) & 1 = 0 loop
            following := following + 1;
        end loop;
    end if;

    insert into public.task_completions
        (id, household_id, list_id, task_id, user_id, title, points, due_on, done_on, next_due_set)
    values
        (completion_id, t.household_id, t.list_id, t.id, auth.uid(), t.title, t.points,
         expected_due, done_on, following)
    returning * into result;

    perform set_config('private.set_next_due', 'on', true);
    update public.todo_tasks set next_due = following where id = t.id;
    perform set_config('private.set_next_due', 'off', true);
    return result;
end;
$$;

-- Teilen nimmt die Auswahl der Tage mit.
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
             recurrence, interval_days, weekday, weekdays, points, next_due, reminder_minutes)
        select gen_random_uuid(), target_household, new_list, title, note, due_date, priority,
               sort_order, is_completed, completed_at, created_at,
               recurrence, interval_days, weekday, weekdays, points, next_due, reminder_minutes
        from public.todo_tasks
        where list_id = source_list and deleted_at is null;

        update public.todo_tasks set deleted_at = now()
        where list_id = source_list and deleted_at is null;
        update public.todo_lists set deleted_at = now() where id = source_list;
    end if;

    return new_list;
end;
$$;

-- Rechte wie bisher: Trigger-Funktionen ruft niemand direkt auf.
revoke all on function private.align_weekdays() from public, anon, authenticated;
revoke all on function private.keep_next_due() from public, anon, authenticated;
revoke all on function public.complete_task(uuid, uuid, date, date) from public, anon;
grant execute on function public.complete_task(uuid, uuid, date, date) to authenticated;
revoke all on function public.share_list(text, uuid, uuid) from public, anon;
grant execute on function public.share_list(text, uuid, uuid) to authenticated;

commit;
