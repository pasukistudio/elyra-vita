-- Push-Mitteilungen für Haushaltspunkte (#186). Einrichtung: docs/push.md.
--
--  * push_devices: die Geräte-Kennungen (APNs) je Konto. Die App schreibt nur
--    über register_push_device() und forget_push_device().
--  * Jede echte Erledigung (nicht ausgelassen) kommt in die Warteschlange
--    private.push_outbox.
--  * pg_cron ruft jede Minute private.push_dispatch(). Gibt es eine fertige
--    Gruppe (Haushalt + Person: letzte Erledigung mindestens 2 Minuten alt
--    oder erste mindestens 10 Minuten), ruft sie über pg_net die Edge Function
--    push-dispatch. Adresse und Geheimnis stehen im Vault, nicht hier.
--  * Die Funktion holt die Gruppen mit push_claim() ab. Das Abholen markiert
--    sie im selben Schritt als gesendet: jede Erledigung höchstens einmal.
--    Was in der Wartezeit zurückgenommen wurde, fällt dabei weg.
--  * Empfänger werden erst beim Abholen bestimmt: Wer den Haushalt verlassen
--    hat, bekommt nichts mehr. Mit dem Konto verschwinden seine Kennungen.

begin;

create extension if not exists pg_net;

-- Geräte -------------------------------------------------------------------

create table public.push_devices (
    -- Die Kennung als Hex-Text, wie die App sie bekommt.
    token text primary key check (token ~ '^[0-9a-f]{64,200}$'),
    user_id uuid not null references auth.users(id) on delete cascade,
    -- Entwicklungs-Builds bekommen Kennungen für Apples Testserver.
    environment text not null check (environment in ('sandbox', 'production')),
    -- Einstellung „Wenn andere etwas erledigen“. Ausgeschaltet kommen nur
    -- noch Hintergrund-Pushes, die erledigte Erinnerungen zurückziehen.
    completion_alerts boolean not null default true,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);
create index on public.push_devices (user_id);

alter table public.push_devices enable row level security;
revoke all on public.push_devices from public, anon, authenticated;
-- Lesen nur die eigenen; daran erkennt die App auch, dass der Server Push kennt.
grant select on public.push_devices to authenticated;
create policy "own devices" on public.push_devices for select to authenticated
using (user_id = auth.uid());

-- Höchstens so viele Geräte je Konto; die am längsten nicht gemeldeten fallen weg.
create function private.push_device_limit() returns integer
language sql immutable as $$ select 10 $$;

-- Meldet das Gerät an (oder erneuert die Meldung). Eine Kennung gehört immer
-- dem Konto, das zuletzt auf dem Gerät angemeldet war.
create function public.register_push_device(
    device_token text, environment text, completion_alerts boolean)
returns void
language plpgsql security definer set search_path = '' as $$
declare cleaned text := lower(btrim(coalesce(device_token, '')));
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if cleaned !~ '^[0-9a-f]{64,200}$' then
        raise exception 'invalid token';
    end if;
    if environment is null or environment not in ('sandbox', 'production') then
        raise exception 'invalid environment';
    end if;

    -- clock_timestamp: Mehrere Meldungen in einer Transaktion behalten ihre Reihenfolge.
    insert into public.push_devices as d (token, user_id, environment, completion_alerts, updated_at)
    values (cleaned, auth.uid(), register_push_device.environment,
            coalesce(register_push_device.completion_alerts, true), clock_timestamp())
    on conflict (token) do update set
        user_id = excluded.user_id,
        environment = excluded.environment,
        completion_alerts = excluded.completion_alerts,
        updated_at = excluded.updated_at;

    delete from public.push_devices
    where user_id = auth.uid()
      and token not in (
          select token from public.push_devices
          where user_id = auth.uid()
          order by updated_at desc, token
          limit private.push_device_limit());
end;
$$;

-- Meldet ein Gerät ab. Auch ohne Anmeldung: Wer die Kennung kennt, ist das
-- Gerät selbst (oder Apple). So klappt es noch nach dem Abmelden.
create function public.forget_push_device(device_token text) returns void
language sql security definer set search_path = '' as $$
    delete from public.push_devices where token = lower(btrim(coalesce(device_token, '')));
$$;

-- Warteschlange --------------------------------------------------------------

create table private.push_outbox (
    completion_id uuid primary key references public.task_completions(id) on delete cascade,
    household_id uuid not null references public.households(id) on delete cascade,
    -- Wer erledigt hat; leer, wenn das Konto inzwischen gelöscht ist.
    user_id uuid references auth.users(id) on delete set null,
    created_at timestamptz not null default now(),
    -- Gesetzt beim Abholen (oder Verwerfen). Danach nie wieder gesendet.
    sent_at timestamptz
);
create index push_outbox_pending on private.push_outbox (household_id, user_id)
    where sent_at is null;
revoke all on private.push_outbox from public, anon, authenticated;

create function private.queue_completion_push() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    if not new.skipped then
        insert into private.push_outbox (completion_id, household_id, user_id)
        values (new.id, new.household_id, new.user_id)
        on conflict (completion_id) do nothing;
    end if;
    return new;
end;
$$;

create trigger queue_push after insert on public.task_completions
for each row execute function private.queue_completion_push();

-- Wartezeiten an einer Stelle.
create function private.push_wait() returns interval
language sql immutable as $$ select interval '2 minutes' $$;
create function private.push_max_wait() returns interval
language sql immutable as $$ select interval '10 minutes' $$;
create function private.push_too_old() returns interval
language sql immutable as $$ select interval '1 hour' $$;

-- Gibt es eine Gruppe, die jetzt dran ist?
create function private.push_ready() returns boolean
language sql stable security definer set search_path = '' as $$
    select exists (
        select 1 from private.push_outbox
        where sent_at is null
        group by household_id, user_id
        having max(created_at) <= now() - private.push_wait()
            or min(created_at) <= now() - private.push_max_wait());
$$;

-- Holt alle fertigen Gruppen ab und markiert sie als gesendet. Liefert je
-- Gruppe, was die Edge Function zum Senden braucht:
--   {household, household_name, user_name, lists[], items[{task, day, title,
--    points}], points, devices[{token, environment, alert}]}
-- Gruppen ohne Erledigung (alles zurückgenommen) oder ohne Gerät fehlen.
create function public.push_claim() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    g record;
    ids uuid[];
    member boolean;
    message jsonb;
    items jsonb;
    devices jsonb;
    result jsonb := '[]'::jsonb;
begin
    -- Aufräumen: Gesendetes nach einem Tag, Geräte nach 90 Tagen ohne Meldung.
    delete from private.push_outbox where sent_at < now() - interval '1 day';
    delete from public.push_devices where updated_at < now() - interval '90 days';

    for g in
        select household_id, user_id, max(created_at) as latest
        from private.push_outbox
        where sent_at is null
        group by household_id, user_id
        having max(created_at) <= now() - private.push_wait()
            or min(created_at) <= now() - private.push_max_wait()
    loop
        -- Sperren und markieren in einem Schritt. Was ein gleichzeitiger
        -- Aufruf schon gesperrt hat, wird übersprungen.
        with claimed as (
            update private.push_outbox o set sent_at = now()
            where o.completion_id in (
                select p.completion_id from private.push_outbox p
                where p.household_id = g.household_id
                  and p.user_id is not distinct from g.user_id
                  and p.sent_at is null
                for update skip locked)
              and o.sent_at is null
            returning o.completion_id)
        select array_agg(completion_id) into ids from claimed;

        -- Leer, schon von einem anderen Aufruf geholt, oder zu alt: nichts senden.
        continue when ids is null or g.latest < now() - private.push_too_old();

        select jsonb_agg(jsonb_build_object(
                   'task', c.task_id, 'day', c.due_on, 'title', c.title, 'points', c.points,
                   'list', l.name)
                 order by c.created_at)
        into items
        from public.task_completions c
        join public.todo_lists l on l.id = c.list_id
        where c.id = any(ids) and c.deleted_at is null and not c.skipped;
        continue when items is null;

        -- Wer erledigt hat und den Haushalt inzwischen verlassen hat (oder
        -- sein Konto gelöscht hat), wird nicht mehr genannt.
        member := g.user_id is not null and exists (
            select 1 from public.household_members m
            where m.household_id = g.household_id and m.user_id = g.user_id);

        select jsonb_agg(jsonb_build_object(
                   'token', d.token, 'environment', d.environment,
                   'alert', member and d.user_id <> g.user_id and d.completion_alerts)
                 order by d.token)
        into devices
        from public.push_devices d
        join public.household_members m on m.user_id = d.user_id
        where m.household_id = g.household_id;
        continue when devices is null;

        message := jsonb_build_object(
            'household', g.household_id,
            'household_name', (select name from public.households where id = g.household_id),
            'user_name', coalesce(
                (select nullif(btrim(display_name), '') from public.profiles where id = g.user_id), ''),
            'items', items,
            'devices', devices);
        result := result || jsonb_build_array(message);
    end loop;
    return result;
end;
$$;

-- Kennungen, die Apple nicht mehr annimmt.
create function public.push_forget_tokens(tokens text[]) returns integer
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
    delete from public.push_devices where token = any(tokens);
    get diagnostics n = row_count;
    return n;
end;
$$;

-- Ruft die Edge Function, wenn etwas dran ist. Adresse und Geheimnis kommen
-- aus dem Vault (docs/push.md); fehlen sie, passiert nichts.
create function private.push_dispatch() returns bigint
language plpgsql security definer set search_path = '' as $$
declare
    base text;
    secret text;
begin
    if not private.push_ready() then
        return null;
    end if;
    select decrypted_secret into base from vault.decrypted_secrets where name = 'push_project_url';
    select decrypted_secret into secret from vault.decrypted_secrets where name = 'push_dispatch_secret';
    if coalesce(base, '') = '' or coalesce(secret, '') = '' then
        return null;
    end if;
    return net.http_post(
        url := rtrim(base, '/') || '/functions/v1/push-dispatch',
        body := '{}'::jsonb,
        headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'x-dispatch-secret', secret),
        timeout_milliseconds := 30000);
end;
$$;

-- Rechte ---------------------------------------------------------------------

revoke all on function private.push_device_limit() from public, anon, authenticated;
revoke all on function private.queue_completion_push() from public, anon, authenticated;
revoke all on function private.push_wait() from public, anon, authenticated;
revoke all on function private.push_max_wait() from public, anon, authenticated;
revoke all on function private.push_too_old() from public, anon, authenticated;
revoke all on function private.push_ready() from public, anon, authenticated;
revoke all on function private.push_dispatch() from public, anon, authenticated;

revoke all on function public.register_push_device(text, text, boolean) from public, anon;
grant execute on function public.register_push_device(text, text, boolean) to authenticated;
revoke all on function public.forget_push_device(text) from public;
grant execute on function public.forget_push_device(text) to anon, authenticated;
-- Nur die Edge Function (mit dem geheimen Schlüssel) holt ab.
revoke all on function public.push_claim() from public, anon, authenticated;
revoke all on function public.push_forget_tokens(text[]) from public, anon, authenticated;
grant execute on function public.push_claim() to service_role;
grant execute on function public.push_forget_tokens(text[]) to service_role;

-- Jede Minute; meist ist nichts dran und es geht keine Anfrage hinaus.
select cron.schedule('push-dispatch', '* * * * *', 'select private.push_dispatch()');

commit;
