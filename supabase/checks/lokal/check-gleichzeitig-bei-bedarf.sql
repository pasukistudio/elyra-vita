-- Nur lokal (pruefen.sh): Zwei Personen haken dieselbe Aufgabe „bei Bedarf“
-- wirklich gleichzeitig ab. Zwei eigene Verbindungen über dblink: A hält ihren
-- Aufruf offen, B muss warten und bekommt danach "too soon"; es zählt nur ein
-- Haken; eine andere Aufgabe „bei Bedarf“ ist davon nicht betroffen. Die Zeilen
-- müssen dafür gespeichert sein und werden am Ende wieder entfernt.
create extension if not exists dblink;

insert into auth.users (id) values
    ('00000000-0000-4000-8000-0000000001f6'), ('00000000-0000-4000-8000-0000000001f7');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000001f6","role":"authenticated"}', false);
begin;
insert into public.households (id, name) values ('00000000-0000-4000-8000-0000000001f8', 'Gleichzeitig');
insert into public.todo_lists (id, household_id, name, counts_points)
values ('00000000-0000-4000-8000-0000000001f9', '00000000-0000-4000-8000-0000000001f8', 'Wohnung', true);
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, cooldown_minutes, points, next_due) values
    ('00000000-0000-4000-8000-0000000001fa', '00000000-0000-4000-8000-0000000001f8',
     '00000000-0000-4000-8000-0000000001f9', 'Waschmaschine', 'on_demand', 30, 2, current_date),
    ('00000000-0000-4000-8000-0000000001fb', '00000000-0000-4000-8000-0000000001f8',
     '00000000-0000-4000-8000-0000000001f9', 'Spuelmaschine', 'on_demand', 30, 1, current_date);
commit;
reset role;
select set_config('request.jwt.claims', '', false);
insert into public.household_members (household_id, user_id)
values ('00000000-0000-4000-8000-0000000001f8', '00000000-0000-4000-8000-0000000001f7');

create temp table gleichzeitig_ergebnis (r text);

do $$
declare
    conn text := format('host=%s port=%s dbname=%s user=%s',
        split_part(current_setting('unix_socket_directories'), ',', 1),
        current_setting('port'), current_database(), current_user);
    claims text := '{"sub":"%s","role":"authenticated"}';
    wash text := '00000000-0000-4000-8000-0000000001fa';
    dish text := '00000000-0000-4000-8000-0000000001fb';
    today date := current_date;
    busy integer;
    b_error text;
    b_rows integer;
    n integer;
    pts integer;
    r text := '';
begin
    perform dblink_connect('person_a', conn);
    perform dblink_connect('person_b', conn);
    perform dblink_exec('person_a', format('set role authenticated; set request.jwt.claims to %L',
        format(claims, '00000000-0000-4000-8000-0000000001f6')));
    perform dblink_exec('person_b', format('set role authenticated; set request.jwt.claims to %L',
        format(claims, '00000000-0000-4000-8000-0000000001f7')));

    -- A hakt ab (offen), B hakt dieselbe Aufgabe ab.
    perform dblink_exec('person_a', 'begin');
    perform * from dblink('person_a', format('select id::text from public.complete_task(gen_random_uuid(), %L, %L, %L)',
        wash, today, today)) as x(id text);
    perform dblink_send_query('person_b', format('select id::text from public.complete_task(gen_random_uuid(), %L, %L, %L)',
        wash, today, today));
    perform pg_sleep(0.5);
    busy := dblink_is_busy('person_b');
    r := r || ' | 1 B wartet auf A=' || (busy = 1);

    perform dblink_exec('person_a', 'commit');
    perform * from dblink_get_result('person_b', false) as x(id text);
    b_error := dblink_error_message('person_b');
    -- Bis zum leeren Ergebnis abholen, sonst nimmt die Verbindung nichts Neues an.
    perform * from dblink_get_result('person_b', false) as x(id text);
    r := r || ' | 2 B danach zu frueh=' || (b_error like '%too soon%');
    select count(*), sum(points) into n, pts from public.task_completions
    where task_id = wash::uuid and deleted_at is null;
    r := r || ' | 3 nur ein Haken gezaehlt=' || (n = 1 and pts = 2 and
        (select user_id from public.task_completions where task_id = wash::uuid)
            = '00000000-0000-4000-8000-0000000001f6'::uuid);

    -- Eine andere Aufgabe „bei Bedarf“ ist davon nicht betroffen.
    select count(*) into b_rows from dblink('person_b',
        format('select id::text from public.complete_task(gen_random_uuid(), %L, %L, %L)', dish, today, today))
        as x(id text);
    r := r || ' | 4 andere Aufgabe gleich danach frei=' || (b_rows = 1);

    perform dblink_disconnect('person_a');
    perform dblink_disconnect('person_b');
    insert into gleichzeitig_ergebnis values (r);
end;
$$;

delete from public.households where id = '00000000-0000-4000-8000-0000000001f8';
delete from auth.users where id in ('00000000-0000-4000-8000-0000000001f6', '00000000-0000-4000-8000-0000000001f7');
drop extension dblink;

do $$
declare
    r text := (select r from gleichzeitig_ergebnis);
begin
    raise exception 'ERGEBNIS fehlgeschlagen=% %',
        (select count(*) from regexp_matches(coalesce(r, '=false'), '=false', 'g')), r;
end;
$$;
