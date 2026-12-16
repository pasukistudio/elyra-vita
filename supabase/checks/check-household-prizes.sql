-- Prüft den Preis für die Monatswertung (#185). Aufruf wie check-stage1.sql,
-- nach allen Dateien in supabase/migrations/. "ERGEBNIS fehlgeschlagen=0" heißt:
-- alle Punkte bestanden; nichts bleibt gespeichert.
do $$
declare
    a uuid := gen_random_uuid();   -- Besitzer
    b uuid := gen_random_uuid();   -- Mitglied
    c uuid := gen_random_uuid();   -- war Mitglied, ist ausgetreten
    x uuid := gen_random_uuid();   -- Fremder mit eigenem Haushalt
    h uuid := gen_random_uuid();
    h2 uuid := gen_random_uuid();
    lst uuid := gen_random_uuid();
    plain uuid := gen_random_uuid();
    own uuid := gen_random_uuid();
    other uuid := gen_random_uuid();
    gone uuid := gen_random_uuid();
    -- Sicher im laufenden, kommenden und vergangenen Monat, auch kurz nach dem Wechsel.
    this_month date := date_trunc('month', (now() at time zone 'UTC') - interval '14 hours')::date;
    next_month date := (date_trunc('month', (now() at time zone 'UTC') - interval '14 hours') + interval '1 month')::date;
    past_month date := (date_trunc('month', (now() at time zone 'UTC') - interval '14 hours') - interval '1 month')::date;
    far_month date := (date_trunc('month', (now() at time zone 'UTC') + interval '14 hours') + interval '2 months')::date;
    p text;
    who uuid;
    n integer;
    code text;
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

    insert into auth.users (id) values (a), (b), (c), (x);

    perform pg_temp.as_user(a);
    insert into public.households (id, name) values (h, 'Test');
    insert into public.todo_lists (id, household_id, name, counts_points) values (lst, h, 'Wohnung', true);
    insert into public.todo_lists (id, household_id, name) values (plain, h, 'Ohne Punkte');
    insert into public.todo_lists (id, household_id, name, counts_points) values (gone, h, 'Weg', true);
    insert into public.todo_lists (id, name, counts_points) values (own, 'Privat', true);
    set constraints all immediate;
    code := public.create_invitation(h);
    perform pg_temp.as_user(b);
    perform public.accept_invitation(code);
    perform pg_temp.as_user(a);
    code := public.create_invitation(h);
    perform pg_temp.as_user(c);
    perform public.accept_invitation(code);

    perform pg_temp.as_user(x);
    insert into public.households (id, name) values (h2, 'Fremd');
    insert into public.todo_lists (id, household_id, name, counts_points) values (other, h2, 'Fremd', true);
    set constraints all immediate;

    -- B setzt den Preis, A ändert ihn.
    perform pg_temp.as_user(b);
    perform public.set_household_prize(lst, current_date, '  Pizza ausgeben  ');
    select prize, updated_by into p, who from public.household_prizes where list_id = lst and month = this_month;
    r := r || ' | 1 Mitglied setzt Preis (gekuerzt, Monatsanfang)=' || (p = 'Pizza ausgeben' and who = b);
    perform pg_temp.as_user(a);
    perform public.set_household_prize(lst, this_month, 'Kino');
    select prize, updated_by into p, who from public.household_prizes where list_id = lst and month = this_month;
    r := r || ' | 2 anderes Mitglied aendert=' || (p = 'Kino' and who = a);
    perform public.set_household_prize(lst, next_month, 'Fruehstueck');
    select count(*) into n from public.household_prizes where list_id = lst;
    r := r || ' | 3 kommender Monat erlaubt=' || (n = 2);
    perform public.set_household_prize(lst, next_month, '   ');
    select count(*) into n from public.household_prizes where list_id = lst and month = next_month;
    r := r || ' | 4 leerer Text entfernt=' || (n = 0);
    perform public.set_household_prize(lst, next_month, null);
    r := r || ' | 4b Leeren ohne Preis schadet nicht=true';

    r := r || ' | 5 Text hoechstens 80 Zeichen=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', lst, this_month, repeat('x', 81)), 'prize too long');
    perform public.set_household_prize(lst, this_month, repeat('x', 80));
    perform public.set_household_prize(lst, this_month, 'Kino');
    r := r || ' | 5b 80 Zeichen gehen=true';
    r := r || ' | 6 vergangener Monat gesperrt=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', lst, past_month, 'Eis'), 'month closed');
    r := r || ' | 7 weiter voraus gesperrt=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', lst, far_month, 'Eis'), 'month too far ahead');
    r := r || ' | 8 Liste ohne Punkte=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', plain, this_month, 'Eis'), 'list does not count points');
    r := r || ' | 9 persoenliche Liste nicht=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', own, this_month, 'Eis'), 'list not found');
    r := r || ' | 10 Liste eines fremden Haushalts=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', other, this_month, 'Eis'), 'list not found');

    -- Ein schon festgehaltener Preis eines vergangenen Monats bleibt.
    perform pg_temp.as_super();
    insert into public.household_prizes (household_id, list_id, month, prize, updated_by)
    values (h, lst, past_month, 'Alt', a);
    perform pg_temp.as_user(a);
    r := r || ' | 11 vergangenen Preis nicht leeren=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', lst, past_month, ''), 'month closed');

    -- Direktes Schreiben ist nicht erlaubt, auch nicht für Mitglieder.
    r := r || ' | 12 kein direktes Einfuegen=' || pg_temp.expect_error(
        format('insert into public.household_prizes (household_id, list_id, month, prize) values (%L, %L, %L, ''x'')', h, lst, next_month),
        'permission denied for table household_prizes');
    r := r || ' | 13 kein direktes Aendern=' || pg_temp.expect_error(
        'update public.household_prizes set prize = ''x''', 'permission denied for table household_prizes');
    r := r || ' | 14 kein direktes Loeschen=' || pg_temp.expect_error(
        'delete from public.household_prizes', 'permission denied for table household_prizes');
    select count(*) into n from public.household_prizes where household_id = h;
    r := r || ' | 15 Mitglied liest alle Monate=' || (n = 2);

    -- Fremder, anon, anonyme Sitzung.
    perform pg_temp.as_user(x);
    select count(*) into n from public.household_prizes where household_id = h;
    r := r || ' | 16 Fremder sieht nichts=' || (n = 0);
    r := r || ' | 17 Fremder setzt nichts=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', lst, this_month, 'Eis'), 'list not found');
    perform pg_temp.as_anon();
    r := r || ' | 18 anon ohne Ausfuehrungsrecht=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', lst, this_month, 'Eis'),
        'permission denied for function set_household_prize');
    r := r || ' | 19 anon liest nicht=' || pg_temp.expect_error(
        'select count(*) from public.household_prizes', 'permission denied for table household_prizes');
    perform pg_temp.as_user(b, true);
    r := r || ' | 20 anonyme Sitzung nicht erlaubt=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', lst, this_month, 'Eis'), 'account required');

    -- C tritt aus und darf danach weder lesen noch schreiben.
    perform pg_temp.as_user(c);
    delete from public.household_members where household_id = h and user_id = c;
    select count(*) into n from public.household_prizes where household_id = h;
    r := r || ' | 21 Ausgetretener sieht nichts=' || (n = 0);
    r := r || ' | 22 Ausgetretener setzt nichts=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', lst, this_month, 'Eis'), 'list not found');

    -- Eine gelöschte Liste nimmt ihre Preise mit.
    perform pg_temp.as_user(a);
    perform public.set_household_prize(gone, this_month, 'Eis');
    update public.todo_lists set deleted_at = now() where id = gone;
    perform pg_temp.as_super();
    select count(*) into n from public.household_prizes where list_id = gone;
    r := r || ' | 23 mit der Liste geloescht=' || (n = 0);
    perform pg_temp.as_user(a);
    r := r || ' | 24 geloeschte Liste nimmt keinen Preis=' || pg_temp.expect_error(
        format('select public.set_household_prize(%L, %L, %L)', gone, this_month, 'Eis'), 'list not found');

    -- Konto löschen: Der Preis bleibt ohne Person.
    perform pg_temp.as_user(b);
    perform public.set_household_prize(lst, next_month, 'Fruehstueck');
    perform public.delete_account();
    perform pg_temp.as_super();
    select count(*) into n from public.household_prizes
    where list_id = lst and month = next_month and updated_by is null;
    r := r || ' | 25 nach Kontoloeschung ohne Person=' || (n = 1);

    -- Der Fremde ist allein in seinem Haushalt: Mit dem Konto gehen Haushalt und Preis.
    perform pg_temp.as_user(x);
    perform public.set_household_prize(other, this_month, 'Eis');
    perform public.delete_account();
    perform pg_temp.as_super();
    select count(*) into n from public.household_prizes where household_id = h2;
    r := r || ' | 26 mit dem eigenen Haushalt geloescht=' || (n = 0);

    delete from public.households where id = h;
    select count(*) into n from public.household_prizes where household_id = h;
    r := r || ' | 27 mit dem Haushalt geloescht=' || (n = 0);

    perform pg_temp.as_super();
    select count(*) into n from regexp_matches(r, '=false', 'g');
    raise exception 'ERGEBNIS fehlgeschlagen=% %', n, r;
end;
$$;
