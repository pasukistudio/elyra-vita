-- Einmalige Aufgaben mit Punkten (Haushaltspunkte), z. B. Schreibtisch
-- aufbauen: Sie fallen genau einmal an und bringen dann die Punkte.
--
--  * Neue Art in todo_tasks.recurrence: 'once'. next_due ist wie bei „bei
--    Bedarf“ der Tag, an dem der Plan begann; Abhaken ändert ihn nicht. Das
--    Datum, an dem die Aufgabe dran ist, steht wie bei gewöhnlichen Aufgaben
--    in due_date (darf fehlen: dann nie überfällig).
--  * Neue Spalte todo_tasks.once: true genau bei dieser Art, sonst leer. Sie
--    ist das Erkennungszeichen für App-Stände, die die Art kennen (siehe
--    keep_once_plan), wie cooldown_minutes bei „bei Bedarf“.
--  * Abhaken geht nur über complete_task und bringt die Punkte genau einmal:
--    Der Haken bekommt due_on = next_due (der eindeutige Index lässt je
--    Aufgabe und Tag nur einen gelten), und die Aufgabe wird erledigt
--    (is_completed). Danach lehnt complete_task mit "already done" ab. Von
--    zwei gleichzeitigen Haken gewinnt der erste (Zeilensperre wie bisher).
--  * Zurücknehmen (undo_completion, 48 Stunden) öffnet die Aufgabe wieder.
--    Auslassen gibt es nicht (skip_task lehnt alles außer Wochentag und
--    „alle N Tage“ schon ab).
--  * In einer Punkte-Liste setzen nur diese beiden Funktionen is_completed und
--    completed_at einer solchen Aufgabe. Was ein Gerät beim Abgleich
--    hochlädt, ändert daran nichts. Zählt die Liste keine Punkte, ist sie eine
--    gewöhnliche Aufgabe und lässt sich wie bisher abhaken.
--  * Ältere App-Stände kennen die Art nicht. Sie zeigen solche Aufgaben als
--    gewöhnliche einmalige (mit Datum und, wenn erledigt, abgehakt) und laden
--    sie nur hoch, wenn jemand sie dort im Editor speichert; dann kommt 'none'
--    (oder eine andere Art) ohne die Spalte once an. Diese Änderung des Plans
--    nimmt der Server nicht an (keep_once_plan), Titel, Notiz, Datum und
--    Punkte schon. Abhaken dort bleibt auf dem Gerät (die Zeile ist für sie
--    ungültig) oder ändert nichts.
--  * Gewöhnliche Aufgaben ('none') in Punkte-Listen bleiben, wie sie sind.

begin;

-- Neue Spalte ohne Standardwert: Vorhandene Zeilen ändern sich nicht und
-- bekommen weder eine neue Abgleichnummer noch einen neuen Zeitstempel.
alter table public.todo_tasks
    add column once boolean;

alter table public.todo_tasks
    drop constraint todo_tasks_recurrence_check,
    add constraint todo_tasks_recurrence_check
        check (recurrence in ('none', 'weekly', 'interval', 'per_week', 'per_month', 'on_demand', 'once')),
    -- Kennzeichen genau bei „einmalig“; dort gibt es keinen Wochentag. Anzahl
    -- und Abstand verbieten die Prüfungen dieser Arten schon.
    add constraint todo_tasks_once check (coalesce(
        case
            when recurrence = 'once' then once and weekday is null and weekdays is null
            else once is null
        end, false));

-- Ein älterer App-Stand, der eine solche Aufgabe im Editor speichert, schickt
-- eine andere Art (meist 'none' ohne Fälligkeit), aber nie once. Die neue App
-- schickt beim Wechsel der Art immer ein leeres once. Bleibt es stehen, kam
-- die Änderung also von einer App, die die Art nicht kennt: Der Plan bleibt,
-- die übrigen Änderungen gelten (auch das Datum, das sie als Fälligkeit zeigt).
--
-- Erledigt ist eine solche Aufgabe in einer Punkte-Liste nur über
-- complete_task, offen wieder nur über undo_completion. Alles andere (eine
-- App, die die Aufgabe als gewöhnliche abhakt, ein alter Stand beim
-- Hochladen) lässt is_completed und completed_at stehen.
--
-- Heißt bewusst so, dass er nach keep_on_demand_plan läuft (Reihenfolge nach
-- Namen). next_due stellt er selbst wieder her.
create function private.keep_once_plan() returns trigger
language plpgsql set search_path = '' as $$
begin
    if old.recurrence = 'once'
       and new.recurrence <> 'once'
       and new.once is not distinct from old.once
    then
        new.recurrence := old.recurrence;
        new.interval_days := old.interval_days;
        new.weekday := old.weekday;
        new.weekdays := old.weekdays;
        new.times_per_period := old.times_per_period;
        new.cooldown_minutes := old.cooldown_minutes;
        new.next_due := old.next_due;
        new.reminder_minutes := old.reminder_minutes;
        new.is_completed := old.is_completed;
        new.completed_at := old.completed_at;
    end if;

    if old.recurrence = 'once' and new.recurrence = 'once'
       and (new.is_completed is distinct from old.is_completed
            or new.completed_at is distinct from old.completed_at)
       -- Gilt nur innerhalb von complete_task und undo_completion; Clients
       -- können das nicht setzen.
       and coalesce(current_setting('private.set_once_done', true), '') <> 'on'
       and exists (
           select 1 from public.todo_lists l
           where l.id in (old.list_id, new.list_id) and l.counts_points)
    then
        new.is_completed := old.is_completed;
        new.completed_at := old.completed_at;
    end if;
    return new;
end;
$$;

create trigger keep_once_plan before update on public.todo_tasks
for each row execute function private.keep_once_plan();

-- Wie bisher; dazu „einmalig“: ein Haken, danach erledigt.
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

    -- Die Zeile sperren: Von zwei gleichzeitigen Haken (oder Haken und
    -- Auslassen) gewinnt der erste. Bei „bei Bedarf“ zählen beide, bei
    -- „einmalig“ sieht der zweite die erledigte Aufgabe.
    select * into t from public.todo_tasks
    where id = task and household_id is not null
    for update;

    -- Derselbe Aufruf noch einmal (Antwort ging verloren).
    select * into result from public.task_completions c where c.id = completion_id;
    if found then
        if result.task_id <> task or result.user_id is distinct from auth.uid()
           or not private.is_member(result.household_id) or result.skipped then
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
    if done_on < current_date - 2 or done_on > current_date + 1 then
        raise exception 'date out of range';
    end if;

    if t.recurrence = 'once' then
        -- Die App schickt den Beginn des Plans, wie sie ihn kennt. Ein anderer
        -- Tag heißt: Die Art hat sich geändert (oder der Stand ist alt).
        if expected_due <> t.next_due then
            raise exception 'schedule changed';
        end if;
        -- Einmal erledigt, bleibt es (bis zum Zurücknehmen). Das Datum
        -- (due_date) spielt keine Rolle: früher oder später erledigt zählt gleich.
        if t.is_completed or exists (
            select 1 from public.task_completions c
            where c.task_id = task and c.deleted_at is null and not c.skipped and c.due_on = t.next_due
        ) then
            raise exception 'already done';
        end if;

        insert into public.task_completions
            (id, household_id, list_id, task_id, user_id, title, points, due_on, done_on, next_due_set)
        values
            (completion_id, t.household_id, t.list_id, t.id, auth.uid(), t.title, t.points,
             t.next_due, complete_task.done_on, t.next_due)
        returning * into result;

        perform set_config('private.set_once_done', 'on', true);
        update public.todo_tasks set is_completed = true, completed_at = now() where id = t.id;
        perform set_config('private.set_once_done', 'off', true);
        return result;
    end if;

    if t.recurrence = 'on_demand' then
        -- Die App schickt den Beginn des Plans, wie sie ihn kennt. Ein anderer
        -- Tag heißt: Die Art hat sich geändert (oder der Stand ist alt).
        if expected_due <> t.next_due then
            raise exception 'schedule changed';
        end if;
        if done_on < t.next_due then
            raise exception 'not due yet';
        end if;
        insert into public.task_completions
            (id, household_id, list_id, task_id, user_id, title, points, due_on, done_on,
             next_due_set, on_demand)
        values
            (completion_id, t.household_id, t.list_id, t.id, auth.uid(), t.title, t.points,
             complete_task.done_on, complete_task.done_on, t.next_due, true)
        returning * into result;
        return result;
    end if;

    if t.recurrence in ('per_week', 'per_month') then
        select p.period_start, p.period_end into period_start, period_end
        from private.count_period(t.recurrence, complete_task.done_on) p;
        if expected_due < period_start or expected_due > period_end then
            raise exception 'schedule changed';
        end if;
        if done_on < t.next_due then
            raise exception 'not due yet';
        end if;
        if exists (
            select 1 from public.task_completions c
            where c.task_id = task and c.deleted_at is null and not c.skipped
              and (c.done_on = complete_task.done_on or c.due_on = complete_task.done_on)
        ) then
            raise exception 'already done';
        end if;
        select count(*) into done_count from public.task_completions c
        where c.task_id = task and c.deleted_at is null and not c.skipped
          and c.done_on between period_start and period_end;
        if done_count >= t.times_per_period then
            raise exception 'already done';
        end if;

        insert into public.task_completions
            (id, household_id, list_id, task_id, user_id, title, points, due_on, done_on, next_due_set)
        values
            (completion_id, t.household_id, t.list_id, t.id, auth.uid(), t.title, t.points,
             complete_task.done_on, complete_task.done_on, t.next_due)
        returning * into result;
        return result;
    end if;

    -- Die Runde ist schon erledigt oder ausgelassen; oder heute gibt es schon
    -- einen echten Haken.
    if exists (
        select 1 from public.task_completions c
        where c.task_id = task and c.deleted_at is null
          and (c.due_on = expected_due or (c.done_on = complete_task.done_on and not c.skipped))
    ) then
        raise exception 'already done';
    end if;
    if t.next_due <> expected_due then
        raise exception 'schedule changed';
    end if;

    days := coalesce(t.weekdays, 1 << (t.weekday - 1));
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

-- Wie bisher. Dazu: Ist die Aufgabe (noch) „einmalig“ und war das ihr Haken,
-- ist sie danach wieder offen.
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
    if c.skipped or c.next_due_set > c.done_on then
        -- Nur zurücksetzen, wenn seither nichts anderes die Fälligkeit geändert hat.
        perform set_config('private.set_next_due', 'on', true);
        update public.todo_tasks set next_due = c.due_on
        where id = c.task_id and next_due = c.next_due_set
          and recurrence not in ('per_week', 'per_month', 'on_demand', 'once');
        perform set_config('private.set_next_due', 'off', true);
    end if;
    if not c.skipped then
        perform set_config('private.set_once_done', 'on', true);
        update public.todo_tasks set is_completed = false, completed_at = null
        where id = c.task_id and recurrence = 'once' and is_completed and next_due = c.due_on
          and not exists (
              select 1 from public.task_completions x
              where x.task_id = c.task_id and x.deleted_at is null and not x.skipped and x.due_on = c.due_on);
        perform set_config('private.set_once_done', 'off', true);
    end if;
end;
$$;

-- Teilen nimmt das Kennzeichen mit.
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
             points, next_due, reminder_minutes)
        select gen_random_uuid(), target_household, new_list, title, note, due_date, priority,
               sort_order, is_completed, completed_at, created_at,
               recurrence, interval_days, weekday, weekdays, times_per_period, cooldown_minutes, once,
               points, next_due, reminder_minutes
        from public.todo_tasks
        where list_id = source_list and deleted_at is null;

        update public.todo_tasks set deleted_at = now()
        where list_id = source_list and deleted_at is null;
        update public.todo_lists set deleted_at = now() where id = source_list;
    end if;

    return new_list;
end;
$$;

-- Rechte wie bisher: Trigger-Funktionen ruft niemand direkt auf, die anderen
-- nur angemeldet, nie anonym.
revoke all on function private.keep_once_plan() from public, anon, authenticated;
revoke all on function public.complete_task(uuid, uuid, date, date) from public, anon;
grant execute on function public.complete_task(uuid, uuid, date, date) to authenticated;
revoke all on function public.undo_completion(uuid) from public, anon;
grant execute on function public.undo_completion(uuid) to authenticated;
revoke all on function public.share_list(text, uuid, uuid) from public, anon;
grant execute on function public.share_list(text, uuid, uuid) to authenticated;

commit;
