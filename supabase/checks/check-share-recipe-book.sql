-- Prüft share_recipe_book (Issue #26, 20261225100000_share_recipe_book.sql):
-- Teilen eines persönlichen Rezeptbuchs in einen Haushalt. Aufruf wie
-- check-stage1.sql, nach allen Dateien in supabase/migrations/.
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt gespeichert.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer
    b uuid := gen_random_uuid();   -- Mitglied
    x uuid := gen_random_uuid();   -- Fremder
    h uuid := gen_random_uuid();
    family uuid := gen_random_uuid();      -- wird geteilt
    baking uuid := gen_random_uuid();      -- bleibt persönlich
    pancakes uuid := gen_random_uuid();    -- nur in family, Favorit
    soup uuid := gen_random_uuid();        -- nur in family
    bread uuid := gen_random_uuid();       -- in family und baking
    cake uuid := gen_random_uuid();        -- nur in baking, früher in family
    gone uuid := gen_random_uuid();        -- gelöscht, war in family
    new_book uuid;
    seq_before bigint;
    code text;
    n integer;
    r text := '';
    ok_ingredients constant text := '[{"name":"Mehl","amount":"200","unit":"g"},{"name":"Eier","amount":"2","unit":""}]';
    ok_steps constant text := '[{"instruction":"Ruehren","duration_seconds":60}]';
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
        create function pg_temp.as_anon() returns void language plpgsql as $g$
        begin
            perform set_config('role', 'anon', true);
            perform set_config('request.jwt.claims', '', true);
        end $g$;
    $f$;
    execute $f$
        create function pg_temp.entry(book uuid, recipe uuid) returns void language sql as $g$
            insert into public.recipe_book_entries (id, book_id, recipe_id)
            values (private.recipe_book_entry_id(book, recipe), book, recipe);
        $g$;
    $f$;

    insert into auth.users (id) values (a), (b), (x);

    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    insert into public.recipe_books (id, name) values (family, 'Familie'), (baking, 'Backen');
    insert into public.recipes (id, title, servings, is_favorite, source_url, calories_per_serving, ingredients, steps)
    values (pancakes, 'Pfannkuchen', 4, true, 'https://example.org/p', 523.457, ok_ingredients::jsonb, ok_steps::jsonb);
    insert into public.recipes (id, title) values (soup, 'Suppe'), (bread, 'Brot'), (cake, 'Kuchen'), (gone, 'Weg');
    perform pg_temp.entry(family, pancakes);
    perform pg_temp.entry(family, soup);
    perform pg_temp.entry(family, bread);
    perform pg_temp.entry(baking, bread);
    perform pg_temp.entry(family, cake);
    perform pg_temp.entry(baking, cake);
    perform pg_temp.entry(family, gone);
    set constraints all immediate;
    -- Kuchen wurde aus dem Familienbuch genommen, „Weg“ gelöscht.
    update public.recipe_book_entries set deleted_at = now()
    where id = private.recipe_book_entry_id(family, cake);
    update public.recipes set deleted_at = now() where id = gone;
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);

    -- Wer darf teilen?
    perform pg_temp.as_user(x);
    r := r || ' | 1 Fremder darf nicht teilen=' || pg_temp.expect_error(
        format('select public.share_recipe_book(%L, %L)', family, h), 'not a member of this household');
    perform pg_temp.as_user(b);
    r := r || ' | 2 fremdes Buch nicht teilbar=' || pg_temp.expect_error(
        format('select public.share_recipe_book(%L, %L)', family, h), 'recipe book not found');
    perform pg_temp.as_user(a, true);
    r := r || ' | 3 anonyme Sitzung teilt nicht=' || pg_temp.expect_error(
        format('select public.share_recipe_book(%L, %L)', family, h), 'account required');
    perform pg_temp.as_anon();
    r := r || ' | 4 ohne Anmeldung nicht aufrufbar=' || pg_temp.expect_error(
        format('select public.share_recipe_book(%L, %L)', family, h), 'permission denied for function share_recipe_book');

    -- A teilt das Familienbuch.
    perform pg_temp.as_user(a);
    select max(change_seq) into seq_before from public.recipes where household_id is null;
    new_book := public.share_recipe_book(family, h);
    set constraints all immediate;
    select count(*) into n from public.recipe_books
    where id = new_book and household_id = h and owner_id = a and name = 'Familie' and deleted_at is null;
    r := r || ' | 5 Buch im Haushalt mit neuer ID=' || (n = 1 and new_book <> family);
    select count(*) into n from public.recipes
    where household_id = h and deleted_at is null and id not in (pancakes, soup, bread);
    r := r || ' | 6 drei lebende Rezepte mit neuen IDs=' || (n = 3);
    select count(*) into n from public.recipes
    where household_id = h and title = 'Pfannkuchen' and is_favorite and servings = 4
      and source_url = 'https://example.org/p' and calories_per_serving = 523.457
      and ingredients = ok_ingredients::jsonb and steps = ok_steps::jsonb;
    r := r || ' | 7 Inhalt und Favorit gehen mit=' || (n = 1);
    select count(*) into n from public.recipes where household_id = h and title in ('Kuchen', 'Weg');
    r := r || ' | 8 herausgenommene und geloeschte Rezepte bleiben weg=' || (n = 0);
    select count(*) into n from public.recipe_book_entries e
    join public.recipes x on x.id = e.recipe_id
    where e.book_id = new_book and e.household_id = h and e.deleted_at is null
      and x.household_id = h and e.id = private.recipe_book_entry_id(new_book, e.recipe_id);
    r := r || ' | 9 drei Eintraege mit fester ID im Haushalt=' || (n = 3);

    select count(*) into n from public.recipe_books where id = family and deleted_at is not null;
    r := r || ' | 10 persoenliches Buch geloescht=' || (n = 1);
    select count(*) into n from public.recipes
    where id in (pancakes, soup, bread) and deleted_at is not null and change_seq > seq_before;
    r := r || ' | 11 persoenliche Rezepte geloescht, mit neuer Nummer=' || (n = 3);
    select count(*) into n from public.recipe_book_entries
    where household_id is null and deleted_at is null and (book_id = family or recipe_id in (pancakes, soup, bread));
    r := r || ' | 12 keine lebenden persoenlichen Eintraege mehr dazu=' || (n = 0);
    select count(*) into n from public.recipe_book_entries
    where id = private.recipe_book_entry_id(baking, bread) and deleted_at is not null;
    r := r || ' | 13 Brot faellt aus anderem Buch heraus=' || (n = 1);
    select count(*) into n from public.recipes r2
    join public.recipe_book_entries e on e.recipe_id = r2.id
    where r2.id = cake and r2.deleted_at is null and e.book_id = baking and e.deleted_at is null;
    r := r || ' | 14 Kuchen bleibt in seinem Buch=' || (n = 1);
    select count(*) into n from public.recipe_books where id = baking and deleted_at is null;
    r := r || ' | 15 anderes Buch bleibt=' || (n = 1);
    r := r || ' | 16 zweimal teilen geht nicht=' || pg_temp.expect_error(
        format('select public.share_recipe_book(%L, %L)', family, h), 'recipe book not found');

    -- B sieht das Buch und teilt den Favoriten.
    perform pg_temp.as_user(b);
    select count(*) into n from public.recipes where household_id = h and deleted_at is null;
    r := r || ' | 17 Mitglied sieht die Rezepte=' || (n = 3);
    update public.recipes set is_favorite = false where household_id = h and title = 'Pfannkuchen';
    get diagnostics n = row_count;
    r := r || ' | 18 Mitglied aendert den gemeinsamen Favoriten=' || (n = 1);
    select count(*) into n from public.recipes where household_id is null;
    r := r || ' | 19 Mitglied sieht nichts Persoenliches von A=' || (n = 0);

    -- Haushalt voll: Teilen scheitert, nichts ändert sich.
    perform pg_temp.as_user(a);
    insert into public.recipe_books (id, household_id, name)
    select gen_random_uuid(), h, 'Fuellung ' || i from generate_series(1, 199) as i;
    r := r || ' | 20 volles Haushaltsregal=' || pg_temp.expect_error(
        format('select public.share_recipe_book(%L, %L)', baking, h), 'too many recipe books');
    select count(*) into n from public.recipe_books where id = baking and deleted_at is null;
    r := r || ' | 21 Buch bleibt nach Fehler persoenlich=' || (n = 1);
    select count(*) into n from public.recipes where id = cake and deleted_at is null and household_id is null;
    r := r || ' | 22 Rezept bleibt nach Fehler persoenlich=' || (n = 1);

    -- B verlässt den Haushalt: sieht nichts mehr davon.
    perform pg_temp.as_user(b);
    delete from public.household_members where household_id = h and user_id = b;
    select count(*) into n from public.recipes where household_id = h;
    r := r || ' | 23 nach dem Austritt nichts mehr sichtbar=' || (n = 0);

    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
