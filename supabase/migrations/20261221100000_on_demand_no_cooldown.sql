-- Aufgaben „bei Bedarf“: keine Sperre mehr zwischen zwei Haken. Sie lassen sich
-- beliebig oft direkt nacheinander abhaken, jeder Haken bringt die Punkte. Ein
-- Versehen nimmt man zurück (undo_completion).
--
-- Nur complete_task wird ohne die Prüfung "too soon" neu angelegt. Die Spalte
-- todo_tasks.cooldown_minutes und ihre Prüfbedingung bleiben unverändert: Sie
-- sind das Erkennungszeichen für App-Stände, die die Art kennen (siehe
-- keep_on_demand_plan). Keine Daten ändern sich.
--
-- Derselbe Aufruf mit derselben ID zählt weiter nur einmal.

begin;

-- Wie bisher, nur ohne Abstand bei „bei Bedarf“.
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
    -- Auslassen) gewinnt der erste. Bei „bei Bedarf“ zählen beide.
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

-- Rechte wie bisher: nur angemeldet, nie anonym.
revoke all on function public.complete_task(uuid, uuid, date, date) from public, anon;
grant execute on function public.complete_task(uuid, uuid, date, date) to authenticated;

commit;
