-- Aufgaben „bei Bedarf“ (Haushaltspunkte), z. B. Waschmaschine ausräumen oder
-- Spülmaschine anstellen: zeitlich nicht planbar, aber mit Punkten.
--
--  * Neue Art in todo_tasks.recurrence: 'on_demand'. Sie hat keine Fälligkeit
--    im Sinn von „dran“: Die App zeigt sie nie als überfällig und erinnert
--    nicht (reminder_minutes ist leer). next_due ist wie bei „x-mal pro
--    Woche/Monat“ der Tag, an dem der Plan begann; Abhaken ändert ihn nicht.
--  * Neue Spalte todo_tasks.cooldown_minutes: Abstand zwischen zwei Haken
--    derselben Aufgabe, genau bei dieser Art gesetzt (vorerst fest 30
--    Minuten). Sie ist zugleich das Erkennungszeichen für App-Stände, die die
--    Art kennen (siehe keep_on_demand_plan).
--  * Jeder Haken bringt die Punkte, auch mehrmals am Tag. Derselbe Haken geht
--    erst wieder cooldown_minutes nach dem letzten nicht zurückgenommenen
--    Haken dieser Aufgabe, egal von wem. Gemessen wird mit der Zeit des
--    Servers (created_at), nicht mit der Uhr des Geräts. Zu früh: Ausnahme
--    "too soon", im Detail der Zeitpunkt (UTC), ab dem es wieder geht.
--  * Neue Spalte task_completions.on_demand: Haken einer solchen Aufgabe.
--    Der eindeutige Index (task_id, due_on) gilt für sie nicht mehr (due_on
--    ist bei ihnen der Tag des Hakens), für alle anderen Haken unverändert.
--    Die Spalte schreibt nur complete_task; Clients schreiben die Tabelle nie.
--  * Gleichzeitigkeit: complete_task sperrt wie bisher die Zeile der Aufgabe.
--    Von zwei gleichzeitigen Haken gewinnt der erste, der zweite bekommt
--    "too soon".
--  * Auslassen gibt es bei dieser Art nicht (skip_task lehnt sie schon ab).
--    Zurücknehmen wie bisher; es ändert den Plan nicht.
--  * Ältere App-Stände kennen die Art nicht. Sie zeigen solche Aufgaben als
--    einmalige und laden sie nur hoch, wenn jemand sie dort im Editor
--    speichert; dann kommt eine andere Art ohne cooldown_minutes an. Diese
--    Änderung des Plans nimmt der Server nicht an (keep_on_demand_plan),
--    alles andere (Titel, Notiz, Punkte) schon. Haken dieser Aufgaben sehen
--    sie wie andere: mit Punkten in Verlauf und Wertung.

begin;

-- Neue Spalten. todo_tasks ohne Standardwert, task_completions mit festem
-- Standardwert: Vorhandene Zeilen ändern sich nicht inhaltlich und bekommen
-- weder eine neue Abgleichnummer noch einen neuen Zeitstempel (kein Trigger läuft).
alter table public.todo_tasks
    add column cooldown_minutes integer;

alter table public.task_completions
    add column on_demand boolean not null default false,
    -- Bei Bedarf gibt es kein Auslassen.
    add constraint task_completions_on_demand_not_skipped check (not (on_demand and skipped));

alter table public.todo_tasks
    drop constraint todo_tasks_recurrence_check,
    add constraint todo_tasks_recurrence_check
        check (recurrence in ('none', 'weekly', 'interval', 'per_week', 'per_month', 'on_demand')),
    -- Abstand genau bei „bei Bedarf“; dort gibt es weder Wochentag noch
    -- Anzahl noch Erinnerung.
    add constraint todo_tasks_on_demand check (coalesce(
        case
            when recurrence = 'on_demand' then
                cooldown_minutes = 30 and weekday is null and weekdays is null
                and times_per_period is null and reminder_minutes is null
            else cooldown_minutes is null
        end, false));

-- Der eindeutige Index gilt nur noch für Haken, die nicht „bei Bedarf“ sind.
-- Erst der neue, dann der alte weg: Dazwischen gibt es keinen Augenblick ohne
-- Schutz, und alle vorhandenen Zeilen haben on_demand = false.
create unique index task_completions_once_per_due on public.task_completions (task_id, due_on)
    where deleted_at is null and not on_demand;
drop index public.task_completions_once;

-- Ein älterer App-Stand, der eine solche Aufgabe im Editor speichert, schickt
-- eine andere Art (meist 'none' ohne Fälligkeit), aber nie cooldown_minutes.
-- Die neue App schickt beim Wechsel der Art immer einen leeren Abstand. Bleibt
-- der Abstand stehen, kam die Änderung also von einer App, die die Art nicht
-- kennt: Der Plan bleibt, die übrigen Änderungen gelten.
-- Heißt bewusst so, dass er nach align_weekdays und keep_count_plan und vor
-- keep_next_due läuft (Reihenfolge nach Namen).
create function private.keep_on_demand_plan() returns trigger
language plpgsql set search_path = '' as $$
begin
    if old.recurrence = 'on_demand'
       and new.recurrence <> 'on_demand'
       and new.cooldown_minutes is not distinct from old.cooldown_minutes
    then
        new.recurrence := old.recurrence;
        new.interval_days := old.interval_days;
        new.weekday := old.weekday;
        new.weekdays := old.weekdays;
        new.times_per_period := old.times_per_period;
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

create trigger keep_on_demand_plan before update on public.todo_tasks
for each row execute function private.keep_on_demand_plan();

-- Wie bisher; dazu „bei Bedarf“: mehrmals am Tag, mit Abstand nach Serverzeit.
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
    last_at timestamptz;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if completion_id is null or task is null or expected_due is null or done_on is null then
        raise exception 'missing argument';
    end if;

    -- Die Zeile sperren: Von zwei gleichzeitigen Haken (oder Haken und
    -- Auslassen) gewinnt der erste. Bei „bei Bedarf“ sieht der zweite danach
    -- den ersten und ist zu früh.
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

    if t.recurrence = 'on_demand' then
        -- Die App schickt den Beginn des Plans, wie sie ihn kennt. Ein anderer
        -- Tag heißt: Die Art hat sich geändert (oder der Stand ist alt).
        if expected_due <> t.next_due then
            raise exception 'schedule changed';
        end if;
        if done_on < t.next_due then
            raise exception 'not due yet';
        end if;
        -- Abstand zum letzten echten Haken dieser Aufgabe, egal von wem und
        -- egal von welcher Art die Aufgabe damals war.
        select max(c.created_at) into last_at from public.task_completions c
        where c.task_id = task and c.deleted_at is null and not c.skipped;
        if last_at is not null and last_at + make_interval(mins => t.cooldown_minutes) > now() then
            raise exception 'too soon' using detail = to_char(
                last_at + make_interval(mins => t.cooldown_minutes), 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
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

-- Wie bisher. Ist die Aufgabe inzwischen „bei Bedarf“, bleibt ihr Plan auch
-- beim Zurücknehmen eines älteren Hakens stehen.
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
          and recurrence not in ('per_week', 'per_month', 'on_demand');
        perform set_config('private.set_next_due', 'off', true);
    end if;
end;
$$;

-- Teilen nimmt den Abstand mit.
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
             recurrence, interval_days, weekday, weekdays, times_per_period, cooldown_minutes,
             points, next_due, reminder_minutes)
        select gen_random_uuid(), target_household, new_list, title, note, due_date, priority,
               sort_order, is_completed, completed_at, created_at,
               recurrence, interval_days, weekday, weekdays, times_per_period, cooldown_minutes,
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
revoke all on function private.keep_on_demand_plan() from public, anon, authenticated;
revoke all on function public.complete_task(uuid, uuid, date, date) from public, anon;
grant execute on function public.complete_task(uuid, uuid, date, date) to authenticated;
revoke all on function public.undo_completion(uuid) from public, anon;
grant execute on function public.undo_completion(uuid) to authenticated;
revoke all on function public.share_list(text, uuid, uuid) from public, anon;
grant execute on function public.share_list(text, uuid, uuid) to authenticated;

commit;
