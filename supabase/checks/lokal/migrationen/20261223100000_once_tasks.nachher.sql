-- Nach der Migration: Die Aufgaben sind unverändert (keine neue
-- Abgleichnummer, kein neuer Zeitstempel, kein Kennzeichen). Gewöhnliche
-- Aufgaben in der Punkte-Liste lassen sich wie bisher direkt abhaken und
-- zurücknehmen und bringen keine Punkte. Räumt danach auf.
do $$
declare
    wrong integer;
    task_row public.todo_tasks;
    msg text := '';
begin
    select count(*) into wrong
    from public.todo_tasks t join public.vorher_once_tasks v using (id)
    where t.change_seq <> v.change_seq
       or t.updated_at <> v.updated_at
       or t.once is not null
       or t.recurrence <> v.recurrence
       or t.is_completed <> v.is_completed
       or t.completed_at is distinct from v.completed_at
       or t.due_date is distinct from v.due_date;
    if wrong <> 0 or (select count(*) from public.vorher_once_tasks) <> 3 then
        raise exception 'Vorhandene Aufgaben verändert (% Zeilen)', wrong;
    end if;
    if exists (select 1 from pg_trigger
               where tgrelid = 'public.todo_tasks'::regclass and not tgisinternal and tgenabled <> 'O') then
        raise exception 'Trigger nach der Migration nicht eingeschaltet';
    end if;

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims',
        '{"sub":"00000000-0000-4000-8000-0000000000a5","role":"authenticated"}', true);
    update public.todo_tasks set is_completed = false, completed_at = null
    where id = '00000000-0000-4000-8000-0000000000cb';
    update public.todo_tasks set is_completed = true, completed_at = now()
    where id = '00000000-0000-4000-8000-0000000000cc';
    select * into task_row from public.todo_tasks where id = '00000000-0000-4000-8000-0000000000cb';
    if task_row.is_completed or task_row.recurrence <> 'none' then
        raise exception 'Gewöhnliche Aufgabe nicht mehr zurücknehmbar';
    end if;
    select * into task_row from public.todo_tasks where id = '00000000-0000-4000-8000-0000000000cc';
    if not task_row.is_completed or task_row.recurrence <> 'none' then
        raise exception 'Gewöhnliche Aufgabe nicht mehr abhakbar';
    end if;
    begin
        perform public.complete_task(gen_random_uuid(), '00000000-0000-4000-8000-0000000000cc',
            current_date, current_date);
    exception when others then
        msg := sqlerrm;
    end;
    if msg <> 'task does not count points' then
        raise exception 'Gewöhnliche Aufgabe bringt Punkte (%)', msg;
    end if;
    perform set_config('role', 'none', true);
    perform set_config('request.jwt.claims', '', true);
end;
$$;
drop table public.vorher_once_tasks;
delete from public.households where id = '00000000-0000-4000-8000-0000000000d5';
delete from auth.users where id = '00000000-0000-4000-8000-0000000000a5';
