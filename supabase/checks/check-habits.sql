-- Prüft Gewohnheiten und Abschlüsse (Issue #27, 20261226100000_habits.sql).
-- Aufruf wie check-stage1.sql, nach allen Dateien in supabase/migrations/.
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt gespeichert.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer des Haushalts, hat Gewohnheiten
    b uuid := gen_random_uuid();   -- Mitglied im Haushalt von A
    x uuid := gen_random_uuid();   -- Fremder
    h uuid := gen_random_uuid();
    habit uuid := gen_random_uuid();       -- von A
    other uuid := gen_random_uuid();       -- von A, wird gelöscht und geleert
    b_habit uuid := gen_random_uuid();     -- von B
    today date := (now() at time zone 'UTC')::date;
    done uuid;
    seq bigint;
    code text;
    n integer;
    r text := '';
    rls_habits constant text := 'new row violates row-level security policy for table "habits"';
    rls_completions constant text := 'new row violates row-level security policy for table "habit_completions"';
begin
    -- Hilfsfunktionen (nur für diese Sitzung, sie verschwinden mit ihr).
    execute $f$
        create function pg_temp.expect_error(stmt text, expected text) returns text
        language plpgsql as $g$
        begin
            execute stmt;
            return 'false (keine Ausnahme)';
        exception when others then
            if sqlerrm like expected then return 'true'; end if;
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
    -- Eine Gewohnheit mit einer abweichenden Spalte (Name, Wert als SQL).
    execute $f$
        create function pg_temp.bad_habit(col text, val text) returns text
        language sql as $g$
            select format('insert into public.habits (id, name, %I) values (gen_random_uuid(), %L, %s)',
                          col, 'Grenze', val);
        $g$;
    $f$;
    -- Abschluss für Gewohnheit und Tag mit fester ID (Upsert wie die App).
    execute $f$
        create function pg_temp.complete(habit uuid, day date, revive boolean default true) returns text
        language sql as $g$
            select case when revive then format(
                'insert into public.habit_completions (id, habit_id, day, deleted_at) values (%L, %L, %L, null)
                 on conflict (id) do update set completed_at = excluded.completed_at, deleted_at = excluded.deleted_at,
                     sync_epoch = excluded.sync_epoch',
                private.habit_completion_id(habit, day), habit, day)
            else format(
                'insert into public.habit_completions (id, habit_id, day) values (%L, %L, %L)',
                private.habit_completion_id(habit, day), habit, day)
            end;
        $g$;
    $f$;

    insert into auth.users (id) values (a), (b), (x);
    -- Alle haben zugestimmt, und die Zeilen tragen die passende Nummer
    -- (20261230100000_erase_habits.sql, geprüft in check-erase-habits.sql). Der
    -- Standardwert gilt nur hier; die Ausnahme am Ende nimmt ihn zurück.
    alter table public.habits alter column sync_epoch set default 1;
    alter table public.habit_completions alter column sync_epoch set default 1;
    insert into public.habit_sync (owner_id, consented_at, consent_version)
    values (a, now(), 1), (b, now(), 1), (x, now(), 1);

    -- Feste ID: dieselben Werte wie HabitCompletionIDTests in der App.
    r := r || ' | 1 feste ID wie in der App=' || (
        private.habit_completion_id('00000000-0000-4000-8000-000000000001', '2026-12-18')
            = 'a57a6d7d-7747-2575-b14e-17c682a1c409'::uuid
        and private.habit_completion_id('00000000-0000-4000-8000-000000000001', '2026-12-19')
            = 'f17c719e-a25c-2288-0dae-207d54c3e3c7'::uuid
        and private.habit_completion_id('00000000-0000-4000-8000-000000000001', '2000-01-01')
            = 'f4b0bb9f-eefc-2842-267f-4963c16888a2'::uuid);
    set local datestyle = 'SQL, DMY';
    r := r || ' | 2 feste ID unabhaengig von DateStyle=' || (
        private.habit_completion_id('00000000-0000-4000-8000-000000000001', '2026-12-18')
            = 'a57a6d7d-7747-2575-b14e-17c682a1c409'::uuid);
    set local datestyle = 'ISO, MDY';

    -- A legt Haushalt, Gewohnheiten und einen Abschluss an.
    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    insert into public.habits (id, name, note, recurrence, weekdays_mask, target_count, start_day,
                               time_preset, reminder_hour, reminder_minute, weekday_times, month_day,
                               sort_order, symbol_name, color_name, auto_metric, auto_target, pauses)
    values (habit, 'Lesen', 'Abends', 'selectedDays', 42, 3, '2026-12-01',
            'custom', 21, 30, '2=07:30,6=13:00', 0, 2, 'book', 'blue', 'sleepHours', 7.5,
            '2026-12-20/2027-01-16;2027-03-01/');
    insert into public.habits (id, name) values (other, 'Zweite');
    done := private.habit_completion_id(habit, today);
    execute pg_temp.complete(habit, today, false);
    set constraints all immediate;
    select count(*) into n from public.habits
    where id = habit and owner_id = a and household_id is null and change_seq > 0
      and recurrence = 'selectedDays' and auto_target = 7.5 and weekday_times = '2=07:30,6=13:00';
    r := r || ' | 3 Gewohnheit mit allen Feldern und Zaehler=' || (n = 1);
    select count(*) into n from public.habit_completions where id = done and owner_id = a and change_seq > 0;
    r := r || ' | 4 Abschluss mit fester ID=' || (n = 1);
    r := r || ' | 5 Abschluss mit anderer ID abgelehnt=' || pg_temp.expect_error(
        format('insert into public.habit_completions (id, habit_id, day) values (gen_random_uuid(), %L, %L)', habit, today - 1),
        '%habit_completions_fixed_id%');
    r := r || ' | 6 gleicher Tag nur einmal=' || pg_temp.expect_error(
        pg_temp.complete(habit, today, false), 'duplicate key value%');
    r := r || ' | 7 anderer Tag mit ID des ersten abgelehnt=' || pg_temp.expect_error(
        format('insert into public.habit_completions (id, habit_id, day) values (%L, %L, %L)', done, habit, today - 1),
        '%habit_completions_fixed_id%');

    -- Haushalt bleibt leer.
    r := r || ' | 8 Gewohnheit im Haushalt abgelehnt=' || pg_temp.expect_error(
        format('insert into public.habits (id, household_id, name) values (gen_random_uuid(), %L, %L)', h, 'Haushalt'),
        rls_habits);
    r := r || ' | 9 Abschluss im Haushalt abgelehnt=' || pg_temp.expect_error(
        format('insert into public.habit_completions (id, household_id, habit_id, day) values (%L, %L, %L, %L)',
               private.habit_completion_id(habit, today - 2), h, habit, today - 2),
        rls_completions);
    r := r || ' | 10 Haushalt nachtraeglich abgelehnt=' || pg_temp.expect_error(
        format('update public.habits set sync_epoch = 1, household_id = %L where id = %L', h, habit),
        'owner and household cannot be changed');
    perform pg_temp.as_super();
    r := r || ' | 11 Haushalt auch fuer das Servicekonto abgelehnt=' || pg_temp.expect_error(
        format('insert into public.habits (id, owner_id, household_id, name) values (gen_random_uuid(), %L, %L, %L)', a, h, 'X'),
        '%habits_personal%');
    r := r || ' | 12 Abschluss im Haushalt auch fuer das Servicekonto abgelehnt=' || pg_temp.expect_error(
        format('insert into public.habit_completions (id, owner_id, household_id, habit_id, day) values (%L, %L, %L, %L, %L)',
               private.habit_completion_id(habit, today - 2), a, h, habit, today - 2),
        '%habit_completions_personal%');
    perform pg_temp.as_user(a);
    r := r || ' | 13 Besitzer unveraenderlich=' || pg_temp.expect_error(
        format('update public.habits set sync_epoch = 1, owner_id = %L where id = %L', b, habit),
        'owner and household cannot be changed');
    r := r || ' | 14 Clients loeschen nicht hart=' || pg_temp.expect_error(
        format('delete from public.habits where id = %L', habit), 'permission denied for table habits');
    r := r || ' | 15 Abschluesse nicht hart loeschen=' || pg_temp.expect_error(
        format('delete from public.habit_completions where id = %L', done), 'permission denied for table habit_completions');

    -- Fremde sehen und ändern nichts.
    perform pg_temp.as_user(x);
    select (select count(*) from public.habits) + (select count(*) from public.habit_completions) into n;
    r := r || ' | 16 Fremder sieht nichts=' || (n = 0);
    update public.habits set sync_epoch = 1, name = 'Fremd' where id = habit;
    get diagnostics n = row_count;
    r := r || ' | 17 Fremder aendert keine Gewohnheit=' || (n = 0);
    update public.habit_completions set sync_epoch = 1, deleted_at = now() where id = done;
    get diagnostics n = row_count;
    r := r || ' | 18 Fremder nimmt keinen Abschluss zurueck=' || (n = 0);
    r := r || ' | 19 Fremder legt nicht in fremdem Namen an=' || pg_temp.expect_error(
        format('insert into public.habits (id, owner_id, name) values (gen_random_uuid(), %L, %L)', a, 'Fremd'),
        'rows can only be created for yourself');
    r := r || ' | 20 Fremder hakt fremde Gewohnheit nicht ab=' || pg_temp.expect_error(
        pg_temp.complete(habit, today - 3, false) || '; set constraints all immediate',
        'completion must belong to the owner of its habit');
    perform pg_temp.as_user(x, true);
    r := r || ' | 21 anonyme Sitzung legt nichts an=' || pg_temp.expect_error(
        'insert into public.habits (id, name) values (gen_random_uuid(), ''Anonym'')', rls_habits);

    -- Haushaltsmitglied B sieht keine Gewohnheiten von A.
    perform pg_temp.as_user(a);
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);
    insert into public.habits (id, name) values (b_habit, 'Von B');
    execute pg_temp.complete(b_habit, today, false);
    set constraints all immediate;
    select count(*) into n from public.habits;
    r := r || ' | 22 Mitglied sieht nur eigene Gewohnheiten=' || (n = 1);
    select count(*) into n from public.habit_completions where habit_id = habit;
    r := r || ' | 23 Mitglied sieht keine Abschluesse von A=' || (n = 0);
    update public.habits set sync_epoch = 1, name = 'Von B geaendert' where id = habit;
    get diagnostics n = row_count;
    r := r || ' | 24 Mitglied aendert nichts von A=' || (n = 0);
    r := r || ' | 25 Mitglied hakt Gewohnheit von A nicht ab=' || pg_temp.expect_error(
        pg_temp.complete(habit, today - 4, false) || '; set constraints all immediate',
        'completion must belong to the owner of its habit');

    -- Tag des Abschlusses.
    perform pg_temp.as_user(a);
    r := r || ' | 26 Tag uebermorgen (UTC) abgelehnt=' || pg_temp.expect_error(
        pg_temp.complete(habit, today + 2), 'completion day out of range');
    r := r || ' | 27 Tag vor 2000 abgelehnt=' || pg_temp.expect_error(
        pg_temp.complete(habit, '1999-12-31'), 'completion day out of range');
    execute pg_temp.complete(habit, today + 1);
    execute pg_temp.complete(habit, '2000-01-01');
    r := r || ' | 28 morgen (UTC+14) und 2000-01-01 gehen durch=true';
    r := r || ' | 29 ohne Gewohnheit abgelehnt=' || pg_temp.expect_error(
        pg_temp.complete(gen_random_uuid(), today) || '; set constraints all immediate',
        '%violates foreign key constraint%');

    -- Grenzen der Gewohnheit.
    r := r || ' | 30 Name hoechstens 200=' || pg_temp.expect_error(
        format('insert into public.habits (id, name) values (gen_random_uuid(), %L)', repeat('x', 201)), '%habits_name_check%');
    r := r || ' | 31 Notiz hoechstens 10000=' || pg_temp.expect_error(
        pg_temp.bad_habit('note', quote_literal(repeat('x', 10001))), '%habits_note_check%');
    r := r || ' | 32 unbekannte Wiederholung=' || pg_temp.expect_error(
        pg_temp.bad_habit('recurrence', '''yearly'''), '%habits_recurrence_check%');
    r := r || ' | 33 Wochentage hoechstens 127=' || pg_temp.expect_error(
        pg_temp.bad_habit('weekdays_mask', '128'), '%habits_weekdays_mask_check%');
    r := r || ' | 34 Ziel mindestens 1=' || pg_temp.expect_error(
        pg_temp.bad_habit('target_count', '0'), '%habits_target_count_check%');
    r := r || ' | 35 Ziel hoechstens 31=' || pg_temp.expect_error(
        pg_temp.bad_habit('target_count', '32'), '%habits_target_count_check%');
    r := r || ' | 36 unbekannte Tageszeit=' || pg_temp.expect_error(
        pg_temp.bad_habit('time_preset', '''night'''), '%habits_time_preset_check%');
    r := r || ' | 37 Stunde hoechstens 23=' || pg_temp.expect_error(
        pg_temp.bad_habit('reminder_hour', '24'), '%habits_reminder_hour_check%');
    r := r || ' | 38 Minute hoechstens 59=' || pg_temp.expect_error(
        pg_temp.bad_habit('reminder_minute', '60'), '%habits_reminder_minute_check%');
    r := r || ' | 39 Tag im Monat hoechstens 31=' || pg_temp.expect_error(
        pg_temp.bad_habit('month_day', '32'), '%habits_month_day_check%');
    r := r || ' | 40 Uhrzeiten hoechstens 200=' || pg_temp.expect_error(
        pg_temp.bad_habit('weekday_times', quote_literal(repeat('x', 201))), '%habits_weekday_times_check%');
    r := r || ' | 41 Pausen hoechstens 2000=' || pg_temp.expect_error(
        pg_temp.bad_habit('pauses', quote_literal(repeat('x', 2001))), '%habits_pauses_check%');
    r := r || ' | 42 Symbol hoechstens 100=' || pg_temp.expect_error(
        pg_temp.bad_habit('symbol_name', quote_literal(repeat('x', 101))), '%habits_symbol_name_check%');
    r := r || ' | 43 Farbe hoechstens 50=' || pg_temp.expect_error(
        pg_temp.bad_habit('color_name', quote_literal(repeat('x', 51))), '%habits_color_name_check%');
    r := r || ' | 44 unbekannte Kennzahl=' || pg_temp.expect_error(
        pg_temp.bad_habit('auto_metric', '''heartRate'''), '%habits_auto_metric_check%');
    r := r || ' | 45 Ziel ohne Kennzahl abgelehnt=' || pg_temp.expect_error(
        pg_temp.bad_habit('auto_target', '8000'), '%habits_auto_target%');
    r := r || ' | 46 Schritte unter 500 abgelehnt=' || pg_temp.expect_error(
        'insert into public.habits (id, name, auto_metric, auto_target) values (gen_random_uuid(), ''x'', ''steps'', 499)',
        '%habits_auto_target%');
    r := r || ' | 47 Schlaf ueber 14 abgelehnt=' || pg_temp.expect_error(
        'insert into public.habits (id, name, auto_metric, auto_target) values (gen_random_uuid(), ''x'', ''sleepHours'', 14.5)',
        '%habits_auto_target%');
    r := r || ' | 48 Ziel NaN abgelehnt=' || pg_temp.expect_error(
        'insert into public.habits (id, name, auto_metric, auto_target) values (gen_random_uuid(), ''x'', ''steps'', ''NaN'')',
        '%habits_auto_target%');
    -- Was die App schickt, geht durch: Grenzwerte jeder Kennzahl, Kennzahl ohne Ziel.
    insert into public.habits (id, name, recurrence, auto_metric, auto_target, target_count, month_day, weekdays_mask, time_preset)
    values (gen_random_uuid(), 'G1', 'monthDay', 'steps', 50000, 31, 31, 127, 'noReminder'),
           (gen_random_uuid(), 'G2', 'weekly', 'activeEnergy', 50, 7, 0, 0, 'noon'),
           (gen_random_uuid(), 'G3', 'monthly', 'workoutMinutes', 600, 1, 1, 1, 'evening'),
           (gen_random_uuid(), 'G4', 'daily', 'sleepHours', 1, 1, 0, 0, 'morning'),
           (gen_random_uuid(), 'G5', 'daily', 'steps', 0, 1, 0, 0, 'custom');
    r := r || ' | 49 gueltige Grenzfaelle gehen durch=true';

    -- Höchstens 500 lebende Gewohnheiten je Person. A hat jetzt 7; der Rest
    -- kommt über das Servicekonto, das keine Regeln prüft.
    perform pg_temp.as_super();
    insert into public.habits (id, owner_id, name)
    select gen_random_uuid(), a, 'Masse ' || i from generate_series(1, 492) as i;
    perform pg_temp.as_user(a);
    insert into public.habits (id, name) values (gen_random_uuid(), 'Nummer 500');
    r := r || ' | 50 501. Gewohnheit abgelehnt=' || pg_temp.expect_error(
        'insert into public.habits (id, name) values (gen_random_uuid(), ''Zu viel'')', 'too many habits');
    insert into public.habits (id, name) values (habit, 'Lesen neu')
    on conflict (id) do update set sync_epoch = excluded.sync_epoch, name = excluded.name;
    select count(*) into n from public.habits where id = habit and name = 'Lesen neu';
    r := r || ' | 51 Aendern per Upsert an der Grenze=' || (n = 1);
    perform pg_temp.as_user(b);
    insert into public.habits (id, name) values (gen_random_uuid(), 'Andere Person');
    r := r || ' | 52 Grenze gilt je Person=true';
    perform pg_temp.as_user(a);
    update public.habits set sync_epoch = 1, deleted_at = now() where name = 'Nummer 500';
    insert into public.habits (id, name) values (gen_random_uuid(), 'Nach dem Loeschen');
    r := r || ' | 53 Geloeschte zaehlen nicht=true';
    perform pg_temp.as_super();
    delete from public.habits where owner_id = a and (name like 'Masse %' or name like 'G_'
        or name in ('Nach dem Loeschen', 'Nummer 500'));

    -- Zurücknehmen und wieder Abhaken: dieselbe Zeile, neue Nummer.
    perform pg_temp.as_user(a);
    select change_seq into seq from public.habit_completions where id = done;
    update public.habit_completions set sync_epoch = 1, deleted_at = now() where id = done;
    select count(*) into n from public.habit_completions where id = done and deleted_at is not null and change_seq > seq;
    r := r || ' | 54 Zuruecknehmen markiert mit neuer Nummer=' || (n = 1);
    -- Ein Gerät, das die Löschung nicht kennt, schickt die Zeile ohne die Spalte.
    execute format('insert into public.habit_completions (id, habit_id, day) values (%L, %L, %L)
                    on conflict (id) do update set sync_epoch = excluded.sync_epoch, completed_at = excluded.completed_at', done, habit, today);
    select count(*) into n from public.habit_completions where id = done and deleted_at is not null;
    r := r || ' | 55 Abschluss ohne Angabe bleibt zurueckgenommen=' || (n = 1);
    select change_seq into seq from public.habit_completions where id = done;
    execute pg_temp.complete(habit, today);
    select count(*) into n from public.habit_completions where id = done and deleted_at is null and change_seq > seq;
    r := r || ' | 56 wieder Abhaken gilt, mit neuer Nummer=' || (n = 1);
    select count(*) into n from public.habit_completions where habit_id = habit and day = today;
    r := r || ' | 57 weiterhin eine Zeile je Tag=' || (n = 1);
    execute format('insert into public.habit_completions (id, habit_id, day, completed_at) values (%L, %L, %L, %L)
                    on conflict (id) do update set sync_epoch = excluded.sync_epoch, completed_at = excluded.completed_at',
                   done, habit, today, '2026-01-02 03:04:05+00');
    select count(*) into n from public.habit_completions where id = done and completed_at = '2026-01-02 03:04:05+00';
    r := r || ' | 58 zuletzt eingetroffene Zeit gilt=' || (n = 1);
    update public.habits set sync_epoch = 1, deleted_at = now() where id = other;
    -- Ein Gerät, das die Löschung nicht kennt, schickt die Zeile ohne die Spalte.
    insert into public.habits (id, name) values (other, 'Wieder da?')
    on conflict (id) do update set sync_epoch = excluded.sync_epoch, name = excluded.name;
    select count(*) into n from public.habits where id = other and deleted_at is not null;
    r := r || ' | 59 geloeschte Gewohnheit bleibt geloescht=' || (n = 1);

    -- Stempel und Stand für den Abgleich.
    select count(*) into n from public.habits h1 join public.habits h2 on h1.change_seq = h2.change_seq and h1.id <> h2.id;
    r := r || ' | 60 Nummern eindeutig=' || (n = 0);
    select count(*) into n from (
        select greatest((select max(change_seq) from public.habits),
                        (select max(change_seq) from public.habit_completions)) as top) t
    where t.top = public.scope_seq(a);
    r := r || ' | 61 scope_seq ist die hoechste Nummer=' || (n = 1);
    seq := public.scope_seq(a);
    update public.habits set sync_epoch = 1, sort_order = 5 where id = habit;
    select count(*) into n from public.habits where id = habit and change_seq > seq and updated_at >= created_at;
    r := r || ' | 62 Aendern vergibt neue Nummer=' || (n = 1);
    select count(*) into n from public.habits where change_seq > seq;
    r := r || ' | 63 ab Nummer laden liefert nur Neues=' || (n = 1);

    -- Rechte.
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    r := r || ' | 64 anon liest keine Gewohnheiten=' || pg_temp.expect_error(
        'select count(*) from public.habits', 'permission denied for table habits');
    r := r || ' | 65 anon liest keine Abschluesse=' || pg_temp.expect_error(
        'select count(*) from public.habit_completions', 'permission denied for table habit_completions');
    r := r || ' | 66 anon legt nichts an=' || pg_temp.expect_error(
        'insert into public.habits (id, name) values (gen_random_uuid(), ''anon'')', 'permission denied for table habits');
    perform pg_temp.as_user(a);
    r := r || ' | 67 Ausloeser nicht direkt aufrufbar=' || pg_temp.expect_error(
        'select private.check_habit_completion_day()', '%');
    r := r || ' | 68 purge_deleted fuer Konten gesperrt=' || pg_temp.expect_error(
        'select private.purge_deleted()', 'permission denied for function purge_deleted');
    perform pg_temp.as_super();
    select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'private'
      and p.proname in ('check_habit_completion_day', 'check_habit_completion_scope', 'purge_deleted')
      and p.prosecdef and array_to_string(p.proconfig, ',') like '%search_path=""%';
    r := r || ' | 69 laufen als Besitzer mit festem Suchpfad=' || (n = 3);
    select count(*) into n from information_schema.role_table_grants
    where table_schema = 'public' and table_name in ('habits', 'habit_completions')
      and (grantee in ('anon', 'PUBLIC') or (grantee = 'authenticated' and privilege_type not in ('SELECT', 'INSERT', 'UPDATE')));
    r := r || ' | 70 keine weiteren Rechte=' || (n = 0);

    -- Nächtliches Leeren: Inhalt gelöschter Gewohnheiten geht, Abschlüsse bleiben.
    update public.habits set note = 'Geheim', pauses = '2026-12-01/', weekday_times = '2=07:00',
        auto_metric = 'steps', auto_target = 9000 where id = other;
    perform private.purge_deleted(interval '0 seconds');
    select count(*) into n from public.habits
    where id = other and name = '' and note = '' and pauses = '' and weekday_times = ''
      and auto_metric = '' and auto_target = 0 and deleted_at is not null;
    r := r || ' | 71 geloeschte Gewohnheit geleert=' || (n = 1);
    select count(*) into n from public.habits where id = habit and name = 'Lesen neu' and note = 'Abends';
    r := r || ' | 72 lebende Gewohnheiten bleiben=' || (n = 1);
    select count(*) into n from public.habit_completions where id = done;
    r := r || ' | 73 Abschluesse bleiben=' || (n = 1);

    -- Gewohnheit hart gelöscht (Servicekonto): ihre Abschlüsse gehen mit.
    delete from public.habits where id = b_habit;
    set constraints all immediate;
    select count(*) into n from public.habit_completions where habit_id = b_habit;
    r := r || ' | 74 Abschluesse gehen mit der Gewohnheit=' || (n = 0);

    -- A löscht das Konto: Haushalt geht an B, Gewohnheiten von A sind weg.
    perform pg_temp.as_user(b);
    insert into public.habits (id, name) values (b_habit, 'Von B neu');
    perform pg_temp.as_user(a);
    perform public.delete_account();
    set constraints all immediate;
    perform pg_temp.as_super();
    select (select count(*) from public.habits where owner_id = a)
         + (select count(*) from public.habit_completions where owner_id = a) into n;
    r := r || ' | 75 Konto loeschen entfernt alles von A=' || (n = 0);
    select count(*) into n from public.habits where id = b_habit and owner_id = b;
    r := r || ' | 76 Gewohnheiten von B bleiben=' || (n = 1);
    select count(*) into n from public.household_members where household_id = h and user_id = b and role = 'owner';
    r := r || ' | 77 Haushalt geht wie bisher an B=' || (n = 1);

    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
