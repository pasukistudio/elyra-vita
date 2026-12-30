-- Nur lokal (pruefen.sh): Zwei Geräte derselben Person haken wirklich
-- gleichzeitig denselben Tag einer Gewohnheit ab (gleiche feste ID, Upsert
-- wie die App). Zwei eigene Verbindungen über dblink: Gerät A hält seine
-- Übertragung offen, Gerät B muss warten und ändert danach dieselbe Zeile.
-- Danach Abhaken gegen Zurücknehmen: Das zuletzt Eingetroffene gilt. Die
-- Zeilen müssen dafür gespeichert sein und werden am Ende wieder entfernt.
create extension if not exists dblink;

insert into auth.users (id) values ('00000000-0000-4000-8000-0000000000e1');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000e1","role":"authenticated"}', false);
select public.enable_habit_sync(1);
insert into public.habits (id, name, sync_epoch) values ('00000000-0000-4000-8000-0000000000e2', 'Gleichzeitig', 1);
reset role;
select set_config('request.jwt.claims', '', false);

-- Temporär: verschwindet mit der Sitzung, auch wenn die letzte Ausnahme alles zurückrollt.
create temp table gleichzeitig_ergebnis (r text);

do $$
declare
    conn text := format('host=%s port=%s dbname=%s user=%s',
        split_part(current_setting('unix_socket_directories'), ',', 1),
        current_setting('port'), current_database(), current_user);
    claims text := '{"sub":"00000000-0000-4000-8000-0000000000e1","role":"authenticated"}';
    habit uuid := '00000000-0000-4000-8000-0000000000e2';
    today date := (now() at time zone 'UTC')::date;
    done uuid;
    upsert text;
    busy integer;
    b_error text;
    n integer;
    r text := '';
begin
    done := private.habit_completion_id(habit, today);
    -- Wie die App: feste ID, ausdrücklich ohne Löschmarkierung.
    upsert := 'insert into public.habit_completions (id, habit_id, day, completed_at, deleted_at, sync_epoch)
               values (%L, %L, %L, %L, null, 1)
               on conflict (id) do update set completed_at = excluded.completed_at,
                                              deleted_at = excluded.deleted_at,
                                              sync_epoch = excluded.sync_epoch';

    perform dblink_connect('geraet_a', conn);
    perform dblink_connect('geraet_b', conn);
    perform dblink_exec('geraet_a', format('set role authenticated; set request.jwt.claims to %L', claims));
    perform dblink_exec('geraet_b', format('set role authenticated; set request.jwt.claims to %L', claims));

    -- A hakt ab, die Transaktion bleibt offen.
    perform dblink_exec('geraet_a', 'begin');
    perform dblink_exec('geraet_a', format(upsert, done, habit, today, '2026-12-18 08:00:00+00'));
    -- B zugleich denselben Tag: muss auf A warten.
    perform dblink_send_query('geraet_b', format(upsert, done, habit, today, '2026-12-18 09:00:00+00'));
    perform pg_sleep(0.5);
    busy := dblink_is_busy('geraet_b');
    r := r || ' | 1 B wartet auf A=' || (busy = 1);
    perform dblink_exec('geraet_a', 'commit');
    perform * from dblink_get_result('geraet_b', false) as x(status text);
    b_error := dblink_error_message('geraet_b');
    r := r || ' | 2 B ohne Fehler=' || (b_error = 'OK');
    -- Leeres Ergebnis abholen, damit die Verbindung wieder frei ist.
    perform * from dblink_get_result('geraet_b', false) as x(status text);

    select count(*) into n from public.habit_completions where habit_id = habit;
    r := r || ' | 3 eine Zeile=' || (n = 1);
    select count(*) into n from public.habit_completions
    where id = done and deleted_at is null and completed_at = '2026-12-18 09:00:00+00';
    r := r || ' | 4 zuletzt eingetroffene Zeit gilt=' || (n = 1);

    -- A nimmt zurück (offen), B hakt zugleich wieder ab: B kommt zuletzt an.
    perform dblink_exec('geraet_a', 'begin');
    perform dblink_exec('geraet_a', format(
        'update public.habit_completions set deleted_at = now(), sync_epoch = 1 where id = %L', done));
    perform dblink_send_query('geraet_b', format(upsert, done, habit, today, '2026-12-18 10:00:00+00'));
    perform pg_sleep(0.5);
    r := r || ' | 5 Abhaken wartet auf Zuruecknehmen=' || (dblink_is_busy('geraet_b') = 1);
    perform dblink_exec('geraet_a', 'commit');
    perform * from dblink_get_result('geraet_b', false) as x(status text);
    perform * from dblink_get_result('geraet_b', false) as x(status text);
    select count(*) into n from public.habit_completions where id = done and deleted_at is null;
    r := r || ' | 6 zuletzt Abhaken: gilt=' || (n = 1);

    -- Umgekehrt: B hakt ab (offen), A nimmt zugleich zurück und kommt zuletzt an.
    perform dblink_exec('geraet_b', 'begin');
    perform dblink_exec('geraet_b', format(upsert, done, habit, today, '2026-12-18 11:00:00+00'));
    perform dblink_send_query('geraet_a', format(
        'update public.habit_completions set deleted_at = now(), sync_epoch = 1 where id = %L', done));
    perform pg_sleep(0.5);
    r := r || ' | 7 Zuruecknehmen wartet auf Abhaken=' || (dblink_is_busy('geraet_a') = 1);
    perform dblink_exec('geraet_b', 'commit');
    perform * from dblink_get_result('geraet_a', false) as x(status text);
    perform * from dblink_get_result('geraet_a', false) as x(status text);
    select count(*) into n from public.habit_completions where id = done and deleted_at is not null;
    r := r || ' | 8 zuletzt Zuruecknehmen: geloescht=' || (n = 1);
    select count(*) into n from public.habit_completions where habit_id = habit;
    r := r || ' | 9 immer noch eine Zeile=' || (n = 1);

    perform dblink_disconnect('geraet_a');
    perform dblink_disconnect('geraet_b');
    insert into gleichzeitig_ergebnis values (r);
end;
$$;

delete from auth.users where id = '00000000-0000-4000-8000-0000000000e1';
drop extension dblink;

do $$
declare
    r text := (select r from gleichzeitig_ergebnis);
begin
    raise exception 'ERGEBNIS fehlgeschlagen=% %',
        (select count(*) from regexp_matches(coalesce(r, '=false'), '=false', 'g')), r;
end;
$$;
