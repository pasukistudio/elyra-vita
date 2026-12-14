-- Prüft die Haushaltspunkte (#185). Aufruf wie check-stage1.sql, nach allen
-- Dateien in supabase/migrations/. "ERGEBNIS fehlgeschlagen=0" heißt: alle
-- Punkte bestanden; nichts bleibt gespeichert.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer
    b uuid := gen_random_uuid();   -- Mitglied
    x uuid := gen_random_uuid();   -- Fremder
    h uuid := gen_random_uuid();
    lst uuid := gen_random_uuid();
    plain uuid := gen_random_uuid();
    own uuid := gen_random_uuid();
    towels uuid := gen_random_uuid();
    laundry uuid := gen_random_uuid();
    once_task uuid := gen_random_uuid();
    plain_task uuid := gen_random_uuid();
    c1 uuid := gen_random_uuid();
    c2 uuid := gen_random_uuid();
    today date := current_date;
    wd integer := extract(isodow from current_date)::integer;
    shared uuid;
    done public.task_completions;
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
        create function pg_temp.as_anon() returns void language plpgsql as $g$
        begin
            perform set_config('role', 'anon', true);
            perform set_config('request.jwt.claims', '', true);
        end $g$;
    $f$;


    insert into auth.users (id) values (a), (b), (x);

    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    insert into public.todo_lists (id, household_id, name, counts_points) values (lst, h, 'Wohnung', true);
    insert into public.todo_lists (id, household_id, name) values (plain, h, 'Ohne Punkte');
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, interval_days, points, next_due)
    values (towels, h, lst, 'Handtuecher', 'interval', 2, 2, today);
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekday, points, next_due)
    values (laundry, h, lst, 'Waesche', 'weekly', wd, 3, today);
    insert into public.todo_tasks (id, household_id, list_id, title) values (once_task, h, lst, 'Einmalig');
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, next_due)
    values (plain_task, h, plain, 'Ohne', 'interval', today);
    set constraints all immediate;
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);

    r := r || ' | 1 Wochenaufgabe ohne Wochentag abgelehnt=' || pg_temp.expect_error(
        format('insert into public.todo_tasks (id, household_id, list_id, title, recurrence, next_due) values (gen_random_uuid(), %L, %L, ''x'', ''weekly'', current_date)', h, lst),
        'new row for relation "todo_tasks" violates check constraint "todo_tasks_recurrence_complete"');

    perform pg_temp.as_user(x);
    r := r || ' | 2 Fremder darf nicht abhaken=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), towels, today, today), 'task not found');
    perform pg_temp.as_anon();
    r := r || ' | 3 anon ohne Ausfuehrungsrecht=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), towels, today, today),
        'permission denied for function complete_task');
    perform pg_temp.as_user(b, true);
    r := r || ' | 4 anonyme Sitzung nicht erlaubt=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), towels, today, today), 'account required');

    -- B hakt die Handtuecher ab.
    perform pg_temp.as_user(b);
    done := public.complete_task(c1, towels, today, today);
    r := r || ' | 5 Punkte und Person festgehalten=' || (done.points = 2 and done.user_id = b and done.title = 'Handtuecher');
    select next_due into d from public.todo_tasks where id = towels;
    r := r || ' | 6 naechste Faelligkeit in 2 Tagen=' || (d = today + 2);
    done := public.complete_task(c1, towels, today, today);
    select count(*) into n from public.task_completions where task_id = towels;
    r := r || ' | 7 wiederholter Aufruf zaehlt einmal=' || (n = 1);

    perform pg_temp.as_user(a);
    r := r || ' | 8 zweiter Haken auf dieselbe Faelligkeit=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), towels, today, today), 'already done');
    r := r || ' | 9 am selben Tag nicht noch einmal=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), towels, today + 2, today), 'already done');
    r := r || ' | 10 zu frueh=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), towels, today + 2, today + 1), 'not due yet');
    r := r || ' | 11 weit zurueckdatieren abgelehnt=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), laundry, today, today - 5), 'date out of range');

    done := public.complete_task(c2, laundry, today, today);
    select next_due into d from public.todo_tasks where id = laundry;
    r := r || ' | 12 Wochenaufgabe in 7 Tagen=' || (d = today + 7);

    r := r || ' | 13 Liste ohne Punkte=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), plain_task, today, today), 'task does not count points');
    r := r || ' | 14 einmalige Aufgabe zaehlt nicht=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), once_task, today, today), 'task does not count points');

    -- Altes Geraet schreibt die alte Faelligkeit zurueck.
    update public.todo_tasks set next_due = today - 1, note = 'alt' where id = towels;
    select next_due into d from public.todo_tasks where id = towels;
    r := r || ' | 15 Faelligkeit laesst sich nicht zurueckdrehen=' || (d = today + 2);
    update public.todo_tasks set interval_days = 4, next_due = today + 4 where id = towels;
    select next_due into d from public.todo_tasks where id = towels;
    r := r || ' | 15b mit neuem Plan aenderbar=' || (d = today + 4);
    update public.todo_tasks set interval_days = 2, next_due = today + 2 where id = towels;

    -- Direktes Schreiben in die Erledigungen ist nicht erlaubt.
    r := r || ' | 16 kein direktes Einfuegen=' || pg_temp.expect_error(
        format('insert into public.task_completions (id, household_id, list_id, task_id, user_id, points, due_on, done_on, next_due_set) values (gen_random_uuid(), %L, %L, %L, %L, 5, current_date, current_date, current_date)', h, lst, towels, a),
        'permission denied for table task_completions');
    r := r || ' | 17 kein direktes Aendern=' || pg_temp.expect_error(
        'update public.task_completions set points = 99', 'permission denied for table task_completions');

    r := r || ' | 18 fremden Haken nicht zuruecknehmen=' || pg_temp.expect_error(
        format('select public.undo_completion(%L)', c1), 'completion not found');
    perform pg_temp.as_user(x);
    select count(*) into n from public.task_completions;
    r := r || ' | 19 Fremder sieht nichts=' || (n = 0);

    perform pg_temp.as_user(b);
    perform public.undo_completion(c1);
    select next_due into d from public.todo_tasks where id = towels;
    select count(*) into n from public.task_completions where id = c1 and deleted_at is not null;
    r := r || ' | 20 Zuruecknehmen stellt Faelligkeit wieder her=' || (d = today and n = 1);
    r := r || ' | 20b zurueckgenommene ID nicht erneut=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', c1, towels, today, today), 'completion was undone');
    r := r || ' | 20c veralteter Plan=' || pg_temp.expect_error(
        format('select public.complete_task(%L, %L, %L, %L)', gen_random_uuid(), towels, today + 9, today), 'schedule changed');
    done := public.complete_task(gen_random_uuid(), towels, today, today);
    r := r || ' | 21 danach wieder abhakbar=' || (done.points = 2);
    select count(*) into n from public.task_completions where change_seq > 0;
    r := r || ' | 22 Abgleichnummern vergeben=' || (n = 3 and public.scope_seq(h) > 0);

    perform pg_temp.as_super();
    update public.task_completions set created_at = now() - interval '3 days' where id = c2;
    perform pg_temp.as_user(a);
    r := r || ' | 23 nach 48 Stunden nicht mehr=' || pg_temp.expect_error(
        format('select public.undo_completion(%L)', c2), 'too late to undo');

    -- Teilen nimmt die Angaben mit.
    insert into public.todo_lists (id, name, counts_points) values (own, 'Privat', true);
    insert into public.todo_tasks (id, list_id, title, recurrence, weekday, points, next_due, reminder_minutes)
    values (gen_random_uuid(), own, 'Bad', 'weekly', 6, 4, today, 600);
    set constraints all immediate;
    shared := public.share_list('todo', own, h);
    set constraints all immediate;
    select count(*) into n from public.todo_tasks t join public.todo_lists l on l.id = t.list_id
    where l.id = shared and l.counts_points and t.recurrence = 'weekly' and t.weekday = 6
      and t.points = 4 and t.next_due = today and t.reminder_minutes = 600;
    r := r || ' | 24 Teilen behaelt Wiederholung und Punkte=' || (n = 1);

    -- Konto loeschen: Die Erledigung bleibt ohne Person.
    perform pg_temp.as_user(b);
    perform public.delete_account();
    perform pg_temp.as_super();
    select count(*) into n from public.task_completions where household_id = h and user_id is null;
    r := r || ' | 25 nach Kontoloeschung ohne Person=' || (n = 2);
    delete from public.households where id = h;
    select count(*) into n from public.task_completions where household_id = h;
    r := r || ' | 26 mit dem Haushalt entfernt=' || (n = 0);

    perform pg_temp.as_super();
    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
