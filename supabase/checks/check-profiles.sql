-- Prüft den Namen im Haushalt (public.profiles): Die App sendet ihn mit einem
-- Upsert, wie PostgREST ihn baut (insert ... on conflict (id) do update). Aufruf
-- wie check-stage1.sql, nach allen Dateien in supabase/migrations/.
-- "ERGEBNIS fehlgeschlagen=0" heißt: alle Punkte bestanden; nichts bleibt gespeichert.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer
    b uuid := gen_random_uuid();   -- Mitglied
    x uuid := gen_random_uuid();   -- Fremder
    h uuid := gen_random_uuid();
    code text;
    n integer;
    name text;
    r text := '';
begin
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
    execute $f$
        create function pg_temp.upsert_name(u uuid, value text) returns void
        language sql as $g$
            insert into public.profiles (id, display_name) values (u, value)
            on conflict (id) do update set id = excluded.id, display_name = excluded.display_name;
        $g$;
    $f$;

    insert into auth.users (id) values (a), (b), (x);

    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);

    -- Erstes Senden legt die Zeile an (es gibt keinen Auslöser, der sie vorher anlegt).
    perform pg_temp.as_user(a);
    perform pg_temp.upsert_name(a, 'Anna');
    select display_name into name from public.profiles where id = a;
    r := r || ' | 1 Upsert legt Zeile an=' || (name is not distinct from 'Anna');

    -- Zweites Senden ändert sie.
    perform pg_temp.upsert_name(a, 'Anna B.');
    select display_name into name from public.profiles where id = a;
    r := r || ' | 2 Upsert aendert Namen=' || (name is not distinct from 'Anna B.');

    -- Das Mitglied sieht den Namen, der Fremde nicht.
    perform pg_temp.as_user(b);
    select display_name into name from public.profiles where id = a;
    r := r || ' | 3 Mitglied sieht Namen=' || (name is not distinct from 'Anna B.');
    perform pg_temp.as_user(x);
    select count(*) into n from public.profiles where id = a;
    r := r || ' | 4 Fremder sieht Namen nicht=' || (n = 0);

    -- Fremde Profile lassen sich weder anlegen noch ändern.
    perform pg_temp.as_user(x);
    r := r || ' | 5 fremdes Profil anlegen verboten=' || pg_temp.expect_error(
        format('select pg_temp.upsert_name(%L, %L)', b, 'Falsch'), 'new row violates row-level security policy%');
    r := r || ' | 6 fremdes Profil aendern verboten=' || pg_temp.expect_error(
        format('select pg_temp.upsert_name(%L, %L)', a, 'Falsch'), 'new row violates row-level security policy%');
    perform pg_temp.as_super();
    select display_name into name from public.profiles where id = a;
    r := r || ' | 7 Name unveraendert=' || (name is not distinct from 'Anna B.');

    -- Anonyme Sitzung darf keinen Namen setzen.
    perform pg_temp.as_user(b, true);
    r := r || ' | 8 anonym verboten=' || pg_temp.expect_error(
        format('select pg_temp.upsert_name(%L, %L)', b, 'Anonym'), 'new row violates row-level security policy%');

    perform pg_temp.as_super();
    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
