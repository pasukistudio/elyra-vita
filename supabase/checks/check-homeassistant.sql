-- Prüft den Zugang für Home Assistant (Issue #155) mit erfundenen Nutzern.
-- Aufruf wie check-stage1.sql, nach allen Dateien in supabase/migrations/
-- (lokal: sh supabase/checks/lokal/pruefen.sh).
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt gespeichert.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzerin des Haushalts
    b uuid := gen_random_uuid();   -- Mitglied, tritt später aus
    x uuid := gen_random_uuid();   -- Fremder
    h uuid := gen_random_uuid();
    own_list uuid := gen_random_uuid();     -- persönlich, von A
    shared_list uuid := gen_random_uuid();  -- im Haushalt
    gone_list uuid := gen_random_uuid();    -- wird gelöscht
    move_list uuid := gen_random_uuid();    -- wird geteilt
    full_list uuid := gen_random_uuid();    -- 300 Einträge
    x_list uuid := gen_random_uuid();
    x_item uuid := gen_random_uuid();
    ta text;      -- A, persönliche Liste
    tb text;      -- B, gemeinsame Liste
    tg text;      -- A, Liste wird gelöscht
    tm text;      -- A, Liste wird geteilt
    tf text;      -- A, volle Liste
    tr text;      -- A, Ratenbegrenzung
    ta_id uuid;
    tb_id uuid;
    code text;
    res jsonb;
    banana uuid;
    milk uuid;
    shared_item uuid;
    seq_before bigint;
    n integer;
    s text;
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
    -- Wie expect_error, prüft zusätzlich den Code (er wird zum HTTP-Status).
    execute $f$
        create function pg_temp.expect_code(stmt text, expected_code text, expected text) returns text
        language plpgsql as $g$
        begin
            execute stmt;
            return 'false (keine Ausnahme)';
        exception when others then
            if sqlstate = expected_code and sqlerrm = expected then return 'true'; end if;
            return 'false (' || sqlstate || ': ' || sqlerrm || ')';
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
    -- So ruft Home Assistant auf: öffentlicher Schlüssel, Rolle anon.
    execute $f$
        create function pg_temp.as_anon() returns void language plpgsql as $g$
        begin
            perform set_config('role', 'anon', true);
            perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
        end $g$;
    $f$;

    insert into auth.users (id) values (a), (b), (x);

    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    insert into public.shopping_lists (id, name) values
        (own_list, 'Einkauf'), (gone_list, 'Alt'), (move_list, 'Markt'), (full_list, 'Voll');
    insert into public.shopping_lists (id, household_id, name) values (shared_list, h, 'Gemeinsam');
    insert into public.shopping_list_items (id, list_id, name)
    select gen_random_uuid(), full_list, 'Artikel ' || g from generate_series(1, 300) g;
    set constraints all immediate;
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);
    perform pg_temp.as_user(x);
    insert into public.shopping_lists (id, name) values (x_list, 'Fremd');
    insert into public.shopping_list_items (id, list_id, name) values (x_item, x_list, 'Geheim');
    set constraints all immediate;

    ------------------------------------------------------------------------
    -- Ausstellen
    perform pg_temp.as_user(a);
    ta := public.create_ha_token(own_list);
    tg := public.create_ha_token(gone_list, 'Alt');
    tm := public.create_ha_token(move_list);
    tf := public.create_ha_token(full_list);
    tr := public.create_ha_token(own_list, 'Rate');
    r := r || ' | 1 Tokenformat=' || (ta ~ '^evha_[0-9a-f]{64}$' and ta <> tr);
    select id into ta_id from public.list_ha_tokens() where label = 'Home Assistant' and list_id = own_list;
    r := r || ' | 2 eigene Tokens sichtbar=' || (ta_id is not null
        and (select count(*) from public.list_ha_tokens()) = 5);

    perform pg_temp.as_user(b);
    tb := public.create_ha_token(shared_list, 'Küche');
    select id into tb_id from public.list_ha_tokens();
    r := r || ' | 3 B sieht nur den eigenen Token=' || ((select count(*) from public.list_ha_tokens()) = 1);
    r := r || ' | 4 B kein Token fuer persoenliche Liste von A=' || pg_temp.expect_error(
        format('select public.create_ha_token(%L)', own_list), 'list not found');

    perform pg_temp.as_user(x);
    r := r || ' | 5 Fremder kein Token fuer gemeinsame Liste=' || pg_temp.expect_error(
        format('select public.create_ha_token(%L)', shared_list), 'list not found');
    r := r || ' | 6 Bezeichnung begrenzt=' || pg_temp.expect_error(
        format('select public.create_ha_token(%L, %L)', x_list, repeat('x', 61)), 'invalid label');
    perform pg_temp.as_user(x, true);
    r := r || ' | 7 anonyme Sitzung stellt nichts aus=' || pg_temp.expect_error(
        format('select public.create_ha_token(%L)', x_list), 'account required');

    perform pg_temp.as_super();
    select count(*) into n from private.ha_tokens
    where token_hash = encode(sha256(convert_to(ta, 'UTF8')), 'hex');
    r := r || ' | 8 nur der Hash gespeichert=' || (n = 1 and not exists (
        select 1 from private.ha_tokens t where t::text like '%' || ta || '%'));

    -- Ausstellen im SQL-Editor (Rolle postgres) mit ausdrücklicher Person.
    s := private.issue_ha_token(a, own_list, 'SQL-Editor');
    r := r || ' | 9 Ausstellen im SQL-Editor=' || (s ~ '^evha_');
    r := r || ' | 10 SQL-Editor prueft Zugehoerigkeit=' || pg_temp.expect_error(
        format('select private.issue_ha_token(%L, %L)', x, own_list), 'list not found');

    ------------------------------------------------------------------------
    -- Home Assistant: lesen, hinzufügen, abhaken, umbenennen, löschen
    perform pg_temp.as_anon();
    res := public.ha_shopping_list(ta);
    r := r || ' | 11 Liste lesen=' || (res #>> '{list,name}' = 'Einkauf'
        and jsonb_array_length(res -> 'items') = 0 and (res #>> '{list,shared}')::boolean = false);

    res := public.ha_shopping_add(ta, '  Bananen ');
    banana := (res ->> 'id')::uuid;
    r := r || ' | 12 hinzufuegen=' || (res ->> 'name' = 'Bananen' and res ->> 'unit' = 'Stück'
        and (res ->> 'quantity')::numeric = 1 and (res ->> 'sort_order')::int = 0
        and (res ->> 'merged')::boolean = false);
    res := public.ha_shopping_add(ta, 'bananen');
    r := r || ' | 13 gleicher Artikel erhoeht die Menge=' || ((res ->> 'id')::uuid = banana
        and (res ->> 'quantity')::numeric = 2 and (res ->> 'merged')::boolean);
    res := public.ha_shopping_add(ta, 'Äpfel');
    res := public.ha_shopping_add(ta, 'apfel!');
    r := r || ' | 14 Schluessel wie in der App (Umlaute, Satzzeichen)=' || ((res ->> 'merged')::boolean
        and (res ->> 'quantity')::numeric = 2);
    res := public.ha_shopping_add(ta, 'Milch', 'laktosefrei');
    milk := (res ->> 'id')::uuid;
    r := r || ' | 15 Notiz und Position=' || (res ->> 'note' = 'laktosefrei' and (res ->> 'sort_order')::int = 2);

    res := public.ha_shopping_update(ta, milk, completed => true);
    r := r || ' | 16 abhaken setzt Zeitpunkt=' || ((res ->> 'is_completed')::boolean and res ->> 'completed_at' is not null);
    res := public.ha_shopping_update(ta, milk, item_name => 'Hafermilch', item_note => '');
    r := r || ' | 17 umbenennen, Notiz leeren=' || (res ->> 'name' = 'Hafermilch' and res ->> 'note' = ''
        and (res ->> 'is_completed')::boolean);
    res := public.ha_shopping_update(ta, milk, completed => false);
    r := r || ' | 18 zuruecknehmen leert Zeitpunkt=' || (not (res ->> 'is_completed')::boolean
        and res -> 'completed_at' = 'null'::jsonb);
    r := r || ' | 19 nichts zu aendern=' || pg_temp.expect_code(
        format('select public.ha_shopping_update(%L, %L)', ta, milk), 'PT400', 'nothing to change');

    res := public.ha_shopping_add(ta, 'Brot');
    res := public.ha_shopping_remove(ta, array[(res ->> 'id')::uuid, gen_random_uuid()]);
    r := r || ' | 20 loeschen nennt nur Geloeschtes=' || (jsonb_array_length(res -> 'removed') = 1);
    res := public.ha_shopping_list(ta);
    r := r || ' | 21 Geloeschtes nicht mehr in der Liste=' || (jsonb_array_length(res -> 'items') = 3);

    -- So sieht es die App: normale Zeilen mit Besitzerin, Zähler, Löschmarkierung.
    perform pg_temp.as_user(a);
    set constraints all immediate;
    select count(*) into n from public.shopping_list_items
    where list_id = own_list and owner_id = a and household_id is null and change_seq > 0;
    r := r || ' | 22 App sieht die Eintraege (RLS)=' || (n = 4);
    select count(*) into n from public.shopping_list_items
    where list_id = own_list and name = 'Brot' and deleted_at is not null;
    r := r || ' | 23 Loeschen ist Loeschmarkierung=' || (n = 1);
    select count(*) into n from public.shopping_list_history where list_id = own_list and deleted_at is null;
    r := r || ' | 24 Namen gemerkt (Bananen, Äpfel, Milch, Brot)=' || (n = 4);
    select max(change_seq) into seq_before from public.shopping_list_items where list_id = own_list;
    r := r || ' | 25 Zaehlerstand passt zu scope_seq=' || (public.scope_seq(a) >= seq_before);

    ------------------------------------------------------------------------
    -- Eingaben begrenzen
    perform pg_temp.as_anon();
    r := r || ' | 26 leerer Name=' || pg_temp.expect_code(
        format('select public.ha_shopping_add(%L, %L)', ta, '   '), 'PT400', 'text required');
    r := r || ' | 27 Name zu lang=' || pg_temp.expect_code(
        format('select public.ha_shopping_add(%L, %L)', ta, repeat('a', 201)), 'PT400', 'text too long');
    r := r || ' | 28 riesige Eingabe=' || pg_temp.expect_code(
        format('select public.ha_shopping_add(%L, %L)', ta, repeat('a', 100000)), 'PT400', 'text too long');
    r := r || ' | 29 Steuerzeichen=' || pg_temp.expect_code(
        format('select public.ha_shopping_add(%L, %L)', ta, 'Bro' || chr(7) || 't'), 'PT400', 'invalid characters');
    r := r || ' | 30 Notiz zu lang=' || pg_temp.expect_code(
        format('select public.ha_shopping_add(%L, %L, %L)', ta, 'Salz', repeat('n', 1001)), 'PT400', 'text too long');
    r := r || ' | 31 hoechstens 100 IDs=' || pg_temp.expect_code(
        format('select public.ha_shopping_remove(%L, %L::uuid[])', ta,
               (select array_agg(gen_random_uuid()) from generate_series(1, 101))), 'PT400', 'between 1 and 100 ids required');
    r := r || ' | 32 volle Liste=' || pg_temp.expect_code(
        format('select public.ha_shopping_add(%L, %L)', tf, 'Neu'), 'PT400', 'too many items');
    res := public.ha_shopping_list(tf);
    r := r || ' | 33 Lesen hoechstens 500=' || (jsonb_array_length(res -> 'items') = 300);
    res := public.ha_shopping_add(ta, 'Zeilen' || chr(10) || 'umbruch');
    r := r || ' | 34 Zeilenumbruch wird Leerzeichen=' || (res ->> 'name' = 'Zeilen umbruch');

    ------------------------------------------------------------------------
    -- Gemeinsame Liste: B schreibt über Home Assistant, A sieht es.
    res := public.ha_shopping_add(tb, 'Kaffee');
    shared_item := (res ->> 'id')::uuid;
    perform pg_temp.as_user(a);
    set constraints all immediate;
    select count(*) into n from public.shopping_list_items
    where id = shared_item and owner_id = b and household_id = h;
    r := r || ' | 35 Eintrag gehoert B, liegt im Haushalt=' || (n = 1);
    select change_seq into seq_before from public.shopping_list_items where id = shared_item;
    r := r || ' | 36 A erhaelt ihn beim Abgleich (scope_seq)=' || (public.scope_seq(h) >= seq_before);

    ------------------------------------------------------------------------
    -- Angriffe
    perform pg_temp.as_anon();
    r := r || ' | 37 fremder Eintrag (andere Liste) nicht aenderbar=' || pg_temp.expect_code(
        format('select public.ha_shopping_update(%L, %L, item_name => %L)', ta, x_item, 'X'), 'PT404', 'item not found');
    r := r || ' | 38 Eintrag der gemeinsamen Liste nicht ueber anderen Token=' || pg_temp.expect_code(
        format('select public.ha_shopping_update(%L, %L, completed => true)', ta, shared_item), 'PT404', 'item not found');
    res := public.ha_shopping_remove(ta, array[x_item, shared_item]);
    r := r || ' | 39 fremde Eintraege nicht loeschbar=' || (jsonb_array_length(res -> 'removed') = 0);
    r := r || ' | 40 erfundener Token=' || pg_temp.expect_code(
        format('select public.ha_shopping_list(%L)', 'evha_' || repeat('0', 64)), 'PT401', 'invalid token');
    r := r || ' | 41 falsches Format=' || pg_temp.expect_code(
        format('select public.ha_shopping_list(%L)', 'abc'), 'PT401', 'invalid token');
    r := r || ' | 42 kein Token=' || pg_temp.expect_code(
        'select public.ha_shopping_list(null)', 'PT401', 'invalid token');
    r := r || ' | 43 Hash statt Token=' || pg_temp.expect_code(
        format('select public.ha_shopping_list(%L)', encode(sha256(convert_to(ta, 'UTF8')), 'hex')), 'PT401', 'invalid token');
    r := r || ' | 44 anon liest keine Tabellen=' || pg_temp.expect_error(
        'select count(*) from public.shopping_list_items', 'permission denied for table shopping_list_items');
    r := r || ' | 45 anon liest keine Tokens=' || pg_temp.expect_error(
        'select count(*) from private.ha_tokens', 'permission denied for schema private');
    r := r || ' | 46 anon stellt keine Tokens aus=' || pg_temp.expect_error(
        format('select public.create_ha_token(%L)', own_list), 'permission denied for function create_ha_token');
    r := r || ' | 47 anon ruft Kern nicht direkt=' || pg_temp.expect_error(
        format('select private.issue_ha_token(%L, %L)', a, own_list), 'permission denied for schema private');
    perform pg_temp.as_user(x);
    r := r || ' | 48 angemeldet kein Home-Assistant-Zugriff=' || pg_temp.expect_error(
        format('select public.ha_shopping_list(%L)', ta), 'permission denied for function ha_shopping_list');
    r := r || ' | 49 Fremder widerruft nicht=' || (public.revoke_ha_token(ta_id) = false);
    perform pg_temp.as_anon();
    res := public.ha_shopping_list(ta);
    r := r || ' | 50 Token danach noch gueltig=' || (res #>> '{list,name}' = 'Einkauf');

    -- Widerruf
    perform pg_temp.as_user(a);
    r := r || ' | 51 A widerruft=' || (public.revoke_ha_token(ta_id) = true);
    r := r || ' | 52 zweiter Widerruf ohne Wirkung=' || (public.revoke_ha_token(ta_id) = false);
    perform pg_temp.as_anon();
    r := r || ' | 53 widerrufener Token=' || pg_temp.expect_code(
        format('select public.ha_shopping_add(%L, %L)', ta, 'Eier'), 'PT401', 'invalid token');

    -- B tritt aus dem Haushalt aus.
    perform pg_temp.as_user(b);
    delete from public.household_members where household_id = h and user_id = b;
    perform pg_temp.as_anon();
    r := r || ' | 54 ausgetretenes Mitglied=' || pg_temp.expect_code(
        format('select public.ha_shopping_list(%L)', tb), 'PT401', 'invalid token');

    -- Gelöschte Liste.
    perform pg_temp.as_user(a);
    update public.shopping_lists set deleted_at = now() where id = gone_list;
    perform pg_temp.as_anon();
    r := r || ' | 55 geloeschte Liste=' || pg_temp.expect_code(
        format('select public.ha_shopping_list(%L)', tg), 'PT401', 'invalid token');

    -- Geteilte Liste: die persönliche ist danach gelöscht, der Token mit ihr.
    perform pg_temp.as_user(a);
    perform public.share_list('shopping', move_list, h);
    set constraints all immediate;
    perform pg_temp.as_anon();
    r := r || ' | 56 nach dem Teilen ungueltig=' || pg_temp.expect_code(
        format('select public.ha_shopping_list(%L)', tm), 'PT401', 'invalid token');

    -- Ratenbegrenzung: 60 je Minute, danach 429; nach einer Minute wieder frei.
    for n in 1..60 loop
        perform public.ha_shopping_list(tr);
    end loop;
    r := r || ' | 57 61. Aufruf abgelehnt=' || pg_temp.expect_code(
        format('select public.ha_shopping_list(%L)', tr), 'PT429', 'rate limit exceeded');
    perform pg_temp.as_super();
    update private.ha_tokens set window_started_at = now() - interval '61 seconds'
    where token_hash = encode(sha256(convert_to(tr, 'UTF8')), 'hex');
    perform pg_temp.as_anon();
    res := public.ha_shopping_list(tr);
    r := r || ' | 58 nach einer Minute wieder frei=' || (res #>> '{list,name}' = 'Einkauf');

    -- Höchstens 10 nicht widerrufene Tokens je Person (A hat 5 aus der App
    -- und 1 aus dem SQL-Editor, davon 1 widerrufen).
    perform pg_temp.as_user(a);
    for n in 1..5 loop
        perform public.create_ha_token(own_list);
    end loop;
    r := r || ' | 59 hoechstens 10 Tokens=' || pg_temp.expect_error(
        format('select public.create_ha_token(%L)', own_list), 'too many tokens');

    -- Konto gelöscht: seine Tokens verschwinden mit.
    perform pg_temp.as_super();
    delete from auth.users where id = b;
    select count(*) into n from private.ha_tokens where id = tb_id;
    r := r || ' | 60 Konto geloescht, Token weg=' || (n = 0);

    perform pg_temp.as_super();
    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
