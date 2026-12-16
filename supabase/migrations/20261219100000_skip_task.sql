-- Eine fällige Runde auslassen (Haushaltspunkte), z. B. wenn abends niemand
-- Gassi war und Nachholen am nächsten Tag keinen Sinn ergibt.
--
--  * Nur von Hand, nie automatisch, und nur bei Aufgaben mit Wochentagen oder
--    „alle N Tage“, die heute fällig oder überfällig sind. Bei „x-mal pro
--    Woche/Monat“ verfällt ohnehin, was nicht geschafft ist.
--  * Ausgelassen wird über skip_task(). Es entsteht eine Zeile in
--    task_completions mit skipped = true und 0 Punkten: Sie steht im Verlauf
--    mit Name, lässt sich wie ein Haken 48 Stunden lang zurücknehmen
--    (undo_completion) und zählt nicht als Erledigung.
--  * Die nächste Fälligkeit ist der nächste Plantag nach der ausgelassenen
--    Runde, aber nicht vor heute (done_on, Tag auf dem Gerät). Wird gestern
--    ausgelassen und ist heute ein Plantag, ist die Runde von heute normal
--    dran; wird die von heute ausgelassen, kommt der nächste Plantag.
--    Plantage bei „alle N Tage“: die Fälligkeit plus ein Vielfaches von N.
--  * Ein Haken am selben Tag bleibt möglich: complete_task zählt ausgelassene
--    Runden bei „ein Haken je Tag“ nicht mit.
--  * Gleichzeitigkeit: skip_task sperrt wie complete_task die Zeile der
--    Aufgabe. Wer zuerst kommt, gewinnt; der andere bekommt "already done"
--    oder "schedule changed".
--  * Ältere App-Stände kennen skip_task nicht. Sie bekommen die Zeile beim
--    Abgleich wie einen Haken, aber mit 0 Punkten; die Wertung ändert sich
--    dort also nicht. Ihr Abhaken geht weiter über complete_task.

begin;

-- Mit Standardwert: Vorhandene Zeilen bekommen false, ohne neue
-- Abgleichnummer und ohne neuen Zeitstempel (kein Trigger läuft).
alter table public.task_completions
    add column skipped boolean not null default false,
    -- Echte Haken bringen immer Punkte (1–5), ausgelassene nie.
    add constraint task_completions_skipped_points check (
        case when skipped then points = 0 else points > 0 end);

-- Wie bisher; ausgelassene Runden zählen bei „ein Haken je Tag“ und bei der
-- Anzahl je Zeitraum nicht mit.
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
    -- Auslassen) gewinnt der erste.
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

-- Lässt die fällige Runde expected_due aus. Aufbau wie complete_task: Die App
-- vergibt die ID, ein wiederholter Aufruf liefert dieselbe Zeile.
create function public.skip_task(
    skip_id uuid, task uuid, expected_due date, done_on date)
returns public.task_completions
language plpgsql security definer set search_path = '' set timezone = 'UTC' as $$
declare
    t public.todo_tasks;
    result public.task_completions;
    following date;
    days integer;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if skip_id is null or task is null or expected_due is null or done_on is null then
        raise exception 'missing argument';
    end if;

    -- Dieselbe Sperre wie beim Abhaken.
    select * into t from public.todo_tasks
    where id = task and household_id is not null
    for update;

    select * into result from public.task_completions c where c.id = skip_id;
    if found then
        if result.task_id <> task or result.user_id is distinct from auth.uid()
           or not private.is_member(result.household_id) or not result.skipped then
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
    if t.recurrence not in ('weekly', 'interval') then
        raise exception 'task cannot be skipped';
    end if;
    if done_on < current_date - 2 or done_on > current_date + 1 then
        raise exception 'date out of range';
    end if;
    -- Erledigt oder schon ausgelassen.
    if exists (
        select 1 from public.task_completions c
        where c.task_id = task and c.deleted_at is null and c.due_on = expected_due
    ) then
        raise exception 'already done';
    end if;
    if t.next_due <> expected_due then
        raise exception 'schedule changed';
    end if;
    -- Nur fällige oder überfällige Runden, nicht schon die von morgen.
    if expected_due > done_on then
        raise exception 'not due yet';
    end if;

    if t.recurrence = 'interval' then
        -- Der erste Plantag (Fälligkeit + k · N) nach der Runde, nicht vor heute.
        following := expected_due + t.interval_days * greatest(1,
            ceil((done_on - expected_due)::numeric / t.interval_days)::integer);
    else
        days := coalesce(t.weekdays, 1 << (t.weekday - 1));
        following := greatest(expected_due + 1, done_on);
        while (days >> (extract(isodow from following)::integer - 1)) & 1 = 0 loop
            following := following + 1;
        end loop;
    end if;

    insert into public.task_completions
        (id, household_id, list_id, task_id, user_id, title, points, due_on, done_on,
         next_due_set, skipped)
    values
        (skip_id, t.household_id, t.list_id, t.id, auth.uid(), t.title, 0, expected_due, done_on,
         following, true)
    returning * into result;

    perform set_config('private.set_next_due', 'on', true);
    update public.todo_tasks set next_due = following where id = t.id;
    perform set_config('private.set_next_due', 'off', true);
    return result;
end;
$$;

-- Wie bisher. Eine ausgelassene Runde gibt beim Zurücknehmen immer ihre
-- Fälligkeit zurück, auch wenn die nächste auf heute fiel (next_due_set = done_on).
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
          and recurrence not in ('per_week', 'per_month');
        perform set_config('private.set_next_due', 'off', true);
    end if;
end;
$$;

-- Rechte wie bisher: nur angemeldet, nie anonym.
revoke all on function public.complete_task(uuid, uuid, date, date) from public, anon;
grant execute on function public.complete_task(uuid, uuid, date, date) to authenticated;
revoke all on function public.skip_task(uuid, uuid, date, date) from public, anon;
grant execute on function public.skip_task(uuid, uuid, date, date) to authenticated;
revoke all on function public.undo_completion(uuid) from public, anon;
grant execute on function public.undo_completion(uuid) to authenticated;

commit;
