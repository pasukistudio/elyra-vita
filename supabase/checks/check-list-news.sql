-- Prüft die Mitteilungen über Neues auf geteilten Einkaufslisten
-- (20261227100000): Ereignisse, Empfänger, Wartezeiten, Sperre, Einstellung
-- und Rechte. Aufruf wie check-stage1.sql, nach allen Dateien in
-- supabase/migrations/. "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte
-- bestanden; nichts bleibt gespeichert. Zwei gleichzeitige Abholungen prüft
-- lokal/check-list-news-gleichzeitig.sql.
--
-- Die Wartezeiten werden nicht abgewartet: pg_temp.pass() schiebt alle
-- gespeicherten Zeitpunkte in die Vergangenheit.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer
    b uuid := gen_random_uuid();   -- Mitglied
    c uuid := gen_random_uuid();   -- Mitglied
    d uuid := gen_random_uuid();   -- tritt später bei
    x uuid := gen_random_uuid();   -- nicht im Haushalt
    h uuid := gen_random_uuid();
    h2 uuid := gen_random_uuid();  -- zweiter Haushalt von a und b
    lst uuid := gen_random_uuid();
    lst2 uuid := gen_random_uuid();
    own uuid := gen_random_uuid();
    i1 uuid := gen_random_uuid();
    i2 uuid := gen_random_uuid();
    ta text := repeat('a1', 32);
    tb text := repeat('b1', 32);
    tb2 text := repeat('b2', 32);
    tc text := repeat('c1', 32);
    tx text := repeat('ee', 32);
    claim jsonb;
    code text;
    token text;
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
            result := public.list_news_claim();
            perform pg_temp.as_super();
            return result;
        end $g$;
    $f$;
    -- Zeit vergehen lassen.
    execute $f$
        create function pg_temp.pass(minutes integer) returns void language plpgsql as $g$
        declare i interval := make_interval(mins => minutes);
        begin
            perform pg_temp.as_super();
            update private.list_news set created_at = created_at - i;
            update private.list_notice set notified_at = notified_at - i, seen_at = seen_at - i;
            update public.push_preferences set updated_at = updated_at - i;
            update public.household_members set created_at = created_at - i;
        end $g$;
    $f$;
    -- Artikel anlegen wie die App: im eigenen Namen, als Upsert.
    execute $f$
        create function pg_temp.add(who uuid, home uuid, list uuid, item uuid default gen_random_uuid(),
            done boolean default false) returns void language plpgsql as $g$
        begin
            perform pg_temp.as_user(who);
            insert into public.shopping_list_items (id, owner_id, household_id, list_id, name, is_completed)
            values (item, who, home, list, 'Geheime Milch', done)
            on conflict (id) do update set name = excluded.name, is_completed = excluded.is_completed;
            set constraints all immediate;
            perform pg_temp.as_super();
        end $g$;
    $f$;
    -- Die Mitteilung an dieses Gerät, sonst null.
    execute $f$
        create function pg_temp.for_device(claim jsonb, device text) returns jsonb language sql as $g$
            select m from jsonb_array_elements(claim) m
            where m -> 'devices' @> jsonb_build_array(jsonb_build_object('token', device))
        $g$;
    $f$;

    insert into auth.users (id) values (a), (b), (c), (d), (x);
    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Zuhause');
    insert into public.households (id, name) values (h2, 'Ferien');
    insert into public.shopping_lists (id, household_id, name) values (lst, h, 'Supermarkt'), (lst2, h2, 'Hofladen');
    insert into public.shopping_lists (id, name) values (own, 'Nur ich');
    insert into public.profiles (id, display_name) values (a, ' Anna ');
    set constraints all immediate;

    -- Allein im Haushalt: nichts zu merken.
    perform pg_temp.add(a, h, lst);
    r := r || ' | 1 allein im Haushalt kein Ereignis=' || not exists (select 1 from private.list_news);

    perform pg_temp.as_user(a);
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);
    insert into public.profiles (id, display_name) values (b, 'Bea');
    perform pg_temp.as_user(a);
    code := public.create_invitation(h);
    perform pg_temp.as_user(c);
    perform public.accept_invitation(code);
    perform pg_temp.as_user(a);
    code := public.create_invitation(h2);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);
    -- Ein Beitritt liegt sonst zur selben Zeit wie die Einträge dieser Prüfung.
    perform pg_temp.pass(1);

    -- Geräte: c hat eine ältere App-Version (drei Angaben).
    perform pg_temp.as_user(a);
    perform public.register_push_device(ta, 'production', true, array['list_news']);
    perform pg_temp.as_user(b);
    perform public.register_push_device(tb, 'production', false, array['list_news', 'list_news', 'Un Sinn', null]);
    perform public.register_push_device(tb2, 'sandbox', true);
    perform pg_temp.as_user(c);
    perform public.register_push_device(tc, 'production', true);
    perform pg_temp.as_user(x);
    perform public.register_push_device(tx, 'production', true, array['list_news']);
    perform pg_temp.as_super();
    r := r || ' | 2 Arten gespeichert, Unsinn nicht=' ||
        ((select features from public.push_devices where push_devices.token = tb) = array['list_news']
         and (select features from public.push_devices where push_devices.token = tc) = '{}');

    -- Was ein Ereignis ist.
    perform pg_temp.add(a, null, own);
    perform pg_temp.add(a, h, lst, done => true);
    r := r || ' | 3 persoenliche und erledigte Eintraege nicht=' || not exists (select 1 from private.list_news);
    perform pg_temp.add(a, h, lst, i1);
    r := r || ' | 4 neuer Eintrag mit Autor=' ||
        ((select count(*) from private.list_news) = 1
         and exists (select 1 from private.list_news where item_id = i1 and author_id = a and household_id = h));
    delete from private.list_news;
    perform pg_temp.add(b, h, lst, i2);
    delete from private.list_news;
    perform pg_temp.as_user(b);
    insert into public.shopping_list_items (id, owner_id, household_id, list_id, name)
    values (i2, b, h, lst, 'Anders')
    on conflict (id) do update set name = excluded.name, sort_order = 7;
    update public.shopping_list_items set is_completed = true where id = i2;
    update public.shopping_list_items set is_completed = false where id = i2;
    perform pg_temp.as_super();
    r := r || ' | 5 Upsert, Abhaken, Sortieren nicht=' || not exists (select 1 from private.list_news);
    perform pg_temp.as_user(b);
    r := r || ' | 6 nicht im Namen anderer=' || pg_temp.expect_error(
        format('insert into public.shopping_list_items (id, owner_id, household_id, list_id, name)
                values (gen_random_uuid(), %L, %L, %L, ''x'')', a, h, lst),
        'rows can only be created for yourself');

    -- Wartezeit. Die Zeile von eben gibt es noch, deshalb erst entfernen.
    perform pg_temp.as_super();
    delete from public.shopping_list_items where id = i1;
    perform pg_temp.add(a, h, lst, i1);
    perform pg_temp.pass(1);
    r := r || ' | 7 vor 2 Minuten nichts=' || (pg_temp.claim() = '[]'::jsonb and not private.push_ready());
    perform pg_temp.pass(2);
    r := r || ' | 8 Cron sieht es=' || private.push_ready();
    claim := pg_temp.claim();
    r := r || ' | 9 nach 2 Minuten, nur an b mit passendem Geraet=' ||
        (claim = jsonb_build_array(jsonb_build_object(
            'household', h, 'area', 'shopping', 'authors', jsonb_build_array('Anna'), 'expires_in', 14400,
            'devices', jsonb_build_array(jsonb_build_object('token', tb, 'environment', 'production')))));
    r := r || ' | 10 nie Artikel oder Listenname=' ||
        (claim::text not like '%Milch%' and claim::text not like '%Supermarkt%');
    r := r || ' | 11 nichts doppelt=' || (pg_temp.claim() = '[]'::jsonb and not private.push_ready());

    -- Sperre ohne Ansehen: 3 Stunden, und nur bei Neuem.
    perform pg_temp.pass(20);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(10);
    r := r || ' | 12 ungesehen: nach 30 Minuten nichts=' || (pg_temp.claim() = '[]'::jsonb);
    perform pg_temp.pass(149);
    r := r || ' | 13 ungesehen: nach 2:59 nichts=' || (pg_temp.claim() = '[]'::jsonb);
    perform pg_temp.pass(1);
    r := r || ' | 14 ungesehen: nach 3 Stunden=' || (pg_temp.for_device(pg_temp.claim(), tb) is not null);
    perform pg_temp.pass(181);
    r := r || ' | 15 ohne Neues nie wieder=' || (pg_temp.claim() = '[]'::jsonb);

    -- Angesehen: Sperre endet, aber mindestens 15 Minuten.
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(3);
    r := r || ' | 16 nach langer Pause wieder nach 2 Minuten=' ||
        (pg_temp.for_device(pg_temp.claim(), tb) is not null);
    perform pg_temp.pass(1);
    perform pg_temp.as_user(b);
    perform public.mark_list_seen(h, 'shopping', 0);
    perform pg_temp.pass(1);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(12);
    r := r || ' | 17 angesehen: nach 14 Minuten nichts=' || (pg_temp.claim() = '[]'::jsonb);
    perform pg_temp.pass(1);
    r := r || ' | 18 angesehen: nach 15 Minuten=' || (pg_temp.for_device(pg_temp.claim(), tb) is not null);

    -- Schon gesehen, bevor die Mitteilung dran war.
    perform pg_temp.pass(200);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(1);
    perform pg_temp.as_user(b);
    perform public.mark_list_seen(h, 'shopping', 0);
    perform pg_temp.pass(10);
    r := r || ' | 19 schon Gesehenes meldet nichts=' || (pg_temp.claim() = '[]'::jsonb);

    -- Der gezeigte Stand ist älter als der Eintrag: nicht gesehen. Ein älterer
    -- Stand nimmt einen neueren nicht zurück.
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(1);
    perform pg_temp.as_user(b);
    perform public.mark_list_seen(h, 'shopping', 90);
    perform pg_temp.pass(2);
    r := r || ' | 19a aelterer Stand gilt nicht als gesehen=' ||
        (pg_temp.for_device(pg_temp.claim(), tb) is not null);
    perform pg_temp.pass(1);
    perform pg_temp.as_user(b);
    perform public.mark_list_seen(h, 'shopping', 0);
    perform public.mark_list_seen(h, 'shopping', 600);
    perform pg_temp.as_super();
    r := r || ' | 19b Ansehen geht nicht zurueck=' ||
        ((select seen_at from private.list_notice where user_id = b and household_id = h) = now());
    perform pg_temp.pass(200);

    -- Jeder neue Eintrag verlängert, höchstens bis 5 Minuten.
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(1);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(1);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(1);
    r := r || ' | 20 neuer Eintrag verlaengert=' || (pg_temp.claim() = '[]'::jsonb);
    perform pg_temp.pass(0);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(1);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(1);
    perform pg_temp.add(a, h, lst);
    claim := pg_temp.claim();
    r := r || ' | 21 spaetestens nach 5 Minuten, eine Mitteilung=' ||
        (jsonb_array_length(claim) = 1 and claim -> 0 -> 'authors' = '["Anna"]'::jsonb);

    -- Mehrere Autoren: jede Person bekommt nur die anderen genannt.
    perform pg_temp.pass(200);
    perform pg_temp.as_user(c);
    perform public.register_push_device(tc, 'production', true, array['list_news']);
    perform pg_temp.add(c, h, lst);
    perform pg_temp.pass(1);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(3);
    claim := pg_temp.claim();
    r := r || ' | 22 mehrere Autoren, ohne Namen leer, sich selbst nicht=' ||
        (pg_temp.for_device(claim, ta) -> 'authors' = '[""]'::jsonb
         and pg_temp.for_device(claim, tb) -> 'authors' = '["", "Anna"]'::jsonb
         and pg_temp.for_device(claim, tc) -> 'authors' = '["Anna"]'::jsonb
         and pg_temp.for_device(claim, tx) is null);

    -- Je Haushalt eine eigene Sperre.
    perform pg_temp.pass(5);
    perform pg_temp.add(a, h2, lst2);
    perform pg_temp.pass(3);
    claim := pg_temp.claim();
    r := r || ' | 23 anderer Haushalt eigene Sperre=' ||
        (jsonb_array_length(claim) = 1 and claim -> 0 ->> 'household' = h2::text);

    -- Vor dem Versand weggefallen.
    perform pg_temp.pass(200);
    i1 := gen_random_uuid();
    i2 := gen_random_uuid();
    perform pg_temp.add(a, h, lst, i1);
    perform pg_temp.add(a, h, lst, i2);
    perform pg_temp.as_user(b);
    update public.shopping_list_items set deleted_at = now() where id = i1;
    update public.shopping_list_items set is_completed = true where id = i2;
    perform pg_temp.pass(6);
    r := r || ' | 24 geloescht und abgehakt melden nichts=' || (pg_temp.claim() = '[]'::jsonb);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(3);
    update public.shopping_lists set is_archived = true where id = lst;
    r := r || ' | 25 archivierte Liste nicht=' || (pg_temp.claim() = '[]'::jsonb);
    update public.shopping_lists set is_archived = false where id = lst;
    r := r || ' | 26 Weggefallenes verbraucht die Sperre nicht=' ||
        (pg_temp.for_device(pg_temp.claim(), tb) is not null);

    -- Einstellung je Person.
    perform pg_temp.pass(200);
    perform pg_temp.as_user(b);
    perform public.set_push_preference('shopping', false);
    perform pg_temp.pass(1);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(3);
    claim := pg_temp.claim();
    r := r || ' | 27 abgeschaltet: b nichts, c schon=' ||
        (pg_temp.for_device(claim, tb) is null and pg_temp.for_device(claim, tc) is not null);
    perform pg_temp.as_user(b);
    perform public.set_push_preference('shopping', true);
    claim := pg_temp.claim();
    r := r || ' | 28 Wiedereinschalten meldet Altes nicht nach=' ||
        (claim = '[]'::jsonb
         and (select count(*) from public.push_preferences where user_id = b and enabled) = 1);
    perform pg_temp.as_user(b);
    r := r || ' | 29 unbekannter Bereich=' || pg_temp.expect_error(
        'select public.set_push_preference(''habits'', true)', 'unknown area');
    perform pg_temp.as_user(a);
    select count(*) into n from public.push_preferences;
    r := r || ' | 30 fremde Einstellung unsichtbar=' || (n = 0);
    r := r || ' | 31 Einstellung nicht direkt schreiben=' || pg_temp.expect_error(
        format('insert into public.push_preferences (user_id, area, enabled) values (%L, ''shopping'', false)', a),
        'permission denied for table push_preferences');

    -- Ansehen melden.
    perform pg_temp.as_user(x);
    r := r || ' | 32 Fremde melden kein Ansehen=' || pg_temp.expect_error(
        format('select public.mark_list_seen(%L, ''shopping'', 0)', h), 'not a member of this household');
    perform pg_temp.as_user(b, true);
    r := r || ' | 33 anonyme Sitzung nicht=' || pg_temp.expect_error(
        format('select public.mark_list_seen(%L, ''shopping'', 0)', h), 'account required');

    -- Wer später beitritt, erfährt nichts von vorher.
    perform pg_temp.pass(200);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(3);
    perform pg_temp.as_user(a);
    code := public.create_invitation(h);
    perform pg_temp.as_user(d);
    perform public.accept_invitation(code);
    perform public.register_push_device(repeat('d1', 32), 'production', true, array['list_news']);
    perform pg_temp.as_super();
    claim := pg_temp.claim();
    r := r || ' | 34 Neue erfahren nichts von vorher=' ||
        (pg_temp.for_device(claim, repeat('d1', 32)) is null and pg_temp.for_device(claim, tb) is not null);

    -- Home Assistant: Autor ist, wer den Zugang ausgestellt hat.
    delete from private.list_news;
    perform pg_temp.pass(200);
    token := private.issue_ha_token(a, lst);
    perform pg_temp.as_anon();
    perform public.ha_shopping_add(token, 'Hafer');
    perform public.ha_shopping_add(token, 'Hafer');
    perform pg_temp.as_super();
    r := r || ' | 35 Home Assistant: ein Ereignis der ausstellenden Person=' ||
        ((select count(*) from private.list_news) = 1
         and exists (select 1 from private.list_news where author_id = a));

    -- Autor tritt aus: nichts mehr zu melden, auch die eigene Sperre ist weg.
    delete from private.list_news;
    perform pg_temp.add(c, h, lst);
    perform pg_temp.as_user(c);
    delete from public.household_members where household_id = h and user_id = c;
    perform pg_temp.pass(3);
    r := r || ' | 36 Ausgetretene: weder Autor noch Empfaenger=' ||
        (pg_temp.claim() = '[]'::jsonb and not exists (select 1 from private.list_news)
         and not exists (select 1 from private.list_notice where user_id = c));

    -- Zu alt, und Aufräumen nach zwei Tagen.
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(241);
    r := r || ' | 37 nach 4 Stunden nicht mehr=' || (pg_temp.claim() = '[]'::jsonb);
    perform pg_temp.pass(47 * 60);
    n := private.purge_list_news();
    r := r || ' | 38 nach zwei Tagen geloescht=' || (n = 1 and not exists (select 1 from private.list_news));

    -- Ältere App auf demselben Gerät: nichts Neues mehr.
    perform pg_temp.as_user(b);
    perform public.register_push_device(tb, 'production', true);
    perform pg_temp.add(a, h, lst);
    perform pg_temp.pass(3);
    claim := pg_temp.claim();
    r := r || ' | 39 aeltere App-Version bekommt nichts=' || (pg_temp.for_device(claim, tb) is null);

    -- Rechte.
    r := r || ' | 40 Rechte eng=' ||
        (has_function_privilege('service_role', 'public.list_news_claim()', 'execute')
         and not has_function_privilege('authenticated', 'public.list_news_claim()', 'execute')
         and not has_function_privilege('anon', 'public.list_news_claim()', 'execute')
         and not has_function_privilege('anon', 'public.mark_list_seen(uuid, text, integer)', 'execute')
         and not has_function_privilege('anon', 'public.set_push_preference(text, boolean)', 'execute')
         and not has_function_privilege('anon', 'public.register_push_device(text, text, boolean, text[])', 'execute')
         and not has_function_privilege('anon', 'public.register_push_device(text, text, boolean)', 'execute')
         and not has_function_privilege('authenticated', 'private.list_news_due()', 'execute')
         and not has_function_privilege('authenticated', 'private.purge_list_news()', 'execute')
         and not has_table_privilege('authenticated', 'private.list_news', 'select')
         and not has_table_privilege('authenticated', 'private.list_notice', 'select')
         and not has_table_privilege('anon', 'public.push_preferences', 'select')
         and not has_table_privilege('authenticated', 'public.push_preferences', 'insert, update, delete'));
    r := r || ' | 41 RLS an=' ||
        (select bool_and(relrowsecurity) from pg_class where oid in (
            'private.list_news'::regclass, 'private.list_notice'::regclass, 'public.push_preferences'::regclass));
    r := r || ' | 42 laufen als Besitzer mit festem Suchpfad=' ||
        (select bool_and(p.prosecdef and p.proconfig @> array['search_path=""'])
         from pg_proc p where p.oid in (
             'public.register_push_device(text, text, boolean)'::regprocedure,
             'public.register_push_device(text, text, boolean, text[])'::regprocedure,
             'public.set_push_preference(text, boolean)'::regprocedure,
             'public.mark_list_seen(uuid, text, integer)'::regprocedure,
             'public.list_news_claim()'::regprocedure,
             'private.list_news_due()'::regprocedure,
             'private.queue_shopping_news()'::regprocedure));

    -- Konto und Haushalt gelöscht: nichts bleibt.
    perform pg_temp.as_user(b);
    perform public.mark_list_seen(h, 'shopping', 0);
    perform pg_temp.add(b, h, lst);
    perform pg_temp.as_user(b);
    perform public.delete_account();
    perform pg_temp.as_super();
    r := r || ' | 43 Konto geloescht=' ||
        (not exists (select 1 from private.list_news where author_id = b)
         and not exists (select 1 from private.list_notice where user_id = b)
         and not exists (select 1 from public.push_preferences where user_id = b));
    perform pg_temp.add(a, h, lst);
    perform pg_temp.as_user(a);
    delete from public.households where id = h;
    perform pg_temp.as_super();
    r := r || ' | 44 Haushalt geloescht=' ||
        (not exists (select 1 from private.list_news where household_id = h)
         and not exists (select 1 from private.list_notice where household_id = h));

    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
