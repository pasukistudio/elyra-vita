-- Aufgaben „x-mal pro Woche“ und „x-mal pro Monat“ (Haushaltspunkte), egal an
-- welchem Tag, z. B. zweimal pro Woche saugen oder einmal im Monat den
-- Kühlschrank putzen.
--
--  * Neue Arten in todo_tasks.recurrence: 'per_week' (Montag bis Sonntag) und
--    'per_month' (Kalendermonat). Die Anzahl steht in times_per_period (1–7
--    pro Woche, 1–28 pro Monat, damit sie in jedem Monat zu schaffen ist);
--    bei allen anderen Arten ist sie leer.
--  * Jeder Haken bringt die Punkte, höchstens einer je Aufgabe und Tag. Ist
--    die Anzahl im Zeitraum erreicht, nimmt der Server keinen weiteren an.
--    Gezählt wird der Zeitraum von done_on (dem Tag auf dem Gerät), auch wenn
--    der Haken bis zu zwei Tage später ankommt. Was nicht geschafft wurde,
--    verfällt; nichts wandert in den nächsten Zeitraum.
--  * Bei diesen Arten ist due_on der Tag des Hakens (done_on). So sorgt der
--    vorhandene eindeutige Index (task_id, due_on) zusätzlich dafür, dass es
--    je Tag nur einen Haken gibt.
--  * next_due ist bei diesen Arten der Beginn des Zeitraums, in dem der Plan
--    begann (die App setzt ihn mit dem Plan). Abhaken ändert ihn nicht; vor
--    diesem Tag zählt kein Haken. Ob etwas offen ist, ergibt sich aus den
--    Erledigungen im laufenden Zeitraum.
--  * Ändert sich Anzahl oder Art mitten im Zeitraum, zählen alle Haken, die
--    im neuen Zeitraum schon gemacht sind, auch die von vorher. Neu anfangen
--    durch Umstellen geht so nicht.
--  * Ältere App-Stände kennen die neuen Arten nicht. Sie zeigen solche
--    Aufgaben als einmalige und laden sie nur hoch, wenn jemand sie dort im
--    Editor speichert; dann kommt eine andere Art ohne times_per_period an.
--    Diese Änderung des Plans nimmt der Server nicht an (siehe
--    keep_count_plan), alles andere (Titel, Notiz, Punkte) schon.

begin;

-- Neue Spalte ohne Standardwert: Vorhandene Zeilen ändern sich nicht und
-- bekommen weder eine neue Abgleichnummer noch einen neuen Zeitstempel.
alter table public.todo_tasks
    add column times_per_period integer;

alter table public.todo_tasks
    drop constraint todo_tasks_recurrence_check,
    add constraint todo_tasks_recurrence_check
        check (recurrence in ('none', 'weekly', 'interval', 'per_week', 'per_month')),
    -- Anzahl genau bei den neuen Arten; dort gibt es keinen Wochentag.
    add constraint todo_tasks_times_per_period check (coalesce(
        case
            when recurrence = 'per_week' then
                times_per_period between 1 and 7 and weekday is null and weekdays is null
            when recurrence = 'per_month' then
                times_per_period between 1 and 28 and weekday is null and weekdays is null
            else times_per_period is null
        end, false));

-- Der Zeitraum eines Tages: Woche Montag bis Sonntag oder Kalendermonat.
create function private.count_period(kind text, day date, out period_start date, out period_end date)
language sql immutable set search_path = '' as $$
    select s, case when kind = 'per_week' then s + 6 else (s + interval '1 month')::date - 1 end
    from (select case
        when kind = 'per_week' then day - (extract(isodow from day)::integer - 1)
        else date_trunc('month', day::timestamp)::date
    end as s) p;
$$;

-- Ein älterer App-Stand, der eine solche Aufgabe im Editor speichert, schickt
-- eine andere Art (meist 'none' ohne Fälligkeit), aber nie times_per_period.
-- Die neue App schickt beim Wechsel der Art immer eine leere Anzahl. Bleibt
-- die Anzahl stehen, kam die Änderung also von einer App, die den Plan nicht
-- kennt: Der Plan bleibt, die übrigen Änderungen gelten.
-- Heißt bewusst so, dass er nach align_weekdays und vor keep_next_due läuft
-- (Reihenfolge nach Namen).
create function private.keep_count_plan() returns trigger
language plpgsql set search_path = '' as $$
begin
    if old.recurrence in ('per_week', 'per_month')
       and new.recurrence not in ('per_week', 'per_month')
       and new.times_per_period is not distinct from old.times_per_period
    then
        new.recurrence := old.recurrence;
        new.interval_days := old.interval_days;
        new.weekday := old.weekday;
        new.weekdays := old.weekdays;
        new.next_due := old.next_due;
        new.reminder_minutes := old.reminder_minutes;
        -- Als einmalige Aufgabe gezeigt, ließe sie sich dort mit Datum versehen
        -- oder abhaken. Beides gibt es bei wiederkehrenden Aufgaben nicht.
        new.due_date := old.due_date;
        new.is_completed := old.is_completed;
        new.completed_at := old.completed_at;
    end if;
    return new;
end;
$$;

create trigger keep_count_plan before update on public.todo_tasks
for each row execute function private.keep_count_plan();

-- Wie bisher, dazu zählt eine neue Anzahl als neuer Plan.
create or replace function private.keep_next_due() returns trigger
language plpgsql set search_path = '' as $$
begin
    if new.next_due is distinct from old.next_due
       and old.recurrence <> 'none'
       and new.recurrence = old.recurrence
       and new.interval_days = old.interval_days
       and new.weekday is not distinct from old.weekday
       and new.weekdays is not distinct from old.weekdays
       and new.times_per_period is not distinct from old.times_per_period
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
    period_start date;
    period_end date;
    done_count integer;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if completion_id is null or task is null or expected_due is null or done_on is null then
        raise exception 'missing argument';
    end if;

    -- Die Zeile sperren: Von zwei gleichzeitigen Haken gewinnt der erste. Bei
    -- einer Anzahl je Zeitraum zählt der zweite danach schon den ersten mit.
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

    -- x-mal pro Woche oder Monat: Es zählt der Zeitraum von done_on.
    if t.recurrence in ('per_week', 'per_month') then
        select p.period_start, p.period_end into period_start, period_end
        from private.count_period(t.recurrence, complete_task.done_on) p;
        -- Die App schickt einen Tag aus dem Zeitraum, den sie gerade zeigt.
        -- Liegt er woanders, hat sich die Art geändert (oder der Stand ist alt).
        if expected_due < period_start or expected_due > period_end then
            raise exception 'schedule changed';
        end if;
        if done_on < t.next_due then
            raise exception 'not due yet';
        end if;
        -- Ein Haken je Tag, auch über einen Wechsel der Art hinweg.
        if exists (
            select 1 from public.task_completions c
            where c.task_id = task and c.deleted_at is null
              and (c.done_on = complete_task.done_on or c.due_on = complete_task.done_on)
        ) then
            raise exception 'already done';
        end if;
        select count(*) into done_count from public.task_completions c
        where c.task_id = task and c.deleted_at is null
          and c.done_on between period_start and period_end;
        if done_count >= t.times_per_period then
            raise exception 'already done';
        end if;

        -- Die Fälligkeit bleibt (Beginn des Plans); next_due_set hält sie nur fest.
        insert into public.task_completions
            (id, household_id, list_id, task_id, user_id, title, points, due_on, done_on, next_due_set)
        values
            (completion_id, t.household_id, t.list_id, t.id, auth.uid(), t.title, t.points,
             complete_task.done_on, complete_task.done_on, t.next_due)
        returning * into result;
        return result;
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

-- Wie bisher. Ein Haken einer Anzahl je Zeitraum hat die Fälligkeit nicht
-- verschoben (next_due_set liegt nicht nach dem Tag des Hakens); dann bleibt
-- sie auch beim Zurücknehmen, egal welche Art die Aufgabe inzwischen hat.
create or replace function public.undo_completion(completion_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare c public.task_completions;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;

    select * into c from public.task_completions where id = completion_id for update;
    if not found or not private.is_member(c.household_id)
       or c.user_id is distinct from auth.uid() then
        raise exception 'completion not found';
    end if;
    if c.deleted_at is not null then
        return;
    end if;
    if c.created_at < now() - interval '48 hours' then
        raise exception 'too late to undo';
    end if;

    update public.task_completions set deleted_at = now() where id = c.id;
    if c.next_due_set > c.done_on then
        -- Nur zurücksetzen, wenn seither nichts anderes die Fälligkeit geändert hat.
        perform set_config('private.set_next_due', 'on', true);
        update public.todo_tasks set next_due = c.due_on
        where id = c.task_id and next_due = c.next_due_set
          and recurrence not in ('per_week', 'per_month');
        perform set_config('private.set_next_due', 'off', true);
    end if;
end;
$$;

-- Teilen nimmt die Anzahl mit.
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
             recurrence, interval_days, weekday, weekdays, times_per_period, points, next_due,
             reminder_minutes)
        select gen_random_uuid(), target_household, new_list, title, note, due_date, priority,
               sort_order, is_completed, completed_at, created_at,
               recurrence, interval_days, weekday, weekdays, times_per_period, points, next_due,
               reminder_minutes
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
revoke all on function private.keep_count_plan() from public, anon, authenticated;
revoke all on function private.count_period(text, date) from public, anon, authenticated;
revoke all on function private.keep_next_due() from public, anon, authenticated;
revoke all on function public.complete_task(uuid, uuid, date, date) from public, anon;
grant execute on function public.complete_task(uuid, uuid, date, date) to authenticated;
revoke all on function public.undo_completion(uuid) from public, anon;
grant execute on function public.undo_completion(uuid) to authenticated;
revoke all on function public.share_list(text, uuid, uuid) from public, anon;
grant execute on function public.share_list(text, uuid, uuid) to authenticated;

commit;
