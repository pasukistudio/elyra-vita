-- Nur lokal (pruefen.sh): Zwei Personen haken wirklich gleichzeitig den
-- letzten offenen Haken einer Aufgabe „1× pro Woche“ ab, an verschiedenen
-- Tagen derselben Woche. Zwei eigene Verbindungen über dblink: A hält ihren
-- Aufruf offen, B muss warten und bekommt danach "already done". Die Zeilen
-- müssen dafür gespeichert sein und werden am Ende wieder entfernt.
create extension if not exists dblink;

insert into auth.users (id) values
    ('00000000-0000-4000-8000-0000000000f1'), ('00000000-0000-4000-8000-0000000000f2');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000f1","role":"authenticated"}', false);
begin;
insert into public.households (id, name) values ('00000000-0000-4000-8000-0000000000f3', 'Gleichzeitig');
insert into public.todo_lists (id, household_id, name, counts_points)
values ('00000000-0000-4000-8000-0000000000f4', '00000000-0000-4000-8000-0000000000f3', 'Wohnung', true);
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, times_per_period, points, next_due)
values ('00000000-0000-4000-8000-0000000000f5', '00000000-0000-4000-8000-0000000000f3',
        '00000000-0000-4000-8000-0000000000f4', 'Handtuecher', 'per_week', 1, 2,
        date_trunc('week', current_date::timestamp)::date);
commit;
reset role;
select set_config('request.jwt.claims', '', false);
insert into public.household_members (household_id, user_id)
values ('00000000-0000-4000-8000-0000000000f3', '00000000-0000-4000-8000-0000000000f2');

-- Temporär: verschwindet mit der Sitzung, auch wenn die letzte Ausnahme alles zurückrollt.
create temp table gleichzeitig_ergebnis (r text);

do $$
declare
    conn text := format('host=%s port=%s dbname=%s user=%s',
        split_part(current_setting('unix_socket_directories'), ',', 1),
        current_setting('port'), current_database(), current_user);
    claims text := '{"sub":"%s","role":"authenticated"}';
    task text := '00000000-0000-4000-8000-0000000000f5';
    today date := current_date;
    other date;
    busy integer;
    b_error text;
    n integer;
    r text := '';
begin
    -- Ein anderer Tag derselben Woche, den der Server noch annimmt.
    other := case when extract(isodow from today) = 1 then today + 1 else today - 1 end;

    perform dblink_connect('person_a', conn);
    perform dblink_connect('person_b', conn);
    perform dblink_exec('person_a', format('set role authenticated; set request.jwt.claims to %L',
        format(claims, '00000000-0000-4000-8000-0000000000f1')));
    perform dblink_exec('person_b', format('set role authenticated; set request.jwt.claims to %L',
        format(claims, '00000000-0000-4000-8000-0000000000f2')));

    -- A hakt ab, die Transaktion bleibt offen.
    perform dblink_exec('person_a', 'begin');
    perform * from dblink('person_a', format('select id::text from public.complete_task(gen_random_uuid(), %L, %L, %L)',
        task, today, today)) as x(id text);
    -- B zugleich, an einem anderen Tag derselben Woche: muss warten.
    perform dblink_send_query('person_b', format('select id::text from public.complete_task(gen_random_uuid(), %L, %L, %L)',
        task, today, other));
    perform pg_sleep(0.5);
    busy := dblink_is_busy('person_b');
    r := r || ' | 1 B wartet auf A=' || (busy = 1);
    perform dblink_exec('person_a', 'commit');
    perform * from dblink_get_result('person_b', false) as x(id text);
    b_error := dblink_error_message('person_b');
    r := r || ' | 2 B danach abgelehnt=' || (b_error like '%already done%');

    perform dblink_disconnect('person_a');
    perform dblink_disconnect('person_b');
    select count(*) into n from public.task_completions where task_id = task::uuid and deleted_at is null;
    r := r || ' | 3 nur ein Haken gezaehlt=' || (n = 1);
    insert into gleichzeitig_ergebnis values (r);
end;
$$;

delete from public.households where id = '00000000-0000-4000-8000-0000000000f3';
delete from auth.users where id in ('00000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000f2');
drop extension dblink;

do $$
declare
    r text := (select r from gleichzeitig_ergebnis);
begin
    raise exception 'ERGEBNIS fehlgeschlagen=% %',
        (select count(*) from regexp_matches(coalesce(r, '=false'), '=false', 'g')), r;
end;
$$;
