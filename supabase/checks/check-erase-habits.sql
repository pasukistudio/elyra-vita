-- Prüft das Löschen der Gewohnheiten vom Server (Issue #27,
-- 20261230100000_erase_habits.sql). Aufruf wie check-stage1.sql, nach allen
-- Dateien in supabase/migrations/. Zwei Geräte zugleich prüft
-- lokal/check-gleichzeitig-loeschen.sql.
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt gespeichert.
do $$
declare
    a uuid := gen_random_uuid();   -- löscht seine Gewohnheiten
    b uuid := gen_random_uuid();   -- im selben Haushalt, behält alles
    c uuid := gen_random_uuid();   -- hat nie zugestimmt
    h uuid := gen_random_uuid();
    habit uuid := gen_random_uuid();
    gone uuid := gen_random_uuid();
    b_habit uuid := gen_random_uuid();
    list uuid := gen_random_uuid();
    today date := (now() at time zone 'UTC')::date;
    done uuid;
    e bigint;
    seq bigint;
    code text;
    n integer;
    r text := '';
    outdated constant text := 'VH001 habit sync is off or outdated';
begin
    execute $f$
        create function pg_temp.expect_error(stmt text, expected text) returns text
        language plpgsql as $g$
        begin
            execute stmt;
            return 'false (keine Ausnahme)';
        exception when others then
            if sqlerrm like expected or sqlstate || ' ' || sqlerrm = expected then return 'true'; end if;
            return 'false (Meldung: ' || sqlstate || ' ' || sqlerrm || ')';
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
    -- Upsert wie die App: Gewohnheit mit Nummer.
    execute $f$
        create function pg_temp.put(habit uuid, epoch bigint) returns text language sql as $g$
            select format('insert into public.habits (id, name, sync_epoch) values (%L, %L, %s)
                on conflict (id) do update set name = excluded.name, sync_epoch = excluded.sync_epoch',
                habit, 'Lesen', epoch);
        $g$;
    $f$;
    execute $f$
        create function pg_temp.complete(habit uuid, day date, epoch bigint) returns text language sql as $g$
            select format('insert into public.habit_completions (id, habit_id, day, deleted_at, sync_epoch)
                values (%L, %L, %L, null, %s) on conflict (id) do update
                set deleted_at = excluded.deleted_at, sync_epoch = excluded.sync_epoch',
                private.habit_completion_id(habit, day), habit, day, epoch);
        $g$;
    $f$;

    insert into auth.users (id) values (a), (b), (c);
    done := private.habit_completion_id(habit, today);

    -- Ohne Zustimmung geht nichts hoch.
    perform pg_temp.as_user(a);
    r := r || ' | 1 ohne Zustimmung abgelehnt=' || pg_temp.expect_error(pg_temp.put(habit, 1), outdated);
    perform public.erase_habits();
    select count(*) into n from public.habit_sync;
    r := r || ' | 2 Loeschen ohne Zeile aendert nichts=' || (n = 0);
    r := r || ' | 3 Fassung noetig=' || pg_temp.expect_error('select public.enable_habit_sync(0)', 'consent version required');
    r := r || ' | 4 Fassung nicht leer=' || pg_temp.expect_error('select public.enable_habit_sync(null)', 'consent version required');
    e := public.enable_habit_sync(1);
    select count(*) into n from public.habit_sync
    where owner_id = a and epoch = 1 and consented_at is not null and consent_version = 1;
    r := r || ' | 5 Zustimmung festgehalten, Nummer 1=' || (e = 1 and n = 1);
    e := public.enable_habit_sync(2);
    select count(*) into n from public.habit_sync where consent_version = 2;
    r := r || ' | 6 erneut zustimmen behaelt die Nummer=' || (e = 1 and n = 1);

    -- Mit passender Nummer geht es, sonst nicht.
    execute pg_temp.put(habit, 1);
    execute pg_temp.put(gone, 1);
    execute pg_temp.complete(habit, today, 1);
    update public.habits set deleted_at = now(), sync_epoch = 1 where id = gone;
    set constraints all immediate;
    select (select count(*) from public.habits) + (select count(*) from public.habit_completions) into n;
    r := r || ' | 7 passende Nummer geht durch=' || (n = 3);
    r := r || ' | 8 Gewohnheit ohne Nummer abgelehnt=' || pg_temp.expect_error(
        'insert into public.habits (id, name) values (gen_random_uuid(), ''x'')', outdated);
    r := r || ' | 9 Abschluss ohne Nummer abgelehnt=' || pg_temp.expect_error(
        format('insert into public.habit_completions (id, habit_id, day) values (%L, %L, %L)',
               private.habit_completion_id(habit, today - 1), habit, today - 1), outdated);
    r := r || ' | 9a Aenderung ohne Nummer abgelehnt=' || pg_temp.expect_error(
        format('update public.habits set deleted_at = now() where id = %L', habit), outdated);
    r := r || ' | 9b Zuruecknehmen ohne Nummer abgelehnt=' || pg_temp.expect_error(
        format('update public.habit_completions set deleted_at = now() where id = %L', done), outdated);
    r := r || ' | 9c Upsert, der die Nummer nicht uebernimmt, abgelehnt=' || pg_temp.expect_error(
        format('insert into public.habits (id, name, sync_epoch) values (%L, ''x'', 1)
                on conflict (id) do update set name = excluded.name', habit), outdated);
    r := r || ' | 9d negative Nummer abgelehnt=' || pg_temp.expect_error(
        format('update public.habits set sync_epoch = -1 where id = %L', habit), outdated);
    execute pg_temp.put(habit, 1);
    select (select count(*) from public.habits where sync_epoch = 1)
         + (select count(*) from public.habit_completions where sync_epoch = 1) into n;
    r := r || ' | 9e gespeichert ist die Nummer selbst=' || (n = 3);
    r := r || ' | 10 falsche Nummer abgelehnt=' || pg_temp.expect_error(pg_temp.put(gen_random_uuid(), 2), outdated);

    -- Rechte an habit_sync und den Funktionen.
    r := r || ' | 11 Nummer nicht selbst aenderbar=' || pg_temp.expect_error(
        'update public.habit_sync set epoch = 9', 'permission denied for table habit_sync');
    r := r || ' | 12 Zeile nicht selbst anlegbar=' || pg_temp.expect_error(
        format('insert into public.habit_sync (owner_id) values (%L)', c), 'permission denied for table habit_sync');
    r := r || ' | 13 Zeile nicht selbst loeschbar=' || pg_temp.expect_error(
        'delete from public.habit_sync', 'permission denied for table habit_sync');
    perform pg_temp.as_user(c);
    select count(*) into n from public.habit_sync;
    r := r || ' | 14 Fremde sehen die Zustimmung nicht=' || (n = 0);
    perform pg_temp.as_user(c, true);
    r := r || ' | 15 anonyme Sitzung stimmt nicht zu=' || pg_temp.expect_error(
        'select public.enable_habit_sync(1)', 'account required');
    r := r || ' | 16 anonyme Sitzung loescht nicht=' || pg_temp.expect_error(
        'select public.erase_habits()', 'account required');
    perform pg_temp.as_super();
    perform set_config('role', 'anon', true);
    r := r || ' | 17 anon stimmt nicht zu=' || pg_temp.expect_error(
        'select public.enable_habit_sync(1)', 'permission denied for function enable_habit_sync');
    r := r || ' | 18 anon loescht nicht=' || pg_temp.expect_error(
        'select public.erase_habits()', 'permission denied for function erase_habits');
    r := r || ' | 19 anon liest nicht=' || pg_temp.expect_error(
        'select count(*) from public.habit_sync', 'permission denied for table habit_sync');
    perform pg_temp.as_super();
    select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where (s.nspname, p.proname) in (('private', 'lock_habit_sync'), ('private', 'mark_habit_epoch'),
                                     ('private', 'check_habit_epoch'), ('public', 'delete_account'),
                                     ('public', 'enable_habit_sync'), ('public', 'erase_habits'))
      and p.prosecdef and array_to_string(p.proconfig, ',') like '%search_path=""%';
    r := r || ' | 20 laufen als Besitzer mit festem Suchpfad=' || (n = 6);

    -- Haushalt mit B, der eigene Gewohnheiten hat; A hat dazu eine Liste.
    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    code := public.create_invitation(h);
    insert into public.todo_lists (id, name) values (list, 'Bleibt');
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);
    perform public.enable_habit_sync(1);
    execute pg_temp.put(b_habit, 1);
    execute pg_temp.complete(b_habit, today, 1);
    set constraints all immediate;

    -- Löschen.
    perform pg_temp.as_user(a);
    seq := public.scope_seq(a);
    perform public.erase_habits();
    set constraints all immediate;
    perform pg_temp.as_super();
    select (select count(*) from public.habits where owner_id = a)
         + (select count(*) from public.habit_completions where owner_id = a) into n;
    r := r || ' | 21 alles weg, auch geloescht Markiertes=' || (n = 0);
    select count(*) into n from public.habit_sync
    where owner_id = a and epoch = 2 and consented_at is null and consent_version is null;
    r := r || ' | 22 Nummer erhoeht, Zustimmung weg=' || (n = 1);
    select (select count(*) from public.habits where owner_id = b)
         + (select count(*) from public.habit_completions where owner_id = b)
         + (select count(*) from public.habit_sync where owner_id = b and epoch = 1 and consented_at is not null) into n;
    r := r || ' | 23 B behaelt alles=' || (n = 3);
    perform pg_temp.as_user(a);
    r := r || ' | 24 Zaehler unveraendert=' || (public.scope_seq(a) = seq);
    update public.todo_lists set name = 'Bleibt da' where id = list;
    select count(*) into n from public.todo_lists where id = list and change_seq > seq;
    r := r || ' | 25 Listen gehen weiter=' || (n = 1);
    perform public.erase_habits();
    select count(*) into n from public.habit_sync where epoch = 2;
    r := r || ' | 26 nochmal loeschen aendert nichts=' || (n = 1);

    -- Ein altes Gerät kommt nicht mehr durch.
    r := r || ' | 27 alte Nummer abgelehnt=' || pg_temp.expect_error(pg_temp.put(habit, 1), outdated);
    r := r || ' | 28 neue Nummer ohne Zustimmung abgelehnt=' || pg_temp.expect_error(pg_temp.put(habit, 2), outdated);

    -- Wieder einschalten: dieselben IDs gehen neu hoch, das alte Gerät bleibt draußen.
    e := public.enable_habit_sync(1);
    r := r || ' | 29 neue Zustimmung mit neuer Nummer=' || (e = 2);
    execute pg_temp.put(habit, 2);
    execute pg_temp.complete(habit, today, 2);
    set constraints all immediate;
    select count(*) into n from public.habits where id = habit and deleted_at is null and change_seq > seq;
    r := r || ' | 30 dieselbe Gewohnheit wieder da=' || (n = 1);
    r := r || ' | 31 altes Geraet laedt nichts hoch=' || pg_temp.expect_error(pg_temp.put(habit, 1), outdated);
    r := r || ' | 32 altes Geraet hakt nicht ab=' || pg_temp.expect_error(
        pg_temp.complete(habit, today - 1, 1), outdated);
    r := r || ' | 33 altes Geraet loescht nicht=' || pg_temp.expect_error(
        format('update public.habits set deleted_at = now(), sync_epoch = 1 where id = %L', habit), outdated);
    r := r || ' | 34 altes Geraet nimmt nicht zurueck=' || pg_temp.expect_error(
        format('update public.habit_completions set deleted_at = now(), sync_epoch = 1 where id = %L', done), outdated);
    update public.habit_completions set deleted_at = now(), sync_epoch = 2 where id = done;
    select count(*) into n from public.habit_completions where id = done and deleted_at is not null;
    r := r || ' | 35 zuruecknehmen mit passender Nummer=' || (n = 1);

    r := r || ' | 35a mit der alten Zeile ohne Nummer nicht loeschbar=' || pg_temp.expect_error(
        format('update public.habits set deleted_at = now() where id = %L', habit), outdated);

    -- Beim Wiedereinschalten hat ein Gerät die Gewohnheit noch: Mit
    -- ausdrücklichem null gilt sie wieder, sonst bleibt sie gelöscht.
    update public.habits set deleted_at = now(), sync_epoch = 2 where id = habit;
    execute pg_temp.put(habit, 2);
    select count(*) into n from public.habits where id = habit and deleted_at is not null;
    r := r || ' | 35b ohne Angabe bleibt sie geloescht=' || (n = 1);
    r := r || ' | 35c altes Geraet holt sie nicht zurueck=' || pg_temp.expect_error(
        format('update public.habits set deleted_at = null, sync_epoch = 1 where id = %L', habit), outdated);
    seq := public.scope_seq(a);
    insert into public.habits (id, name, deleted_at, changed_at, sync_epoch)
    values (habit, 'Lesen', null, '2026-12-01 08:00:00+00', 2)
    on conflict (id) do update set name = excluded.name, deleted_at = excluded.deleted_at,
        changed_at = excluded.changed_at, sync_epoch = excluded.sync_epoch;
    select count(*) into n from public.habits where id = habit and deleted_at is null and change_seq > seq;
    r := r || ' | 35d mit null gilt sie wieder, mit neuer Nummer=' || (n = 1);
    select count(*) into n from public.habits
    where id = habit and changed_at = '2026-12-01 08:00:00+00' and updated_at > changed_at;
    r := r || ' | 35e Zeitpunkt der Aenderung bleibt, wie das Geraet ihn nennt=' || (n = 1);

    -- Nächtliches Leeren läuft ohne angemeldete Person weiter, auch ohne Zustimmung.
    update public.habits set deleted_at = now(), sync_epoch = 2 where id = habit;
    update public.todo_lists set deleted_at = now() where id = list;
    perform pg_temp.as_super();
    update public.habit_sync set consented_at = null, consent_version = null where owner_id = a;
    perform private.purge_deleted(interval '0 seconds');
    select (select count(*) from public.habits where id = habit and name = '')
         + (select count(*) from public.todo_lists where id = list and name = '') into n;
    r := r || ' | 36 naechtliches Leeren laeuft=' || (n = 2);

    -- Zeilen ohne Eintrag in habit_sync darf es nicht geben; Löschen räumt sie trotzdem weg.
    insert into public.habits (id, owner_id, name) values (gen_random_uuid(), c, 'Uebrig');
    perform pg_temp.as_user(c);
    perform public.erase_habits();
    select (select count(*) from public.habits) + (select count(*) from public.habit_sync where epoch <> 2) into n;
    r := r || ' | 36a loescht auch ohne Eintrag=' || (n = 0);

    -- Konto löschen nimmt die Zustimmung mit.
    perform pg_temp.as_user(b);
    perform public.delete_account();
    set constraints all immediate;
    perform pg_temp.as_super();
    select (select count(*) from public.habit_sync where owner_id = b)
         + (select count(*) from public.habits where owner_id = b) into n;
    r := r || ' | 37 Konto loeschen entfernt auch die Zustimmung=' || (n = 0);

    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
