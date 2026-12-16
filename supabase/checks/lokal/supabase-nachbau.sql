-- Nachbau der Supabase-Teile, die die Migrationen brauchen, für ein leeres
-- lokales Postgres (siehe pruefen.sh). Nur zum Prüfen, nie im echten Projekt.
--
-- Nachgebaut: die Rollen anon, authenticated, service_role, das Schema auth
-- mit auth.users, auth.uid() und auth.jwt() wie in Supabase (lesen die
-- Einstellung request.jwt.claims), die Standardrechte, die Supabase neuen
-- Tabellen und Funktionen in public mitgibt, cron.schedule, net.http_post
-- und vault.decrypted_secrets als Attrappen.

create role anon nologin noinherit;
create role authenticated nologin noinherit;
create role service_role nologin noinherit bypassrls;
grant anon, authenticated, service_role to current_user;

create schema auth;
create table auth.users (
    id uuid primary key,
    email text unique,
    created_at timestamptz not null default now()
);

create function auth.jwt() returns jsonb language sql stable as $$
    select coalesce(
        nullif(current_setting('request.jwt.claim', true), ''),
        nullif(current_setting('request.jwt.claims', true), '')
    )::jsonb;
$$;

create function auth.uid() returns uuid language sql stable as $$
    select coalesce(
        nullif(current_setting('request.jwt.claim.sub', true), ''),
        (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
    )::uuid;
$$;

grant usage on schema auth to anon, authenticated, service_role;
grant execute on all functions in schema auth to anon, authenticated, service_role;
grant usage on schema public to anon, authenticated, service_role;

-- Supabase gibt neuen Objekten in public diese Rechte mit.
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;

-- pg_cron gibt es lokal nicht: pruefen.sh entfernt "create extension pg_cron".
create schema cron;
create function cron.schedule(name text, spec text, command text) returns bigint
language sql as $$ select 1::bigint $$;

-- pg_net gibt es lokal auch nicht: pruefen.sh entfernt "create extension pg_net".
-- Die Attrappe merkt sich die Anfragen, damit die Prüfskripte sie sehen.
create schema net;
create table net.test_requests (
    id bigserial primary key,
    url text not null,
    headers jsonb not null,
    body jsonb not null
);
create function net.http_post(
    url text, body jsonb default '{}'::jsonb, params jsonb default '{}'::jsonb,
    headers jsonb default '{"Content-Type": "application/json"}'::jsonb,
    timeout_milliseconds integer default 5000) returns bigint
language sql as $$
    insert into net.test_requests (url, headers, body) values (url, headers, body) returning id;
$$;

-- Vault wie in Supabase: lesbar nur für den Besitzer (postgres).
create schema vault;
create table vault.decrypted_secrets (
    name text primary key,
    decrypted_secret text
);
