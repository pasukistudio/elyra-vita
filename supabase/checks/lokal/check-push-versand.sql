-- Nur lokal (pruefen.sh): der Aufruf der Edge Function über pg_net und zwei
-- wirklich gleichzeitige Abholungen. net.http_post und vault sind hier
-- Attrappen (supabase-nachbau.sql); die Anfragen landen in net.test_requests.
-- Zwei eigene Verbindungen über dblink: Die erste holt ab und hält ihre
-- Transaktion offen, die zweite darf weder warten noch dasselbe bekommen.
create extension if not exists dblink;

insert into auth.users (id) values
    ('00000000-0000-4000-8000-0000000000e1'), ('00000000-0000-4000-8000-0000000000e2');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000e1","role":"authenticated"}', false);
begin;
insert into public.households (id, name) values ('00000000-0000-4000-8000-0000000000e3', 'Versand');
insert into public.todo_lists (id, household_id, name, counts_points)
values ('00000000-0000-4000-8000-0000000000e4', '00000000-0000-4000-8000-0000000000e3', 'Wohnung', true);
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, cooldown_minutes, points, next_due)
values ('00000000-0000-4000-8000-0000000000e5', '00000000-0000-4000-8000-0000000000e3',
        '00000000-0000-4000-8000-0000000000e4', 'Waesche', 'on_demand', 30, 3, current_date);
commit;
reset role;
select set_config('request.jwt.claims', '', false);
insert into public.household_members (household_id, user_id)
values ('00000000-0000-4000-8000-0000000000e3', '00000000-0000-4000-8000-0000000000e2');
insert into public.push_devices (token, user_id, environment)
values (repeat('e2', 32), '00000000-0000-4000-8000-0000000000e2', 'production');

create temp table versand_ergebnis (r text);

do $$
declare
    task text := '00000000-0000-4000-8000-0000000000e5';
    req net.test_requests;
    req_id bigint;
    r text := '';
begin
    -- Ohne Vault-Einträge: nichts.
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims',
        '{"sub":"00000000-0000-4000-8000-0000000000e1","role":"authenticated"}', true);
    perform public.complete_task(gen_random_uuid(), task::uuid, current_date, current_date);
    perform set_config('role', 'none', true);
    perform set_config('request.jwt.claims', '', true);

    r := r || ' | 1 vor der Wartezeit kein Aufruf=' ||
        (private.push_dispatch() is null and not exists (select 1 from net.test_requests));
    update private.push_outbox set created_at = created_at - interval '3 minutes' where sent_at is null;
    r := r || ' | 2 ohne Vault kein Aufruf=' ||
        (private.push_dispatch() is null and not exists (select 1 from net.test_requests));

    insert into vault.decrypted_secrets (name, decrypted_secret) values
        ('push_project_url', 'https://beispiel.supabase.co/'),
        ('push_dispatch_secret', 'geheim-123');
    req_id := private.push_dispatch();
    select * into req from net.test_requests t where t.id = req_id;
    r := r || ' | 3 Aufruf mit Geheimnis=' ||
        (req.url = 'https://beispiel.supabase.co/functions/v1/push-dispatch'
         and req.headers ->> 'x-dispatch-secret' = 'geheim-123'
         and req.headers ->> 'Authorization' is null);
    r := r || ' | 4 Aufrufen nur fuer den Besitzer=' ||
        (not has_function_privilege('authenticated', 'private.push_dispatch()', 'execute')
         and not has_function_privilege('service_role', 'private.push_dispatch()', 'execute'));
    insert into versand_ergebnis values (r);
end;
$$;

-- Für die zweite Prüfung muss die Warteschlange gespeichert sein.
update private.push_outbox set created_at = created_at - interval '3 minutes' where sent_at is null;
delete from vault.decrypted_secrets;
delete from net.test_requests;

do $$
declare
    conn text := format('host=%s port=%s dbname=%s user=%s',
        split_part(current_setting('unix_socket_directories'), ',', 1),
        current_setting('port'), current_database(), current_user);
    first_claim text;
    second_claim text;
    started timestamptz;
    r text := (select r from versand_ergebnis);
begin
    perform dblink_connect('eins', conn);
    perform dblink_connect('zwei', conn);
    perform dblink_exec('eins', 'set role service_role');
    perform dblink_exec('zwei', 'set role service_role');

    perform dblink_exec('eins', 'begin');
    select x into first_claim from dblink('eins', 'select public.push_claim()::text') as t(x text);
    started := clock_timestamp();
    select x into second_claim from dblink('zwei', 'select public.push_claim()::text') as t(x text);
    r := r || ' | 5 zweite Abholung wartet nicht=' || (clock_timestamp() - started < interval '2 seconds');
    r := r || ' | 6 zweite Abholung bekommt nichts=' || (second_claim::jsonb = '[]'::jsonb);
    perform dblink_exec('eins', 'commit');
    r := r || ' | 7 erste Abholung hat die Mitteilung=' ||
        (jsonb_array_length(first_claim::jsonb) = 1
         and first_claim::jsonb -> 0 -> 'devices' -> 0 ->> 'token' = repeat('e2', 32));
    select x into second_claim from dblink('zwei', 'select public.push_claim()::text') as t(x text);
    r := r || ' | 8 auch danach nichts doppelt=' || (second_claim::jsonb = '[]'::jsonb);

    perform dblink_disconnect('eins');
    perform dblink_disconnect('zwei');
    delete from versand_ergebnis;
    insert into versand_ergebnis values (r);
end;
$$;

delete from public.households where id = '00000000-0000-4000-8000-0000000000e3';
delete from auth.users where id in ('00000000-0000-4000-8000-0000000000e1', '00000000-0000-4000-8000-0000000000e2');
drop extension dblink;

do $$
declare
    r text := (select r from versand_ergebnis);
begin
    raise exception 'ERGEBNIS fehlgeschlagen=% %',
        (select count(*) from regexp_matches(coalesce(r, '=false'), '=false', 'g')), r;
end;
$$;
