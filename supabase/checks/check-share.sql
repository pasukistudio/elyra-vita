-- Prüft share_list (Issue #33): Teilen einer persönlichen Liste in einen
-- Haushalt. Aufruf wie check-stage1.sql, nach allen Dateien in supabase/migrations/.
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt gespeichert.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer
    b uuid := gen_random_uuid();   -- Mitglied
    x uuid := gen_random_uuid();   -- Fremder
    h uuid := gen_random_uuid();
    own_list uuid := gen_random_uuid();
    todo uuid := gen_random_uuid();
    new_list uuid;
    new_todo uuid;
    code text;
    n integer;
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
    insert into public.shopping_lists (id, name) values (own_list, 'Wochenmarkt');
    insert into public.shopping_list_items (id, list_id, name) values
        (gen_random_uuid(), own_list, 'Milch'), (gen_random_uuid(), own_list, 'Brot');
    insert into public.todo_lists (id, name) values (todo, 'Aufgaben');
    insert into public.todo_tasks (id, list_id, title) values (gen_random_uuid(), todo, 'Zahlen');
    set constraints all immediate;
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);

    -- Fremder und Mitglied ohne eigene Liste.
    perform pg_temp.as_user(x);
    r := r || ' | 1 Fremder darf nicht teilen=' || pg_temp.expect_error(
        format('select public.share_list(''shopping'', %L, %L)', own_list, h), 'not a member of this household');
    perform pg_temp.as_user(b);
    r := r || ' | 2 fremde Liste nicht teilbar=' || pg_temp.expect_error(
        format('select public.share_list(''shopping'', %L, %L)', own_list, h), 'list not found');
    perform pg_temp.as_user(a);
    r := r || ' | 3 unbekannte Art=' || pg_temp.expect_error(
        format('select public.share_list(''recipe'', %L, %L)', own_list, h), 'unknown list kind');

    -- A teilt die Einkaufsliste.
    new_list := public.share_list('shopping', own_list, h);
    set constraints all immediate;
    select count(*) into n from public.shopping_lists where id = new_list and household_id = h and name = 'Wochenmarkt';
    r := r || ' | 4 Kopie liegt im Haushalt=' || (n = 1);
    select count(*) into n from public.shopping_list_items where list_id = new_list and household_id = h and deleted_at is null;
    r := r || ' | 5 beide Artikel kopiert=' || (n = 2);
    select count(*) into n from public.shopping_lists where id = own_list and deleted_at is not null;
    r := r || ' | 6 persoenliche Liste als geloescht markiert=' || (n = 1);
    select count(*) into n from public.shopping_list_items where list_id = own_list and deleted_at is null;
    r := r || ' | 7 persoenliche Artikel als geloescht markiert=' || (n = 0);
    r := r || ' | 8 zweites Teilen scheitert=' || pg_temp.expect_error(
        format('select public.share_list(''shopping'', %L, %L)', own_list, h), 'list not found');

    -- B sieht und bearbeitet die Kopie.
    perform pg_temp.as_user(b);
    select count(*) into n from public.shopping_list_items where list_id = new_list and deleted_at is null;
    r := r || ' | 9 B sieht die Artikel=' || (n = 2);
    update public.shopping_list_items set is_completed = true where list_id = new_list;
    select count(*) into n from public.shopping_list_items where list_id = new_list and is_completed;
    r := r || ' | 10 B darf abhaken=' || (n = 2);

    -- Aufgabenliste.
    perform pg_temp.as_user(a);
    new_todo := public.share_list('todo', todo, h);
    set constraints all immediate;
    select count(*) into n from public.todo_tasks where list_id = new_todo and household_id = h and deleted_at is null;
    r := r || ' | 11 Aufgabe kopiert=' || (n = 1);
    select count(*) into n from public.todo_lists where id = todo and deleted_at is not null;
    r := r || ' | 12 persoenliche Aufgabenliste geloescht=' || (n = 1);

    -- Anonyme Sitzung.
    perform pg_temp.as_user(b, true);
    r := r || ' | 13 anonym nicht erlaubt=' || pg_temp.expect_error(
        format('select public.share_list(''todo'', %L, %L)', todo, h), 'account required');

    perform pg_temp.as_super();
    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
