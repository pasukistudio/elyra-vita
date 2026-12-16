-- Prüft die Push-Mitteilungen (20261222100000): Geräte, Warteschlange und
-- das Abholen durch die Edge Function. Aufruf wie check-stage1.sql, nach
-- allen Dateien in supabase/migrations/. "ERGEBNIS fehlgeschlagen=0" heißt:
-- alle Punkte bestanden; nichts bleibt gespeichert. Den Aufruf über pg_net
-- prüft lokal/check-push-versand.sql.
--
-- Die Wartezeit wird nicht abgewartet: Die Prüfung setzt created_at in der
-- Warteschlange zurück.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer
    b uuid := gen_random_uuid();   -- Mitglied
    c uuid := gen_random_uuid();   -- Mitglied, tritt aus
    x uuid := gen_random_uuid();   -- nicht im Haushalt
    h uuid := gen_random_uuid();
    lst uuid := gen_random_uuid();
    lst2 uuid := gen_random_uuid();
    wash uuid := gen_random_uuid();
    dish uuid := gen_random_uuid();
    trash uuid := gen_random_uuid();
    walk uuid := gen_random_uuid();
    c1 uuid := gen_random_uuid();
    c2 uuid := gen_random_uuid();
    ta text := repeat('a1', 32);
    ta2 text := repeat('a2', 32);
    tb text := repeat('b1', 32);
    tc text := repeat('c1', 32);
    tx text := repeat('ee', 32);
    today date := current_date;
    claim jsonb;
    msg jsonb;
    code text;
    n integer;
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
        create function pg_temp.as_anon() returns void language plpgsql as $g$
        begin
            perform set_config('role', 'anon', true);
            perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
        end $g$;
    $f$;
    -- Abholen wie die Edge Function (service_role), danach wieder als postgres.
    execute $f$
        create function pg_temp.claim() returns jsonb language plpgsql as $g$
        declare result jsonb;
        begin
            perform set_config('role', 'service_role', true);
            perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
            result := public.push_claim();
            perform set_config('role', 'none', true);
            perform set_config('request.jwt.claims', '', true);
            return result;
        end $g$;
    $f$;
    -- Die Warteschlange altern lassen (nur noch nicht Gesendetes).
    execute $f$
        create function pg_temp.age(minutes integer) returns void language sql as $g$
            update private.push_outbox set created_at = created_at - make_interval(mins => minutes)
            where sent_at is null
        $g$;
    $f$;
    execute $f$
        create function pg_temp.alert_of(message jsonb, device text) returns boolean language sql as $g$
            select (d ->> 'alert')::boolean from jsonb_array_elements(message -> 'devices') d
            where d ->> 'token' = device
        $g$;
    $f$;

    insert into auth.users (id) values (a), (b), (c), (x);
    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Zuhause');
    insert into public.todo_lists (id, household_id, name, counts_points) values (lst, h, 'Wohnung', true);
    insert into public.todo_lists (id, household_id, name, counts_points) values (lst2, h, 'Garten', true);
    set constraints all immediate;
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);
    perform pg_temp.as_user(a);
    code := public.create_invitation(h);
    perform pg_temp.as_user(c);
    perform public.accept_invitation(code);
    perform pg_temp.as_user(b);
    insert into public.profiles (id, display_name) values (b, ' Bea ');
    perform pg_temp.as_user(a);
    insert into public.profiles (id, display_name) values (a, 'Anna');
    insert into public.todo_tasks
        (id, household_id, list_id, title, recurrence, cooldown_minutes, points, next_due) values
        (wash, h, lst, 'Waesche', 'on_demand', 30, 3, today),
        (dish, h, lst, 'Spuelen', 'on_demand', 30, 1, today),
        (trash, h, lst2, 'Muell', 'on_demand', 30, 2, today);
    insert into public.todo_tasks (id, household_id, list_id, title, recurrence, interval_days, points, next_due)
    values (walk, h, lst, 'Gassi', 'interval', 1, 2, today);
    set constraints all immediate;

    -- Geräte anmelden.
    perform public.register_push_device(upper(ta), 'production', true);
    perform public.register_push_device(ta2, 'sandbox', true);
    select count(*) into n from public.push_devices
    where user_id = a and ((token = ta and environment = 'production') or (token = ta2 and environment = 'sandbox'));
    r := r || ' | 1 Geraete angemeldet (klein geschrieben)=' || (n = 2);
    r := r || ' | 2 ungueltige Kennung=' || pg_temp.expect_error(
        'select public.register_push_device(''xyz'', ''production'', true)', 'invalid token');
    r := r || ' | 3 ungueltige Umgebung=' || pg_temp.expect_error(
        format('select public.register_push_device(%L, ''test'', true)', tb), 'invalid environment');
    perform pg_temp.as_user(b, true);
    r := r || ' | 4 anonyme Sitzung=' || pg_temp.expect_error(
        format('select public.register_push_device(%L, ''production'', true)', tb), 'account required');
    perform pg_temp.as_anon();
    r := r || ' | 5 anon meldet nichts an=' || pg_temp.expect_error(
        format('select public.register_push_device(%L, ''production'', true)', tb),
        'permission denied for function register_push_device');
    perform pg_temp.as_user(b);
    perform public.register_push_device(tb, 'production', true);
    perform pg_temp.as_user(c);
    perform public.register_push_device(tc, 'production', true);
    perform pg_temp.as_user(x);
    perform public.register_push_device(tx, 'production', true);
    -- Dasselbe Gerät, jetzt mit anderem Konto angemeldet.
    perform public.register_push_device(ta2, 'sandbox', true);
    perform pg_temp.as_super();
    r := r || ' | 6 Kennung wechselt das Konto=' ||
        ((select user_id from public.push_devices where token = ta2) = x);
    perform pg_temp.as_user(a);
    perform public.register_push_device(ta2, 'sandbox', true);
    select count(*) into n from public.push_devices;
    r := r || ' | 7 nur eigene Geraete sichtbar=' || (n = 2);
    r := r || ' | 8 nicht direkt einfuegen=' || pg_temp.expect_error(
        format('insert into public.push_devices (token, user_id, environment) values (%L, %L, ''production'')',
               repeat('dd', 32), a),
        'permission denied for table push_devices');
    r := r || ' | 9 nicht direkt aendern=' || pg_temp.expect_error(
        format('update public.push_devices set user_id = %L', a), 'permission denied for table push_devices');

    -- Höchstens zehn Geräte je Konto.
    perform pg_temp.as_user(x);
    for i in 1 .. 11 loop
        perform public.register_push_device(lpad(to_hex(i), 64, '0'), 'production', true);
    end loop;
    perform pg_temp.as_super();
    select count(*) into n from public.push_devices where user_id = x;
    r := r || ' | 10 hoechstens zehn Geraete=' ||
        (n = 10 and not exists (select 1 from public.push_devices where token = tx));

    -- Abmelden: auch ohne Anmeldung, nur mit der Kennung.
    perform pg_temp.as_anon();
    perform public.forget_push_device(upper(lpad(to_hex(1), 64, '0')));
    perform pg_temp.as_super();
    r := r || ' | 11 abmelden ohne Anmeldung=' ||
        not exists (select 1 from public.push_devices where token = lpad(to_hex(1), 64, '0'));

    -- Erledigen schreibt in die Warteschlange, Auslassen nicht.
    perform pg_temp.as_user(a);
    perform public.complete_task(c1, wash, today, today);
    perform public.skip_task(gen_random_uuid(), walk, today, today);
    perform pg_temp.as_super();
    select count(*) into n from private.push_outbox;
    r := r || ' | 12 Haken in der Warteschlange, Auslassen nicht=' ||
        (n = 1 and exists (select 1 from private.push_outbox where completion_id = c1 and user_id = a));

    -- Rechte.
    r := r || ' | 13 Abholen nur mit geheimem Schluessel=' ||
        (has_function_privilege('service_role', 'public.push_claim()', 'execute')
         and not has_function_privilege('authenticated', 'public.push_claim()', 'execute')
         and not has_function_privilege('anon', 'public.push_claim()', 'execute')
         and has_function_privilege('service_role', 'public.push_forget_tokens(text[])', 'execute')
         and not has_function_privilege('authenticated', 'public.push_forget_tokens(text[])', 'execute')
         and not has_function_privilege('anon', 'public.push_forget_tokens(text[])', 'execute')
         and not has_function_privilege('authenticated', 'private.push_dispatch()', 'execute')
         and not has_function_privilege('anon', 'private.push_dispatch()', 'execute')
         and not has_table_privilege('authenticated', 'private.push_outbox', 'select'));
    perform pg_temp.as_user(a);
    r := r || ' | 14 Mitglied holt nicht ab=' || pg_temp.expect_error(
        'select public.push_claim()', 'permission denied for function push_claim');
    perform pg_temp.as_super();

    -- Vor Ablauf der Wartezeit nichts.
    claim := pg_temp.claim();
    r := r || ' | 15 vor 2 Minuten nichts=' ||
        (claim = '[]'::jsonb and exists (select 1 from private.push_outbox where completion_id = c1 and sent_at is null));

    perform pg_temp.age(3);
    claim := pg_temp.claim();
    msg := claim -> 0;
    r := r || ' | 16 nach 2 Minuten eine Mitteilung=' ||
        (jsonb_array_length(claim) = 1
         and msg ->> 'user_name' = 'Anna' and msg ->> 'household_name' = 'Zuhause'
         and msg -> 'items' = jsonb_build_array(jsonb_build_object(
             'task', wash, 'day', today, 'title', 'Waesche', 'points', 3, 'list', 'Wohnung')));
    r := r || ' | 17 andere sichtbar, eigene Geraete still=' ||
        (pg_temp.alert_of(msg, tb) and pg_temp.alert_of(msg, tc)
         and not pg_temp.alert_of(msg, ta) and not pg_temp.alert_of(msg, ta2)
         and jsonb_array_length(msg -> 'devices') = 4);
    r := r || ' | 18 Fremde bekommen nichts=' ||
        not exists (select 1 from jsonb_array_elements(msg -> 'devices') d
                    join public.push_devices p on p.token = d ->> 'token' where p.user_id = x);
    claim := pg_temp.claim();
    r := r || ' | 19 nichts doppelt=' || (claim = '[]'::jsonb);

    -- In der Wartezeit zurückgenommen: nichts.
    perform pg_temp.as_user(a);
    perform public.complete_task(c2, dish, today, today);
    perform public.undo_completion(c2);
    perform pg_temp.as_super();
    perform pg_temp.age(3);
    claim := pg_temp.claim();
    r := r || ' | 20 zurueckgenommen meldet nichts=' ||
        (claim = '[]'::jsonb and exists (select 1 from private.push_outbox where completion_id = c2 and sent_at is not null));

    -- Mehrere kurz hintereinander: eine Mitteilung; jeder neue Haken verlängert.
    perform pg_temp.as_user(b);
    perform public.complete_task(gen_random_uuid(), wash, today, today);
    perform pg_temp.as_super();
    perform pg_temp.age(3);
    perform pg_temp.as_user(b);
    perform public.complete_task(gen_random_uuid(), trash, today, today);
    perform pg_temp.as_super();
    claim := pg_temp.claim();
    r := r || ' | 21 neuer Haken verlaengert die Wartezeit=' || (claim = '[]'::jsonb);
    perform pg_temp.as_user(a);
    perform public.complete_task(gen_random_uuid(), dish, today, today);
    perform pg_temp.as_super();
    perform pg_temp.age(3);
    claim := pg_temp.claim();
    select m into msg from jsonb_array_elements(claim) m where m ->> 'user_name' = 'Bea';
    r := r || ' | 22 je Person eine Mitteilung=' ||
        (jsonb_array_length(claim) = 2 and jsonb_array_length(msg -> 'items') = 2
         and msg -> 'items' -> 0 ->> 'title' = 'Waesche' and msg -> 'items' -> 1 ->> 'title' = 'Muell'
         and msg -> 'items' -> 1 ->> 'list' = 'Garten');
    r := r || ' | 23 Name ohne Leerzeichen, Anna sichtbar, Bea still=' ||
        (pg_temp.alert_of(msg, ta) and not pg_temp.alert_of(msg, tb));

    -- Lange Putzaktion: nach 10 Minuten trotzdem.
    perform pg_temp.as_user(b);
    perform public.complete_task(gen_random_uuid(), wash, today, today);
    perform pg_temp.as_super();
    perform pg_temp.age(11);
    perform pg_temp.as_user(b);
    perform public.complete_task(gen_random_uuid(), dish, today, today);
    perform pg_temp.as_super();
    claim := pg_temp.claim();
    r := r || ' | 24 nach 10 Minuten trotz neuer Haken=' ||
        (jsonb_array_length(claim) = 1 and jsonb_array_length(claim -> 0 -> 'items') = 2);

    -- Zu alt (Funktion lange nicht erreichbar): verworfen, nicht verspätet.
    perform pg_temp.as_user(b);
    perform public.complete_task(gen_random_uuid(), wash, today, today);
    perform pg_temp.as_super();
    perform pg_temp.age(61);
    claim := pg_temp.claim();
    r := r || ' | 25 nach einer Stunde verworfen=' ||
        (claim = '[]'::jsonb and not exists (select 1 from private.push_outbox where sent_at is null));

    -- Einstellung aus: nur noch still.
    perform pg_temp.as_user(a);
    perform public.register_push_device(ta, 'production', false);
    perform pg_temp.as_user(b);
    perform public.complete_task(gen_random_uuid(), wash, today, today);
    perform pg_temp.as_super();
    perform pg_temp.age(3);
    msg := pg_temp.claim() -> 0;
    r := r || ' | 26 abgeschaltet: still=' ||
        (not pg_temp.alert_of(msg, ta) and pg_temp.alert_of(msg, ta2) and pg_temp.alert_of(msg, tc));

    -- Ausgetreten: bekommt nichts mehr und wird nicht mehr genannt.
    perform pg_temp.as_user(c);
    perform public.complete_task(gen_random_uuid(), wash, today, today);
    delete from public.household_members where household_id = h and user_id = c;
    perform pg_temp.as_user(b);
    perform public.complete_task(gen_random_uuid(), dish, today, today);
    perform pg_temp.as_super();
    perform pg_temp.age(3);
    claim := pg_temp.claim();
    select m into msg from jsonb_array_elements(claim) m where m ->> 'user_name' = 'Bea';
    r := r || ' | 27 Ausgetretene bekommen nichts=' ||
        (pg_temp.alert_of(msg, tc) is null and jsonb_array_length(msg -> 'devices') = 3);
    select m into msg from jsonb_array_elements(claim) m where m ->> 'user_name' = '';
    r := r || ' | 28 Haken von Ausgetretenen nur still=' ||
        (jsonb_array_length(claim) = 2
         and not exists (select 1 from jsonb_array_elements(msg -> 'devices') d where (d ->> 'alert')::boolean));

    -- Ungültige Kennungen entfernen (nur service_role).
    perform set_config('role', 'service_role', true);
    n := public.push_forget_tokens(array[tc, repeat('ff', 32)]);
    perform pg_temp.as_super();
    r := r || ' | 29 ungueltige Kennungen entfernt=' ||
        (n = 1 and not exists (select 1 from public.push_devices where token = tc));

    -- Konto gelöscht: Geräte weg, offene Haken ohne Person und nur still.
    perform pg_temp.as_user(b);
    perform public.complete_task(gen_random_uuid(), wash, today, today);
    perform public.delete_account();
    perform pg_temp.as_super();
    r := r || ' | 30 Konto geloescht: Geraete weg=' ||
        not exists (select 1 from public.push_devices where user_id = b or token = tb);
    perform pg_temp.age(3);
    claim := pg_temp.claim();
    r := r || ' | 31 Haken eines geloeschten Kontos nur still=' ||
        (jsonb_array_length(claim) = 1 and claim -> 0 ->> 'user_name' = ''
         and not exists (select 1 from jsonb_array_elements(claim -> 0 -> 'devices') d
                         where (d ->> 'alert')::boolean));

    -- Haushalt gelöscht: Warteschlange leer.
    perform pg_temp.as_user(a);
    perform public.complete_task(gen_random_uuid(), wash, today, today);
    delete from public.households where id = h;
    perform pg_temp.as_super();
    r := r || ' | 32 Haushalt geloescht: Warteschlange leer=' ||
        not exists (select 1 from private.push_outbox where household_id = h);

    -- Lange nicht gemeldete Geräte fallen weg.
    update public.push_devices set updated_at = now() - interval '91 days' where token = ta;
    perform pg_temp.claim();
    r := r || ' | 33 nach 90 Tagen ohne Meldung entfernt=' ||
        (not exists (select 1 from public.push_devices where token = ta)
         and exists (select 1 from public.push_devices where token = ta2));

    r := r || ' | 34 laufen als Besitzer mit festem Suchpfad=' ||
        (select bool_and(p.prosecdef and p.proconfig @> array['search_path=""'])
         from pg_proc p where p.oid in (
             'public.register_push_device(text, text, boolean)'::regprocedure,
             'public.forget_push_device(text)'::regprocedure,
             'public.push_claim()'::regprocedure,
             'public.push_forget_tokens(text[])'::regprocedure,
             'private.push_dispatch()'::regprocedure,
             'private.queue_completion_push()'::regprocedure));

    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
