-- Haushaltspunkte (#185): wiederkehrende Aufgaben in geteilten Listen, mit
-- Punkten für die Person, die sie erledigt.
--
--  * Eine Liste zählt Punkte, wenn counts_points gesetzt ist.
--  * Eine wiederkehrende Aufgabe hat ein Fälligkeitsdatum (next_due, ohne
--    Uhrzeit und Zeitzone) und wiederholt sich an einem Wochentag oder alle
--    N Tage.
--  * Erledigungen (task_completions) schreibt nur der Server: complete_task()
--    und undo_completion(). Je Aufgabe und Fälligkeit zählt ein Haken, wer
--    zuerst kommt. Punkte und Titel werden beim Erledigen festgehalten.
--  * Die Monatswertung rechnet die App aus den Erledigungen (done_on).

begin;

alter table public.todo_lists
    add column counts_points boolean not null default false;

alter table public.todo_tasks
    add column recurrence text not null default 'none'
        check (recurrence in ('none', 'weekly', 'interval')),
    add column interval_days integer not null default 1
        check (interval_days between 1 and 365),
    -- 1 = Montag … 7 = Sonntag
    add column weekday integer check (weekday between 1 and 7),
    add column points integer not null default 1 check (points between 1 and 5),
    add column next_due date,
    add column reminder_minutes integer check (reminder_minutes between 0 and 1439),
    add constraint todo_tasks_recurrence_complete check (
        recurrence = 'none'
        or (next_due is not null and (recurrence <> 'weekly' or weekday is not null)));

create table public.task_completions (
    -- Die App vergibt die ID, damit ein wiederholter Aufruf nichts doppelt zählt.
    id uuid primary key,
    household_id uuid not null references public.households(id) on delete cascade,
    list_id uuid not null references public.todo_lists(id) on delete cascade,
    task_id uuid not null references public.todo_tasks(id) on delete cascade,
    -- Nach dem Löschen eines Kontos bleibt die Erledigung ohne Person stehen.
    user_id uuid references auth.users(id) on delete set null,
    title text not null default '',
    points integer not null,
    due_on date not null,
    done_on date not null,
    -- Damit ein Zurücknehmen die Fälligkeit wiederherstellen kann.
    next_due_set date not null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz
);
create unique index task_completions_once on public.task_completions (task_id, due_on)
    where deleted_at is null;
create index on public.task_completions (household_id, change_seq);
create index on public.task_completions (list_id);
create index on public.task_completions (user_id);

-- Zähler wie bei den anderen Tabellen; diese hat keinen owner_id.
create function private.stamp_completion() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    new.updated_at := now();
    insert into private.change_counters as c (scope_id, seq)
    values (new.household_id, 1)
    on conflict (scope_id) do update set seq = c.seq + 1
    returning c.seq into new.change_seq;
    return new;
end;
$$;

create trigger stamp_change before insert or update on public.task_completions
for each row execute function private.stamp_completion();

-- Die Fälligkeit führt der Server. Die App lädt Aufgaben als ganze Zeilen hoch,
-- und ein Gerät mit altem Stand (oder jemand, der schummeln will) soll das
-- Datum nicht zurückdrehen. Ändern lässt es sich nur über complete_task(),
-- undo_completion() oder zusammen mit dem Wiederholungsplan.
create function private.keep_next_due() returns trigger
language plpgsql set search_path = '' as $$
begin
    if new.next_due is distinct from old.next_due
       and old.recurrence <> 'none'
       and new.recurrence = old.recurrence
       and new.interval_days = old.interval_days
       and new.weekday is not distinct from old.weekday
       -- Gilt nur innerhalb der Funktionen unten; Clients können das nicht setzen.
       and coalesce(current_setting('private.set_next_due', true), '') <> 'on'
    then
        new.next_due := old.next_due;
    end if;
    return new;
end;
$$;

create trigger keep_next_due before update on public.todo_tasks
for each row execute function private.keep_next_due();

-- Lesen dürfen Mitglieder; geschrieben wird nur über die Funktionen unten.
alter table public.task_completions enable row level security;
revoke all on public.task_completions from public, anon, authenticated;
grant select on public.task_completions to authenticated;
create policy "members read completions" on public.task_completions
for select to authenticated using (private.is_member(household_id));

create function public.complete_task(
    completion_id uuid, task uuid, expected_due date, done_on date)
returns public.task_completions
language plpgsql security definer set search_path = '' set timezone = 'UTC' as $$
declare
    t public.todo_tasks;
    result public.task_completions;
    following date;
    early integer;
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
    -- Einen Tag früher geht, außer bei Aufgaben im Abstand von ein, zwei Tagen.
    early := case when t.recurrence = 'interval' and t.interval_days < 3 then 0 else 1 end;
    if done_on < t.next_due - early then
        raise exception 'not due yet';
    end if;

    if t.recurrence = 'interval' then
        following := done_on + t.interval_days;
    else
        following := greatest(done_on, t.next_due);
        following := following + 1 + ((t.weekday - extract(isodow from following + 1)::integer + 7) % 7);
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

-- Nur eigene Haken, und nur kurz danach: Eine abgeschlossene Wertung soll sich
-- nicht nachträglich ändern.
create function public.undo_completion(completion_id uuid) returns void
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
    -- Nur zurücksetzen, wenn seither nichts anderes die Fälligkeit geändert hat.
    perform set_config('private.set_next_due', 'on', true);
    update public.todo_tasks set next_due = c.due_on
    where id = c.task_id and next_due = c.next_due_set;
    perform set_config('private.set_next_due', 'off', true);
end;
$$;

revoke all on function private.stamp_completion() from public, anon, authenticated;
revoke all on function private.keep_next_due() from public, anon, authenticated;
revoke all on function public.complete_task(uuid, uuid, date, date) from public, anon;
revoke all on function public.undo_completion(uuid) from public, anon;
grant execute on function public.complete_task(uuid, uuid, date, date) to authenticated;
grant execute on function public.undo_completion(uuid) to authenticated;

-- Teilen nimmt die neuen Angaben mit.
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
             recurrence, interval_days, weekday, points, next_due, reminder_minutes)
        select gen_random_uuid(), target_household, new_list, title, note, due_date, priority,
               sort_order, is_completed, completed_at, created_at,
               recurrence, interval_days, weekday, points, next_due, reminder_minutes
        from public.todo_tasks
        where list_id = source_list and deleted_at is null;

        update public.todo_tasks set deleted_at = now()
        where list_id = source_list and deleted_at is null;
        update public.todo_lists set deleted_at = now() where id = source_list;
    end if;

    return new_list;
end;
$$;

commit;
