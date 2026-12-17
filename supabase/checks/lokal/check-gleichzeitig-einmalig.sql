-- Nur lokal (pruefen.sh): Zwei Personen haken dieselbe einmalige Aufgabe
-- wirklich gleichzeitig ab. Zwei eigene Verbindungen über dblink: A hält ihren
-- Aufruf offen, B muss warten und bekommt danach "already done"; nur ein Haken
-- mit Punkten bleibt, die Aufgabe ist erledigt. Die Zeilen müssen dafür
-- gespeichert sein und werden am Ende wieder entfernt.
create extension if not exists dblink;

insert into auth.users (id) values
    ('00000000-0000-4000-8000-000000000206'), ('00000000-0000-4000-8000-000000000207');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-000000000206","role":"authenticated"}', false);
begin;
insert into public.households (id, name) values ('00000000-0000-4000-8000-000000000208', 'Gleichzeitig');
insert into public.todo_lists (id, household_id, name, counts_points)
values ('00000000-0000-4000-8000-000000000209', '00000000-0000-4000-8000-000000000208', 'Wohnung', true);
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, once, points, next_due) values
    ('00000000-0000-4000-8000-00000000020a', '00000000-0000-4000-8000-000000000208',
     '00000000-0000-4000-8000-000000000209', 'Schreibtisch', 'once', true, 5, current_date);
commit;
reset role;
select set_config('request.jwt.claims', '', false);
insert into public.household_members (household_id, user_id)
values ('00000000-0000-4000-8000-000000000208', '00000000-0000-4000-8000-000000000207');

create temp table gleichzeitig_ergebnis (r text);

do $$
declare
    conn text := format('host=%s port=%s dbname=%s user=%s',
        split_part(current_setting('unix_socket_directories'), ',', 1),
        current_setting('port'), current_database(), current_user);
    claims text := '{"sub":"%s","role":"authenticated"}';
    desk text := '00000000-0000-4000-8000-00000000020a';
    today date := current_date;
    busy integer;
    b_error text;
    n integer;
    pts integer;
    r text := '';
begin
    perform dblink_connect('person_a', conn);
    perform dblink_connect('person_b', conn);
    perform dblink_exec('person_a', format('set role authenticated; set request.jwt.claims to %L',
        format(claims, '00000000-0000-4000-8000-000000000206')));
    perform dblink_exec('person_b', format('set role authenticated; set request.jwt.claims to %L',
        format(claims, '00000000-0000-4000-8000-000000000207')));

    -- A hakt ab (offen), B hakt dieselbe Aufgabe ab.
    perform dblink_exec('person_a', 'begin');
    perform * from dblink('person_a', format('select id::text from public.complete_task(gen_random_uuid(), %L, %L, %L)',
        desk, today, today)) as x(id text);
    perform dblink_send_query('person_b', format('select id::text from public.complete_task(gen_random_uuid(), %L, %L, %L)',
        desk, today, today));
    perform pg_sleep(0.5);
    busy := dblink_is_busy('person_b');
    r := r || ' | 1 B wartet auf A=' || (busy = 1);

    perform dblink_exec('person_a', 'commit');
    perform * from dblink_get_result('person_b', false) as x(id text);
    b_error := dblink_error_message('person_b');
    -- Bis zum leeren Ergebnis abholen, sonst nimmt die Verbindung nichts Neues an.
    perform * from dblink_get_result('person_b', false) as x(id text);
    r := r || ' | 2 B danach abgelehnt=' || (coalesce(b_error, '') like '%already done%');
    select count(*), sum(points) into n, pts from public.task_completions
    where task_id = desk::uuid and deleted_at is null;
    r := r || ' | 3 nur ein Haken gezaehlt=' || (n = 1 and pts = 5 and
        (select is_completed from public.todo_tasks where id = desk::uuid));

    perform dblink_disconnect('person_a');
    perform dblink_disconnect('person_b');
    insert into gleichzeitig_ergebnis values (r);
end;
$$;

delete from public.households where id = '00000000-0000-4000-8000-000000000208';
delete from auth.users where id in ('00000000-0000-4000-8000-000000000206', '00000000-0000-4000-8000-000000000207');
drop extension dblink;

do $$
declare
    r text := (select r from gleichzeitig_ergebnis);
begin
    raise exception 'ERGEBNIS fehlgeschlagen=% %',
        (select count(*) from regexp_matches(coalesce(r, '=false'), '=false', 'g')), r;
end;
$$;
