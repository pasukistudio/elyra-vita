-- Prüft Zugriffsregeln, Rollen, Einladungen, Zähler, Löschmarkierungen und das
-- Löschen von Konten (Stufe 1) mit erfundenen Nutzern. Gedacht für den
-- SQL-Editor oder psql als Rolle "postgres", nach allen Dateien in
-- supabase/migrations/.
--
-- Der Block endet immer mit einer Ausnahme, deshalb bleibt nichts gespeichert.
-- Die Meldung ist das Ergebnis: "ERGEBNIS fehlgeschlagen=0" heißt, dass alle
-- Punkte bestanden sind. Bei Fehlern steht je Punkt "=false" und, wo eine
-- Ausnahme erwartet wurde, die tatsächliche Meldung.
--
-- Erwartete Fehler werden mit ihrer genauen Meldung geprüft (expect_error):
-- Eine andere Ausnahme als die erwartete zählt als nicht bestanden.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer des Haushalts
    b uuid := gen_random_uuid();   -- Mitglied
    c uuid := gen_random_uuid();   -- anonyme Sitzung
    d uuid := gen_random_uuid();   -- wird später entfernt
    e uuid := gen_random_uuid();   -- Fehlversuche
    h uuid := gen_random_uuid();
    own_list uuid := gen_random_uuid();
    shared_list uuid := gen_random_uuid();
    b_list uuid := gen_random_uuid();
    own_item uuid := gen_random_uuid();
    shared_item uuid := gen_random_uuid();
    b_item uuid := gen_random_uuid();
    code text;
    code_digest text;
    first_seq bigint;
    second_seq bigint;
    stamp timestamptz;
    n integer;
    v uuid;
    ids uuid[];
    r text := '';
    rls_lists constant text := 'new row violates row-level security policy for table "shopping_lists"';
    rls_items constant text := 'new row violates row-level security policy for table "shopping_list_items"';
    same_scope constant text := 'child must live in the same scope as its list';
    owner_fixed constant text := 'owner and household cannot be changed';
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

    insert into auth.users (id) values (a), (b), (c), (d), (e);

    ------------------------------------------------------------------------
    -- A legt Haushalt, persönliche und gemeinsame Liste an.
    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    insert into public.shopping_lists (id, name) values (own_list, 'Privat');
    insert into public.shopping_lists (id, household_id, name) values (shared_list, h, 'Gemeinsam');
    insert into public.shopping_list_items (id, list_id, name) values (own_item, own_list, 'Milch');
    insert into public.shopping_list_items (id, household_id, list_id, name) values (shared_item, h, shared_list, 'Brot');
    set constraints all immediate;
    select count(*) into n from public.shopping_lists;
    r := r || ' | 1 A sieht beide Listen=' || (n = 2);

    -- Server überschreibt Zähler und Zeitstempel.
    insert into public.todo_lists (id, name, change_seq, updated_at)
    values (gen_random_uuid(), 'Zahlen', 999, '2000-01-01') returning id into v;
    select count(*) into n from public.todo_lists
    where id = v and change_seq <> 999 and updated_at > now() - interval '1 hour';
    r := r || ' | 2 Zaehler und Zeitstempel kommen vom Server (Anlegen)=' || (n = 1);
    update public.todo_lists set change_seq = 1, updated_at = '2000-01-01' where id = v;
    select count(*) into n from public.todo_lists
    where id = v and change_seq <> 1 and updated_at > now() - interval '1 hour';
    r := r || ' | 3 Zaehler und Zeitstempel kommen vom Server (Aendern)=' || (n = 1);

    ------------------------------------------------------------------------
    -- B ist fremd.
    perform pg_temp.as_user(b);
    select count(*) into n from public.shopping_lists;
    r := r || ' | 4 B sieht nichts=' || (n = 0);
    select count(*) into n from public.shopping_list_items;
    r := r || ' | 5 B sieht keine Artikel=' || (n = 0);
    r := r || ' | 6 B kann nicht in fremden Haushalt schreiben=' || pg_temp.expect_error(
        format('insert into public.shopping_lists (id, household_id, name) values (gen_random_uuid(), %L, %L)', h, 'Einbruch'),
        rls_lists);
    r := r || ' | 7 B kann nicht als A anlegen=' || pg_temp.expect_error(
        format('insert into public.shopping_lists (id, owner_id, name) values (gen_random_uuid(), %L, %L)', a, 'Fremd'),
        'rows can only be created for yourself');
    r := r || ' | 8 B kann sich nicht selbst eintragen=' || pg_temp.expect_error(
        format('insert into public.household_members (household_id, user_id) values (%L, %L)', h, b),
        'permission denied for table household_members');
    update public.shopping_lists set name = 'Gehackt' where id = shared_list;
    get diagnostics n = row_count;
    r := r || ' | 9 B kann fremde Liste nicht aendern=' || (n = 0);
    r := r || ' | 10 B darf nicht einladen=' || pg_temp.expect_error(
        format('select public.create_invitation(%L)', h), 'only owners can invite');
    r := r || ' | 11 B darf Einladung nicht selbst eintragen=' || pg_temp.expect_error(
        format('insert into public.household_invitations (household_id, code_hash) values (%L, %L)', h, 'abc'),
        'permission denied for table household_invitations');
    r := r || ' | 12 fremdes Konto: scope_seq liefert nichts=' || (public.scope_seq(a) is null);
    r := r || ' | 13 fremder Haushalt: scope_seq liefert nichts=' || (public.scope_seq(h) is null);
    r := r || ' | 14 eigenes Konto: scope_seq liefert Zahl=' || (public.scope_seq(b) is not null);

    -- Anonyme Sitzung.
    perform pg_temp.as_user(c, true);
    r := r || ' | 15 anonym darf nichts anlegen=' || pg_temp.expect_error(
        format('insert into public.todo_lists (id, name) values (gen_random_uuid(), %L)', 'Anonym'),
        'new row violates row-level security policy for table "todo_lists"');
    r := r || ' | 16 anonym darf keine Einladung annehmen=' || pg_temp.expect_error(
        'select public.accept_invitation(''irgendwas'')', 'account required');

    ------------------------------------------------------------------------
    -- Einladung: Code entsteht auf dem Server, Ablauf ist fest.
    perform pg_temp.as_user(a);
    code := public.create_invitation(h);
    r := r || ' | 17 Code hat 32 Zeichen=' || (length(code) = 32);
    select count(*) into n from public.household_invitations
    where household_id = h and expires_at - created_at = interval '7 days'
      and code_hash = encode(sha256(convert_to(code, 'UTF8')), 'hex');
    r := r || ' | 18 Ablauf fest 7 Tage, nur Hash gespeichert=' || (n = 1);
    r := r || ' | 19 Einladung nicht frei anlegbar (auch A nicht)=' || pg_temp.expect_error(
        format('insert into public.household_invitations (household_id, code_hash, expires_at) values (%L, %L, now() + interval ''10 years'')', h, 'abc'),
        'permission denied for table household_invitations');
    r := r || ' | 20 Ablauf nicht aenderbar=' || pg_temp.expect_error(
        format('update public.household_invitations set expires_at = now() + interval ''10 years'' where household_id = %L', h),
        'permission denied for table household_invitations');

    perform pg_temp.as_user(b);
    r := r || ' | 21 falscher Code gibt null=' || (public.accept_invitation('falsch') is null);
    r := r || ' | 22 B tritt bei=' || (public.accept_invitation(code) = h);
    select count(*) into n from public.shopping_lists;
    r := r || ' | 23 B sieht nach Einladung nur die gemeinsame=' || (n = 1);
    r := r || ' | 24 Code nur einmal=' || (public.accept_invitation(code) is null);

    ------------------------------------------------------------------------
    -- Mitglied bearbeitet und legt an (Fund 3).
    update public.shopping_list_items set is_completed = true where id = shared_item;
    get diagnostics n = row_count;
    r := r || ' | 25 B darf gemeinsame Artikel bearbeiten=' || (n = 1);

    insert into public.shopping_list_items (id, household_id, list_id, name)
    values (b_item, h, shared_list, 'Eier');
    set constraints all immediate;
    select count(*) into n from public.shopping_list_items where id = b_item and owner_id = b;
    r := r || ' | 26 B legt Artikel in Liste von A an (Besitzer bleibt B)=' || (n = 1);
    insert into public.shopping_lists (id, household_id, name) values (b_list, h, 'Von B');
    set constraints all immediate;
    perform pg_temp.as_user(a);
    insert into public.shopping_list_items (id, household_id, list_id, name)
    values (gen_random_uuid(), h, b_list, 'Von A in Liste von B');
    set constraints all immediate;
    select count(*) into n from public.shopping_list_items where list_id = b_list;
    r := r || ' | 27 A legt Artikel in Liste von B an=' || (n = 1);

    perform pg_temp.as_user(b);
    r := r || ' | 28 Artikel ohne Haushalt in gemeinsamer Liste abgelehnt=' || pg_temp.expect_error(
        format('insert into public.shopping_list_items (id, list_id, name) values (gen_random_uuid(), %L, %L); set constraints all immediate', shared_list, 'Quer'),
        same_scope);
    r := r || ' | 29 Artikel im Haushalt in persoenlicher Liste abgelehnt=' || pg_temp.expect_error(
        format('insert into public.shopping_list_items (id, household_id, list_id, name) values (gen_random_uuid(), %L, %L, %L); set constraints all immediate', h, own_list, 'Quer'),
        same_scope);
    r := r || ' | 30 B kann nicht in persoenliche Liste von A schreiben=' || pg_temp.expect_error(
        format('insert into public.shopping_list_items (id, list_id, name) values (gen_random_uuid(), %L, %L); set constraints all immediate', own_list, 'Quer'),
        same_scope);

    -- Besitzer und Bereich sind unveränderlich; hier greift der Auslöser, weil
    -- die Zugriffsregel die Änderung zulassen würde.
    r := r || ' | 31 Bereich laesst sich nicht aendern=' || pg_temp.expect_error(
        format('update public.shopping_list_items set household_id = null where id = %L', b_item),
        owner_fixed);
    r := r || ' | 32 Besitzer laesst sich nicht aendern (auf andere)=' || pg_temp.expect_error(
        format('update public.shopping_list_items set owner_id = %L where id = %L', a, b_item),
        owner_fixed);
    r := r || ' | 33 Besitzer laesst sich nicht aendern (auf sich selbst)=' || pg_temp.expect_error(
        format('update public.shopping_list_items set owner_id = %L where id = %L', b, shared_item),
        owner_fixed);
    r := r || ' | 34 Clients loeschen nicht hart=' || pg_temp.expect_error(
        format('delete from public.shopping_lists where id = %L', shared_list),
        'permission denied for table shopping_lists');

    ------------------------------------------------------------------------
    -- Rollen.
    r := r || ' | 35 Mitglied kann Rolle nicht aendern=' || pg_temp.expect_error(
        format('update public.household_members set role = ''owner'' where user_id = %L', b),
        'permission denied for table household_members');
    r := r || ' | 36 Mitglied kann Besitz nicht uebertragen=' || pg_temp.expect_error(
        format('select public.transfer_household_ownership(%L, %L)', h, b),
        'only owners can transfer ownership');
    delete from public.households where id = h;
    get diagnostics n = row_count;
    r := r || ' | 37 Mitglied kann Haushalt nicht loeschen=' || (n = 0);
    r := r || ' | 38 Mitglied kann Haushalt nur umbenennen=' || pg_temp.expect_error(
        format('update public.households set created_by = %L where id = %L', b, h),
        'permission denied for table households');
    update public.households set name = 'Umbenannt' where id = h;
    get diagnostics n = row_count;
    r := r || ' | 39 Mitglied darf Haushalt umbenennen=' || (n = 1);

    perform pg_temp.as_user(a);
    delete from public.household_members where user_id = a;
    get diagnostics n = row_count;
    r := r || ' | 40 Besitzer kann nicht austreten=' || (n = 0);
    r := r || ' | 41 Besitz nur an Mitglieder=' || pg_temp.expect_error(
        format('select public.transfer_household_ownership(%L, %L)', h, c),
        'new owner must be another member');
    r := r || ' | 42 Besitz nicht an sich selbst=' || pg_temp.expect_error(
        format('select public.transfer_household_ownership(%L, %L)', h, a),
        'new owner must be another member');
    perform public.transfer_household_ownership(h, b);
    select count(*) into n from public.household_members
    where household_id = h and ((user_id = a and role = 'member') or (user_id = b and role = 'owner'));
    r := r || ' | 43 Besitz uebertragen: B Besitzer, A Mitglied=' || (n = 2);
    r := r || ' | 44 A darf nach Uebertragung nicht mehr einladen=' || pg_temp.expect_error(
        format('select public.create_invitation(%L)', h), 'only owners can invite');
    perform pg_temp.as_super();
    r := r || ' | 45 zweiter Besitzer unmoeglich=' || pg_temp.expect_error(
        format('update public.household_members set role = ''owner'' where household_id = %L and user_id = %L', h, a),
        'duplicate key value violates unique constraint "household_members_one_owner"');
    perform pg_temp.as_user(b);
    perform public.transfer_household_ownership(h, a);
    select count(*) into n from public.household_members
    where household_id = h and user_id = a and role = 'owner';
    r := r || ' | 46 Besitz zurueck an A=' || (n = 1);

    ------------------------------------------------------------------------
    -- Zähler: A bearbeitet im Haushalt, die Nummer steigt.
    perform pg_temp.as_user(a);
    first_seq := public.scope_seq(h);
    update public.shopping_list_items set quantity = 3 where id = shared_item;
    second_seq := public.scope_seq(h);
    r := r || ' | 47 Zaehler steigt=' || (second_seq > first_seq);
    select count(*) into n from public.shopping_list_items
    where household_id = h and change_seq > first_seq and change_seq <= second_seq;
    r := r || ' | 48 Aenderung ueber Nummer auffindbar=' || (n = 1);

    -- Löschmarkierung bleibt.
    update public.shopping_list_items set deleted_at = now() where id = shared_item;
    select deleted_at into stamp from public.shopping_list_items where id = shared_item;
    update public.shopping_list_items set deleted_at = null where id = shared_item;
    select count(*) into n from public.shopping_list_items where id = shared_item and deleted_at is not null;
    r := r || ' | 49 Geloeschtes bleibt geloescht=' || (n = 1 and stamp is not null);

    -- Gesperrte Bereiche und Funktionen.
    r := r || ' | 50 purge_deleted fuer Konten gesperrt=' || pg_temp.expect_error(
        'select private.purge_deleted()', 'permission denied for function purge_deleted');
    r := r || ' | 51 Zaehlertabelle gesperrt=' || pg_temp.expect_error(
        'select * from private.change_counters', 'permission denied for table change_counters');
    r := r || ' | 52 Versuchstabelle gesperrt=' || pg_temp.expect_error(
        'select * from private.invitation_attempts', 'permission denied for table invitation_attempts');
    perform pg_temp.as_anon();
    r := r || ' | 53 ohne Anmeldung kein Zugriff (Tabelle)=' || pg_temp.expect_error(
        'select count(*) from public.shopping_lists', 'permission denied for table shopping_lists');
    r := r || ' | 54 ohne Anmeldung kein Zugriff (purge_deleted)=' || pg_temp.expect_error(
        'select private.purge_deleted()', 'permission denied for schema private');
    r := r || ' | 55 ohne Anmeldung kein Zugriff (scope_seq)=' || pg_temp.expect_error(
        format('select public.scope_seq(%L)', a), 'permission denied for function scope_seq');

    ------------------------------------------------------------------------
    -- Entfernen und Austritt.
    perform pg_temp.as_user(a);
    code := public.create_invitation(h);
    perform pg_temp.as_user(d);
    perform public.accept_invitation(code);
    select count(*) into n from public.shopping_lists;
    r := r || ' | 56 D sieht nach Beitritt die zwei gemeinsamen Listen=' || (n = 2);
    perform pg_temp.as_user(a);
    delete from public.household_members where user_id = d;
    get diagnostics n = row_count;
    r := r || ' | 57 Besitzer entfernt Mitglied=' || (n = 1);
    perform pg_temp.as_user(d);
    select count(*) into n from public.shopping_lists;
    r := r || ' | 58 entferntes Mitglied sieht nichts mehr=' || (n = 0);
    r := r || ' | 59 entferntes Mitglied kann nicht schreiben=' || pg_temp.expect_error(
        format('insert into public.shopping_lists (id, household_id, name) values (gen_random_uuid(), %L, %L)', h, 'Zurueck'),
        rls_lists);
    r := r || ' | 60 entferntes Mitglied: scope_seq liefert nichts=' || (public.scope_seq(h) is null);
    update public.shopping_list_items set name = 'Gehackt' where id = shared_item;
    get diagnostics n = row_count;
    r := r || ' | 61 entferntes Mitglied kann nicht aendern=' || (n = 0);

    perform pg_temp.as_user(b);
    delete from public.household_members where user_id = b;
    get diagnostics n = row_count;
    r := r || ' | 62 Mitglied tritt selbst aus=' || (n = 1);
    select count(*) into n from public.shopping_lists where household_id = h;
    r := r || ' | 63 ausgetretenes Mitglied sieht den Haushalt nicht mehr=' || (n = 0);
    perform pg_temp.as_user(a);
    select count(*) into n from public.shopping_list_items where id = b_item and owner_id = b;
    r := r || ' | 64 Eintraege des Ausgetretenen bleiben im Haushalt=' || (n = 1);

    ------------------------------------------------------------------------
    -- Abgelaufene Codes und Fehlversuche.
    code := public.create_invitation(h);
    code_digest := encode(sha256(convert_to(code, 'UTF8')), 'hex');
    perform pg_temp.as_super();
    update public.household_invitations set expires_at = now() - interval '1 minute'
    where household_invitations.code_hash = code_digest;
    perform pg_temp.as_user(d);
    r := r || ' | 65 abgelaufener Code gibt null=' || (public.accept_invitation(code) is null);

    perform pg_temp.as_user(a);
    code := public.create_invitation(h);
    perform pg_temp.as_user(e);
    for n in 1..5 loop
        r := r || ' | 66.' || n || ' Fehlversuch gibt null=' || (public.accept_invitation('falsch' || n) is null);
    end loop;
    r := r || ' | 67 danach gesperrt, auch mit richtigem Code=' || pg_temp.expect_error(
        format('select public.accept_invitation(%L)', code), 'too many failed attempts');
    perform pg_temp.as_super();
    update private.invitation_attempts set locked_until = now() - interval '1 minute' where user_id = e;
    perform pg_temp.as_user(e);
    r := r || ' | 68 nach der Sperre geht der richtige Code=' || (public.accept_invitation(code) = h);
    perform pg_temp.as_super();
    select failures into n from private.invitation_attempts where user_id = e;
    r := r || ' | 69 Erfolg setzt Zaehler zurueck=' || (n = 0);

    ------------------------------------------------------------------------
    -- Konto löschen.
    declare
        f uuid := gen_random_uuid();
        g uuid := gen_random_uuid();
        h2 uuid := gen_random_uuid();
        f_shared uuid := gen_random_uuid();
        f_private uuid := gen_random_uuid();
        g_item uuid := gen_random_uuid();
        f_item uuid := gen_random_uuid();
        p uuid := gen_random_uuid();
        q uuid := gen_random_uuid();
        h3 uuid := gen_random_uuid();
        q_list uuid := gen_random_uuid();
        before_seq bigint;
    begin
        insert into auth.users (id) values (f), (g), (p), (q);

        perform pg_temp.as_user(f);
        insert into public.households (id, name) values (h2, 'F');
        insert into public.shopping_lists (id, household_id, name) values (f_shared, h2, 'Gemeinsam');
        insert into public.shopping_lists (id, name) values (f_private, 'Privat');
        insert into public.shopping_list_items (id, household_id, list_id, name) values (f_item, h2, f_shared, 'F');
        set constraints all immediate;
        code := public.create_invitation(h2);
        perform pg_temp.as_user(g);
        perform public.accept_invitation(code);
        insert into public.shopping_list_items (id, household_id, list_id, name) values (g_item, h2, f_shared, 'G');
        set constraints all immediate;

        perform pg_temp.as_super();
        select seq into before_seq from private.change_counters where scope_id = h2;
        delete from auth.users where id = f;

        select count(*) into n from public.household_members where household_id = h2 and user_id = g and role = 'owner';
        r := r || ' | 70 Konto des Besitzers geloescht: Mitglied wird Besitzer=' || (n = 1);
        select count(*) into n from public.shopping_lists where id = f_shared and owner_id = g and deleted_at is null;
        r := r || ' | 71 gemeinsame Liste bleibt, Besitzer ist jetzt G=' || (n = 1);
        select count(*) into n from public.shopping_list_items where household_id = h2 and owner_id = g;
        r := r || ' | 72 gemeinsame Artikel bleiben=' || (n = 2);
        select count(*) into n from public.shopping_lists where id = f_private;
        r := r || ' | 73 persoenliche Liste entfaellt=' || (n = 0);
        r := r || ' | 74 Aenderung bekommt neue Nummer=' || ((select seq from private.change_counters where scope_id = h2) > before_seq);
        r := r || ' | 75 Umstellung des Besitzers gilt nur innerhalb des Loeschens=' || (coalesce(current_setting('private.reassign_owner', true), 'off') = 'off');
        perform pg_temp.as_user(g);
        select count(*) into n from public.shopping_lists where household_id = h2;
        r := r || ' | 76 G sieht die Liste weiter=' || (n = 1);
        perform pg_temp.as_super();

        delete from auth.users where id = g;
        select count(*) into n from public.households where id = h2;
        r := r || ' | 77 letztes Mitglied geloescht: Haushalt verschwindet=' || (n = 0);
        select count(*) into n from public.shopping_lists where household_id = h2;
        r := r || ' | 78 samt gemeinsamer Zeilen=' || (n = 0);

        -- Mitglied (nicht Besitzer) löscht sein Konto.
        perform pg_temp.as_user(p);
        insert into public.households (id, name) values (h3, 'P');
        code := public.create_invitation(h3);
        perform pg_temp.as_user(q);
        perform public.accept_invitation(code);
        insert into public.shopping_lists (id, household_id, name) values (q_list, h3, 'Von Q');
        set constraints all immediate;
        perform pg_temp.as_super();
        delete from auth.users where id = q;
        select count(*) into n from public.shopping_lists where id = q_list and owner_id = p;
        r := r || ' | 79 Mitglied geloescht: gemeinsame Liste geht an den Besitzer=' || (n = 1);
        select count(*) into n from public.household_members where household_id = h3 and user_id = p and role = 'owner';
        r := r || ' | 80 Besitzer bleibt Besitzer=' || (n = 1);
    end;

    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
