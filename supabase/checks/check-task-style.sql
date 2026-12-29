-- Prüft Symbol und Farbe einer Aufgabe (Spalten symbol_name und color_name).
-- Aufruf wie check-stage1.sql, nach allen Dateien in supabase/migrations/.
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt
-- gespeichert.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer, neue App
    b uuid := gen_random_uuid();   -- Mitglied, ältere App
    x uuid := gen_random_uuid();   -- nicht im Haushalt
    h uuid := gen_random_uuid();
    lst uuid := gen_random_uuid();
    own uuid := gen_random_uuid();
    vacuum uuid := gen_random_uuid();
    plain uuid := gen_random_uuid();
    fresh uuid := gen_random_uuid();
    c1 uuid := gen_random_uuid();
    today date := current_date;
    shared uuid;
    t public.todo_tasks;
    seq bigint;
    n integer;
    r text := '';
begin
    -- Hilfsfunktionen (nur für diese Sitzung, sie verschwinden mit ihr).
    execute $f$
        create function pg_temp.expect_error(stmt text, expected text) returns text
        language plpgsql as $g$
        begin
            execute stmt;
            return 'false (keine Ausnahme)';
        exception when others then
            if sqlerrm = expected then return 'true'; end if;
            return 'false (Meldung: ' || sqlerrm || ')';
        end $g$;
    $f$;
    execute $f$
        create function pg_temp.as_user(u uuid, anonymous boolean default false) returns void
        language plpgsql as $g$
        begin
            perform set_config('role', 'authenticated', true);
            perform set_config('request.jwt.claims',
                json_build_object('sub', u, 'role', 'authenticated', 'is_anonymous', anonymous)::text, true);
        end $g$;
    $f$;
    execute $f$
        create function pg_temp.as_super() returns void language plpgsql as $g$
        begin
            perform set_config('role', 'none', true);
            perform set_config('request.jwt.claims', '', true);
        end $g$;
    $f$;
    -- So lädt die neue App eine Aufgabe hoch (nur die Spalten, um die es geht).
    execute $f$
        create function pg_temp.new_upsert(
            task uuid, household uuid, list uuid, new_title text, symbol text, color text) returns void
        language sql as $g$
            insert into public.todo_tasks (id, household_id, list_id, title, symbol_name, color_name)
            values (task, household, list, new_title, symbol, color)
            on conflict (id) do update set
                title = excluded.title, symbol_name = excluded.symbol_name, color_name = excluded.color_name
        $g$;
    $f$;
    -- Die App davor kennt die Spalten nicht: Sie lädt die ganze Zeile ohne sie hoch.
    execute $f$
        create function pg_temp.old_upsert(
            task uuid, household uuid, list uuid, new_title text, new_recurrence text, new_interval integer,
            new_next_due date, completed boolean) returns void
        language sql as $g$
            insert into public.todo_tasks
                (id, household_id, list_id, title, note, due_date, priority, sort_order, is_completed,
                 completed_at, recurrence, interval_days, weekday, weekdays, times_per_period,
                 cooldown_minutes, once, points, next_due, reminder_minutes)
            values (task, household, list, new_title, 'Notiz', null, 1, 0, completed,
                    case when completed then now() end, new_recurrence, new_interval, null, null, null,
                    null, null, 2, new_next_due, null)
            on conflict (id) do update set
                title = excluded.title, note = excluded.note, due_date = excluded.due_date,
                priority = excluded.priority, sort_order = excluded.sort_order,
                is_completed = excluded.is_completed, completed_at = excluded.completed_at,
                recurrence = excluded.recurrence, interval_days = excluded.interval_days,
                weekday = excluded.weekday, weekdays = excluded.weekdays,
                times_per_period = excluded.times_per_period, cooldown_minutes = excluded.cooldown_minutes,
                once = excluded.once, points = excluded.points, next_due = excluded.next_due,
                reminder_minutes = excluded.reminder_minutes
        $g$;
    $f$;

    insert into auth.users (id) values (a), (b), (x);
    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    perform pg_temp.as_super();
    insert into public.household_members (household_id, user_id, role) values (h, b, 'member');
    perform pg_temp.as_user(a);
    insert into public.todo_lists (id, household_id, name, counts_points) values (lst, h, 'Wohnung', true);
    set constraints all immediate;

    -- Anlegen und ändern.
    perform pg_temp.old_upsert(vacuum, h, lst, 'Saugen', 'interval', 3, today, false);
    select * into t from public.todo_tasks where id = vacuum;
    r := r || '1 ohne Angabe automatisch=' || (t.symbol_name = '' and t.color_name = '');
    seq := t.change_seq;
    perform pg_temp.new_upsert(vacuum, h, lst, 'Saugen', 'house.fill', 'teal');
    select * into t from public.todo_tasks where id = vacuum;
    r := r || ' | 2 Wahl gespeichert, neue Abgleichnummer=' ||
        (t.symbol_name = 'house.fill' and t.color_name = 'teal' and t.change_seq > seq);
    r := r || ' | 3 Plan unberuehrt=' || (t.recurrence = 'interval' and t.interval_days = 3 and t.next_due = today);
    perform pg_temp.new_upsert(plain, h, lst, 'Paket', 'kuenftig.neu', 'kuenftig');
    r := r || ' | 4 unbekannte Namen erlaubt=' || exists (
        select 1 from public.todo_tasks where id = plain and symbol_name = 'kuenftig.neu' and color_name = 'kuenftig');

    -- Ein Mitglied mit einer älteren App bearbeitet, hakt ab und legt an.
    perform pg_temp.as_user(b);
    r := r || ' | 5 Mitglied sieht die Wahl=' || exists (
        select 1 from public.todo_tasks where id = vacuum and symbol_name = 'house.fill');
    perform pg_temp.old_upsert(vacuum, h, lst, 'Staubsaugen', 'interval', 4, today, false);
    select * into t from public.todo_tasks where id = vacuum;
    r := r || ' | 6 aeltere App laesst die Wahl stehen=' ||
        (t.title = 'Staubsaugen' and t.interval_days = 4 and t.symbol_name = 'house.fill' and t.color_name = 'teal');
    perform pg_temp.old_upsert(plain, h, lst, 'Paket', 'none', 1, null, true);
    select * into t from public.todo_tasks where id = plain;
    r := r || ' | 7 auch beim Abhaken ohne Punkte=' || (t.is_completed and t.symbol_name = 'kuenftig.neu');
    perform pg_temp.old_upsert(fresh, h, lst, 'Neu', 'none', 1, null, false);
    r := r || ' | 8 aeltere App legt automatisch an=' || exists (
        select 1 from public.todo_tasks where id = fresh and symbol_name = '' and color_name = '');
    perform pg_temp.new_upsert(fresh, h, lst, 'Neu', 'cart.fill', 'red');
    r := r || ' | 9 Mitglied darf waehlen=' || exists (
        select 1 from public.todo_tasks where id = fresh and symbol_name = 'cart.fill' and color_name = 'red');

    -- Abhaken, zurücknehmen und auslassen über den Server.
    perform public.complete_task(c1, vacuum, today, today);
    select * into t from public.todo_tasks where id = vacuum;
    r := r || ' | 10 Abhaken mit Punkten behaelt die Wahl=' ||
        (t.next_due > today and t.symbol_name = 'house.fill' and t.color_name = 'teal');
    perform public.undo_completion(c1);
    select * into t from public.todo_tasks where id = vacuum;
    r := r || ' | 11 Zuruecknehmen behaelt die Wahl=' || (t.next_due = today and t.symbol_name = 'house.fill');
    perform public.skip_task(gen_random_uuid(), vacuum, today, today);
    select * into t from public.todo_tasks where id = vacuum;
    r := r || ' | 12 Auslassen behaelt die Wahl=' || (t.next_due > today and t.color_name = 'teal');

    -- Zurück auf automatisch.
    perform pg_temp.new_upsert(fresh, h, lst, 'Neu', '', '');
    r := r || ' | 13 zurueck auf automatisch=' || exists (
        select 1 from public.todo_tasks where id = fresh and symbol_name = '' and color_name = '');

    -- Grenzen.
    r := r || ' | 14 Symbol bis 100 Zeichen=' || pg_temp.expect_error(
        format('update public.todo_tasks set symbol_name = %L where id = %L', repeat('s', 101), fresh),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_symbol_name"');
    r := r || ' | 15 Farbe bis 50 Zeichen=' || pg_temp.expect_error(
        format('update public.todo_tasks set color_name = %L where id = %L', repeat('f', 51), fresh),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_color_name"');
    update public.todo_tasks set symbol_name = repeat('s', 100), color_name = repeat('f', 50) where id = fresh;
    get diagnostics n = row_count;
    r := r || ' | 16 genau an der Grenze geht=' || (n = 1);
    r := r || ' | 17 nie leerer Wert (null)=' || pg_temp.expect_error(
        format('update public.todo_tasks set symbol_name = null where id = %L', fresh),
        'null value in column "symbol_name" of relation "todo_tasks" violates not-null constraint');

    -- Fremde sehen und ändern nichts.
    perform pg_temp.as_user(x);
    select count(*) into n from public.todo_tasks where symbol_name <> '';
    r := r || ' | 18 Fremde sehen nichts=' || (n = 0);
    update public.todo_tasks set symbol_name = 'xmark', color_name = 'red' where id = vacuum;
    get diagnostics n = row_count;
    r := r || ' | 19 Fremde aendern nichts=' || (n = 0);

    -- Teilen kopiert die Aufgaben samt Wahl.
    perform pg_temp.as_user(a);
    insert into public.todo_lists (id, name) values (own, 'Privat');
    insert into public.todo_tasks (id, list_id, title, symbol_name, color_name) values
        (gen_random_uuid(), own, 'Gewaehlt', 'gift.fill', 'coral'),
        (gen_random_uuid(), own, 'Automatisch', '', '');
    set constraints all immediate;
    shared := public.share_list('todo', own, h);
    set constraints all immediate;
    select count(*) into n from public.todo_tasks
    where list_id = shared and household_id = h and deleted_at is null
      and (title, symbol_name, color_name) in (('Gewaehlt', 'gift.fill', 'coral'), ('Automatisch', '', ''));
    r := r || ' | 20 Teilen behaelt die Wahl=' || (n = 2);

    -- Rechte.
    perform pg_temp.as_super();
    r := r || ' | 21 Teilen nur angemeldet=' ||
        (has_function_privilege('authenticated', 'public.share_list(text, uuid, uuid)', 'execute')
         and not has_function_privilege('anon', 'public.share_list(text, uuid, uuid)', 'execute'));
    r := r || ' | 22 Spalten nicht fuer Unangemeldete=' ||
        (not has_column_privilege('anon', 'public.todo_tasks', 'symbol_name', 'select')
         and not has_column_privilege('anon', 'public.todo_tasks', 'color_name', 'update'));

    -- Geht der Besitzer, behält der Haushalt die Aufgaben samt Wahl.
    delete from auth.users where id = a;
    r := r || ' | 23 Konto loeschen behaelt die Wahl=' || exists (
        select 1 from public.todo_tasks where id = vacuum and symbol_name = 'house.fill' and color_name = 'teal');

    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
