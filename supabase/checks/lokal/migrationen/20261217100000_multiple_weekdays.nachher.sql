-- Nach der Migration: Die Aufgabe mit Wochentag hat ihn als Auswahl, die
-- anderen keine, und keine Zeile hat eine neue Abgleichnummer oder einen
-- neuen Zeitstempel (ältere App-Stände laden nichts neu). Räumt danach auf.
do $$
declare
    wrong integer;
begin
    select count(*) into wrong
    from public.todo_tasks t join public.vorher_weekdays v using (id)
    where t.change_seq <> v.change_seq
       or t.updated_at <> v.updated_at
       or (t.title = 'Samstag' and (t.weekdays is distinct from 32 or t.weekday is distinct from 6))
       or (t.title <> 'Samstag' and t.weekdays is not null);
    if wrong <> 0 or (select count(*) from public.vorher_weekdays) <> 3 then
        raise exception 'Umschreiben der Wochentage fehlerhaft (% Zeilen)', wrong;
    end if;
    if exists (select 1 from pg_trigger where tgrelid = 'public.todo_tasks'::regclass
               and not tgisinternal and tgenabled <> 'O') then
        raise exception 'Trigger nach der Migration nicht wieder eingeschaltet';
    end if;
end;
$$;
drop table public.vorher_weekdays;
delete from public.todo_tasks where list_id = '00000000-0000-4000-8000-0000000000b1';
delete from public.todo_lists where id = '00000000-0000-4000-8000-0000000000b1';
delete from auth.users where id = '00000000-0000-4000-8000-0000000000a1';
