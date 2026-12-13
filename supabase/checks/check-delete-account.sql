-- Prüft delete_account (Issue #34): das eigene Konto löschen, auch nachdem man
-- einen Haushalt verlassen hat. Aufruf wie check-stage1.sql, nach allen Dateien
-- in supabase/migrations/. "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte
-- bestanden; nichts bleibt gespeichert.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer
    b uuid := gen_random_uuid();   -- war Mitglied, ist ausgetreten
    h uuid := gen_random_uuid();
    own_list uuid := gen_random_uuid();    -- persönlich, von B
    shared_list uuid := gen_random_uuid(); -- im Haushalt, von B angelegt
    shared_item uuid := gen_random_uuid(); -- von A in der Liste von B
    code text;
    n integer;
    r text := '';
begin
    execute $f$
        create function pg_temp.as_user(u uuid) returns void
        language plpgsql as $g$
        begin
            perform set_config('role', 'authenticated', true);
            perform set_config('request.jwt.claims',
                json_build_object('sub', u, 'role', 'authenticated')::text, true);
        end $g$;
    $f$;
    execute $f$
        create function pg_temp.as_super() returns void language plpgsql as $g$
        begin
            perform set_config('role', 'none', true);
            perform set_config('request.jwt.claims', '', true);
        end $g$;
    $f$;

    insert into auth.users (id) values (a), (b);

    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    code := public.create_invitation(h);

    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);
    insert into public.shopping_lists (id, name) values (own_list, 'Eigene');
    insert into public.shopping_lists (id, name, household_id) values (shared_list, 'Gemeinsam', h);

    perform pg_temp.as_user(a);
    insert into public.shopping_list_items (id, list_id, household_id, name)
        values (shared_item, shared_list, h, 'Milch');
    set constraints all immediate;

    -- B tritt aus und löscht erst danach das Konto.
    perform pg_temp.as_user(b);
    delete from public.household_members where household_id = h and user_id = b;
    perform public.delete_account();
    set constraints all immediate;

    perform pg_temp.as_super();
    select count(*) into n from auth.users where id = b;
    r := r || ' | 1 Konto ist weg=' || (n = 0);
    select count(*) into n from auth.users where id = a;
    r := r || ' | 2 andere Konten bleiben=' || (n = 1);
    select count(*) into n from public.shopping_lists where id = shared_list and owner_id = a;
    r := r || ' | 3 gemeinsame Liste bleibt und gehoert dem Besitzer=' || (n = 1);
    select count(*) into n from public.shopping_list_items where id = shared_item;
    r := r || ' | 4 Artikel des anderen Mitglieds bleibt=' || (n = 1);
    select count(*) into n from public.shopping_lists where id = own_list;
    r := r || ' | 5 persoenliche Liste entfaellt=' || (n = 0);

    perform set_config('role', 'anon', true);
    begin
        perform public.delete_account();
        r := r || ' | 6 ohne Anmeldung kein Zugriff=false';
    exception when insufficient_privilege then
        r := r || ' | 6 ohne Anmeldung kein Zugriff=true';
    end;

    perform pg_temp.as_super();
    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
