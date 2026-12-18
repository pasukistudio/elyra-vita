-- Prüft Rezepte und Rezeptbücher (Issue #26, 20261224100000_recipes.sql).
-- Aufruf wie check-stage1.sql, nach allen Dateien in supabase/migrations/.
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt gespeichert.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer des Haushalts
    b uuid := gen_random_uuid();   -- Mitglied
    x uuid := gen_random_uuid();   -- Fremder
    h uuid := gen_random_uuid();
    recipe uuid := gen_random_uuid();      -- persönlich, von A
    other uuid := gen_random_uuid();       -- persönlich, von A, wird gelöscht
    book uuid := gen_random_uuid();        -- persönlich, von A
    entry uuid;
    shared_recipe uuid := gen_random_uuid();
    shared_book uuid := gen_random_uuid();
    shared_entry uuid;
    b_recipe uuid := gen_random_uuid();    -- persönlich, von B
    todo uuid := gen_random_uuid();
    big text;
    code text;
    n integer;
    t text;
    r text := '';
    rls_recipes constant text := 'new row violates row-level security policy for table "recipes"';
    scope_error constant text := 'entry must live in the same scope as its book and recipe';
    ok_ingredients constant text := '[{"name":"Mehl","amount":"200","unit":"g"},{"name":"Eier","amount":"2","unit":""}]';
    ok_steps constant text := '[{"instruction":"Ruehren","duration_seconds":60},{"instruction":"Backen","duration_seconds":0}]';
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
    -- Ein Rezept mit einer abweichenden Spalte (Name, Wert als SQL).
    execute $f$
        create function pg_temp.bad_recipe(col text, val text) returns text
        language sql as $g$
            select format('insert into public.recipes (id, title, %I) values (gen_random_uuid(), %L, %s)',
                          col, 'Grenze', val);
        $g$;
    $f$;

    insert into auth.users (id) values (a), (b), (x);

    -- Feste ID der Bucheinträge: dieselbe Rechnung wie in der App (Testwert
    -- auch in RecipeSyncTests).
    r := r || ' | 1 feste ID wie in der App=' || (private.recipe_book_entry_id(
        '00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000002')
        = '85eebe80-d0eb-88f6-099e-7e5074849428'::uuid);

    -- A legt Rezept, Buch und Eintrag an.
    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    insert into public.recipes (id, title, servings, image_url, source_url, calories_per_serving, ingredients, steps)
    values (recipe, 'Pfannkuchen', 4, 'http://bilder.example/p.jpg', 'https://example.org/p', 523.457,
            ok_ingredients::jsonb, ok_steps::jsonb);
    insert into public.recipes (id, title) values (other, 'Zweites');
    insert into public.recipe_books (id, name) values (book, 'Fruehstueck');
    entry := private.recipe_book_entry_id(book, recipe);
    insert into public.recipe_book_entries (id, book_id, recipe_id) values (entry, book, recipe);
    set constraints all immediate;
    select count(*) into n from public.recipes
    where id = recipe and owner_id = a and change_seq > 0 and ingredients = ok_ingredients::jsonb
      and steps -> 0 ->> 'instruction' = 'Ruehren' and calories_per_serving = 523.457;
    r := r || ' | 2 Rezept mit Zutaten, Schritten und Zaehler=' || (n = 1);
    select count(*) into n from public.recipe_book_entries where id = entry and change_seq > 0;
    r := r || ' | 3 Bucheintrag mit fester ID=' || (n = 1);
    r := r || ' | 4 Bucheintrag mit anderer ID abgelehnt=' || pg_temp.expect_error(
        format('insert into public.recipe_book_entries (id, book_id, recipe_id) values (gen_random_uuid(), %L, %L)', book, other),
        '%recipe_book_entries_fixed_id%');
    r := r || ' | 5 Paar nur einmal=' || pg_temp.expect_error(
        format('insert into public.recipe_book_entries (id, book_id, recipe_id) values (%L, %L, %L)', entry, book, recipe),
        'duplicate key value%');
    r := r || ' | 6 Bereich laesst sich nicht aendern=' || pg_temp.expect_error(
        format('update public.recipes set household_id = %L where id = %L', h, recipe),
        'owner and household cannot be changed');
    r := r || ' | 7 Clients loeschen nicht hart=' || pg_temp.expect_error(
        format('delete from public.recipes where id = %L', recipe), 'permission denied for table recipes');

    -- Fremde sehen und ändern nichts.
    perform pg_temp.as_user(x);
    select (select count(*) from public.recipes) + (select count(*) from public.recipe_books)
         + (select count(*) from public.recipe_book_entries) into n;
    r := r || ' | 8 Fremder sieht nichts=' || (n = 0);
    update public.recipes set title = 'Fremd' where id = recipe;
    get diagnostics n = row_count;
    r := r || ' | 9 Fremder aendert nichts=' || (n = 0);
    r := r || ' | 10 Fremder legt nicht in fremdem Namen an=' || pg_temp.expect_error(
        format('insert into public.recipes (id, owner_id, title) values (gen_random_uuid(), %L, %L)', a, 'Fremd'),
        'rows can only be created for yourself');
    r := r || ' | 11 Fremder schreibt nicht in fremden Haushalt=' || pg_temp.expect_error(
        format('insert into public.recipes (id, household_id, title) values (gen_random_uuid(), %L, %L)', h, 'Fremd'),
        rls_recipes);
    perform pg_temp.as_user(x, true);
    r := r || ' | 12 anonyme Sitzung legt nichts an=' || pg_temp.expect_error(
        'insert into public.recipe_books (id, name) values (gen_random_uuid(), ''Anonym'')',
        'new row violates row-level security policy for table "recipe_books"');

    -- Haushalt: B tritt bei, liest und schreibt gemeinsame Rezepte.
    perform pg_temp.as_user(a);
    code := public.create_invitation(h);
    insert into public.recipes (id, household_id, title) values (shared_recipe, h, 'Gemeinsam');
    insert into public.recipe_books (id, household_id, name) values (shared_book, h, 'Familie');
    set constraints all immediate;
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);
    insert into public.recipes (id, title) values (b_recipe, 'Von B');
    select count(*) into n from public.recipes;
    r := r || ' | 13 Mitglied sieht gemeinsame und eigene, keine persoenlichen von A=' || (n = 2);
    update public.recipes set title = 'Gemeinsam geaendert', is_favorite = true where id = shared_recipe;
    get diagnostics n = row_count;
    r := r || ' | 14 Mitglied aendert gemeinsames Rezept=' || (n = 1);
    shared_entry := private.recipe_book_entry_id(shared_book, shared_recipe);
    insert into public.recipe_book_entries (id, household_id, book_id, recipe_id)
    values (shared_entry, h, shared_book, shared_recipe);
    set constraints all immediate;
    select count(*) into n from public.recipe_book_entries where id = shared_entry and owner_id = b;
    r := r || ' | 15 Mitglied legt Eintrag in Buch von A an=' || (n = 1);
    r := r || ' | 16 persoenliches Rezept nicht in gemeinsamem Buch=' || pg_temp.expect_error(
        format('insert into public.recipe_book_entries (id, household_id, book_id, recipe_id) values (%L, %L, %L, %L); set constraints all immediate',
               private.recipe_book_entry_id(shared_book, b_recipe), h, shared_book, b_recipe),
        scope_error);
    perform pg_temp.as_user(a);
    r := r || ' | 17 gemeinsames Rezept nicht in persoenlichem Buch=' || pg_temp.expect_error(
        format('insert into public.recipe_book_entries (id, book_id, recipe_id) values (%L, %L, %L); set constraints all immediate',
               private.recipe_book_entry_id(book, shared_recipe), book, shared_recipe),
        scope_error);
    perform pg_temp.as_user(b);
    r := r || ' | 18 persoenliches Rezept von B nicht in Buch von A=' || pg_temp.expect_error(
        format('insert into public.recipe_book_entries (id, book_id, recipe_id) values (%L, %L, %L); set constraints all immediate',
               private.recipe_book_entry_id(book, b_recipe), book, b_recipe),
        scope_error);

    -- Grenzen.
    perform pg_temp.as_user(a);
    r := r || ' | 19 Titel hoechstens 200=' || pg_temp.expect_error(
        format('insert into public.recipes (id, title) values (gen_random_uuid(), %L)', repeat('x', 201)), '%recipes_title_check%');
    r := r || ' | 20 Notiz hoechstens 10000=' || pg_temp.expect_error(
        pg_temp.bad_recipe('note', quote_literal(repeat('x', 10001))), '%recipes_note_check%');
    r := r || ' | 21 Kategorie hoechstens 100=' || pg_temp.expect_error(
        pg_temp.bad_recipe('category', quote_literal(repeat('x', 101))), '%recipes_category_check%');
    r := r || ' | 22 Bildadresse ohne http(s)=' || pg_temp.expect_error(
        pg_temp.bad_recipe('image_url', '''javascript:alert(1)'''), '%recipes_image_url_check%');
    r := r || ' | 23 Quelle ftp=' || pg_temp.expect_error(
        pg_temp.bad_recipe('source_url', '''ftp://example.org/x'''), '%recipes_source_url_check%');
    r := r || ' | 24 Adresse hoechstens 2000=' || pg_temp.expect_error(
        pg_temp.bad_recipe('source_url', quote_literal('https://' || repeat('x', 1993))), '%recipes_source_url_check%');
    r := r || ' | 25 Portionen mindestens 1=' || pg_temp.expect_error(
        pg_temp.bad_recipe('servings', '0'), '%recipes_servings_check%');
    r := r || ' | 26 Portionen hoechstens 100=' || pg_temp.expect_error(
        pg_temp.bad_recipe('servings', '101'), '%recipes_servings_check%');
    r := r || ' | 27 Zeit hoechstens 10000 Minuten=' || pg_temp.expect_error(
        pg_temp.bad_recipe('prep_minutes', '10001'), '%recipes_prep_minutes_check%');
    r := r || ' | 28 keine negativen Naehrwerte=' || pg_temp.expect_error(
        pg_temp.bad_recipe('fat_per_serving', '-1'), '%recipes_fat_per_serving_check%');
    r := r || ' | 29 Zutaten keine Liste=' || pg_temp.expect_error(
        pg_temp.bad_recipe('ingredients', '''{}'''), '%recipes_ingredients_check%');
    r := r || ' | 30 Zutat kein Objekt=' || pg_temp.expect_error(
        pg_temp.bad_recipe('ingredients', '''["Mehl"]'''), '%recipes_ingredients_check%');
    r := r || ' | 31 Zutat mit fremdem Feld=' || pg_temp.expect_error(
        pg_temp.bad_recipe('ingredients', '''[{"name":"Mehl","amount":"","unit":"","x":1}]'''), '%recipes_ingredients_check%');
    r := r || ' | 32 Zutat ohne Einheit=' || pg_temp.expect_error(
        pg_temp.bad_recipe('ingredients', '''[{"name":"Mehl","amount":""}]'''), '%recipes_ingredients_check%');
    r := r || ' | 33 Zutatname als Zahl=' || pg_temp.expect_error(
        pg_temp.bad_recipe('ingredients', '''[{"name":1,"amount":"","unit":""}]'''), '%recipes_ingredients_check%');
    r := r || ' | 34 Zutatname hoechstens 500=' || pg_temp.expect_error(
        pg_temp.bad_recipe('ingredients', quote_literal(json_build_array(json_build_object('name', repeat('x', 501), 'amount', '', 'unit', ''))::text)),
        '%recipes_ingredients_check%');
    select jsonb_agg(jsonb_build_object('name', 'Z', 'amount', '', 'unit', '')) into big from generate_series(1, 201);
    r := r || ' | 35 hoechstens 200 Zutaten=' || pg_temp.expect_error(
        pg_temp.bad_recipe('ingredients', quote_literal(big)), '%recipes_ingredients_check%');
    select jsonb_agg(jsonb_build_object('name', repeat('x', 450), 'amount', '', 'unit', '')) into big from generate_series(1, 150);
    r := r || ' | 36 Zutaten hoechstens 64 KB=' || pg_temp.expect_error(
        pg_temp.bad_recipe('ingredients', quote_literal(big)), '%recipes_ingredients_check%');
    r := r || ' | 37 Dauer nicht negativ=' || pg_temp.expect_error(
        pg_temp.bad_recipe('steps', '''[{"instruction":"x","duration_seconds":-1}]'''), '%recipes_steps_check%');
    r := r || ' | 38 Dauer ganze Sekunden=' || pg_temp.expect_error(
        pg_temp.bad_recipe('steps', '''[{"instruction":"x","duration_seconds":1.5}]'''), '%recipes_steps_check%');
    r := r || ' | 39 Dauer hoechstens 24 Stunden=' || pg_temp.expect_error(
        pg_temp.bad_recipe('steps', '''[{"instruction":"x","duration_seconds":86401}]'''), '%recipes_steps_check%');
    r := r || ' | 40 Dauer als Text=' || pg_temp.expect_error(
        pg_temp.bad_recipe('steps', '''[{"instruction":"x","duration_seconds":"60"}]'''), '%recipes_steps_check%');
    select jsonb_agg(jsonb_build_object('instruction', 'S', 'duration_seconds', 0)) into big from generate_series(1, 101);
    r := r || ' | 41 hoechstens 100 Schritte=' || pg_temp.expect_error(
        pg_temp.bad_recipe('steps', quote_literal(big)), '%recipes_steps_check%');
    r := r || ' | 42 Buchname hoechstens 200=' || pg_temp.expect_error(
        format('insert into public.recipe_books (id, name) values (gen_random_uuid(), %L)', repeat('x', 201)), '%recipe_books_name_check%');
    -- Was die App schickt, geht durch: leere Listen, 1,5 als Text, Zahl als 60.0.
    insert into public.recipes (id, title, ingredients, steps)
    values (gen_random_uuid(), 'Grenzfall',
            '[{"name":"Milch","amount":"1,5","unit":"l"}]', '[{"instruction":"x","duration_seconds":60.0}]');
    select jsonb_agg(jsonb_build_object('name', 'Z', 'amount', '', 'unit', '')) into big from generate_series(1, 200);
    insert into public.recipes (id, title, ingredients) values (gen_random_uuid(), 'Volle Liste', big::jsonb);
    r := r || ' | 43 gueltige Grenzfaelle gehen durch=true';

    -- Höchstens 5.000 Rezepte je Bereich. A hat jetzt 4 lebende; der Rest
    -- kommt über das Servicekonto, das keine Regeln prüft.
    perform pg_temp.as_super();
    insert into public.recipes (id, owner_id, title)
    select gen_random_uuid(), a, 'Masse ' || i from generate_series(1, 4995) as i;
    perform pg_temp.as_user(a);
    insert into public.recipes (id, title) values (gen_random_uuid(), 'Nummer 5000');
    r := r || ' | 44 5001. Rezept abgelehnt=' || pg_temp.expect_error(
        'insert into public.recipes (id, title) values (gen_random_uuid(), ''Zu viel'')', 'too many recipes');
    insert into public.recipes (id, title) values (recipe, 'Pfannkuchen neu')
    on conflict (id) do update set title = excluded.title;
    select count(*) into n from public.recipes where id = recipe and title = 'Pfannkuchen neu';
    r := r || ' | 45 Aendern per Upsert an der Grenze=' || (n = 1);
    perform pg_temp.as_user(b);
    insert into public.recipes (id, title) values (gen_random_uuid(), 'Anderer Bereich');
    r := r || ' | 46 Grenze gilt je Bereich=true';
    perform pg_temp.as_user(a);
    update public.recipes set deleted_at = now() where title = 'Nummer 5000';
    insert into public.recipes (id, title) values (gen_random_uuid(), 'Nach dem Loeschen');
    r := r || ' | 47 Geloeschte zaehlen nicht=true';
    perform pg_temp.as_super();
    insert into public.recipe_books (id, owner_id, name)
    select gen_random_uuid(), a, 'Buch ' || i from generate_series(1, 199) as i;
    perform pg_temp.as_user(a);
    r := r || ' | 48 201. Buch abgelehnt=' || pg_temp.expect_error(
        'insert into public.recipe_books (id, name) values (gen_random_uuid(), ''Zu viel'')', 'too many recipe books');
    perform pg_temp.as_super();
    delete from public.recipes where title like 'Masse %' or title in ('Nach dem Loeschen', 'Nummer 5000');
    delete from public.recipe_books where name like 'Buch %';

    -- Löschmarkierung: Rezepte bleiben gelöscht, Bucheinträge gelten wieder,
    -- wenn ein Gerät sie ausdrücklich ohne Markierung schickt.
    perform pg_temp.as_user(a);
    update public.recipes set deleted_at = now() where id = other;
    insert into public.recipes (id, title, deleted_at) values (other, 'Wieder da?', null)
    on conflict (id) do update set title = excluded.title, deleted_at = excluded.deleted_at;
    select count(*) into n from public.recipes where id = other and deleted_at is not null;
    r := r || ' | 49 geloeschtes Rezept bleibt geloescht=' || (n = 1);
    update public.recipe_book_entries set deleted_at = now() where id = entry;
    -- Ein Gerät, das die Löschung nicht kennt, schickt die Zeile ohne die Spalte.
    insert into public.recipe_book_entries (id, book_id, recipe_id) values (entry, book, recipe)
    on conflict (id) do update set book_id = excluded.book_id, recipe_id = excluded.recipe_id;
    select count(*) into n from public.recipe_book_entries where id = entry and deleted_at is not null;
    r := r || ' | 50 Eintrag ohne Angabe bleibt geloescht=' || (n = 1);
    select change_seq into n from public.recipe_book_entries where id = entry;
    insert into public.recipe_book_entries (id, book_id, recipe_id, deleted_at) values (entry, book, recipe, null)
    on conflict (id) do update set book_id = excluded.book_id, recipe_id = excluded.recipe_id, deleted_at = excluded.deleted_at;
    select count(*) into n from public.recipe_book_entries where id = entry and deleted_at is null and change_seq > n;
    r := r || ' | 51 Eintrag gilt wieder, mit neuer Nummer=' || (n = 1);
    insert into public.todo_lists (id, name) values (todo, 'Liste');
    update public.todo_lists set deleted_at = now() where id = todo;
    insert into public.todo_lists (id, name, deleted_at) values (todo, 'Liste', null)
    on conflict (id) do update set name = excluded.name, deleted_at = excluded.deleted_at;
    select count(*) into n from public.todo_lists where id = todo and deleted_at is not null;
    r := r || ' | 52 Listen bleiben geloescht wie bisher=' || (n = 1);

    -- Rechte.
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    r := r || ' | 53 anon liest nichts=' || pg_temp.expect_error(
        'select count(*) from public.recipes', 'permission denied for table recipes');
    perform pg_temp.as_user(a);
    r := r || ' | 54 Ausloeser nicht direkt aufrufbar=' || pg_temp.expect_error(
        'select private.recipe_limit()', '%');
    r := r || ' | 55 purge_deleted fuer Konten gesperrt=' || pg_temp.expect_error(
        'select private.purge_deleted()', 'permission denied for function purge_deleted');
    perform pg_temp.as_super();
    select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'private'
      and p.proname in ('recipe_limit', 'check_recipe_entry_scope', 'stamp_change')
      and p.prosecdef and array_to_string(p.proconfig, ',') like '%search_path=""%';
    r := r || ' | 56 laufen als Besitzer mit festem Suchpfad=' || (n = 3);

    -- Nächtliches Leeren: Inhalt gelöschter Rezepte und Bücher geht.
    update public.recipe_books set deleted_at = now() where id = book;
    perform private.purge_deleted(interval '0 seconds');
    select count(*) into n from public.recipes
    where id = other and title = '' and ingredients = '[]'::jsonb and steps = '[]'::jsonb and deleted_at is not null;
    r := r || ' | 57 geloeschtes Rezept geleert=' || (n = 1);
    select count(*) into n from public.recipe_books where id = book and name = '';
    r := r || ' | 58 geloeschtes Buch geleert=' || (n = 1);
    select count(*) into n from public.recipes where id = recipe and title = 'Pfannkuchen neu';
    r := r || ' | 59 lebende Rezepte bleiben=' || (n = 1);

    -- B tritt aus: sieht nichts Gemeinsames mehr.
    perform pg_temp.as_user(b);
    delete from public.household_members where household_id = h and user_id = b;
    select count(*) into n from public.recipes where household_id = h;
    r := r || ' | 60 Ausgetretener sieht keine gemeinsamen Rezepte=' || (n = 0);
    update public.recipes set title = 'Nach dem Austritt' where id = shared_recipe;
    get diagnostics n = row_count;
    r := r || ' | 61 Ausgetretener aendert nichts=' || (n = 0);

    -- B löscht das Konto: der gemeinsame Eintrag bleibt und gehört A,
    -- das persönliche Rezept von B entfällt.
    perform public.delete_account();
    set constraints all immediate;
    perform pg_temp.as_super();
    select count(*) into n from public.recipe_book_entries where id = shared_entry and owner_id = a;
    r := r || ' | 62 gemeinsamer Eintrag bleibt beim Besitzer=' || (n = 1);
    select count(*) into n from public.recipes where id = b_recipe;
    r := r || ' | 63 persoenliches Rezept entfaellt=' || (n = 0);
    select count(*) into n from public.recipes where id = shared_recipe and title = 'Gemeinsam geaendert' and is_favorite;
    r := r || ' | 64 gemeinsames Rezept unveraendert=' || (n = 1);

    -- A löscht das Konto als letztes Mitglied: alles weg.
    delete from auth.users where id = a;
    select (select count(*) from public.recipes where owner_id = a or household_id = h)
         + (select count(*) from public.recipe_books where owner_id = a or household_id = h)
         + (select count(*) from public.recipe_book_entries where owner_id = a or household_id = h) into n;
    r := r || ' | 65 letztes Konto weg: Rezepte und Buecher weg=' || (n = 0);

    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
