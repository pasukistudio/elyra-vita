-- Prüft Aufgaben „x-mal pro Woche“ und „x-mal pro Monat“ (times_per_period).
-- Aufruf wie check-stage1.sql, nach allen Dateien in supabase/migrations/.
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt
-- gespeichert. Zwei wirklich gleichzeitige Haken prüft lokal zusätzlich
-- lokal/check-gleichzeitig.sql (braucht dblink).
--
-- complete_task nimmt nur Tage um heute an (heute - 2 bis heute + 1). Deshalb
-- hängen die Tage vom heutigen Datum ab: other_week ist ein anderer Tag dieser
-- Woche in diesem Fenster, other_month einer dieses Monats. Die Grenzen der
-- Zeiträume prüft private.count_period mit festen Tagen.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer, neue App
    b uuid := gen_random_uuid();   -- Mitglied
    h uuid := gen_random_uuid();
    lst uuid := gen_random_uuid();
    own uuid := gen_random_uuid();
    twice uuid := gen_random_uuid();
    once uuid := gen_random_uuid();
    late uuid := gen_random_uuid();
    monthly uuid := gen_random_uuid();
    switch uuid := gen_random_uuid();
    legacy uuid := gen_random_uuid();
    weekly uuid := gen_random_uuid();
    c1 uuid := gen_random_uuid();
    c2 uuid := gen_random_uuid();
    today date := current_date;
    week_start date;
    month_start date;
    other_week date;
    other_month date;
    shared uuid;
    done public.task_completions;
    again public.task_completions;
    t public.todo_tasks;
    seq bigint;
    d date;
    n integer;
    ok boolean;
    code text;
    r text := '';
begin
    week_start := today - (extract(isodow from today)::integer - 1);
    month_start := date_trunc('month', today::timestamp)::date;
    other_week := case when today = week_start then today + 1 else today - 1 end;
    other_month := case when today = month_start then today + 1 else today - 1 end;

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
        create function pg_temp.as_user(u uuid) returns void
        language plpgsql as $g$
        begin
            perform set_config('role', 'authenticated', true);
            perform set_config('request.jwt.claims',
                json_build_object('sub', u, 'role', 'authenticated', 'is_anonymous', false)::text, true);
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
        create function pg_temp.complete(task uuid, expected date, day date) returns text
        language plpgsql as $g$
        begin
            perform public.complete_task(gen_random_uuid(), task, expected, day);
            return 'ok';
        exception when others then
            return sqlerrm;
        end $g$;
    $f$;
    -- So lädt die neue App eine Aufgabe hoch: die ganze Zeile mit times_per_period.
    execute $f$
        create function pg_temp.new_upsert(
            task uuid, household uuid, list uuid, new_title text, new_recurrence text,
            new_times integer, new_next_due date) returns void
        language sql as $g$
            insert into public.todo_tasks
                (id, household_id, list_id, title, recurrence, interval_days, weekday, weekdays,
                 times_per_period, points, next_due)
            values (task, household, list, new_title, new_recurrence, 1, null, null, new_times, 2, new_next_due)
            on conflict (id) do update set
                title = excluded.title, recurrence = excluded.recurrence,
                interval_days = excluded.interval_days, weekday = excluded.weekday,
                weekdays = excluded.weekdays, times_per_period = excluded.times_per_period,
                points = excluded.points, next_due = excluded.next_due
        $g$;
    $f$;
    -- Eine App mit mehreren Wochentagen, aber ohne Anzahl: Sie zeigt die
    -- Aufgabe als einmalige und lädt beim Speichern die ganze Zeile ohne
    -- times_per_period hoch (Art, Fälligkeit, Datum und Haken wie gezeigt).
    execute $f$
        create function pg_temp.old_upsert(
            task uuid, household uuid, list uuid, new_title text, new_recurrence text,
            new_weekday integer, new_next_due date, completed boolean) returns void
        language sql as $g$
            insert into public.todo_tasks
                (id, household_id, list_id, title, recurrence, interval_days, weekday, weekdays,
                 points, next_due, reminder_minutes, due_date, is_completed)
            values (task, household, list, new_title, new_recurrence, 1, new_weekday, null,
                    3, new_next_due, null, now(), completed)
            on conflict (id) do update set
                title = excluded.title, recurrence = excluded.recurrence,
                interval_days = excluded.interval_days, weekday = excluded.weekday,
                weekdays = excluded.weekdays, points = excluded.points, next_due = excluded.next_due,
                reminder_minutes = excluded.reminder_minutes, due_date = excluded.due_date,
                is_completed = excluded.is_completed
        $g$;
    $f$;
    -- Noch ältere App ohne mehrere Wochentage (kennt auch weekdays nicht).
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

    -- Grenzen der Zeiträume.
    r := r || ' | 1 Woche Mo-So ueber den Jahreswechsel=' || (
        (select (p.period_start, p.period_end) = ('2026-12-28'::date, '2027-01-03'::date)
         from private.count_period('per_week', '2026-12-31') p)
        and (select (p.period_start, p.period_end) = ('2026-12-28'::date, '2027-01-03'::date)
             from private.count_period('per_week', '2027-01-03') p)
        and (select (p.period_start, p.period_end) = ('2027-01-04'::date, '2027-01-10'::date)
             from private.count_period('per_week', '2027-01-04') p));
    r := r || ' | 2 Kalendermonat (auch Februar, Schaltjahr)=' || (
        (select (p.period_start, p.period_end) = ('2026-12-01'::date, '2026-12-31'::date)
         from private.count_period('per_month', '2026-12-31') p)
        and (select (p.period_start, p.period_end) = ('2027-02-01'::date, '2027-02-28'::date)
             from private.count_period('per_month', '2027-02-10') p)
        and (select (p.period_start, p.period_end) = ('2028-02-01'::date, '2028-02-29'::date)
             from private.count_period('per_month', '2028-02-29') p));

    insert into auth.users (id) values (a), (b);
    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    insert into public.todo_lists (id, household_id, name, counts_points) values (lst, h, 'Wohnung', true);
    set constraints all immediate;
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);
    perform pg_temp.as_user(a);

    -- Anlegen und Prüfungen der Spalten.
    perform pg_temp.new_upsert(twice, h, lst, 'Saugen', 'per_week', 2, week_start);
    perform pg_temp.new_upsert(monthly, h, lst, 'Kuehlschrank', 'per_month', 1, month_start);
    select count(*) into n from public.todo_tasks
    where id in (twice, monthly) and times_per_period is not null and weekday is null and weekdays is null;
    r := r || ' | 3 pro Woche und pro Monat anlegen=' || (n = 2);
    r := r || ' | 4 Anzahl fehlt=' || pg_temp.expect_error(
        format('update public.todo_tasks set times_per_period = null where id = %L', twice),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_times_per_period"');
    r := r || ' | 5 hoechstens 7 pro Woche=' || pg_temp.expect_error(
        format('update public.todo_tasks set times_per_period = 8 where id = %L', twice),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_times_per_period"');
    r := r || ' | 6 hoechstens 28 pro Monat=' || pg_temp.expect_error(
        format('update public.todo_tasks set times_per_period = 29 where id = %L', monthly),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_times_per_period"');
    r := r || ' | 7 Anzahl nur bei diesen Arten=' || pg_temp.expect_error(
        format('insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekday, times_per_period, next_due) values (gen_random_uuid(), %L, %L, ''x'', ''weekly'', 1, 2, current_date)', h, lst),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_times_per_period"');
    r := r || ' | 8 kein Wochentag bei Anzahl=' || pg_temp.expect_error(
        format('update public.todo_tasks set weekday = 3 where id = %L', twice),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_times_per_period"');
    r := r || ' | 9 unbekannte Art abgelehnt=' || pg_temp.expect_error(
        format('insert into public.todo_tasks (id, household_id, list_id, title, recurrence, times_per_period, next_due) values (gen_random_uuid(), %L, %L, ''x'', ''per_year'', 2, current_date)', h, lst),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_recurrence_check"');

    -- Abhaken: jeder Haken zählt, einer je Tag.
    done := public.complete_task(c1, twice, week_start, today);
    select * into t from public.todo_tasks where id = twice;
    r := r || ' | 10 Haken mit Punkten und Person, Tag als due_on=' ||
        (done.points = 2 and done.user_id = a and done.due_on = today and done.done_on = today
         and done.title = 'Saugen' and t.next_due = week_start and done.next_due_set = week_start);
    again := public.complete_task(c1, twice, week_start, today);
    r := r || ' | 11 wiederholter Aufruf zaehlt einmal=' || (again.id = done.id and
        (select count(*) from public.task_completions where task_id = twice) = 1);
    perform pg_temp.as_user(b);
    r := r || ' | 12 am selben Tag nicht noch einmal=' ||
        (pg_temp.complete(twice, today, today) = 'already done');
    r := r || ' | 13 zweiter Tag der Woche zaehlt=' ||
        (pg_temp.complete(twice, week_start, other_week) = 'ok');
    select count(*) into n from public.task_completions where task_id = twice and deleted_at is null;
    r := r || ' | 14 zwei Haken, je mit Punkten=' || (n = 2 and
        (select sum(points) from public.task_completions where task_id = twice) = 4);

    -- Anzahl erreicht: der letzte offene Haken zählt nur einmal.
    perform pg_temp.as_user(a);
    perform pg_temp.new_upsert(once, h, lst, 'Handtuecher', 'per_week', 1, week_start);
    r := r || ' | 15 letzter offener Haken: A=' || (pg_temp.complete(once, week_start, today) = 'ok');
    perform pg_temp.as_user(b);
    r := r || ' | 16 letzter offener Haken: B danach abgelehnt=' ||
        (pg_temp.complete(once, week_start, other_week) = 'already done');

    -- Zeitraum von done_on, Zeitzonen und Grenzen.
    r := r || ' | 17 Tag ausserhalb des Zeitraums=' ||
        (pg_temp.complete(once, today + 40, today) = 'schedule changed');
    r := r || ' | 18 drei Tage zurueck abgelehnt=' ||
        (pg_temp.complete(once, today - 3, today - 3) = 'date out of range');
    r := r || ' | 19 zwei Tage voraus abgelehnt=' ||
        (pg_temp.complete(once, today + 2, today + 2) = 'date out of range');
    perform pg_temp.as_user(a);
    perform pg_temp.new_upsert(late, h, lst, 'Bad', 'per_week', 1, today - 14);
    -- Spät angekommen (vor zwei Tagen) und ein Gerät, das schon morgen hat:
    -- In derselben Woche zählt nur einer, sonst jeder für seine Woche.
    ok := pg_temp.complete(late, today - 2, today - 2) = 'ok';
    code := pg_temp.complete(late, today + 1, today + 1);
    r := r || ' | 20 Haken zaehlt fuer die Woche von done_on=' || (ok and case
        when date_trunc('week', (today - 2)::timestamp) = date_trunc('week', (today + 1)::timestamp)
        then code = 'already done' else code = 'ok' end);
    -- Wie beim Anlegen eines neuen Plans: Beginn morgen.
    perform set_config('private.set_next_due', 'on', true);
    update public.todo_tasks set next_due = today + 1 where id = late;
    perform set_config('private.set_next_due', 'off', true);
    r := r || ' | 21 vor Beginn des Plans zaehlt nichts=' ||
        (pg_temp.complete(late, today, today) = 'not due yet');

    -- Monat.
    r := r || ' | 22 pro Monat: erster Haken=' || (pg_temp.complete(monthly, month_start, other_month) = 'ok');
    r := r || ' | 23 pro Monat: Anzahl erreicht=' || (pg_temp.complete(monthly, today, today) = 'already done');

    -- Änderung mitten im Zeitraum: Was schon abgehakt ist, zählt weiter.
    perform pg_temp.new_upsert(switch, h, lst, 'Fenster', 'per_week', 2, week_start);
    perform pg_temp.complete(switch, week_start, today);
    perform pg_temp.new_upsert(switch, h, lst, 'Fenster', 'per_week', 1, week_start);
    r := r || ' | 24 Anzahl gesenkt: schon erreicht=' ||
        (pg_temp.complete(switch, week_start, other_week) = 'already done');
    perform pg_temp.new_upsert(switch, h, lst, 'Fenster', 'per_week', 3, week_start);
    r := r || ' | 25 Anzahl erhoeht: wieder offen=' ||
        (pg_temp.complete(switch, week_start, other_week) = 'ok');
    perform pg_temp.new_upsert(switch, h, lst, 'Fenster', 'per_month', 1, month_start);
    -- Heute liegt im Monat und hat einen Haken: Der Monat ist erreicht, auch
    -- an einem anderen Tag des Monats ohne Haken (falls es im Fenster einen gibt).
    select min(x) into d from (values (today - 2), (today - 1), (today + 1)) v(x)
    where x <> other_week and date_trunc('month', x::timestamp) = date_trunc('month', today::timestamp);
    r := r || ' | 26 Woche auf Monat: Haken des Monats zaehlen mit=' ||
        (d is null or pg_temp.complete(switch, month_start, d) = 'already done');
    r := r || ' | 27 alte Ansicht (Woche) nach Wechsel auf Monat=' ||
        (pg_temp.complete(switch, today + 40, today + 1) = 'schedule changed');
    -- Neue App stellt auf Wochentag um: Anzahl leer, Plan gilt.
    perform pg_temp.new_upsert(switch, h, lst, 'Fenster', 'none', null, null);
    select * into t from public.todo_tasks where id = switch;
    r := r || ' | 28 neue App stellt auf einmalig um=' || (t.recurrence = 'none' and t.times_per_period is null);
    update public.todo_tasks
    set recurrence = 'weekly', weekdays = 1 << (extract(isodow from today)::integer - 1), next_due = today
    where id = switch;
    select * into t from public.todo_tasks where id = switch;
    r := r || ' | 29 und auf Wochentag=' || (t.recurrence = 'weekly' and t.weekday is not null);

    -- Zurücknehmen.
    perform pg_temp.as_user(a);
    perform public.undo_completion(c1);
    select * into t from public.todo_tasks where id = twice;
    r := r || ' | 30 Zuruecknehmen laesst den Plan stehen=' || (t.next_due = week_start);
    r := r || ' | 31 danach heute wieder abhakbar=' || (pg_temp.complete(twice, week_start, today) = 'ok');
    -- Ein Haken mit Wochentag, danach auf Anzahl umgestellt.
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, points, next_due)
    values (weekly, h, lst, 'Muell', 'weekly', 1 << (extract(isodow from today)::integer - 1), 1, today);
    set constraints all immediate;
    done := public.complete_task(c2, weekly, today, today);
    perform pg_temp.new_upsert(weekly, h, lst, 'Muell', 'per_week', 2, week_start);
    r := r || ' | 32 nach Umstellung: am selben Tag nicht noch einmal=' ||
        (pg_temp.complete(weekly, week_start, today) = 'already done');
    perform public.undo_completion(c2);
    select next_due into d from public.todo_tasks where id = weekly;
    r := r || ' | 33 Zuruecknehmen nach Umstellung aendert den Plan nicht=' || (d = week_start);

    -- Ältere App-Stände.
    perform pg_temp.as_user(b);
    perform pg_temp.new_upsert(legacy, h, lst, 'Staub', 'per_week', 2, week_start);
    update public.todo_tasks set reminder_minutes = 540 where id = legacy;
    select change_seq into seq from public.todo_tasks where id = legacy;
    perform pg_temp.old_upsert(legacy, h, lst, 'Staub wischen', 'none', null, null, false);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 34 aeltere App speichert als einmalig: Plan bleibt, Titel gilt=' ||
        (t.title = 'Staub wischen' and t.points = 3 and t.recurrence = 'per_week' and t.times_per_period = 2
         and t.next_due = week_start and t.reminder_minutes = 540 and t.due_date is null and t.change_seq > seq);
    perform pg_temp.old_upsert(legacy, h, lst, 'Staub wischen', 'weekly', 6, today, false);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 35 aeltere App waehlt Wochentag: Plan bleibt=' ||
        (t.recurrence = 'per_week' and t.weekday is null and t.weekdays is null and t.next_due = week_start);
    perform pg_temp.old_upsert(legacy, h, lst, 'Staub wischen', 'none', null, null, true);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 36 aeltere App hakt als einmalige ab: bleibt offen=' ||
        (t.recurrence = 'per_week' and not t.is_completed and t.completed_at is null);
    perform pg_temp.oldest_upsert(legacy, h, lst, 'Staub', 'interval', today);
    select * into t from public.todo_tasks where id = legacy;
    r := r || ' | 37 noch aeltere App (ohne weekdays)=' ||
        (t.title = 'Staub' and t.recurrence = 'per_week' and t.times_per_period = 2 and t.next_due = week_start);
    r := r || ' | 38 Abhaken danach wie gehabt=' || (pg_temp.complete(legacy, week_start, today) = 'ok');
    perform pg_temp.as_user(a);
    update public.todo_tasks set deleted_at = now() where id = legacy;
    r := r || ' | 39 Loeschen geht auch von aelteren Apps=' ||
        ((select deleted_at is not null from public.todo_tasks where id = legacy));

    -- Teilen nimmt die Anzahl mit.
    insert into public.todo_lists (id, name, counts_points) values (own, 'Privat', true);
    insert into public.todo_tasks (id, list_id, title, recurrence, times_per_period, points, next_due)
    values (gen_random_uuid(), own, 'Saugen', 'per_week', 2, 4, week_start);
    set constraints all immediate;
    shared := public.share_list('todo', own, h);
    set constraints all immediate;
    select count(*) into n from public.todo_tasks
    where list_id = shared and recurrence = 'per_week' and times_per_period = 2 and points = 4;
    r := r || ' | 40 Teilen behaelt die Anzahl=' || (n = 1);

    -- Rechte.
    r := r || ' | 41 Hilfsfunktionen nicht aufrufbar=' ||
        (not has_function_privilege('authenticated', 'private.keep_count_plan()', 'execute')
         and not has_function_privilege('authenticated', 'private.count_period(text, date)', 'execute')
         and not has_function_privilege('anon', 'private.count_period(text, date)', 'execute'));
    r := r || ' | 42 complete_task und undo_completion nur angemeldet=' ||
        (has_function_privilege('authenticated', 'public.complete_task(uuid, uuid, date, date)', 'execute')
         and not has_function_privilege('anon', 'public.complete_task(uuid, uuid, date, date)', 'execute')
         and has_function_privilege('authenticated', 'public.undo_completion(uuid)', 'execute')
         and not has_function_privilege('anon', 'public.undo_completion(uuid)', 'execute'));
    r := r || ' | 43 share_list nur angemeldet=' ||
        (has_function_privilege('authenticated', 'public.share_list(text, uuid, uuid)', 'execute')
         and not has_function_privilege('anon', 'public.share_list(text, uuid, uuid)', 'execute'));

    perform pg_temp.as_super();
    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
