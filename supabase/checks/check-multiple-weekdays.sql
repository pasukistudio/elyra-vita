-- Prüft mehrere Wochentage je Aufgabe (weekdays). Aufruf wie check-stage1.sql,
-- nach allen Dateien in supabase/migrations/. "ERGEBNIS fehlgeschlagen=0"
-- heißt: alle Punkte bestanden; nichts bleibt gespeichert.
--
-- Die Tage hängen vom heutigen Datum ab (complete_task nimmt nur Tage um heute
-- an); pg_temp.bit(Tag) ist das Bit des Wochentags dieses Tages.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer, neue App
    b uuid := gen_random_uuid();   -- Mitglied, ältere App
    h uuid := gen_random_uuid();
    lst uuid := gen_random_uuid();
    own uuid := gen_random_uuid();
    multi uuid := gen_random_uuid();
    legacy uuid := gen_random_uuid();
    back2back uuid := gen_random_uuid();
    ahead uuid := gen_random_uuid();
    daily uuid := gen_random_uuid();
    spread uuid := gen_random_uuid();
    late uuid := gen_random_uuid();
    c1 uuid := gen_random_uuid();
    today date := current_date;
    mo_do_sa integer := 1 + 8 + 32;
    shared uuid;
    done public.task_completions;
    t public.todo_tasks;
    seq bigint;
    d date;
    n integer;
    code text;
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
    execute $f$
        create function pg_temp.bit(day date) returns integer language sql as $g$
            select 1 << (extract(isodow from day)::integer - 1)
        $g$;
    $f$;
    -- So lädt eine ältere App eine Aufgabe hoch (PostgREST-Upsert): die ganze
    -- Zeile, aber ohne die Spalte weekdays, die sie nicht kennt.
    execute $f$
        create function pg_temp.old_upsert(
            task uuid, household uuid, list uuid, new_title text, new_recurrence text,
            new_weekday integer, new_next_due date) returns void
        language sql as $g$
            insert into public.todo_tasks
                (id, household_id, list_id, title, recurrence, interval_days, weekday, points, next_due)
            values (task, household, list, new_title, new_recurrence, 1, new_weekday, 2, new_next_due)
            on conflict (id) do update set
                title = excluded.title, recurrence = excluded.recurrence,
                interval_days = excluded.interval_days, weekday = excluded.weekday,
                points = excluded.points, next_due = excluded.next_due
        $g$;
    $f$;
    -- Dasselbe für die neue App, mit weekdays.
    execute $f$
        create function pg_temp.new_upsert(
            task uuid, household uuid, list uuid, new_title text, new_recurrence text,
            new_weekday integer, new_weekdays integer, new_next_due date) returns void
        language sql as $g$
            insert into public.todo_tasks
                (id, household_id, list_id, title, recurrence, interval_days, weekday, weekdays, points, next_due)
            values (task, household, list, new_title, new_recurrence, 1, new_weekday, new_weekdays, 2, new_next_due)
            on conflict (id) do update set
                title = excluded.title, recurrence = excluded.recurrence,
                interval_days = excluded.interval_days, weekday = excluded.weekday,
                weekdays = excluded.weekdays, points = excluded.points, next_due = excluded.next_due
        $g$;
    $f$;

    insert into auth.users (id) values (a), (b);

    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    insert into public.todo_lists (id, household_id, name, counts_points) values (lst, h, 'Wohnung', true);
    set constraints all immediate;
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);

    -- Anlegen und Zusammenhalt von weekday und weekdays.
    perform pg_temp.as_user(b);
    perform pg_temp.old_upsert(legacy, h, lst, 'Muell', 'weekly', 6, today);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 1 aeltere App legt an: ein Tag als Auswahl=' || (t.weekdays = 32 and t.weekday = 6);

    perform pg_temp.as_user(a);
    perform pg_temp.new_upsert(multi, h, lst, 'Bad', 'weekly', 6, mo_do_sa, today + 30);
    select * into t from public.todo_tasks where id = multi;
    r := r || ' | 2 neue App: Wochentag ist der erste gewaehlte (Mo)=' || (t.weekdays = mo_do_sa and t.weekday = 1);
    r := r || ' | 3 keine Auswahl ausserhalb 1..127=' || pg_temp.expect_error(
        format('update public.todo_tasks set weekdays = 128 where id = %L', multi),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_weekdays_check"');
    r := r || ' | 4 leere Auswahl abgelehnt=' || pg_temp.expect_error(
        format('update public.todo_tasks set weekdays = 0 where id = %L', multi),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_weekdays_check"');
    -- Wie complete_task: Fälligkeit direkt setzen.
    perform set_config('private.set_next_due', 'on', true);
    update public.todo_tasks set next_due = today where id = multi;
    perform set_config('private.set_next_due', 'off', true);

    -- Ältere App bearbeitet die Aufgabe mit mehreren Tagen.
    perform pg_temp.as_user(b);
    select change_seq into seq from public.todo_tasks where id = multi;
    perform pg_temp.old_upsert(multi, h, lst, 'Bad putzen', 'weekly', 1, today);
    select * into t from public.todo_tasks where id = multi;
    r := r || ' | 5 aeltere App aendert Titel: Auswahl bleibt=' ||
        (t.title = 'Bad putzen' and t.weekdays = mo_do_sa and t.weekday = 1 and t.change_seq > seq);
    perform pg_temp.old_upsert(multi, h, lst, 'Bad putzen', 'weekly', 1, today - 7);
    select * into t from public.todo_tasks where id = multi;
    r := r || ' | 6 aeltere App dreht Faelligkeit nicht zurueck=' || (t.next_due = today and t.weekdays = mo_do_sa);
    perform pg_temp.old_upsert(multi, h, lst, 'Bad putzen', 'weekly', 3, today + 2);
    select * into t from public.todo_tasks where id = multi;
    r := r || ' | 7 aeltere App waehlt anderen Tag: nur noch dieser=' ||
        (t.weekday = 3 and t.weekdays = 4 and t.next_due = today + 2);
    perform pg_temp.old_upsert(multi, h, lst, 'Bad putzen', 'interval', null, today);
    select * into t from public.todo_tasks where id = multi;
    r := r || ' | 8 aeltere App stellt auf Abstand um: keine Auswahl=' ||
        (t.recurrence = 'interval' and t.weekday is null and t.weekdays is null);

    -- Neue App ändert die Auswahl.
    perform pg_temp.as_user(a);
    perform pg_temp.new_upsert(multi, h, lst, 'Bad putzen', 'weekly', 1, mo_do_sa, today + 1);
    perform pg_temp.new_upsert(multi, h, lst, 'Bad putzen', 'weekly', 1, 1 + 8, today + 3);
    select * into t from public.todo_tasks where id = multi;
    r := r || ' | 9 neue Auswahl mit gleichem ersten Tag ist neuer Plan=' ||
        (t.weekdays = 9 and t.weekday = 1 and t.next_due = today + 3);
    perform pg_temp.new_upsert(multi, h, lst, 'Bad putzen', 'weekly', 1, 1 + 8, today - 3);
    select next_due into d from public.todo_tasks where id = multi;
    r := r || ' | 10 gleiche Auswahl dreht Faelligkeit nicht zurueck=' || (d = today + 3);
    perform pg_temp.new_upsert(multi, h, lst, 'Bad putzen', 'weekly', 2, 8 + 32, today + 3);
    select * into t from public.todo_tasks where id = multi;
    r := r || ' | 11 veralteter Wochentag wird an die Auswahl angepasst=' || (t.weekdays = 40 and t.weekday = 4);
    perform pg_temp.as_super();
    r := r || ' | 12 Wochentag passt immer zur Auswahl=' || pg_temp.expect_error(
        format('alter table public.todo_tasks disable trigger align_weekdays; update public.todo_tasks set weekday = 6 where id = %L', multi),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_weekdays_match"');
    alter table public.todo_tasks enable trigger align_weekdays;

    -- Abhaken: der nächste gewählte Tag.
    perform pg_temp.as_user(a);
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, points, next_due)
    values (spread, h, lst, 'Staub', 'weekly', pg_temp.bit(today) | pg_temp.bit(today + 2) | pg_temp.bit(today + 4), 2, today);
    set constraints all immediate;
    done := public.complete_task(c1, spread, today, today);
    select next_due into d from public.todo_tasks where id = spread;
    r := r || ' | 13 naechster gewaehlter Tag faellig=' || (d = today + 2 and done.next_due_set = today + 2);
    perform pg_temp.as_user(b);
    done := public.complete_task(gen_random_uuid(), spread, today + 2, today + 1);
    select next_due into d from public.todo_tasks where id = spread;
    r := r || ' | 14 einen Tag frueher, wenn der Tag davor frei ist=' || (d = today + 4);
    perform public.undo_completion(done.id);
    select next_due into d from public.todo_tasks where id = spread;
    r := r || ' | 15 Zuruecknehmen stellt den Tag wieder her=' || (d = today + 2);

    -- Tage direkt hintereinander (wie Mo und Di).
    perform pg_temp.as_user(a);
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, points, next_due)
    values (back2back, h, lst, 'Kueche', 'weekly', pg_temp.bit(today) | pg_temp.bit(today + 1), 1, today);
    set constraints all immediate;
    perform public.complete_task(gen_random_uuid(), back2back, today, today);
    select next_due into d from public.todo_tasks where id = back2back;
    r := r || ' | 16 heute erledigt, morgen faellig=' || (d = today + 1);
    r := r || ' | 17 Runde von morgen nicht heute (ein Haken je Tag)=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), back2back, today + 1, today), 'already done');
    done := public.complete_task(gen_random_uuid(), back2back, today + 1, today + 1);
    select next_due into d from public.todo_tasks where id = back2back;
    r := r || ' | 18 morgen abhakbar, dann wieder in einer Woche=' || (d = today + 7);
    select count(*) into n from public.task_completions where task_id = back2back and deleted_at is null;
    r := r || ' | 19 zwei Runden, zwei Haken=' || (n = 2);

    -- Morgen und übermorgen: heute früh abhaken, morgen nicht noch einmal früh.
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, points, next_due)
    values (ahead, h, lst, 'Fenster', 'weekly', pg_temp.bit(today + 1) | pg_temp.bit(today + 2), 1, today + 1);
    set constraints all immediate;
    perform public.complete_task(gen_random_uuid(), ahead, today + 1, today);
    select next_due into d from public.todo_tasks where id = ahead;
    r := r || ' | 20 heute frueh abgehakt, uebermorgen faellig=' || (d = today + 2);
    r := r || ' | 21 morgen nicht die Runde von uebermorgen=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), ahead, today + 2, today + 1), 'not due yet');
    r := r || ' | 22 heute nicht noch einmal=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), ahead, today + 2, today), 'already done');

    -- Jeden Tag: nie früher.
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, points, next_due)
    values (daily, h, lst, 'Blumen', 'weekly', 127, 1, today + 1);
    set constraints all immediate;
    r := r || ' | 23 alle sieben Tage: nicht frueher=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), daily, today + 1, today), 'not due yet');
    perform public.complete_task(gen_random_uuid(), daily, today + 1, today + 1);
    select next_due into d from public.todo_tasks where id = daily;
    r := r || ' | 24 alle sieben Tage: am naechsten Tag wieder=' || (d = today + 2);

    -- Verpasst: Die Runde von gestern heute abgehakt, heute zählt nicht extra.
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, points, next_due)
    values (late, h, lst, 'Muell raus', 'weekly', pg_temp.bit(today - 1) | pg_temp.bit(today), 1, today - 1);
    set constraints all immediate;
    perform public.complete_task(gen_random_uuid(), late, today - 1, today);
    select next_due into d from public.todo_tasks where id = late;
    r := r || ' | 25 verspaetet: naechster gewaehlter Tag nach heute=' || (d = today + 6);

    -- Ein Tag wie bisher: einen Tag früher bleibt erlaubt.
    perform pg_temp.as_super();
    update public.todo_tasks set next_due = today + 1, weekdays = pg_temp.bit(today + 1) where id = legacy;
    perform pg_temp.as_user(b);
    perform public.complete_task(gen_random_uuid(), legacy, today + 1, today);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 26 ein Tag: frueher abhaken wie bisher=' || (t.next_due = today + 8 and t.weekday = extract(isodow from today + 1)::integer);

    -- Teilen nimmt die Auswahl mit.
    perform pg_temp.as_user(a);
    insert into public.todo_lists (id, name, counts_points) values (own, 'Privat', true);
    insert into public.todo_tasks (id, list_id, title, recurrence, weekdays, points, next_due)
    values (gen_random_uuid(), own, 'Bad', 'weekly', mo_do_sa, 4, today);
    set constraints all immediate;
    shared := public.share_list('todo', own, h);
    set constraints all immediate;
    select count(*) into n from public.todo_tasks
    where list_id = shared and weekdays = mo_do_sa and weekday = 1 and points = 4;
    r := r || ' | 27 Teilen behaelt die Auswahl=' || (n = 1);

    -- Rechte unverändert.
    r := r || ' | 28 Trigger-Funktion nicht aufrufbar=' || (not has_function_privilege('authenticated', 'private.align_weekdays()', 'execute'));
    r := r || ' | 29 complete_task nur angemeldet=' ||
        (has_function_privilege('authenticated', 'public.complete_task(uuid, uuid, date, date)', 'execute')
         and not has_function_privilege('anon', 'public.complete_task(uuid, uuid, date, date)', 'execute'));
    r := r || ' | 30 share_list nur angemeldet=' ||
        (has_function_privilege('authenticated', 'public.share_list(text, uuid, uuid)', 'execute')
         and not has_function_privilege('anon', 'public.share_list(text, uuid, uuid)', 'execute'));

    perform pg_temp.as_super();
    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
