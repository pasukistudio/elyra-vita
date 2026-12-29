-- Nur lokal (pruefen.sh): zwei wirklich gleichzeitige Abholungen der
-- Neuigkeiten über dblink. Die erste hält ihre Transaktion offen; die zweite
-- darf weder warten noch dasselbe bekommen. Dazu: Der Cron-Auftrag ruft die
-- Edge Function auch, wenn nur Neuigkeiten dran sind.
create extension if not exists dblink;

insert into auth.users (id) values
    ('00000000-0000-4000-8000-0000000000f1'), ('00000000-0000-4000-8000-0000000000f2');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000f1","role":"authenticated"}', false);
insert into public.households (id, name) values ('00000000-0000-4000-8000-0000000000f3', 'Gleichzeitig');
insert into public.shopping_lists (id, household_id, name)
values ('00000000-0000-4000-8000-0000000000f4', '00000000-0000-4000-8000-0000000000f3', 'Einkauf');
reset role;
insert into public.household_members (household_id, user_id, created_at)
values ('00000000-0000-4000-8000-0000000000f3', '00000000-0000-4000-8000-0000000000f2', now() - interval '1 day');
insert into public.push_devices (token, user_id, environment, features)
values (repeat('f2', 32), '00000000-0000-4000-8000-0000000000f2', 'production', '{list_news}');
set role authenticated;
insert into public.shopping_list_items (id, household_id, list_id, name)
select gen_random_uuid(), '00000000-0000-4000-8000-0000000000f3', '00000000-0000-4000-8000-0000000000f4', 'x'
from generate_series(1, 5);
reset role;
select set_config('request.jwt.claims', '', false);
update private.list_news set created_at = created_at - interval '3 minutes';

create temp table news_ergebnis (r text);

do $$
declare
    conn text := format('host=%s port=%s dbname=%s user=%s',
        split_part(current_setting('unix_socket_directories'), ',', 1),
        current_setting('port'), current_database(), current_user);
    first_claim text;
    second_claim text;
    started timestamptz;
    r text := '';
begin
    insert into vault.decrypted_secrets (name, decrypted_secret) values
        ('push_project_url', 'https://beispiel.supabase.co'), ('push_dispatch_secret', 'geheim-123');
    r := r || ' | 1 Cron ruft die Funktion nur wegen Neuigkeiten=' ||
        (private.push_dispatch() is not null and not exists (select 1 from private.push_outbox where sent_at is null));
    delete from vault.decrypted_secrets;
    delete from net.test_requests;

    perform dblink_connect('eins', conn);
    perform dblink_connect('zwei', conn);
    perform dblink_exec('eins', 'set role service_role');
    perform dblink_exec('zwei', 'set role service_role');
    perform dblink_exec('eins', 'begin');
    select x into first_claim from dblink('eins', 'select public.list_news_claim()::text') as t(x text);
    started := clock_timestamp();
    select x into second_claim from dblink('zwei', 'select public.list_news_claim()::text') as t(x text);
    r := r || ' | 2 zweite Abholung wartet nicht=' || (clock_timestamp() - started < interval '2 seconds');
    r := r || ' | 3 zweite Abholung bekommt nichts=' || (second_claim::jsonb = '[]'::jsonb);
    perform dblink_exec('eins', 'commit');
    r := r || ' | 4 erste hat genau eine Mitteilung=' ||
        (jsonb_array_length(first_claim::jsonb) = 1
         and first_claim::jsonb -> 0 -> 'devices' -> 0 ->> 'token' = repeat('f2', 32));
    select x into second_claim from dblink('zwei', 'select public.list_news_claim()::text') as t(x text);
    r := r || ' | 5 auch danach nichts doppelt=' || (second_claim::jsonb = '[]'::jsonb);
    perform dblink_disconnect('eins');
    perform dblink_disconnect('zwei');
    insert into news_ergebnis values (r);
end;
$$;

delete from public.households where id = '00000000-0000-4000-8000-0000000000f3';
delete from auth.users where id in ('00000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000f2');
drop extension dblink;

do $$
declare
    r text := (select r from news_ergebnis);
begin
    raise exception 'ERGEBNIS fehlgeschlagen=% %',
        (select count(*) from regexp_matches(coalesce(r, '=false'), '=false', 'g')), r;
end;
$$;
