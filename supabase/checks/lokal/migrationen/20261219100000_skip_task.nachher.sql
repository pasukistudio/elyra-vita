-- Nach der Migration: Die Erledigung ist unverändert (keine neue
-- Abgleichnummer, kein neuer Zeitstempel) und gilt als Haken, nicht als
-- ausgelassen. Zurücknehmen wirkt wie bisher, danach lässt sich die Runde
-- auslassen. Räumt danach auf.
do $$
declare
    wrong integer;
    d date;
begin
    select count(*) into wrong
    from public.task_completions c join public.vorher_skip v using (id)
    where c.change_seq <> v.change_seq
       or c.updated_at <> v.updated_at
       or c.points <> v.points
       or c.skipped;
    if wrong <> 0 or (select count(*) from public.vorher_skip) <> 1 then
        raise exception 'Vorhandene Erledigungen verändert (% Zeilen)', wrong;
    end if;
    if exists (select 1 from pg_trigger where tgrelid = 'public.task_completions'::regclass
               and not tgisinternal and tgenabled <> 'O') then
        raise exception 'Trigger nach der Migration nicht eingeschaltet';
    end if;

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims',
        '{"sub":"00000000-0000-4000-8000-0000000000a3","role":"authenticated"}', true);
    perform public.undo_completion('00000000-0000-4000-8000-0000000000e2');
    select next_due into d from public.todo_tasks where id = '00000000-0000-4000-8000-0000000000c7';
    if d <> current_date - 1 then
        raise exception 'Zurücknehmen nach der Migration falsch (%)', d;
    end if;
    perform public.skip_task(gen_random_uuid(), '00000000-0000-4000-8000-0000000000c7', current_date - 1, current_date);
    select next_due into d from public.todo_tasks where id = '00000000-0000-4000-8000-0000000000c7';
    if d <> current_date then
        raise exception 'Auslassen nach der Migration falsch (%)', d;
    end if;
    perform set_config('role', 'none', true);
    perform set_config('request.jwt.claims', '', true);
end;
$$;
drop table public.vorher_skip;
delete from public.households where id = '00000000-0000-4000-8000-0000000000d3';
delete from auth.users where id = '00000000-0000-4000-8000-0000000000a3';
