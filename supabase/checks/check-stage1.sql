-- Prüft Zugriffsregeln, Zähler und Löschmarkierungen von Stufe 1 mit erfundenen
-- Nutzern. Der Block endet immer mit einer Ausnahme, deshalb bleibt nichts
-- gespeichert. Die Meldung ist das Ergebnis; jeder Punkt muss "true" sein.
do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    c uuid := gen_random_uuid();
    h uuid := gen_random_uuid();
    own_list uuid := gen_random_uuid();
    shared_list uuid := gen_random_uuid();
    own_item uuid := gen_random_uuid();
    shared_item uuid := gen_random_uuid();
    first_seq bigint;
    second_seq bigint;
    stamp timestamptz;
    n integer;
    r text := '';
begin
    insert into auth.users (id) values (a), (b), (c);
    perform set_config('role', 'authenticated', true);

    -- A legt Haushalt, persönliche und gemeinsame Liste an.
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (h, 'Test');
    insert into public.shopping_lists (id, name) values (own_list, 'Privat');
    insert into public.shopping_lists (id, household_id, name) values (shared_list, h, 'Gemeinsam');
    insert into public.shopping_list_items (id, list_id, name) values (own_item, own_list, 'Milch');
    insert into public.shopping_list_items (id, household_id, list_id, name) values (shared_item, h, shared_list, 'Brot');
    set constraints all immediate;
    select count(*) into n from public.shopping_lists;
    r := r || ' | 1 A sieht beide Listen=' || (n = 2);

    -- B ist fremd.
    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    select count(*) into n from public.shopping_lists;
    r := r || ' | 2 B sieht nichts=' || (n = 0);
    select count(*) into n from public.shopping_list_items;
    r := r || ' | 3 B sieht keine Artikel=' || (n = 0);
    begin
        insert into public.shopping_lists (id, household_id, name) values (gen_random_uuid(), h, 'Einbruch');
        r := r || ' | 4 B kann nicht in fremden Haushalt schreiben=false';
    exception when others then r := r || ' | 4 B kann nicht in fremden Haushalt schreiben=true';
    end;
    begin
        insert into public.shopping_lists (id, owner_id, name) values (gen_random_uuid(), a, 'Fremd');
        r := r || ' | 5 B kann nicht als A anlegen=false';
    exception when others then r := r || ' | 5 B kann nicht als A anlegen=true';
    end;
    begin
        insert into public.household_members (household_id, user_id) values (h, b);
        r := r || ' | 6 B kann sich nicht selbst eintragen=false';
    exception when others then r := r || ' | 6 B kann sich nicht selbst eintragen=true';
    end;
    update public.shopping_lists set name = 'Gehackt' where id = shared_list;
    get diagnostics n = row_count;
    r := r || ' | 7 B kann fremde Liste nicht aendern=' || (n = 0);

    -- Anonyme Sitzung.
    perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    begin
        insert into public.todo_lists (id, name) values (gen_random_uuid(), 'Anonym');
        r := r || ' | 8 anonym darf nichts anlegen=false';
    exception when others then r := r || ' | 8 anonym darf nichts anlegen=true';
    end;

    -- Einladung.
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    insert into public.household_invitations (household_id, code_hash)
    values (h, encode(sha256(convert_to('geheim', 'UTF8')), 'hex'));

    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    perform public.accept_invitation('geheim');
    select count(*) into n from public.shopping_lists;
    r := r || ' | 9 B sieht nach Einladung nur die gemeinsame=' || (n = 1);
    update public.shopping_list_items set is_completed = true where id = shared_item;
    get diagnostics n = row_count;
    r := r || ' | 10 B darf gemeinsame Artikel bearbeiten=' || (n = 1);
    begin
        perform public.accept_invitation('geheim');
        r := r || ' | 11 Code nur einmal=false';
    exception when others then r := r || ' | 11 Code nur einmal=true';
    end;
    begin
        update public.shopping_list_items set household_id = null where id = shared_item;
        r := r || ' | 12 Bereich laesst sich nicht aendern=false';
    exception when others then r := r || ' | 12 Bereich laesst sich nicht aendern=true';
    end;
    begin
        delete from public.shopping_lists where id = shared_list;
        get diagnostics n = row_count;
        r := r || ' | 13 Clients loeschen nicht hart=' || (n = 0);
    exception when others then r := r || ' | 13 Clients loeschen nicht hart=true';
    end;

    -- Zähler: A bearbeitet im Haushalt, die Nummer steigt.
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    first_seq := public.scope_seq(h);
    update public.shopping_list_items set quantity = 3 where id = shared_item;
    second_seq := public.scope_seq(h);
    r := r || ' | 14 Zaehler steigt=' || (second_seq > first_seq);
    select count(*) into n from public.shopping_list_items
    where household_id = h and change_seq > first_seq and change_seq <= second_seq;
    r := r || ' | 15 Aenderung ueber Nummer auffindbar=' || (n = 1);
    r := r || ' | 16 fremder Bereich liefert nichts=' || (public.scope_seq(gen_random_uuid()) is null);

    -- Löschmarkierung bleibt.
    update public.shopping_list_items set deleted_at = now() where id = shared_item;
    select deleted_at into stamp from public.shopping_list_items where id = shared_item;
    update public.shopping_list_items set deleted_at = null where id = shared_item;
    select count(*) into n from public.shopping_list_items where id = shared_item and deleted_at is not null;
    r := r || ' | 17 Geloeschtes bleibt geloescht=' || (n = 1 and stamp is not null);

    -- Kind in anderem Bereich als seine Liste.
    begin
        insert into public.shopping_list_items (id, list_id, name) values (gen_random_uuid(), shared_list, 'Quer');
        set constraints all immediate;
        r := r || ' | 18 Kind im anderen Bereich abgelehnt=false';
    exception when others then r := r || ' | 18 Kind im anderen Bereich abgelehnt=true';
    end;

    -- Ohne Anmeldung.
    perform set_config('role', 'anon', true);
    begin
        select count(*) into n from public.shopping_lists;
        r := r || ' | 19 ohne Anmeldung kein Zugriff=' || (n = 0);
    exception when others then r := r || ' | 19 ohne Anmeldung kein Zugriff=true';
    end;

    raise exception 'ERGEBNIS%', r;
end;
$$;
