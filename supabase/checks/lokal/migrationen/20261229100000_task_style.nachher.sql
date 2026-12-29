-- Nach der Migration: Die Aufgaben sind unverändert (keine neue
-- Abgleichnummer, kein neuer Zeitstempel), Symbol und Farbe sind leer. Räumt
-- danach auf.
do $$
declare
    wrong integer;
begin
    select count(*) into wrong
    from public.todo_tasks t join public.vorher_task_style v using (id)
    where t.change_seq <> v.change_seq
       or t.updated_at <> v.updated_at
       or t.symbol_name <> '' or t.color_name <> ''
       or t.recurrence <> v.recurrence
       or t.points <> v.points
       or t.next_due is distinct from v.next_due
       or t.is_completed <> v.is_completed
       or t.completed_at is distinct from v.completed_at
       or t.due_date is distinct from v.due_date;
    if wrong <> 0 or (select count(*) from public.vorher_task_style) <> 3 then
        raise exception 'Vorhandene Aufgaben verändert (% Zeilen)', wrong;
    end if;
    if exists (select 1 from pg_trigger
               where tgrelid = 'public.todo_tasks'::regclass and not tgisinternal and tgenabled <> 'O') then
        raise exception 'Trigger nach der Migration nicht eingeschaltet';
    end if;
end;
$$;
drop table public.vorher_task_style;
delete from public.households where id = '00000000-0000-4000-8000-0000000000d8';
delete from auth.users where id = '00000000-0000-4000-8000-0000000000a8';
