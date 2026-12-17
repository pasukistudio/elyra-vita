-- Nach der Migration: Die Zeilen sind unverändert (keine neue Abgleichnummer,
-- kein neuer Zeitstempel, keine Anzahl), und Abhaken und Zurücknehmen wirken
-- auf sie wie bisher, auch für einen Haken von vor der Migration. Räumt danach auf.
do $$
declare
    wrong integer;
    d date;
begin
    select count(*) into wrong
    from public.todo_tasks t join public.vorher_times v using (id)
    where t.change_seq <> v.change_seq
       or t.updated_at <> v.updated_at
       or t.times_per_period is not null
       or t.recurrence <> v.recurrence
       or t.next_due is distinct from v.next_due
       or t.weekday is distinct from v.weekday
       or t.weekdays is distinct from v.weekdays;
    if wrong <> 0 or (select count(*) from public.vorher_times) <> 3 then
        raise exception 'Vorhandene Aufgaben verändert (% Zeilen)', wrong;
    end if;
    if exists (select 1 from pg_trigger where tgrelid = 'public.todo_tasks'::regclass
               and not tgisinternal and tgenabled <> 'O') then
        raise exception 'Trigger nach der Migration nicht eingeschaltet';
    end if;

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims',
        '{"sub":"00000000-0000-4000-8000-0000000000a2","role":"authenticated"}', true);
    -- Haken von vor der Migration zurücknehmen: Fälligkeit wie vorher.
    perform public.undo_completion('00000000-0000-4000-8000-0000000000e1');
    select next_due into d from public.todo_tasks where id = '00000000-0000-4000-8000-0000000000c5';
    if d <> current_date then
        raise exception 'Zurücknehmen nach der Migration falsch (%)', d;
    end if;
    -- Abhaken wie bisher: nächster gewählter Tag bzw. Abstand.
    perform public.complete_task(gen_random_uuid(), '00000000-0000-4000-8000-0000000000c5', current_date, current_date);
    select next_due into d from public.todo_tasks where id = '00000000-0000-4000-8000-0000000000c5';
    if d <> current_date + 3 then
        raise exception 'Abhaken im Abstand nach der Migration falsch (%)', d;
    end if;
    perform public.complete_task(gen_random_uuid(), '00000000-0000-4000-8000-0000000000c4', current_date + 1, current_date + 1);
    select next_due into d from public.todo_tasks where id = '00000000-0000-4000-8000-0000000000c4';
    if extract(isodow from d) not in (1, 6) or d <= current_date + 1 or d > current_date + 8 then
        raise exception 'Abhaken mit Wochentagen nach der Migration falsch (%)', d;
    end if;
    perform set_config('role', 'none', true);
    perform set_config('request.jwt.claims', '', true);
end;
$$;
drop table public.vorher_times;
delete from public.households where id = '00000000-0000-4000-8000-0000000000d2';
delete from auth.users where id = '00000000-0000-4000-8000-0000000000a2';
