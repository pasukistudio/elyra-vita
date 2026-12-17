-- Nach der Migration: Aufgaben und Erledigungen sind unverändert (keine neue
-- Abgleichnummer, kein neuer Zeitstempel, kein Abstand, keine Haken „bei
-- Bedarf“). Der eindeutige Index schützt sie weiter: kein zweiter Haken auf
-- dieselbe Fälligkeit, auch nicht direkt eingefügt. Zurücknehmen und erneutes
-- Abhaken wirken wie bisher. Räumt danach auf.
do $$
declare
    wrong integer;
    d date;
    blocked boolean := false;
begin
    select count(*) into wrong
    from public.todo_tasks t join public.vorher_on_demand_tasks v using (id)
    where t.change_seq <> v.change_seq
       or t.updated_at <> v.updated_at
       or t.cooldown_minutes is not null
       or t.recurrence <> v.recurrence
       or t.next_due is distinct from v.next_due
       or t.weekdays is distinct from v.weekdays
       or t.times_per_period is distinct from v.times_per_period;
    if wrong <> 0 or (select count(*) from public.vorher_on_demand_tasks) <> 3 then
        raise exception 'Vorhandene Aufgaben verändert (% Zeilen)', wrong;
    end if;
    select count(*) into wrong
    from public.task_completions c join public.vorher_on_demand_completions v using (id)
    where c.change_seq <> v.change_seq
       or c.updated_at <> v.updated_at
       or c.points <> v.points
       or c.due_on <> v.due_on
       or c.on_demand;
    if wrong <> 0 or (select count(*) from public.vorher_on_demand_completions) <> 2 then
        raise exception 'Vorhandene Erledigungen verändert (% Zeilen)', wrong;
    end if;
    if exists (select 1 from pg_trigger
               where tgrelid in ('public.todo_tasks'::regclass, 'public.task_completions'::regclass)
                 and not tgisinternal and tgenabled <> 'O') then
        raise exception 'Trigger nach der Migration nicht eingeschaltet';
    end if;
    if to_regclass('public.task_completions_once') is not null
       or to_regclass('public.task_completions_once_per_due') is null then
        raise exception 'Index nicht ersetzt';
    end if;

    -- Ein zweiter Haken auf dieselbe Fälligkeit, direkt eingefügt: abgelehnt.
    begin
        insert into public.task_completions
            (id, household_id, list_id, task_id, user_id, points, due_on, done_on, next_due_set)
        select gen_random_uuid(), household_id, list_id, task_id, user_id, points, due_on, done_on, next_due_set
        from public.task_completions where id = '00000000-0000-4000-8000-0000000000e3';
    exception when unique_violation then
        blocked := true;
    end;
    if not blocked then
        raise exception 'Index schützt vorhandene Haken nicht mehr';
    end if;

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims',
        '{"sub":"00000000-0000-4000-8000-0000000000a4","role":"authenticated"}', true);
    -- Über die Funktion: heute schon erledigt.
    begin
        perform public.complete_task(gen_random_uuid(), '00000000-0000-4000-8000-0000000000c8',
            current_date + 1, current_date);
        raise exception 'Zweiter Haken am selben Tag angenommen';
    exception when others then
        if sqlerrm not in ('already done', 'not due yet') then raise; end if;
    end;
    -- Zurücknehmen von vor der Migration: Fälligkeit wie vorher, danach wieder abhakbar.
    perform public.undo_completion('00000000-0000-4000-8000-0000000000e3');
    select next_due into d from public.todo_tasks where id = '00000000-0000-4000-8000-0000000000c8';
    if d <> current_date then
        raise exception 'Zurücknehmen nach der Migration falsch (%)', d;
    end if;
    perform public.complete_task(gen_random_uuid(), '00000000-0000-4000-8000-0000000000c8', current_date, current_date);
    select next_due into d from public.todo_tasks where id = '00000000-0000-4000-8000-0000000000c8';
    if d <> current_date + 1 then
        raise exception 'Abhaken nach der Migration falsch (%)', d;
    end if;
    -- x-mal pro Woche: heute nicht noch einmal.
    begin
        perform public.complete_task(gen_random_uuid(), '00000000-0000-4000-8000-0000000000c9',
            current_date - (extract(isodow from current_date)::integer - 1), current_date);
        raise exception 'Zweiter Haken pro Woche am selben Tag angenommen';
    exception when others then
        if sqlerrm <> 'already done' then raise; end if;
    end;
    perform set_config('role', 'none', true);
    perform set_config('request.jwt.claims', '', true);
end;
$$;
drop table public.vorher_on_demand_tasks;
drop table public.vorher_on_demand_completions;
delete from public.households where id = '00000000-0000-4000-8000-0000000000d4';
delete from auth.users where id = '00000000-0000-4000-8000-0000000000a4';
