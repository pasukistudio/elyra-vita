-- Mitteilung, wenn jemand etwas auf die geteilte Einkaufsliste setzt.
-- Beschreibung und Ausrollen: docs/push.md.
--
--  * Neue, offene Einträge in Haushaltslisten kommen nach private.list_news.
--    Nur Verweise, keine Texte; nach zwei Tagen gelöscht.
--  * Autor ist owner_id. Beim Anlegen durch die App erzwingt stamp_change,
--    dass das die angemeldete Person ist. Über Home Assistant ist es die
--    Person, die den Zugang ausgestellt hat.
--  * private.list_news_due() sagt, wer jetzt eine Mitteilung bekommt. Alle
--    Zeiten stehen in private.list_news_timing().
--  * pg_cron ruft wie bisher private.push_dispatch(); push_ready() kennt nun
--    beide Quellen. Die Edge Function holt mit list_news_claim() ab, was im
--    selben Schritt als gemeldet gilt.
--  * private.push_outbox (Haushaltspunkte) bleibt unverändert.
--
-- Abschalten ohne Rückbau: siehe docs/push.md.

begin;

-- Einstellung je Person ------------------------------------------------------

-- Ohne Zeile gilt: an.
create table public.push_preferences (
    user_id uuid not null references auth.users(id) on delete cascade,
    area text not null check (area in ('shopping', 'todo')),
    enabled boolean not null,
    -- Wann zuletzt umgeschaltet wurde: Älteres wird nicht nachgemeldet.
    updated_at timestamptz not null default now(),
    primary key (user_id, area)
);
alter table public.push_preferences enable row level security;
revoke all on public.push_preferences from public, anon, authenticated;
-- Lesen nur die eigenen; daran erkennt die App auch, dass der Server das kennt.
grant select on public.push_preferences to authenticated;
create policy "own preferences" on public.push_preferences for select to authenticated
using (user_id = (select auth.uid()));

create function public.set_push_preference(area text, enabled boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if set_push_preference.area is null or set_push_preference.area not in ('shopping', 'todo') then
        raise exception 'unknown area';
    end if;
    if set_push_preference.enabled is null then
        raise exception 'value required';
    end if;
    insert into public.push_preferences as p (user_id, area, enabled)
    values (auth.uid(), set_push_preference.area, set_push_preference.enabled)
    on conflict on constraint push_preferences_pkey do update
        set enabled = excluded.enabled, updated_at = now()
        where p.enabled is distinct from excluded.enabled;
end;
$$;

-- Was ein Gerät versteht -------------------------------------------------------

-- Ältere App-Versionen melden nichts und bekommen keine neuen Arten.
alter table public.push_devices add column features text[] not null default '{}';

-- Bewusst eine zweite Funktion ohne Vorgabewert: So bleibt der Aufruf älterer
-- App-Versionen (drei Angaben) eindeutig.
create function public.register_push_device(
    device_token text, environment text, completion_alerts boolean, features text[])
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
    insert into public.push_devices as d
        (token, user_id, environment, completion_alerts, features, updated_at)
    values (cleaned, auth.uid(), register_push_device.environment,
            coalesce(register_push_device.completion_alerts, true),
            -- Unbekanntes schadet nicht, Unsinn und Mengen werden nicht gespeichert.
            array(select distinct f from unnest(register_push_device.features) f
                  where f ~ '^[a-z_]{1,30}$' order by f limit 10),
            clock_timestamp())
    on conflict (token) do update set
        user_id = excluded.user_id,
        environment = excluded.environment,
        completion_alerts = excluded.completion_alerts,
        features = excluded.features,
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

-- Ältere App-Versionen: dasselbe Gerät versteht danach nichts Neues mehr.
create or replace function public.register_push_device(
    device_token text, environment text, completion_alerts boolean)
returns void
language sql security definer set search_path = '' as $$
    select public.register_push_device(device_token, environment, completion_alerts, '{}'::text[]);
$$;

-- Neuigkeiten -------------------------------------------------------------------

create table private.list_news (
    area text not null check (area in ('shopping', 'todo')),
    -- Eintrag der Liste; ohne Fremdschlüssel, weil die Tabelle vom Bereich abhängt.
    item_id uuid not null,
    household_id uuid not null,
    author_id uuid not null,
    created_at timestamptz not null default now(),
    primary key (area, item_id),
    -- Verlässt der Autor den Haushalt (oder verschwindet eines von beiden),
    -- gibt es nichts mehr zu melden.
    foreign key (household_id, author_id)
        references public.household_members (household_id, user_id) on delete cascade
);
create index on private.list_news (household_id, author_id);
create index on private.list_news (created_at);

-- Je Person, Haushalt und Bereich: zuletzt gemeldet, zuletzt angesehen.
create table private.list_notice (
    user_id uuid not null,
    household_id uuid not null,
    area text not null check (area in ('shopping', 'todo')),
    notified_at timestamptz,
    seen_at timestamptz,
    primary key (user_id, household_id, area),
    foreign key (household_id, user_id)
        references public.household_members (household_id, user_id) on delete cascade
);
create index on private.list_notice (household_id, user_id);

-- Ohne Regeln: Zugriff nur über die Funktionen unten.
alter table private.list_news enable row level security;
alter table private.list_notice enable row level security;
revoke all on private.list_news, private.list_notice from public, anon, authenticated;

-- Alle Zeiten an einer Stelle.
create function private.list_news_timing(
    out wait interval,          -- so lange nach dem letzten Eintrag
    out max_wait interval,      -- spätestens so lange nach dem ersten
    out gap_seen interval,      -- Abstand, wenn die Liste seither angesehen wurde
    out gap_unseen interval,    -- Abstand sonst
    out max_age interval,       -- Älteres wird nicht mehr gemeldet; so lange stellt Apple zu
    out keep interval)          -- danach gelöscht
language sql immutable set search_path = '' as $$
    select interval '2 minutes', interval '5 minutes', interval '15 minutes',
           interval '3 hours', interval '4 hours', interval '2 days';
$$;

-- Läuft nur bei wirklich neuen Zeilen: Ein Upsert auf eine vorhandene ID ist
-- für Postgres eine Änderung und löst AFTER INSERT nicht aus.
create function private.queue_shopping_news() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    -- Nur, wenn der Autor Mitglied ist und es jemanden zu benachrichtigen gibt.
    insert into private.list_news (area, item_id, household_id, author_id)
    select 'shopping', new.id, m.household_id, m.user_id
    from public.household_members m
    where m.household_id = new.household_id and m.user_id = new.owner_id
      and exists (
          select 1 from public.household_members o
          where o.household_id = new.household_id and o.user_id <> new.owner_id)
    on conflict (area, item_id) do nothing;
    return null;
end;
$$;

create trigger queue_news after insert on public.shopping_list_items
for each row when (new.household_id is not null and new.deleted_at is null and not new.is_completed)
execute function private.queue_shopping_news();

-- Wer bekommt jetzt eine Mitteilung? Eine Zeile je Person, Haushalt und
-- Bereich; authors in der Reihenfolge ihres ersten Eintrags.
create function private.list_news_due()
returns table (user_id uuid, household_id uuid, area text, authors uuid[])
language sql stable security definer set search_path = '' as $$
    with news as (
        -- Was noch auf einer Liste steht und offen ist. Weitere Bereiche kommen
        -- hier mit union all dazu.
        select n.area, n.household_id, n.author_id, n.created_at
        from private.list_news n
        cross join private.list_news_timing() t
        join public.shopping_list_items i on i.id = n.item_id
        join public.shopping_lists l on l.id = i.list_id
        where n.area = 'shopping' and n.created_at > now() - t.max_age
          and i.deleted_at is null and not i.is_completed
          and l.deleted_at is null and not l.is_archived
    ), per_author as (
        select m.user_id, m.household_id, n.area, n.author_id,
               min(n.created_at) as first_at, max(n.created_at) as last_at
        from news n
        cross join private.list_news_timing() t
        join public.household_members m
            on m.household_id = n.household_id and m.user_id <> n.author_id
        left join private.list_notice s
            on s.user_id = m.user_id and s.household_id = m.household_id and s.area = n.area
        left join public.push_preferences p
            on p.user_id = m.user_id and p.area = n.area
        where coalesce(p.enabled, true)
          -- Nur, was neu ist seit Beitritt, Einschalten, letzter Mitteilung und
          -- letztem Ansehen (greatest übergeht leere Werte).
          and n.created_at > greatest(m.created_at, p.updated_at, s.notified_at, s.seen_at)
          -- Sperre nach einer Mitteilung.
          and (s.notified_at is null
               or s.notified_at <= now() - t.gap_unseen
               or (s.seen_at > s.notified_at and s.notified_at <= now() - t.gap_seen))
          and exists (
              select 1 from public.push_devices d
              where d.user_id = m.user_id and 'list_news' = any(d.features))
        group by m.user_id, m.household_id, n.area, n.author_id
    )
    select a.user_id, a.household_id, a.area, array_agg(a.author_id order by a.first_at, a.author_id)
    from per_author a
    cross join private.list_news_timing() t
    group by a.user_id, a.household_id, a.area, t.wait, t.max_wait
    having max(a.last_at) <= now() - t.wait or min(a.first_at) <= now() - t.max_wait;
$$;

-- Holt ab, was dran ist, und merkt es im selben Schritt als gemeldet. Je
-- Mitteilung: {household, area, authors[Namen, leer = ohne Namen],
-- expires_in (Sekunden), devices[{token, environment}]}
create function public.list_news_claim() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare result jsonb;
begin
    -- Immer nur eine Abholung zugleich. Die Sperre endet mit der Transaktion;
    -- die nächste Anweisung einer späteren Abholung sieht dann notified_at.
    if not pg_try_advisory_xact_lock(hashtextextended('private.list_news_claim', 0)) then
        return '[]'::jsonb;
    end if;

    with due as materialized (
        select * from private.list_news_due()
    ), marked as (
        insert into private.list_notice as s (user_id, household_id, area, notified_at)
        select d.user_id, d.household_id, d.area, now() from due d
        on conflict (user_id, household_id, area) do update set notified_at = excluded.notified_at
        returning s.user_id, s.household_id, s.area
    )
    select jsonb_agg(jsonb_build_object(
        'household', d.household_id,
        'area', d.area,
        'authors', (
            select jsonb_agg(btrim(coalesce(p.display_name, '')) order by a.position)
            from unnest(d.authors) with ordinality a(id, position)
            left join public.profiles p on p.id = a.id),
        'expires_in', (select extract(epoch from t.max_age)::integer from private.list_news_timing() t),
        'devices', (
            select jsonb_agg(jsonb_build_object('token', v.token, 'environment', v.environment)
                             order by v.token)
            from public.push_devices v
            where v.user_id = d.user_id and 'list_news' = any(v.features))))
    into result
    from due d
    join marked using (user_id, household_id, area);
    return coalesce(result, '[]'::jsonb);
end;
$$;

-- Der Bereich ist auf dem Bildschirm, mit dem Stand von vor seconds_ago
-- Sekunden (letzter Abgleich). Eine Dauer statt einer Uhrzeit: So zählt nur
-- die Uhr des Servers, und was seit dem Abgleich kam, gilt nicht als gesehen.
create function public.mark_list_seen(household uuid, area text, seconds_ago integer) returns void
language plpgsql security definer set search_path = '' as $$
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if mark_list_seen.area is null or mark_list_seen.area not in ('shopping', 'todo') then
        raise exception 'unknown area';
    end if;
    if household is null or not private.is_member(household) then
        raise exception 'not a member of this household';
    end if;
    insert into private.list_notice as s (user_id, household_id, area, seen_at)
    values (auth.uid(), household, mark_list_seen.area,
            now() - make_interval(secs => least(greatest(coalesce(seconds_ago, 0), 0), 86400)))
    on conflict on constraint list_notice_pkey do update
        set seen_at = greatest(s.seen_at, excluded.seen_at);
end;
$$;

-- Der Auftrag push-dispatch fragt jetzt beide Quellen.
create or replace function private.push_ready() returns boolean
language sql stable security definer set search_path = '' as $$
    select exists (
        select 1 from private.push_outbox
        where sent_at is null
        group by household_id, user_id
        having max(created_at) <= now() - private.push_wait()
            or min(created_at) <= now() - private.push_max_wait())
        or exists (select 1 from private.list_news_due());
$$;

create function private.purge_list_news() returns integer
language sql security definer set search_path = '' as $$
    with gone as (
        delete from private.list_news
        where created_at < now() - (select keep from private.list_news_timing())
        returning 1)
    select count(*)::integer from gone;
$$;

-- Rechte ---------------------------------------------------------------------

revoke all on function
    private.list_news_timing(), private.queue_shopping_news(), private.list_news_due(),
    private.purge_list_news(), private.push_ready()
from public, anon, authenticated;

revoke all on function
    public.set_push_preference(text, boolean),
    public.mark_list_seen(uuid, text, integer),
    public.register_push_device(text, text, boolean, text[]),
    public.register_push_device(text, text, boolean)
from public, anon;
grant execute on function
    public.set_push_preference(text, boolean),
    public.mark_list_seen(uuid, text, integer),
    public.register_push_device(text, text, boolean, text[]),
    public.register_push_device(text, text, boolean)
to authenticated;

-- Nur die Edge Function (mit dem geheimen Schlüssel) holt ab.
revoke all on function public.list_news_claim() from public, anon, authenticated;
grant execute on function public.list_news_claim() to service_role;

-- Stündlich, damit auch weg ist, was niemand abholt.
select cron.schedule('list-news-purge', '17 * * * *', 'select private.purge_list_news()');

commit;
