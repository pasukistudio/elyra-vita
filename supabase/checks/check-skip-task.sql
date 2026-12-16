-- Prüft das Auslassen einer fälligen Runde (skip_task). Aufruf wie
-- check-stage1.sql, nach allen Dateien in supabase/migrations/.
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt
-- gespeichert. Gleichzeitiges Abhaken und Auslassen prüft lokal zusätzlich
-- lokal/check-gleichzeitig-auslassen.sql (braucht dblink).
--
-- Die Tage hängen vom heutigen Datum ab (die Funktionen nehmen nur Tage um
-- heute an); pg_temp.bit(Tag) ist das Bit des Wochentags dieses Tages.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer
    b uuid := gen_random_uuid();   -- Mitglied
    x uuid := gen_random_uuid();   -- nicht im Haushalt
    h uuid := gen_random_uuid();
    lst uuid := gen_random_uuid();
    plain uuid := gen_random_uuid();
    daily uuid := gen_random_uuid();
    single uuid := gen_random_uuid();
    yesterday_only uuid := gen_random_uuid();
    i1 uuid := gen_random_uuid();
    i2 uuid := gen_random_uuid();
    i3 uuid := gen_random_uuid();
    i4 uuid := gen_random_uuid();
    ahead uuid := gen_random_uuid();
    counted uuid := gen_random_uuid();
    once uuid := gen_random_uuid();
    nopoints uuid := gen_random_uuid();
    s1 uuid := gen_random_uuid();
    s2 uuid := gen_random_uuid();
    s3 uuid := gen_random_uuid();
    today date := current_date;
    skip_row public.task_completions;
    again public.task_completions;
    done public.task_completions;
    t public.todo_tasks;
    d date;
    n integer;
    code text;
    r text := '';
begin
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
    execute $f$
        create function pg_temp.skip(task uuid, expected date, day date) returns text
        language plpgsql as $g$
        begin
            perform public.skip_task(gen_random_uuid(), task, expected, day);
            return 'ok';
        exception when others then
            return sqlerrm;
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
    execute $f$
        create function pg_temp.due(task uuid) returns date language sql as $g$
            select next_due from public.todo_tasks where id = task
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

    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, points, next_due) values
        (daily, h, lst, 'Gassi abends', 'weekly', 127, 3, today - 1),
        (single, h, lst, 'Muell', 'weekly', pg_temp.bit(today), 2, today),
        (yesterday_only, h, lst, 'Bad', 'weekly', pg_temp.bit(today - 1), 2, today - 1),
        (ahead, h, lst, 'Fenster', 'weekly', pg_temp.bit(today + 1), 2, today + 1);
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, interval_days, points, next_due) values
        (i1, h, lst, 'Blumen', 'interval', 1, 1, today - 2),
        (i2, h, lst, 'Kaktus', 'interval', 3, 1, today - 1),
        (i3, h, lst, 'Katzenklo', 'interval', 2, 1, today),
        (i4, h, lst, 'Filter', 'interval', 3, 1, today - 3),
        (nopoints, h, plain, 'Ohne Punkte', 'interval', 1, 1, today);
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, times_per_period, points, next_due)
    values (counted, h, lst, 'Saugen', 'per_week', 2, 2, today - (extract(isodow from today)::integer - 1));
    insert into public.todo_tasks (id, household_id, list_id, title) values (once, h, lst, 'Einmal');
    set constraints all immediate;

    -- Gestern Abend vergessen: Auslassen, heute ist sie normal dran.
    perform pg_temp.as_user(b);
    skip_row := public.skip_task(s1, daily, today - 1, today);
    r := r || ' | 1 ausgelassen mit Name, ohne Punkte=' ||
        (skip_row.skipped and skip_row.points = 0 and skip_row.user_id = b and skip_row.title = 'Gassi abends'
         and skip_row.due_on = today - 1 and skip_row.done_on = today);
    r := r || ' | 2 ueberfaellig ausgelassen: heute dran=' ||
        (pg_temp.due(daily) = today and skip_row.next_due_set = today);
    again := public.skip_task(s1, daily, today - 1, today);
    r := r || ' | 3 wiederholter Aufruf zaehlt einmal=' || (again.id = skip_row.id and
        (select count(*) from public.task_completions where task_id = daily) = 1);
    r := r || ' | 4 dieselbe ID zum Abhaken abgelehnt=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', s1, daily, today, today),
        'completion id already used');
    r := r || ' | 5 alte Runde danach nicht mehr abhakbar=' ||
        (pg_temp.complete(daily, today - 1, today) = 'already done');
    -- Der echte Haken am selben Tag geht trotzdem.
    done := public.complete_task(gen_random_uuid(), daily, today, today);
    r := r || ' | 6 Haken am selben Tag mit Punkten=' ||
        (not done.skipped and done.points = 3 and pg_temp.due(daily) = today + 1);
    r := r || ' | 7 danach nicht noch einmal am selben Tag=' ||
        (pg_temp.complete(daily, today + 1, today) in ('not due yet', 'already done'));

    -- Die Runde von heute auslassen: der nächste Plantag.
    r := r || ' | 8 heute ausgelassen: naechste Woche=' ||
        (pg_temp.skip(single, today, today) = 'ok' and pg_temp.due(single) = today + 7);
    r := r || ' | 9 gestern (einziger Tag) ausgelassen: in sechs Tagen=' ||
        (pg_temp.skip(yesterday_only, today - 1, today) = 'ok' and pg_temp.due(yesterday_only) = today + 6);

    -- Alle N Tage: Plantage sind Fälligkeit + k · N, nicht vor heute.
    r := r || ' | 10 jeden Tag, vorgestern faellig: heute=' ||
        (pg_temp.skip(i1, today - 2, today) = 'ok' and pg_temp.due(i1) = today);
    r := r || ' | 11 alle 3 Tage, gestern faellig: in zwei Tagen=' ||
        (pg_temp.skip(i2, today - 1, today) = 'ok' and pg_temp.due(i2) = today + 2);
    r := r || ' | 12 alle 2 Tage, heute faellig: in zwei Tagen=' ||
        (pg_temp.skip(i3, today, today) = 'ok' and pg_temp.due(i3) = today + 2);
    r := r || ' | 13 alle 3 Tage, vor drei Tagen faellig: heute=' ||
        (pg_temp.skip(i4, today - 3, today) = 'ok' and pg_temp.due(i4) = today);

    -- Was nicht geht.
    r := r || ' | 14 noch nicht faellig=' || (pg_temp.skip(ahead, today + 1, today) = 'not due yet');
    r := r || ' | 15 x-mal pro Woche nicht=' ||
        (pg_temp.skip(counted, today - (extract(isodow from today)::integer - 1), today) = 'task cannot be skipped');
    r := r || ' | 16 einmalige Aufgabe nicht=' || (pg_temp.skip(once, today, today) = 'task does not count points');
    r := r || ' | 17 Liste ohne Punkte nicht=' || (pg_temp.skip(nopoints, today, today) = 'task does not count points');
    r := r || ' | 18 alte Faelligkeit=' || (pg_temp.skip(single, today, today) = 'already done');
    r := r || ' | 19 Plan geaendert=' || (pg_temp.skip(single, today + 1, today + 1) = 'schedule changed');
    r := r || ' | 20 Datum ausserhalb=' || (pg_temp.skip(single, today + 7, today + 7) = 'date out of range');
    r := r || ' | 21 fehlende Angabe=' || (pg_temp.skip(single, null, today) = 'missing argument');
    perform pg_temp.as_user(x);
    r := r || ' | 22 nicht im Haushalt=' || (pg_temp.skip(i1, today, today) = 'task not found');
    perform pg_temp.as_user(b, true);
    r := r || ' | 23 ohne Konto=' || (pg_temp.skip(i1, today, today) = 'account required');

    -- Zurücknehmen wie ein Haken: nur eigene, Fälligkeit zurück.
    perform pg_temp.as_user(a);
    r := r || ' | 24 fremdes Auslassen nicht zuruecknehmbar=' || pg_temp.expect_error(
        format('select public.undo_completion(%L)', s1), 'completion not found');
    perform pg_temp.as_user(b);
    select id into s2 from public.task_completions where task_id = i1 and skipped;
    perform public.undo_completion(s2);
    r := r || ' | 25 zuruecknehmen (naechste war heute): Faelligkeit zurueck=' || (pg_temp.due(i1) = today - 2);
    select id into s3 from public.task_completions where task_id = single and skipped;
    perform public.undo_completion(s3);
    r := r || ' | 26 zuruecknehmen: wieder heute dran und auslassbar=' ||
        (pg_temp.due(single) = today and pg_temp.skip(single, today, today) = 'ok');
    perform public.undo_completion(s1);
    r := r || ' | 27 zuruecknehmen nach spaeterem Haken laesst Faelligkeit=' || (pg_temp.due(daily) = today + 1);
    r := r || ' | 28 zurueckgenommen bleibt zurueckgenommen=' || pg_temp.expect_error(
        format('select public.skip_task(%L, %L, %L, %L)', s1, daily, today - 1, today), 'completion was undone');

    -- Wertung: Ausgelassenes bringt nie Punkte.
    perform pg_temp.as_super();
    r := r || ' | 29 Punkte nur aus Haken=' ||
        ((select coalesce(sum(points), 0) from public.task_completions where household_id = h and skipped) = 0
         and (select sum(points) from public.task_completions where household_id = h and deleted_at is null) = 3);
    r := r || ' | 30 ausgelassen immer ohne Punkte=' || pg_temp.expect_error(
        format('update public.task_completions set points = 2 where task_id = %L and skipped', single),
        'new row for relation "task_completions" violates check constraint "task_completions_skipped_points"');
    r := r || ' | 31 Haken immer mit Punkten=' || pg_temp.expect_error(
        format('update public.task_completions set points = 0 where id = %L', done.id),
        'new row for relation "task_completions" violates check constraint "task_completions_skipped_points"');

    -- Schreiben nur über die Funktionen.
    perform pg_temp.as_user(b);
    r := r || ' | 32 direkt als ausgelassen markieren verboten=' || pg_temp.expect_error(
        format('update public.task_completions set skipped = true, points = 0 where id = %L', done.id),
        'permission denied for table task_completions');

    -- Rechte.
    perform pg_temp.as_super();
    r := r || ' | 33 skip_task nur angemeldet=' ||
        (has_function_privilege('authenticated', 'public.skip_task(uuid, uuid, date, date)', 'execute')
         and not has_function_privilege('anon', 'public.skip_task(uuid, uuid, date, date)', 'execute')
         and has_function_privilege('authenticated', 'public.complete_task(uuid, uuid, date, date)', 'execute')
         and not has_function_privilege('anon', 'public.complete_task(uuid, uuid, date, date)', 'execute')
         and has_function_privilege('authenticated', 'public.undo_completion(uuid)', 'execute')
         and not has_function_privilege('anon', 'public.undo_completion(uuid)', 'execute'));
    r := r || ' | 34 laeuft als Besitzer mit festem Suchpfad=' ||
        (select p.prosecdef and p.proconfig @> array['search_path=""']
         from pg_proc p where p.oid = 'public.skip_task(uuid, uuid, date, date)'::regprocedure);

    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
