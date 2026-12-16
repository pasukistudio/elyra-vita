-- Nur lokal (pruefen.sh): Zwei Personen wollen dieselbe überfällige Runde
-- wirklich gleichzeitig abhaken und auslassen. Zwei eigene Verbindungen über
-- dblink: A hält ihren Aufruf offen, B muss warten und bekommt danach
-- "already done". Einmal hakt A ab und B lässt aus, einmal umgekehrt. Die
-- Zeilen müssen dafür gespeichert sein und werden am Ende wieder entfernt.
create extension if not exists dblink;

insert into auth.users (id) values
    ('00000000-0000-4000-8000-0000000000f6'), ('00000000-0000-4000-8000-0000000000f7');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000f6","role":"authenticated"}', false);
begin;
insert into public.households (id, name) values ('00000000-0000-4000-8000-0000000000f8', 'Gleichzeitig');
insert into public.todo_lists (id, household_id, name, counts_points)
values ('00000000-0000-4000-8000-0000000000f9', '00000000-0000-4000-8000-0000000000f8', 'Wohnung', true);
-- Jeden Tag, gestern fällig: beide Aufgaben gleich.
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, points, next_due) values
    ('00000000-0000-4000-8000-0000000000fa', '00000000-0000-4000-8000-0000000000f8',
     '00000000-0000-4000-8000-0000000000f9', 'Gassi', 'weekly', 127, 2, current_date - 1),
    ('00000000-0000-4000-8000-0000000000fb', '00000000-0000-4000-8000-0000000000f8',
     '00000000-0000-4000-8000-0000000000f9', 'Gassi frueh', 'weekly', 127, 2, current_date - 1);
commit;
reset role;
select set_config('request.jwt.claims', '', false);
insert into public.household_members (household_id, user_id)
values ('00000000-0000-4000-8000-0000000000f8', '00000000-0000-4000-8000-0000000000f7');

create temp table gleichzeitig_ergebnis (r text);

do $$
declare
    conn text := format('host=%s port=%s dbname=%s user=%s',
        split_part(current_setting('unix_socket_directories'), ',', 1),
        current_setting('port'), current_database(), current_user);
    claims text := '{"sub":"%s","role":"authenticated"}';
    first_task text := '00000000-0000-4000-8000-0000000000fa';
    second_task text := '00000000-0000-4000-8000-0000000000fb';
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
        format(claims, '00000000-0000-4000-8000-0000000000f6')));
    perform dblink_exec('person_b', format('set role authenticated; set request.jwt.claims to %L',
        format(claims, '00000000-0000-4000-8000-0000000000f7')));

    -- A hakt ab (offen), B lässt dieselbe Runde aus.
    perform dblink_exec('person_a', 'begin');
    perform * from dblink('person_a', format('select id::text from public.complete_task(gen_random_uuid(), %L, %L, %L)',
        first_task, today - 1, today)) as x(id text);
    perform dblink_send_query('person_b', format('select id::text from public.skip_task(gen_random_uuid(), %L, %L, %L)',
        first_task, today - 1, today));
    perform pg_sleep(0.5);
    busy := dblink_is_busy('person_b');
    r := r || ' | 1 Auslassen wartet auf Haken=' || (busy = 1);
    perform dblink_exec('person_a', 'commit');
    perform * from dblink_get_result('person_b', false) as x(id text);
    b_error := dblink_error_message('person_b');
    -- Bis zum leeren Ergebnis abholen, sonst nimmt die Verbindung nichts Neues an.
    perform * from dblink_get_result('person_b', false) as x(id text);
    r := r || ' | 2 Auslassen danach abgelehnt=' || (b_error like '%already done%');
    select count(*), sum(points) into n, pts from public.task_completions
    where task_id = first_task::uuid and deleted_at is null;
    r := r || ' | 3 nur der Haken zaehlt=' || (n = 1 and pts = 2);

    -- A lässt aus (offen), B hakt dieselbe Runde ab.
    perform dblink_exec('person_a', 'begin');
    perform * from dblink('person_a', format('select id::text from public.skip_task(gen_random_uuid(), %L, %L, %L)',
        second_task, today - 1, today)) as x(id text);
    perform dblink_send_query('person_b', format('select id::text from public.complete_task(gen_random_uuid(), %L, %L, %L)',
        second_task, today - 1, today));
    perform pg_sleep(0.5);
    busy := dblink_is_busy('person_b');
    r := r || ' | 4 Haken wartet auf Auslassen=' || (busy = 1);
    perform dblink_exec('person_a', 'commit');
    perform * from dblink_get_result('person_b', false) as x(id text);
    b_error := dblink_error_message('person_b');
    r := r || ' | 5 Haken der alten Runde danach abgelehnt=' || (b_error like '%already done%');
    select count(*) into n from public.task_completions
    where task_id = second_task::uuid and deleted_at is null and skipped and points = 0;
    r := r || ' | 6 nur das Auslassen zaehlt=' || (n = 1 and
        (select count(*) from public.task_completions where task_id = second_task::uuid) = 1);
    r := r || ' | 7 heutige Runde ist dran=' ||
        ((select next_due from public.todo_tasks where id = second_task::uuid) = today);

    perform dblink_disconnect('person_a');
    perform dblink_disconnect('person_b');
    insert into gleichzeitig_ergebnis values (r);
end;
$$;

delete from public.households where id = '00000000-0000-4000-8000-0000000000f8';
delete from auth.users where id in ('00000000-0000-4000-8000-0000000000f6', '00000000-0000-4000-8000-0000000000f7');
drop extension dblink;

do $$
declare
    r text := (select r from gleichzeitig_ergebnis);
begin
    raise exception 'ERGEBNIS fehlgeschlagen=% %',
        (select count(*) from regexp_matches(coalesce(r, '=false'), '=false', 'g')), r;
end;
$$;
