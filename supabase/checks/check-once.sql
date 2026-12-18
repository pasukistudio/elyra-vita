-- Prüft einmalige Aufgaben mit Punkten (recurrence 'once', Spalte once).
-- Aufruf wie check-stage1.sql, nach allen Dateien in supabase/migrations/.
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt
-- gespeichert. Zwei wirklich gleichzeitige Haken prüft lokal zusätzlich
-- lokal/check-gleichzeitig-einmalig.sql (braucht dblink).
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer, neue App
    b uuid := gen_random_uuid();   -- Mitglied
    x uuid := gen_random_uuid();   -- nicht im Haushalt
    h uuid := gen_random_uuid();
    lst uuid := gen_random_uuid();
    plain uuid := gen_random_uuid();
    own uuid := gen_random_uuid();
    desk uuid := gen_random_uuid();
    shelf uuid := gen_random_uuid();
    nopoints uuid := gen_random_uuid();
    ordinary uuid := gen_random_uuid();
    switch uuid := gen_random_uuid();
    legacy uuid := gen_random_uuid();
    c1 uuid := gen_random_uuid();
    c2 uuid := gen_random_uuid();
    c3 uuid := gen_random_uuid();
    today date := current_date;
    shared uuid;
    done public.task_completions;
    again public.task_completions;
    t public.todo_tasks;
    seq bigint;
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
    -- Abhaken; bei einem Fehler die Meldung.
    execute $f$
        create function pg_temp.complete(task uuid, expected date, day date) returns text
        language plpgsql as $g$
        begin
            perform public.complete_task(gen_random_uuid(), task, expected, day);
            return 'ok';
        exception when others then
            return sqlerrm;
        end $g$;
    $f$;
    -- So lädt die neue App eine Aufgabe hoch: die ganze Zeile mit once.
    execute $f$
        create function pg_temp.new_upsert(
            task uuid, household uuid, list uuid, new_title text, new_recurrence text, new_weekdays integer,
            new_once boolean, new_next_due date, new_due_date timestamptz, completed boolean) returns void
        language sql as $g$
            insert into public.todo_tasks
                (id, household_id, list_id, title, recurrence, interval_days, weekday, weekdays,
                 times_per_period, cooldown_minutes, once, points, next_due, reminder_minutes, due_date,
                 is_completed, completed_at)
            values (task, household, list, new_title, new_recurrence, 1, null, new_weekdays, null, null,
                    new_once, 3, new_next_due, null, new_due_date, completed, case when completed then now() end)
            on conflict (id) do update set
                title = excluded.title, recurrence = excluded.recurrence,
                interval_days = excluded.interval_days, weekday = excluded.weekday,
                weekdays = excluded.weekdays, times_per_period = excluded.times_per_period,
                cooldown_minutes = excluded.cooldown_minutes, once = excluded.once, points = excluded.points,
                next_due = excluded.next_due, reminder_minutes = excluded.reminder_minutes,
                due_date = excluded.due_date, is_completed = excluded.is_completed,
                completed_at = excluded.completed_at
        $g$;
    $f$;
    -- Die App vor „einmalig“ (kennt cooldown_minutes, aber nicht once): Sie
    -- zeigt die Aufgabe als gewöhnliche und lädt beim Speichern die ganze Zeile
    -- ohne once hoch.
    execute $f$
        create function pg_temp.old_upsert(
            task uuid, household uuid, list uuid, new_title text, new_recurrence text,
            new_weekday integer, new_next_due date, new_due_date timestamptz, completed boolean) returns void
        language sql as $g$
            insert into public.todo_tasks
                (id, household_id, list_id, title, recurrence, interval_days, weekday, weekdays,
                 times_per_period, cooldown_minutes, points, next_due, reminder_minutes, due_date,
                 is_completed, completed_at)
            values (task, household, list, new_title, new_recurrence, 1, new_weekday, null,
                    null, null, 4, new_next_due, null, new_due_date, completed, case when completed then now() end)
            on conflict (id) do update set
                title = excluded.title, recurrence = excluded.recurrence,
                interval_days = excluded.interval_days, weekday = excluded.weekday,
                weekdays = excluded.weekdays, times_per_period = excluded.times_per_period,
                cooldown_minutes = excluded.cooldown_minutes, points = excluded.points,
                next_due = excluded.next_due, reminder_minutes = excluded.reminder_minutes,
                due_date = excluded.due_date, is_completed = excluded.is_completed,
                completed_at = excluded.completed_at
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
    perform pg_temp.new_upsert(desk, h, lst, 'Schreibtisch aufbauen', 'once', null, true, today, null, false);
    perform pg_temp.new_upsert(shelf, h, lst, 'Regal anbringen', 'once', null, true, today, now() + interval '5 days', false);
    perform pg_temp.new_upsert(nopoints, h, plain, 'Ohne Punkte', 'once', null, true, today, null, false);
    set constraints all immediate;
    select count(*) into n from public.todo_tasks
    where id in (desk, shelf) and recurrence = 'once' and once and weekday is null and weekdays is null
      and times_per_period is null and cooldown_minutes is null and next_due = today and not is_completed;
    r := r || ' | 1 einmalig anlegen=' || (n = 2);
    r := r || ' | 2 Kennzeichen fehlt=' || pg_temp.expect_error(
        format('update public.todo_tasks set once = null where id = %L', desk),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_once"');
    r := r || ' | 3 Kennzeichen nur bei einmalig=' || pg_temp.expect_error(
        format('insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, once, next_due) values (gen_random_uuid(), %L, %L, ''x'', ''weekly'', 1, true, current_date)', h, lst),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_once"');
    r := r || ' | 4 kein Wochentag bei einmalig=' || pg_temp.expect_error(
        format('update public.todo_tasks set weekdays = 4 where id = %L', desk),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_once"');
    r := r || ' | 5 Faelligkeit noetig=' || pg_temp.expect_error(
        format('insert into public.todo_tasks (id, household_id, list_id, title, recurrence, once) values (gen_random_uuid(), %L, %L, ''x'', ''once'', true)', h, lst),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_recurrence_complete"');

    -- Abhaken: Punkte, Person, Beginn des Plans als due_on; die Aufgabe ist erledigt.
    perform pg_temp.as_user(b);
    done := public.complete_task(c1, desk, today, today);
    select * into t from public.todo_tasks where id = desk;
    r := r || ' | 6 Haken mit Punkten und Person, erledigt=' ||
        (done.points = 3 and done.user_id = b and not done.on_demand and not done.skipped
         and done.due_on = today and done.done_on = today and done.title = 'Schreibtisch aufbauen'
         and done.next_due_set = today and t.next_due = today and t.is_completed and t.completed_at is not null
         and t.recurrence = 'once');
    again := public.complete_task(c1, desk, today, today);
    r := r || ' | 7 wiederholter Aufruf zaehlt einmal=' || (again.id = done.id and
        (select count(*) from public.task_completions where task_id = desk) = 1);
    r := r || ' | 8 zweiter Haken (andere Person) abgelehnt=' || (pg_temp.complete(desk, today, today) = 'already done');
    perform pg_temp.as_user(a);
    r := r || ' | 9 zweiter Haken (auch spaeter am Tag) abgelehnt=' ||
        (pg_temp.complete(desk, today, today + 1) = 'already done'
         and (select count(*) from public.task_completions where task_id = desk and deleted_at is null) = 1);
    -- Vor dem Datum erledigt: zählt genauso.
    r := r || ' | 10 vor dem Datum abhakbar=' || (pg_temp.complete(shelf, today, today) = 'ok');
    -- Erledigt bleibt erledigt, auch wenn eine App sie als offen hochlädt.
    perform pg_temp.new_upsert(desk, h, lst, 'Schreibtisch aufbauen', 'once', null, true, today, null, false);
    update public.todo_tasks set completed_at = null where id = desk;
    select * into t from public.todo_tasks where id = desk;
    r := r || ' | 11 Hochladen oeffnet nicht wieder=' || (t.is_completed and t.completed_at is not null);
    -- Offen bleibt offen: Abhaken nur über complete_task.
    perform pg_temp.new_upsert(switch, h, lst, 'Lampe', 'once', null, true, today, null, false);
    update public.todo_tasks set is_completed = true, completed_at = now() where id = switch;
    select * into t from public.todo_tasks where id = switch;
    r := r || ' | 12 kein Abhaken ohne Punkte am Server vorbei=' || (not t.is_completed and t.completed_at is null);

    -- Zurücknehmen öffnet wieder; danach wieder abhakbar, Punkte nur einmal.
    perform pg_temp.as_user(b);
    perform public.undo_completion(c1);
    select * into t from public.todo_tasks where id = desk;
    r := r || ' | 13 zuruecknehmen oeffnet wieder=' ||
        (not t.is_completed and t.completed_at is null and t.next_due = today and t.recurrence = 'once');
    perform pg_temp.as_user(a);
    done := public.complete_task(c2, desk, today, today);
    select * into t from public.todo_tasks where id = desk;
    r := r || ' | 14 danach wieder abhakbar, Punkte einmal=' || (t.is_completed and done.user_id = a and
        (select sum(points) from public.task_completions where task_id = desk and deleted_at is null) = 3);
    r := r || ' | 15 fremden Haken nicht zuruecknehmen=' || pg_temp.expect_error(
        format('select public.undo_completion(%L)', c1), 'completion not found');
    perform pg_temp.as_user(b);
    r := r || ' | 15b fremden Haken nicht zuruecknehmen (B)=' || pg_temp.expect_error(
        format('select public.undo_completion(%L)', c2), 'completion not found');
    select * into t from public.todo_tasks where id = desk;
    r := r || ' | 15c bleibt erledigt=' || t.is_completed;

    -- Was nicht geht.
    perform pg_temp.as_user(a);
    r := r || ' | 16 kein Auslassen=' || pg_temp.expect_error(
        format('select public.skip_task(gen_random_uuid(), %L, %L, %L)', switch, today, today),
        'task cannot be skipped');
    r := r || ' | 17 Plan geaendert (anderer Beginn)=' ||
        (pg_temp.complete(switch, today - 1, today) = 'schedule changed');
    r := r || ' | 18 Datum ausserhalb=' || (pg_temp.complete(switch, today, today - 3) = 'date out of range');
    r := r || ' | 19 Liste ohne Punkte=' || (pg_temp.complete(nopoints, today, today) = 'task does not count points');
    update public.todo_tasks set is_completed = true, completed_at = now() where id = nopoints;
    r := r || ' | 20 ohne Punkte gewoehnlich abhakbar=' ||
        (select is_completed from public.todo_tasks where id = nopoints);
    perform pg_temp.as_user(x);
    r := r || ' | 21 nicht im Haushalt=' || (pg_temp.complete(switch, today, today) = 'task not found');
    perform pg_temp.as_user(b, true);
    r := r || ' | 22 ohne Konto=' || (pg_temp.complete(switch, today, today) = 'account required');
    perform pg_temp.as_super();
    r := r || ' | 23 Index schuetzt vor zweitem Haken=' || pg_temp.expect_error(
        format('insert into public.task_completions (id, household_id, list_id, task_id, user_id, points, due_on, done_on, next_due_set) select gen_random_uuid(), household_id, list_id, task_id, user_id, points, due_on, done_on, next_due_set from public.task_completions where id = %L', c2),
        'duplicate key value violates unique constraint "task_completions_once_per_due"');
    r := r || ' | 24 Haken in der Warteschlange fuer Push=' ||
        exists (select 1 from private.push_outbox where completion_id = c2);

    -- Gewöhnliche Aufgaben in Punkte-Listen bleiben, wie sie sind.
    perform pg_temp.as_user(a);
    insert into public.todo_tasks (id, household_id, list_id, title) values (ordinary, h, lst, 'Gewoehnlich');
    set constraints all immediate;
    update public.todo_tasks set is_completed = true, completed_at = now() where id = ordinary;
    select * into t from public.todo_tasks where id = ordinary;
    r := r || ' | 25 gewoehnliche Aufgabe wie bisher=' ||
        (t.recurrence = 'none' and t.once is null and t.is_completed
         and pg_temp.complete(ordinary, today, today) = 'task does not count points');

    -- Wechsel der Art (neue App).
    perform pg_temp.new_upsert(switch, h, lst, 'Lampe', 'weekly', 127, null, today, null, false);
    select * into t from public.todo_tasks where id = switch;
    r := r || ' | 26 neue App stellt auf Wochentag um=' ||
        (t.recurrence = 'weekly' and t.once is null and t.weekdays = 127);
    perform pg_temp.new_upsert(switch, h, lst, 'Lampe', 'once', null, true, today, null, false);
    select * into t from public.todo_tasks where id = switch;
    r := r || ' | 27 und zurueck auf einmalig, gleich abhakbar=' ||
        (t.recurrence = 'once' and t.once and pg_temp.complete(switch, today, today) = 'ok');
    perform pg_temp.new_upsert(switch, h, lst, 'Lampe', 'none', null, null, null, null, false);
    select * into t from public.todo_tasks where id = switch;
    r := r || ' | 28 neue App stellt auf ohne Punkte um=' ||
        (t.recurrence = 'none' and t.once is null and not t.is_completed);

    -- Ältere App-Stände.
    perform pg_temp.new_upsert(legacy, h, lst, 'Schrank', 'once', null, true, today, null, false);
    perform pg_temp.as_user(b);
    select change_seq into seq from public.todo_tasks where id = legacy;
    perform pg_temp.old_upsert(legacy, h, lst, 'Schrank aufbauen', 'none', null, null,
        date_trunc('day', now()) + interval '2 days', false);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 29 aeltere App speichert als gewoehnliche: Plan bleibt, Titel und Datum gelten=' ||
        (t.title = 'Schrank aufbauen' and t.points = 4 and t.recurrence = 'once' and t.once
         and t.next_due = today and t.due_date = date_trunc('day', now()) + interval '2 days'
         and t.change_seq > seq);
    perform pg_temp.old_upsert(legacy, h, lst, 'Schrank aufbauen', 'weekly', 6, today, null, false);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 30 aeltere App waehlt Wochentag: Plan bleibt=' ||
        (t.recurrence = 'once' and t.weekday is null and t.weekdays is null and t.next_due = today);
    perform pg_temp.old_upsert(legacy, h, lst, 'Schrank aufbauen', 'none', null, null, null, true);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 31 aeltere App hakt als gewoehnliche ab: bleibt offen=' ||
        (t.recurrence = 'once' and not t.is_completed and t.completed_at is null);
    perform pg_temp.oldest_upsert(legacy, h, lst, 'Schrank', 'interval', today);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 32 noch aeltere App (ohne weekdays)=' ||
        (t.title = 'Schrank' and t.recurrence = 'once' and t.once and t.next_due = today);
    r := r || ' | 33 Abhaken danach wie gehabt=' || (pg_temp.complete(legacy, today, today) = 'ok');
    perform pg_temp.old_upsert(legacy, h, lst, 'Schrank', 'none', null, null, null, false);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 34 aeltere App nimmt den Haken nicht weg=' || (t.recurrence = 'once' and t.is_completed);
    perform pg_temp.as_user(a);
    update public.todo_tasks set deleted_at = now() where id = legacy;
    r := r || ' | 35 Loeschen geht=' || ((select deleted_at is not null from public.todo_tasks where id = legacy));
    r := r || ' | 36 Punkte bleiben nach dem Loeschen=' ||
        exists (select 1 from public.task_completions where task_id = legacy and deleted_at is null and points = 3);

    -- Teilen nimmt die Art (mit Kennzeichen) mit.
    insert into public.todo_lists (id, name, counts_points) values (own, 'Privat', true);
    insert into public.todo_tasks (id, list_id, title, recurrence, once, points, next_due)
    values (gen_random_uuid(), own, 'Schreibtisch', 'once', true, 5, today);
    set constraints all immediate;
    shared := public.share_list('todo', own, h);
    set constraints all immediate;
    select count(*) into n from public.todo_tasks
    where list_id = shared and recurrence = 'once' and once and points = 5 and not is_completed;
    r := r || ' | 37 Teilen behaelt die Art=' || (n = 1);

    -- Rechte.
    perform pg_temp.as_super();
    r := r || ' | 38 Trigger-Funktion nicht aufrufbar=' ||
        (not has_function_privilege('authenticated', 'private.keep_once_plan()', 'execute')
         and not has_function_privilege('anon', 'private.keep_once_plan()', 'execute'));
    r := r || ' | 39 Funktionen nur angemeldet=' ||
        (has_function_privilege('authenticated', 'public.complete_task(uuid, uuid, date, date)', 'execute')
         and not has_function_privilege('anon', 'public.complete_task(uuid, uuid, date, date)', 'execute')
         and has_function_privilege('authenticated', 'public.undo_completion(uuid)', 'execute')
         and not has_function_privilege('anon', 'public.undo_completion(uuid)', 'execute')
         and has_function_privilege('authenticated', 'public.share_list(text, uuid, uuid)', 'execute')
         and not has_function_privilege('anon', 'public.share_list(text, uuid, uuid)', 'execute'));
    r := r || ' | 40 laeuft als Besitzer mit festem Suchpfad=' ||
        (select p.prosecdef and p.proconfig @> array['search_path=""']
         from pg_proc p where p.oid = 'public.complete_task(uuid, uuid, date, date)'::regprocedure);

    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
