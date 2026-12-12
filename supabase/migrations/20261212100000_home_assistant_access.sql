-- Zugang für Home Assistant zu genau einer Einkaufsliste (Issue #155).
-- Vertrag, Einrichtung und Widerruf: docs/home-assistant.md.
--
-- Sicherheitsmodell
--  * Home Assistant bekommt weder ein Passwort noch den Servicekonto-Schlüssel,
--    sondern einen zufälligen Token (244 Zufallsbits). Gespeichert wird nur
--    sein SHA-256-Hash. Ein Token gilt für genau eine Einkaufsliste und
--    handelt im Namen der Person, die ihn ausgestellt hat.
--  * Bei jedem Aufruf wird neu geprüft: nicht widerrufen, Liste nicht
--    gelöscht, die Person ist noch Besitzerin (persönliche Liste) oder noch
--    Mitglied des Haushalts (gemeinsame Liste). Sonst immer dieselbe Meldung
--    "invalid token", damit niemand erfährt, woran es lag.
--  * Home Assistant ruft vier Funktionen mit dem öffentlichen Schlüssel auf
--    (Rolle anon). Sie lesen und schreiben nur Einträge dieser einen Liste,
--    begrenzen Länge und Anzahl und höchstens 60 Aufrufe je Minute und Token.
--    Die Funktionen sind "volatile": PostgREST nimmt sie nur per POST an, der
--    Token steht also im Rumpf und nie in der Adresse.
--  * Geschrieben wird über die normalen Auslöser (change_seq, updated_at,
--    Bereichsprüfung). Die App übernimmt Änderungen aus Home Assistant beim
--    nächsten Abgleich wie die eines anderen Geräts; Löschen setzt nur
--    deleted_at.

begin;

-- Tokens ------------------------------------------------------------------

create table private.ha_tokens (
    id uuid primary key default gen_random_uuid(),
    -- SHA-256 des Tokens als Hex; der Token selbst wird nirgends gespeichert.
    token_hash text not null unique,
    user_id uuid not null references auth.users(id) on delete cascade,
    list_id uuid not null references public.shopping_lists(id) on delete cascade,
    label text not null check (char_length(label) between 1 and 60),
    created_at timestamptz not null default now(),
    last_used_at timestamptz,
    revoked_at timestamptz,
    -- Ratenbegrenzung: Aufrufe im laufenden Minutenfenster.
    window_started_at timestamptz not null default now(),
    window_count integer not null default 0
);
create index on private.ha_tokens (user_id);
create index on private.ha_tokens (list_id);

-- Ohne Regeln: Zugriff nur über die Funktionen unten.
alter table private.ha_tokens enable row level security;
revoke all on private.ha_tokens from public, anon, authenticated;

-- Hilfsfunktionen -----------------------------------------------------------

-- Wie ShoppingText.key in der App: klein, ß als ss, ohne Akzente, nur
-- Buchstabenfolgen, mit einem Leerzeichen verbunden ("2 Äpfel!" -> "apfel").
-- Die App faltet alle Akzente; hier sind es die gängigen lateinischen.
create function private.shopping_key(value text) returns text
language sql immutable set search_path = '' as $$
    select array_to_string(array(
        select w from regexp_split_to_table(
            lower(translate(
                replace(replace(value, 'ẞ', 'ss'), 'ß', 'ss'),
                'ÀÁÂÃÄÅàáâãäåĀāÇçĆćČčÈÉÊËèéêëĒēĚěÌÍÎÏìíîïĪīÑñŃńÒÓÔÕÖØòóôõöøŌōÙÚÛÜùúûüŪūÝýÿŽžŹźŻżŠšŚśŁłĐđ',
                'AAAAAAaaaaaaAaCcCcCcEEEEeeeeEeEeIIIIiiiiIiNnNnOOOOOOooooooOoUUUUuuuuUuYyyZzZzZzSsSsLlDd')),
            '[^[:alpha:]]+') as w
        where w <> ''), ' ');
$$;

-- Bereinigt einen Text aus Home Assistant: Leerraum zusammenfassen, keine
-- Steuerzeichen, Länge begrenzen. Leere Namen sind nicht erlaubt.
create function private.ha_clean(value text, max_length integer, allow_empty boolean)
returns text
language plpgsql immutable set search_path = '' as $$
declare cleaned text;
begin
    if value is null then
        raise exception using errcode = 'PT400', message = 'text required';
    end if;
    -- Vor dem Bearbeiten grob begrenzen, damit riesige Eingaben nicht teuer werden.
    if octet_length(value) > max_length * 8 then
        raise exception using errcode = 'PT400', message = 'text too long';
    end if;
    cleaned := btrim(regexp_replace(value, '\s+', ' ', 'g'));
    if cleaned ~ '[[:cntrl:]]' then
        raise exception using errcode = 'PT400', message = 'invalid characters';
    end if;
    if char_length(cleaned) > max_length then
        raise exception using errcode = 'PT400', message = 'text too long';
    end if;
    if cleaned = '' and not allow_empty then
        raise exception using errcode = 'PT400', message = 'text required';
    end if;
    return cleaned;
end;
$$;

-- Prüft den Token und zählt den Aufruf. Liefert Token-ID, ausstellende Person,
-- Liste und Haushalt. Jeder Fehler heißt "invalid token".
create function private.ha_use_token(token text,
    out token_id uuid, out user_id uuid, out list_id uuid, out household_id uuid)
language plpgsql volatile set search_path = '' as $$
declare
    t private.ha_tokens;
    l public.shopping_lists;
begin
    if token is null or token !~ '^evha_[0-9a-f]{64}$' then
        raise exception using errcode = 'PT401', message = 'invalid token';
    end if;

    select * into t from private.ha_tokens
    where token_hash = encode(sha256(convert_to(token, 'UTF8')), 'hex')
    for update;
    if not found or t.revoked_at is not null then
        raise exception using errcode = 'PT401', message = 'invalid token';
    end if;

    select * into l from public.shopping_lists where id = t.list_id;
    if not found or l.deleted_at is not null then
        raise exception using errcode = 'PT401', message = 'invalid token';
    end if;
    if l.household_id is null then
        if l.owner_id is distinct from t.user_id then
            raise exception using errcode = 'PT401', message = 'invalid token';
        end if;
    elsif not exists (
        select 1 from public.household_members m
        where m.household_id = l.household_id and m.user_id = t.user_id
    ) then
        raise exception using errcode = 'PT401', message = 'invalid token';
    end if;

    -- Höchstens 60 Aufrufe je Minute. Der abgelehnte Aufruf zählt nicht (die
    -- Ausnahme rollt zurück), der Zähler steht dann aber schon auf 60.
    if t.window_started_at <= now() - interval '1 minute' then
        t.window_started_at := now();
        t.window_count := 0;
    end if;
    if t.window_count >= 60 then
        raise exception using errcode = 'PT429', message = 'rate limit exceeded';
    end if;
    update private.ha_tokens set
        window_started_at = t.window_started_at,
        window_count = t.window_count + 1,
        last_used_at = now()
    where id = t.id;

    token_id := t.id;
    user_id := t.user_id;
    list_id := t.list_id;
    household_id := l.household_id;
end;
$$;

create function private.ha_item_json(item public.shopping_list_items) returns jsonb
language sql stable set search_path = '' as $$
    select jsonb_build_object(
        'id', item.id,
        'name', item.name,
        'note', item.note,
        'quantity', item.quantity,
        'unit', item.unit,
        'category', item.category,
        'is_completed', item.is_completed,
        'completed_at', item.completed_at,
        'sort_order', item.sort_order,
        'created_at', item.created_at,
        'updated_at', item.updated_at);
$$;

-- Ausstellen (gemeinsamer Kern für App und SQL-Editor). Der Token kommt nur
-- als Rückgabewert heraus, einmal.
create function private.issue_ha_token(issuer uuid, target_list uuid,
    token_label text default 'Home Assistant')
returns text
language plpgsql volatile set search_path = '' as $$
declare
    l public.shopping_lists;
    cleaned text;
    token text;
begin
    if issuer is null then
        raise exception 'account required';
    end if;
    select * into l from public.shopping_lists where id = target_list;
    if not found or l.deleted_at is not null
       or (l.household_id is null and l.owner_id is distinct from issuer)
       or (l.household_id is not null and not exists (
            select 1 from public.household_members m
            where m.household_id = l.household_id and m.user_id = issuer)) then
        raise exception 'list not found';
    end if;

    cleaned := btrim(coalesce(token_label, ''));
    if char_length(cleaned) not between 1 and 60 then
        raise exception 'invalid label';
    end if;
    if (select count(*) from private.ha_tokens
        where user_id = issuer and revoked_at is null) >= 10 then
        raise exception 'too many tokens';
    end if;

    token := 'evha_' || replace(gen_random_uuid()::text, '-', '')
                     || replace(gen_random_uuid()::text, '-', '');
    insert into private.ha_tokens (token_hash, user_id, list_id, label)
    values (encode(sha256(convert_to(token, 'UTF8')), 'hex'), issuer, target_list, cleaned);
    return token;
end;
$$;

revoke all on function
    private.shopping_key(text),
    private.ha_clean(text, integer, boolean),
    private.ha_use_token(text),
    private.ha_item_json(public.shopping_list_items),
    private.issue_ha_token(uuid, uuid, text)
from public, anon, authenticated;

-- Für Home Assistant (Rolle anon) --------------------------------------------

-- Die Liste mit allen nicht gelöschten Einträgen, offene zuerst.
create function public.ha_shopping_list(token text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    access record;
    l public.shopping_lists;
begin
    access := private.ha_use_token(token);
    select * into l from public.shopping_lists where id = access.list_id;
    return jsonb_build_object(
        'list', jsonb_build_object(
            'id', l.id,
            'name', l.name,
            'is_archived', l.is_archived,
            'shared', l.household_id is not null,
            'updated_at', l.updated_at),
        'items', coalesce((
            select jsonb_agg(private.ha_item_json(i)
                             order by i.is_completed, i.sort_order, i.created_at, i.id)
            from (
                select * from public.shopping_list_items
                where list_id = l.id and deleted_at is null
                order by is_completed, sort_order, created_at, id
                limit 500
            ) i
        ), '[]'::jsonb));
end;
$$;

-- Hinzufügen wie in der App (ShoppingListEditing.add): Steht derselbe Artikel
-- schon offen mit der Einheit "Stück" auf der Liste, wird die Menge um 1
-- erhöht ("merged": true). Sonst neuer Eintrag ans Ende. Der Name wird für
-- Vorschläge gemerkt (shopping_list_history).
create function public.ha_shopping_add(token text, item_name text, item_note text default '')
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    access record;
    cleaned_name text;
    cleaned_note text;
    key text;
    existing public.shopping_list_items;
    created public.shopping_list_items;
    remembered uuid;
    stamp timestamptz := date_trunc('milliseconds', now());
begin
    access := private.ha_use_token(token);
    cleaned_name := private.ha_clean(item_name, 200, false);
    cleaned_note := private.ha_clean(coalesce(item_note, ''), 1000, true);
    key := private.shopping_key(cleaned_name);

    -- Liste sperren: gleichzeitige Aufrufe vergeben sonst dieselbe Position
    -- oder legen denselben Artikel doppelt an.
    perform 1 from public.shopping_lists where id = access.list_id for update;

    -- Gemerkte Namen: wie ShoppingListEditing.remember.
    select id into remembered from public.shopping_list_history
    where list_id = access.list_id and deleted_at is null
      and private.shopping_key(name) = key
    order by last_used_at desc, id
    limit 1;
    if remembered is not null then
        update public.shopping_list_history set last_used_at = now() where id = remembered;
    else
        insert into public.shopping_list_history
            (id, owner_id, household_id, list_id, name, last_used_at, created_at)
        values (gen_random_uuid(), access.user_id, access.household_id, access.list_id,
                cleaned_name, stamp, stamp);
    end if;

    select * into existing from public.shopping_list_items
    where list_id = access.list_id and deleted_at is null and not is_completed
      and lower(unit) = lower('Stück') and private.shopping_key(name) = key
    order by sort_order, created_at, id
    limit 1;
    if found then
        update public.shopping_list_items set quantity = quantity + 1
        where id = existing.id
        returning * into existing;
        return private.ha_item_json(existing) || jsonb_build_object('merged', true);
    end if;

    if (select count(*) from public.shopping_list_items
        where list_id = access.list_id and deleted_at is null) >= 300 then
        raise exception using errcode = 'PT400', message = 'too many items';
    end if;

    insert into public.shopping_list_items
        (id, owner_id, household_id, list_id, name, note, sort_order, created_at)
    values (
        gen_random_uuid(), access.user_id, access.household_id, access.list_id,
        cleaned_name, cleaned_note,
        coalesce((select max(sort_order) from public.shopping_list_items
                  where list_id = access.list_id and deleted_at is null), -1) + 1,
        stamp)
    returning * into created;
    return private.ha_item_json(created) || jsonb_build_object('merged', false);
end;
$$;

-- Umbenennen, Notiz ändern, abhaken. Leere Werte (null) bleiben, wie sie sind.
create function public.ha_shopping_update(token text, item_id uuid,
    item_name text default null, item_note text default null, completed boolean default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    access record;
    item public.shopping_list_items;
begin
    access := private.ha_use_token(token);
    if item_name is null and item_note is null and completed is null then
        raise exception using errcode = 'PT400', message = 'nothing to change';
    end if;

    select * into item from public.shopping_list_items
    where id = item_id and list_id = access.list_id and deleted_at is null
    for update;
    if not found then
        raise exception using errcode = 'PT404', message = 'item not found';
    end if;

    if item_name is not null then
        item.name := private.ha_clean(item_name, 200, false);
    end if;
    if item_note is not null then
        item.note := private.ha_clean(item_note, 1000, true);
    end if;
    -- Wie ShoppingListItem.update: abhaken setzt den Zeitpunkt, zurücknehmen
    -- leert ihn. Unverändert bleibt der alte Zeitpunkt.
    if completed is not null and completed is distinct from item.is_completed then
        item.is_completed := completed;
        item.completed_at := case when completed then date_trunc('milliseconds', now()) end;
    end if;

    update public.shopping_list_items set
        name = item.name, note = item.note,
        is_completed = item.is_completed, completed_at = item.completed_at
    where id = item.id
    returning * into item;
    return private.ha_item_json(item);
end;
$$;

-- Löschen heißt: deleted_at setzen. Unbekannte oder schon gelöschte IDs werden
-- übergangen; die Antwort nennt die tatsächlich gelöschten.
create function public.ha_shopping_remove(token text, item_ids uuid[]) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    access record;
    removed uuid[];
begin
    access := private.ha_use_token(token);
    if item_ids is null or cardinality(item_ids) = 0 or cardinality(item_ids) > 100 then
        raise exception using errcode = 'PT400', message = 'between 1 and 100 ids required';
    end if;

    with done as (
        update public.shopping_list_items set deleted_at = now()
        where list_id = access.list_id and deleted_at is null and id = any(item_ids)
        returning id
    )
    select coalesce(array_agg(id order by id), '{}') into removed from done;
    return jsonb_build_object('removed', to_jsonb(removed));
end;
$$;

-- Für die App (angemeldete Person) -------------------------------------------

create function public.create_ha_token(target_list uuid, token_label text default 'Home Assistant')
returns text
language plpgsql volatile security definer set search_path = '' as $$
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    return private.issue_ha_token(auth.uid(), target_list, token_label);
end;
$$;

-- Eigene Tokens, ohne Hash.
create function public.list_ha_tokens()
returns table (id uuid, list_id uuid, label text, created_at timestamptz,
               last_used_at timestamptz, revoked_at timestamptz)
language sql stable security definer set search_path = '' as $$
    select t.id, t.list_id, t.label, t.created_at, t.last_used_at, t.revoked_at
    from private.ha_tokens t
    where t.user_id = auth.uid()
    order by t.created_at desc;
$$;

-- Widerruf eigener Tokens; true, wenn ein gültiger Token widerrufen wurde.
create function public.revoke_ha_token(token_id uuid) returns boolean
language plpgsql volatile security definer set search_path = '' as $$
begin
    if auth.uid() is null then
        raise exception 'account required';
    end if;
    update private.ha_tokens set revoked_at = now()
    where id = token_id and user_id = auth.uid() and revoked_at is null;
    return found;
end;
$$;

-- Rechte ----------------------------------------------------------------------
-- Supabase gibt neuen Funktionen in public Rechte für anon und authenticated
-- mit. Zuerst entziehen, dann gezielt vergeben.

revoke all on function
    public.ha_shopping_list(text),
    public.ha_shopping_add(text, text, text),
    public.ha_shopping_update(text, uuid, text, text, boolean),
    public.ha_shopping_remove(text, uuid[]),
    public.create_ha_token(uuid, text),
    public.list_ha_tokens(),
    public.revoke_ha_token(uuid)
from public, anon, authenticated;

grant execute on function
    public.ha_shopping_list(text),
    public.ha_shopping_add(text, text, text),
    public.ha_shopping_update(text, uuid, text, text, boolean),
    public.ha_shopping_remove(text, uuid[])
to anon;

grant execute on function
    public.create_ha_token(uuid, text),
    public.list_ha_tokens(),
    public.revoke_ha_token(uuid)
to authenticated;

commit;
