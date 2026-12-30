-- Nur lokal (pruefen.sh): Ein Gerät löscht die Gewohnheiten vom Server, während
-- ein anderes wirklich gleichzeitig hochlädt (zwei Verbindungen über dblink).
-- Nichts darf übrig bleiben, und keine Seite darf an einer Verklemmung
-- scheitern. Die Zeilen müssen dafür gespeichert sein und werden am Ende
-- wieder entfernt.
create extension if not exists dblink;

insert into auth.users (id) values ('00000000-0000-4000-8000-0000000000c1');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000c1","role":"authenticated"}', false);
select public.enable_habit_sync(1);
insert into public.habits (id, name, sync_epoch) values ('00000000-0000-4000-8000-0000000000c2', 'Gleichzeitig', 1);
reset role;
select set_config('request.jwt.claims', '', false);

create temp table gleichzeitig_ergebnis (r text);

do $$
declare
    conn text := format('host=%s port=%s dbname=%s user=%s',
        split_part(current_setting('unix_socket_directories'), ',', 1),
        current_setting('port'), current_database(), current_user);
    claims text := '{"sub":"00000000-0000-4000-8000-0000000000c1","role":"authenticated"}';
    habit uuid := '00000000-0000-4000-8000-0000000000c2';
    put text := 'insert into public.habits (id, name, sync_epoch) values (%L, ''x'', %s)
                 on conflict (id) do update set name = excluded.name, sync_epoch = excluded.sync_epoch';
    error text;
    n integer;
    r text := '';
begin
    perform dblink_connect('geraet_a', conn);
    perform dblink_connect('geraet_b', conn);
    perform dblink_exec('geraet_a', format('set role authenticated; set request.jwt.claims to %L', claims));
    perform dblink_exec('geraet_b', format('set role authenticated; set request.jwt.claims to %L', claims));

    -- B lädt hoch (offen, eine neue und eine vorhandene Zeile), A löscht: A
    -- wartet und nimmt danach auch die Zeilen von B mit.
    perform dblink_exec('geraet_b', 'begin');
    perform dblink_exec('geraet_b', format(put, '00000000-0000-4000-8000-0000000000c3', 1));
    perform dblink_exec('geraet_b', format(put, habit, 1));
    perform dblink_send_query('geraet_a', 'select public.erase_habits()::text');
    perform pg_sleep(0.5);
    r := r || ' | 1 Loeschen wartet auf Hochladen=' || (dblink_is_busy('geraet_a') = 1);
    -- Noch eine Anweisung von B in derselben Übertragung: keine Verklemmung.
    perform dblink_exec('geraet_b', format(
        'update public.habits set deleted_at = now(), sync_epoch = 1 where id = %L', habit));
    perform dblink_exec('geraet_b', 'commit');
    perform * from dblink_get_result('geraet_a', false) as x(status text);
    error := dblink_error_message('geraet_a');
    r := r || ' | 2 Loeschen ohne Fehler=' || (error = 'OK');
    perform * from dblink_get_result('geraet_a', false) as x(status text);
    select count(*) into n from public.habits where owner_id = '00000000-0000-4000-8000-0000000000c1';
    r := r || ' | 3 nichts bleibt uebrig=' || (n = 0);

    -- Umgekehrt: A löscht (offen), B lädt mit alter Nummer hoch. B wartet und
    -- wird abgelehnt, auch wenn A gleich danach wieder einschaltet.
    perform * from dblink('geraet_a', 'select public.enable_habit_sync(1)') as x(epoch bigint);
    perform dblink_exec('geraet_a', format(put, habit, 2));
    perform dblink_exec('geraet_a', 'begin');
    perform * from dblink('geraet_a', 'select public.erase_habits()::text') as x(status text);
    perform dblink_send_query('geraet_b', format(put, habit, 2));
    perform pg_sleep(0.5);
    r := r || ' | 4 Hochladen wartet auf Loeschen=' || (dblink_is_busy('geraet_b') = 1);
    perform * from dblink('geraet_a', 'select public.enable_habit_sync(1)') as x(epoch bigint);
    perform dblink_exec('geraet_a', 'commit');
    perform * from dblink_get_result('geraet_b', false) as x(status text);
    error := dblink_error_message('geraet_b');
    r := r || ' | 5 Hochladen abgelehnt=' || (error like '%habit sync is off or outdated%');
    perform * from dblink_get_result('geraet_b', false) as x(status text);
    select count(*) into n from public.habits where owner_id = '00000000-0000-4000-8000-0000000000c1';
    r := r || ' | 6 nichts wieder hochgeladen=' || (n = 0);

    -- Zwei Geräte laden verschiedene Gewohnheiten hoch und löschen
    -- danach zugleich: Beides geht ohne Fehler.
    perform dblink_exec('geraet_a', format(put, habit, 3));
    perform dblink_exec('geraet_b', format(put, '00000000-0000-4000-8000-0000000000c3', 3));
    perform dblink_exec('geraet_a', 'begin');
    perform * from dblink('geraet_a', 'select public.erase_habits()::text') as x(status text);
    perform dblink_send_query('geraet_b', 'select public.erase_habits()::text');
    perform pg_sleep(0.5);
    perform dblink_exec('geraet_a', 'commit');
    perform * from dblink_get_result('geraet_b', false) as x(status text);
    error := dblink_error_message('geraet_b');
    perform * from dblink_get_result('geraet_b', false) as x(status text);
    select count(*) into n from public.habit_sync
    where owner_id = '00000000-0000-4000-8000-0000000000c1' and epoch = 4;
    r := r || ' | 7 zweimal zugleich loeschen zaehlt einmal=' || (error = 'OK' and n = 1);

    -- Konto löschen gegen Hochladen: Das Hochladen (offen) hält habit_sync, das
    -- Kontolöschen wartet dort, bevor es irgendetwas sperrt, und geht dann durch.
    perform * from dblink('geraet_b', 'select public.enable_habit_sync(1)') as x(epoch bigint);
    perform dblink_exec('geraet_b', format(put, habit, 4));
    perform dblink_exec('geraet_b', 'begin');
    perform dblink_exec('geraet_b', format(put, habit, 4));
    perform dblink_send_query('geraet_a', 'select public.delete_account()::text');
    perform pg_sleep(0.5);
    r := r || ' | 8 Kontoloeschen wartet=' || (dblink_is_busy('geraet_a') = 1);
    perform dblink_exec('geraet_b', format(put, '00000000-0000-4000-8000-0000000000c3', 4));
    perform dblink_exec('geraet_b', 'commit');
    perform * from dblink_get_result('geraet_a', false) as x(status text);
    error := dblink_error_message('geraet_a');
    perform * from dblink_get_result('geraet_a', false) as x(status text);
    select (select count(*) from auth.users where id = '00000000-0000-4000-8000-0000000000c1')
         + (select count(*) from public.habits where owner_id = '00000000-0000-4000-8000-0000000000c1') into n;
    r := r || ' | 9 Konto und Gewohnheiten weg=' || (error = 'OK' and n = 0);

    perform dblink_disconnect('geraet_a');
    perform dblink_disconnect('geraet_b');
    insert into gleichzeitig_ergebnis values (r);
end;
$$;

delete from auth.users where id = '00000000-0000-4000-8000-0000000000c1';
drop extension dblink;

do $$
declare
    r text := (select r from gleichzeitig_ergebnis);
begin
    raise exception 'ERGEBNIS fehlgeschlagen=% %',
        (select count(*) from regexp_matches(coalesce(r, '=false'), '=false', 'g')), r;
end;
$$;
