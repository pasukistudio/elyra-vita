-- Prüft Aufgaben „bei Bedarf“ (recurrence 'on_demand', cooldown_minutes).
-- Aufruf wie check-stage1.sql, nach allen Dateien in supabase/migrations/.
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt
-- gespeichert. Zwei wirklich gleichzeitige Haken prüft lokal zusätzlich
-- lokal/check-gleichzeitig-bei-bedarf.sql (braucht dblink).
--
-- Der Abstand von 30 Minuten zählt mit der Zeit des Servers (created_at). Um
-- nicht zu warten, schiebt die Prüfung created_at als Superuser zurück.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer, neue App
    b uuid := gen_random_uuid();   -- Mitglied
    x uuid := gen_random_uuid();   -- nicht im Haushalt
    h uuid := gen_random_uuid();
    lst uuid := gen_random_uuid();
    plain uuid := gen_random_uuid();
    own uuid := gen_random_uuid();
    wash uuid := gen_random_uuid();
    dish uuid := gen_random_uuid();
    nopoints uuid := gen_random_uuid();
    switch uuid := gen_random_uuid();
    legacy uuid := gen_random_uuid();
    weekly uuid := gen_random_uuid();
    c1 uuid := gen_random_uuid();
    c2 uuid := gen_random_uuid();
    c3 uuid := gen_random_uuid();
    c4 uuid := gen_random_uuid();
    today date := current_date;
    shared uuid;
    done public.task_completions;
    again public.task_completions;
    t public.todo_tasks;
    seq bigint;
    n integer;
    msg text;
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
    -- Abhaken; bei einem Fehler Meldung und Detail ("too soon|2026-…Z").
    execute $f$
        create function pg_temp.complete(task uuid, expected date, day date) returns text
        language plpgsql as $g$
        declare detail text;
        begin
            perform public.complete_task(gen_random_uuid(), task, expected, day);
            return 'ok';
        exception when others then
            get stacked diagnostics detail = pg_exception_detail;
            return sqlerrm || coalesce('|' || nullif(detail, ''), '');
        end $g$;
    $f$;
    -- Den letzten Haken einer Aufgabe um so viele Minuten älter machen.
    execute $f$
        create function pg_temp.age(task uuid, minutes integer) returns void
        language sql as $g$
            update public.task_completions set created_at = created_at - make_interval(mins => minutes)
            where task_id = task and deleted_at is null
        $g$;
    $f$;
    -- Wann es nach dem letzten Haken wieder geht, wie im Detail der Meldung.
    execute $f$
        create function pg_temp.again_at(task uuid) returns text language sql as $g$
            select to_char((max(created_at) + interval '30 minutes') at time zone 'UTC',
                           'YYYY-MM-DD"T"HH24:MI:SS"Z"')
            from public.task_completions where task_id = task and deleted_at is null and not skipped
        $g$;
    $f$;
    -- So lädt die neue App eine Aufgabe hoch: die ganze Zeile mit cooldown_minutes.
    execute $f$
        create function pg_temp.new_upsert(
            task uuid, household uuid, list uuid, new_title text, new_recurrence text,
            new_weekdays integer, new_cooldown integer, new_next_due date) returns void
        language sql as $g$
            insert into public.todo_tasks
                (id, household_id, list_id, title, recurrence, interval_days, weekday, weekdays,
                 times_per_period, cooldown_minutes, points, next_due, reminder_minutes)
            values (task, household, list, new_title, new_recurrence, 1, null, new_weekdays, null,
                    new_cooldown, 2, new_next_due, null)
            on conflict (id) do update set
                title = excluded.title, recurrence = excluded.recurrence,
                interval_days = excluded.interval_days, weekday = excluded.weekday,
                weekdays = excluded.weekdays, times_per_period = excluded.times_per_period,
                cooldown_minutes = excluded.cooldown_minutes, points = excluded.points,
                next_due = excluded.next_due, reminder_minutes = excluded.reminder_minutes
        $g$;
    $f$;
    -- Die App vor „bei Bedarf“ (kennt times_per_period, aber nicht
    -- cooldown_minutes): Sie zeigt die Aufgabe als einmalige und lädt beim
    -- Speichern die ganze Zeile ohne cooldown_minutes hoch.
    execute $f$
        create function pg_temp.old_upsert(
            task uuid, household uuid, list uuid, new_title text, new_recurrence text,
            new_weekday integer, new_next_due date, completed boolean) returns void
        language sql as $g$
            insert into public.todo_tasks
                (id, household_id, list_id, title, recurrence, interval_days, weekday, weekdays,
                 times_per_period, points, next_due, reminder_minutes, due_date, is_completed)
            values (task, household, list, new_title, new_recurrence, 1, new_weekday, null,
                    null, 3, new_next_due, null, now(), completed)
            on conflict (id) do update set
                title = excluded.title, recurrence = excluded.recurrence,
                interval_days = excluded.interval_days, weekday = excluded.weekday,
                weekdays = excluded.weekdays, times_per_period = excluded.times_per_period,
                points = excluded.points, next_due = excluded.next_due,
                reminder_minutes = excluded.reminder_minutes, due_date = excluded.due_date,
                is_completed = excluded.is_completed
        $g$;
    $f$;
    -- Noch ältere App ohne mehrere Wochentage und ohne Anzahl.
    execute $f$
        create function pg_temp.oldest_upsert(
            task uuid, household uuid, list uuid, new_title text, new_recurrence text, new_next_due date)
        returns void
        language sql as $g$
            insert into public.todo_tasks
                (id, household_id, list_id, title, recurrence, interval_days, weekday, points, next_due)
            values (task, household, list, new_title, new_recurrence, 1, null, 3, new_next_due)
            on conflict (id) do update set
                title = excluded.title, recurrence = excluded.recurrence,
                interval_days = excluded.interval_days, weekday = excluded.weekday,
                points = excluded.points, next_due = excluded.next_due
        $g$;
    $f$;

    insert into auth.users (id) values (a), (b), (x);
    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    insert into public.todo_lists (id, household_id, name, counts_points) values (lst, h, 'Wohnung', true);
    insert into public.todo_lists (id, household_id, name, counts_points) values (plain, h, 'Ohne', false);
    set constraints all immediate;
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);
    perform pg_temp.as_user(a);

    -- Anlegen und Prüfungen der Spalten.
    perform pg_temp.new_upsert(wash, h, lst, 'Waschmaschine', 'on_demand', null, 30, today);
    perform pg_temp.new_upsert(dish, h, lst, 'Spuelmaschine', 'on_demand', null, 30, today);
    perform pg_temp.new_upsert(nopoints, h, plain, 'Ohne Punkte', 'on_demand', null, 30, today);
    set constraints all immediate;
    select count(*) into n from public.todo_tasks
    where id in (wash, dish) and recurrence = 'on_demand' and cooldown_minutes = 30
      and weekday is null and weekdays is null and times_per_period is null and next_due = today;
    r := r || ' | 1 bei Bedarf anlegen=' || (n = 2);
    r := r || ' | 2 Abstand fehlt=' || pg_temp.expect_error(
        format('update public.todo_tasks set cooldown_minutes = null where id = %L', wash),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_on_demand"');
    r := r || ' | 3 Abstand fest 30 Minuten=' || pg_temp.expect_error(
        format('update public.todo_tasks set cooldown_minutes = 5 where id = %L', wash),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_on_demand"');
    r := r || ' | 4 Abstand nur bei Bedarf=' || pg_temp.expect_error(
        format('insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, cooldown_minutes, next_due) values (gen_random_uuid(), %L, %L, ''x'', ''weekly'', 1, 30, current_date)', h, lst),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_on_demand"');
    r := r || ' | 5 keine Erinnerung bei Bedarf=' || pg_temp.expect_error(
        format('update public.todo_tasks set reminder_minutes = 540 where id = %L', wash),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_on_demand"');
    r := r || ' | 6 kein Wochentag bei Bedarf=' || pg_temp.expect_error(
        format('update public.todo_tasks set weekdays = 4 where id = %L', wash),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_on_demand"');

    -- Abhaken: Punkte, Person, Tag; der Plan bleibt.
    done := public.complete_task(c1, wash, today, today);
    select * into t from public.todo_tasks where id = wash;
    r := r || ' | 7 Haken mit Punkten und Person, Tag als due_on=' ||
        (done.points = 2 and done.user_id = a and done.on_demand and not done.skipped
         and done.due_on = today and done.done_on = today and done.title = 'Waschmaschine'
         and done.next_due_set = today and t.next_due = today);
    again := public.complete_task(c1, wash, today, today);
    r := r || ' | 8 wiederholter Aufruf zaehlt einmal=' || (again.id = done.id and
        (select count(*) from public.task_completions where task_id = wash) = 1);

    -- 30 Minuten Abstand, egal von wem, mit Zeitpunkt im Detail.
    perform pg_temp.as_user(b);
    msg := pg_temp.complete(wash, today, today);
    perform pg_temp.as_super();
    r := r || ' | 9 andere Person gleich danach: zu frueh, mit Zeitpunkt=' ||
        (msg = 'too soon|' || pg_temp.again_at(wash));
    perform pg_temp.as_user(a);
    r := r || ' | 10 dieselbe Person gleich danach: zu frueh=' ||
        (pg_temp.complete(wash, today, today) like 'too soon|%');
    r := r || ' | 11 andere Aufgabe ist frei=' || (pg_temp.complete(dish, today, today) = 'ok');
    perform pg_temp.as_super();
    perform pg_temp.age(wash, 29);
    perform pg_temp.as_user(b);
    r := r || ' | 12 nach 29 Minuten noch zu frueh=' || (pg_temp.complete(wash, today, today) like 'too soon|%');
    perform pg_temp.as_super();
    perform pg_temp.age(wash, 1);
    perform pg_temp.as_user(b);
    done := public.complete_task(c2, wash, today, today);
    r := r || ' | 13 nach 30 Minuten: zweiter Haken am selben Tag=' ||
        (done.user_id = b and done.due_on = today and done.on_demand);
    select count(*) into n from public.task_completions
    where task_id = wash and deleted_at is null and due_on = today;
    r := r || ' | 14 beide zaehlen mit Punkten=' || (n = 2 and
        (select sum(points) from public.task_completions where task_id = wash and deleted_at is null) = 4);

    -- Zurücknehmen: wie bisher, der Plan bleibt; danach zählt der Haken davor.
    perform public.undo_completion(c2);
    select * into t from public.todo_tasks where id = wash;
    r := r || ' | 15 zuruecknehmen laesst den Plan stehen=' ||
        (t.next_due = today and t.recurrence = 'on_demand');
    r := r || ' | 16 zurueckgenommener Haken haelt nicht auf=' || (pg_temp.complete(wash, today, today) = 'ok');
    perform pg_temp.as_user(a);
    r := r || ' | 17 fremden Haken nicht zuruecknehmen=' || pg_temp.expect_error(
        format('select public.undo_completion(%L)', c2), 'completion not found');

    -- Was nicht geht.
    r := r || ' | 18 kein Auslassen=' || pg_temp.expect_error(
        format('select public.skip_task(gen_random_uuid(), %L, %L, %L)', dish, today, today),
        'task cannot be skipped');
    r := r || ' | 19 Plan geaendert (anderer Beginn)=' ||
        (pg_temp.complete(dish, today - 1, today) = 'schedule changed');
    r := r || ' | 20 Datum ausserhalb=' || (pg_temp.complete(dish, today, today - 3) = 'date out of range');
    r := r || ' | 21 Liste ohne Punkte=' || (pg_temp.complete(nopoints, today, today) = 'task does not count points');
    r := r || ' | 22 fehlende Angabe=' || (pg_temp.complete(dish, null, today) = 'missing argument');
    perform pg_temp.as_super();
    perform set_config('private.set_next_due', 'on', true);
    update public.todo_tasks set next_due = today + 1 where id = dish;
    perform set_config('private.set_next_due', 'off', true);
    perform pg_temp.age(dish, 60);
    perform pg_temp.as_user(a);
    r := r || ' | 23 vor Beginn des Plans nicht=' || (pg_temp.complete(dish, today + 1, today) = 'not due yet');
    perform pg_temp.as_user(x);
    r := r || ' | 24 nicht im Haushalt=' || (pg_temp.complete(wash, today, today) = 'task not found');
    perform pg_temp.as_user(b, true);
    r := r || ' | 25 ohne Konto=' || (pg_temp.complete(wash, today, today) = 'account required');

    -- Der Schutz für die anderen Arten bleibt: ein Haken je Fälligkeit.
    perform pg_temp.as_user(a);
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, points, next_due)
    values (weekly, h, lst, 'Muell', 'weekly', 127, 1, today);
    set constraints all immediate;
    done := public.complete_task(c3, weekly, today, today);
    perform pg_temp.as_super();
    r := r || ' | 26 Index schuetzt andere Arten weiter=' || pg_temp.expect_error(
        format('insert into public.task_completions (id, household_id, list_id, task_id, user_id, points, due_on, done_on, next_due_set) select gen_random_uuid(), household_id, list_id, task_id, user_id, points, due_on, done_on, next_due_set from public.task_completions where id = %L', c3),
        'duplicate key value violates unique constraint "task_completions_once_per_due"');
    r := r || ' | 27 bei Bedarf nie ausgelassen=' || pg_temp.expect_error(
        format('update public.task_completions set skipped = true, points = 0 where id = %L', c1),
        'new row for relation "task_completions" violates check constraint "task_completions_on_demand_not_skipped"');

    -- Wechsel der Art (neue App).
    perform pg_temp.as_user(a);
    perform pg_temp.new_upsert(weekly, h, lst, 'Muell', 'on_demand', null, 30, today);
    select * into t from public.todo_tasks where id = weekly;
    r := r || ' | 28 Wochentag auf bei Bedarf=' ||
        (t.recurrence = 'on_demand' and t.weekday is null and t.weekdays is null and t.next_due = today);
    r := r || ' | 29 Haken von vorher zaehlt beim Abstand=' ||
        (pg_temp.complete(weekly, today, today) like 'too soon|%');
    perform pg_temp.new_upsert(weekly, h, lst, 'Muell', 'weekly', 127, null, today + 1);
    select * into t from public.todo_tasks where id = weekly;
    r := r || ' | 30 neue App stellt zurueck auf Wochentag=' ||
        (t.recurrence = 'weekly' and t.cooldown_minutes is null and t.weekdays = 127 and t.next_due = today + 1);
    perform pg_temp.new_upsert(switch, h, lst, 'Fenster', 'on_demand', null, 30, today);
    perform pg_temp.new_upsert(switch, h, lst, 'Fenster', 'none', null, null, null);
    select * into t from public.todo_tasks where id = switch;
    r := r || ' | 31 neue App stellt auf einmalig um=' || (t.recurrence = 'none' and t.cooldown_minutes is null);

    -- Ältere App-Stände.
    perform pg_temp.as_user(b);
    perform pg_temp.new_upsert(legacy, h, lst, 'Spuelmaschine', 'on_demand', null, 30, today);
    select change_seq into seq from public.todo_tasks where id = legacy;
    perform pg_temp.old_upsert(legacy, h, lst, 'Spuelmaschine ausraeumen', 'none', null, null, false);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 32 aeltere App speichert als einmalig: Plan bleibt, Titel gilt=' ||
        (t.title = 'Spuelmaschine ausraeumen' and t.points = 3 and t.recurrence = 'on_demand'
         and t.cooldown_minutes = 30 and t.next_due = today and t.due_date is null and t.change_seq > seq);
    perform pg_temp.old_upsert(legacy, h, lst, 'Spuelmaschine ausraeumen', 'weekly', 6, today, false);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 33 aeltere App waehlt Wochentag: Plan bleibt=' ||
        (t.recurrence = 'on_demand' and t.weekday is null and t.weekdays is null and t.next_due = today);
    perform pg_temp.old_upsert(legacy, h, lst, 'Spuelmaschine ausraeumen', 'none', null, null, true);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 34 aeltere App hakt als einmalige ab: bleibt offen=' ||
        (t.recurrence = 'on_demand' and not t.is_completed and t.completed_at is null);
    perform pg_temp.oldest_upsert(legacy, h, lst, 'Spuelmaschine', 'interval', today);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 35 noch aeltere App (ohne weekdays)=' ||
        (t.title = 'Spuelmaschine' and t.recurrence = 'on_demand' and t.cooldown_minutes = 30 and t.next_due = today);
    r := r || ' | 36 Abhaken danach wie gehabt=' || (pg_temp.complete(legacy, today, today) = 'ok');
    perform pg_temp.as_user(a);
    update public.todo_tasks set deleted_at = now() where id = legacy;
    r := r || ' | 37 Loeschen geht auch von aelteren Apps=' ||
        ((select deleted_at is not null from public.todo_tasks where id = legacy));

    -- Teilen nimmt den Abstand mit.
    insert into public.todo_lists (id, name, counts_points) values (own, 'Privat', true);
    insert into public.todo_tasks (id, list_id, title, recurrence, cooldown_minutes, points, next_due)
    values (gen_random_uuid(), own, 'Waschmaschine', 'on_demand', 30, 4, today);
    set constraints all immediate;
    shared := public.share_list('todo', own, h);
    set constraints all immediate;
    select count(*) into n from public.todo_tasks
    where list_id = shared and recurrence = 'on_demand' and cooldown_minutes = 30 and points = 4;
    r := r || ' | 38 Teilen behaelt den Abstand=' || (n = 1);

    -- Schreiben nur über die Funktionen.
    r := r || ' | 39 Haken nicht direkt als bei Bedarf markieren=' || pg_temp.expect_error(
        format('update public.task_completions set on_demand = true where id = %L', c3),
        'permission denied for table task_completions');
    r := r || ' | 40 Haken nicht direkt anlegen=' || pg_temp.expect_error(
        format('insert into public.task_completions (id, household_id, list_id, task_id, user_id, points, due_on, done_on, next_due_set, on_demand) values (gen_random_uuid(), %L, %L, %L, %L, 1, %L, %L, %L, true)', h, lst, wash, a, today, today, today),
        'permission denied for table task_completions');

    -- Rechte.
    perform pg_temp.as_super();
    r := r || ' | 41 Trigger-Funktion nicht aufrufbar=' ||
        (not has_function_privilege('authenticated', 'private.keep_on_demand_plan()', 'execute')
         and not has_function_privilege('anon', 'private.keep_on_demand_plan()', 'execute'));
    r := r || ' | 42 Funktionen nur angemeldet=' ||
        (has_function_privilege('authenticated', 'public.complete_task(uuid, uuid, date, date)', 'execute')
         and not has_function_privilege('anon', 'public.complete_task(uuid, uuid, date, date)', 'execute')
         and has_function_privilege('authenticated', 'public.undo_completion(uuid)', 'execute')
         and not has_function_privilege('anon', 'public.undo_completion(uuid)', 'execute')
         and has_function_privilege('authenticated', 'public.share_list(text, uuid, uuid)', 'execute')
         and not has_function_privilege('anon', 'public.share_list(text, uuid, uuid)', 'execute'));
    r := r || ' | 43 laeuft als Besitzer mit festem Suchpfad=' ||
        (select p.prosecdef and p.proconfig @> array['search_path=""']
         from pg_proc p where p.oid = 'public.complete_task(uuid, uuid, date, date)'::regprocedure);

    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
