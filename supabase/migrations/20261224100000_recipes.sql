-- Rezepte und Rezeptbücher im Abgleich (Issue #26, Plan
-- Ablage/Plan-Rezepte-Abgleich.md, Abschnitt 2).
--
--  * Drei Tabellen wie die Listen (Stufe 1): recipes, recipe_books und
--    recipe_book_entries. Jede trägt owner_id und household_id (leer =
--    persönlich), Zähler, Zeitstempel und Löschmarkierung; Zugriffsregeln je
--    Befehl wie seit dem Nachschärfen (#43). Clients löschen nie hart.
--  * Zutaten und Schritte stehen als JSON im Rezept (ingredients, steps), in
--    der Reihenfolge der Liste. Bei gleichzeitiger Bearbeitung gewinnt das
--    zuletzt gespeicherte Rezept ganz.
--  * Bilder: nur die Adresse (image_url), keine eigenen Fotos.
--  * Ein Bucheintrag hat eine feste ID aus Buch und Rezept
--    (private.recipe_book_entry_id): die ersten 16 Bytes von
--    sha256('<buch-id>/<rezept-id>'), beide klein geschrieben. Legt ein Gerät
--    denselben Eintrag neu an, ist es dieselbe Zeile; zwei Geräte erzeugen nie
--    zwei Einträge für dasselbe Paar. Schickt ein Gerät einen gelöschten
--    Eintrag ausdrücklich ohne Löschmarkierung (deleted_at = null), gilt er
--    wieder: Ein Rezept, das aus einem Buch genommen und später wieder
--    hineingelegt wird, bekommt dieselbe ID. Für alle anderen Tabellen bleibt
--    Gelöschtes gelöscht (stamp_change mit Argument, siehe unten).
--  * Ein Bucheintrag liegt im selben Bereich wie sein Buch und sein Rezept.
--  * Grenzen als Prüfungen in der Datenbank (auch gegen fremde Apps); die App
--    prüft dieselben vor dem Hochladen und lässt Ungültiges lokal liegen.
--    Höchstens 5.000 Rezepte und 200 Bücher je Bereich.
--  * Teilen eines Rezeptbuchs im Haushalt (share_recipe_book) kommt mit einer
--    eigenen Migration. Die Tabellen sehen den Haushalt schon vor.
--  * Konto löschen und das nächtliche Leeren kennen die neuen Tabellen.
--  * Vorhandene Tabellen und Zeilen ändern sich nicht.

begin;

-- Prüfungen ---------------------------------------------------------------
-- Ohne Nebenwirkung und für jeden gleich: Sie laufen in den Prüfregeln der
-- Tabellen im Namen der angemeldeten Person.

create function private.recipe_book_entry_id(book uuid, recipe uuid) returns uuid
language sql immutable set search_path = '' as $$
    select encode(substring(sha256(convert_to(book::text || '/' || recipe::text, 'UTF8')) from 1 for 16), 'hex')::uuid;
$$;

-- Leer oder eine Web-Adresse (http oder https), höchstens 2.000 Zeichen.
create function private.is_web_address(value text) returns boolean
language sql immutable set search_path = '' as $$
    select value = '' or (char_length(value) <= 2000 and value ~* '^https?://');
$$;

-- Liste aus Objekten {name, amount, unit} mit Texten, höchstens 200
-- Einträge und 64 KB.
create function private.valid_recipe_ingredients(value jsonb) returns boolean
language sql immutable set search_path = '' as $$
    select case when jsonb_typeof(value) is distinct from 'array' then false else
        jsonb_array_length(value) <= 200
        and octet_length(value::text) <= 65536
        and not exists (
            select 1 from jsonb_array_elements(value) as e(item)
            where case when jsonb_typeof(item) <> 'object' then true else
                (item - array['name', 'amount', 'unit']) <> '{}'::jsonb
                or jsonb_typeof(item -> 'name') is distinct from 'string'
                or jsonb_typeof(item -> 'amount') is distinct from 'string'
                or jsonb_typeof(item -> 'unit') is distinct from 'string'
                or char_length(item ->> 'name') > 500
                or char_length(item ->> 'amount') > 100
                or char_length(item ->> 'unit') > 100
            end)
    end;
$$;

-- Liste aus Objekten {instruction, duration_seconds}: Text bis 10.000
-- Zeichen, Dauer in ganzen Sekunden bis 24 Stunden; höchstens 100 Schritte
-- und 64 KB.
create function private.valid_recipe_steps(value jsonb) returns boolean
language sql immutable set search_path = '' as $$
    select case when jsonb_typeof(value) is distinct from 'array' then false else
        jsonb_array_length(value) <= 100
        and octet_length(value::text) <= 65536
        and not exists (
            select 1 from jsonb_array_elements(value) as e(item)
            where case when jsonb_typeof(item) <> 'object' then true else
                (item - array['instruction', 'duration_seconds']) <> '{}'::jsonb
                or jsonb_typeof(item -> 'instruction') is distinct from 'string'
                or char_length(item ->> 'instruction') > 10000
                or case when jsonb_typeof(item -> 'duration_seconds') is distinct from 'number' then true else
                    (item ->> 'duration_seconds')::numeric not between 0 and 86400
                    or (item ->> 'duration_seconds')::numeric % 1 <> 0
                end
            end)
    end;
$$;

-- Tabellen ----------------------------------------------------------------

create table public.recipes (
    id uuid primary key,
    owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    household_id uuid references public.households(id) on delete cascade,
    title text not null default '' check (char_length(title) <= 200),
    note text not null default '' check (char_length(note) <= 10000),
    servings integer not null default 2 check (servings between 1 and 100),
    prep_minutes integer not null default 0 check (prep_minutes between 0 and 10000),
    category text not null default '' check (char_length(category) <= 100),
    image_url text not null default '' check (private.is_web_address(image_url)),
    source_url text not null default '' check (private.is_web_address(source_url)),
    is_favorite boolean not null default false,
    -- Drei Nachkommastellen wie die App (und wie die Mengen der Einkaufsliste):
    -- Was hochgeht, kommt unverändert zurück.
    calories_per_serving numeric(12,3) not null default 0 check (calories_per_serving between 0 and 100000),
    protein_per_serving numeric(12,3) not null default 0 check (protein_per_serving between 0 and 100000),
    carbohydrates_per_serving numeric(12,3) not null default 0 check (carbohydrates_per_serving between 0 and 100000),
    fat_per_serving numeric(12,3) not null default 0 check (fat_per_serving between 0 and 100000),
    ingredients jsonb not null default '[]' check (private.valid_recipe_ingredients(ingredients)),
    steps jsonb not null default '[]' check (private.valid_recipe_steps(steps)),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz
);

create table public.recipe_books (
    id uuid primary key,
    owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    household_id uuid references public.households(id) on delete cascade,
    name text not null default '' check (char_length(name) <= 200),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz
);

create table public.recipe_book_entries (
    id uuid primary key,
    owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    household_id uuid references public.households(id) on delete cascade,
    book_id uuid not null references public.recipe_books(id)
        on delete cascade deferrable initially deferred,
    recipe_id uuid not null references public.recipes(id)
        on delete cascade deferrable initially deferred,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz,
    -- Die feste ID macht das Paar eindeutig.
    constraint recipe_book_entries_fixed_id check (id = private.recipe_book_entry_id(book_id, recipe_id))
);

create index on public.recipes (coalesce(household_id, owner_id), change_seq);
create index on public.recipe_books (coalesce(household_id, owner_id), change_seq);
create index on public.recipe_book_entries (coalesce(household_id, owner_id), change_seq);
create index on public.recipe_book_entries (book_id);
create index on public.recipe_book_entries (recipe_id);

-- Zähler und Löschmarkierung -------------------------------------------------
-- Wie zuletzt im Nachschärfen (#43), dazu ein Argument: Auslöser mit
-- 'revivable' lassen eine gelöschte Zeile wieder gelten, wenn das Gerät sie
-- ausdrücklich ohne Löschmarkierung schickt. Bisherige Auslöser haben kein
-- Argument und verhalten sich wie vorher.
create or replace function private.stamp_change() returns trigger
language plpgsql security definer set search_path = '' as $$
declare scope uuid := coalesce(new.household_id, new.owner_id);
begin
    if tg_op = 'INSERT' then
        -- Angelegt wird nur im eigenen Namen (auth.uid() ist leer bei
        -- Wartungsarbeiten mit dem Servicekonto).
        if auth.uid() is not null and new.owner_id is distinct from auth.uid() then
            raise exception 'rows can only be created for yourself';
        end if;
    else
        if new.household_id is distinct from old.household_id
           or (new.owner_id is distinct from old.owner_id
               and not (new.household_id is not null
                        and coalesce(current_setting('private.reassign_owner', true), '') = 'on'))
        then
            raise exception 'owner and household cannot be changed';
        end if;
        -- Gelöschtes bleibt gelöscht, außer bei 'revivable' (siehe oben).
        if old.deleted_at is not null
           and not (tg_nargs > 0 and tg_argv[0] = 'revivable' and new.deleted_at is null) then
            new.deleted_at := old.deleted_at;
        end if;
    end if;

    -- Die gesperrte Zählerzeile sorgt dafür, dass Nummern in der
    -- Reihenfolge sichtbar werden, in der sie vergeben wurden.
    insert into private.change_counters as c (scope_id, seq)
    values (scope, 1)
    on conflict (scope_id) do update set seq = c.seq + 1
    returning c.seq into new.change_seq;
    return new;
end;
$$;

create trigger touch_updated_at before insert or update on public.recipes
for each row execute function private.touch_updated_at();
create trigger touch_updated_at before insert or update on public.recipe_books
for each row execute function private.touch_updated_at();
create trigger touch_updated_at before insert or update on public.recipe_book_entries
for each row execute function private.touch_updated_at();

create trigger stamp_change before insert or update on public.recipes
for each row execute function private.stamp_change();
create trigger stamp_change before insert or update on public.recipe_books
for each row execute function private.stamp_change();
create trigger stamp_change before insert or update on public.recipe_book_entries
for each row execute function private.stamp_change('revivable');

-- Ein Bucheintrag liegt im selben Bereich wie sein Buch und sein Rezept. Im
-- Haushalt zählt nur der Haushalt, persönlich muss alles derselben Person
-- gehören. Geprüft am Ende der Übertragung, wie bei den Listen.
create function private.check_recipe_entry_scope() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
    book_owner uuid;
    book_household uuid;
    book_found boolean;
    recipe_owner uuid;
    recipe_household uuid;
    recipe_found boolean;
begin
    select true, owner_id, household_id into book_found, book_owner, book_household
    from public.recipe_books where id = new.book_id;
    select true, owner_id, household_id into recipe_found, recipe_owner, recipe_household
    from public.recipes where id = new.recipe_id;

    -- Fehlt eines, fängt der Fremdschlüssel das ab.
    if (book_found and (book_household is distinct from new.household_id
                        or (new.household_id is null and book_owner is distinct from new.owner_id)))
       or (recipe_found and (recipe_household is distinct from new.household_id
                             or (new.household_id is null and recipe_owner is distinct from new.owner_id)))
    then
        raise exception 'entry must live in the same scope as its book and recipe';
    end if;
    return null;
end;
$$;

create constraint trigger same_scope after insert or update on public.recipe_book_entries
deferrable initially deferred
for each row execute function private.check_recipe_entry_scope();

-- Höchstens so viele lebende Zeilen je Bereich (Argument 1), sonst die
-- Meldung aus Argument 2. Läuft nach stamp_change, das die Zählerzeile des
-- Bereichs schon gesperrt hat: Zwei gleichzeitige Anlagen zählen
-- nacheinander. Ein Upsert auf eine vorhandene Zeile ist eine Änderung.
create function private.recipe_limit() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
    known boolean;
    total integer;
begin
    execute format('select exists (select 1 from public.%I where id = $1)', tg_table_name)
    into known using new.id;
    if known then
        return new;
    end if;
    execute format(
        'select count(*) from public.%I
         where coalesce(household_id, owner_id) = $1 and deleted_at is null', tg_table_name)
    into total using coalesce(new.household_id, new.owner_id);
    if total >= tg_argv[0]::integer then
        raise exception '%', tg_argv[1];
    end if;
    return new;
end;
$$;

create trigger within_limit before insert on public.recipes
for each row execute function private.recipe_limit('5000', 'too many recipes');
create trigger within_limit before insert on public.recipe_books
for each row execute function private.recipe_limit('200', 'too many recipe books');

-- Zugriffsregeln ------------------------------------------------------------
-- Wie bei den Listen seit #43: lesen und ändern im eigenen Bereich, anlegen
-- nur im eigenen Namen, kein Löschrecht (Clients setzen deleted_at).

do $$
declare t text;
begin
    foreach t in array array['recipes', 'recipe_books', 'recipe_book_entries'] loop
        execute format('alter table public.%I enable row level security', t);
        execute format('revoke all on public.%I from public, anon, authenticated', t);
        execute format(
            'create policy "read own scope" on public.%I for select to authenticated
             using (private.can_use(owner_id, household_id))', t);
        execute format(
            'create policy "create in own scope" on public.%I for insert to authenticated
             with check (
                 private.has_account()
                 and owner_id = auth.uid()
                 and private.can_use(owner_id, household_id))', t);
        execute format(
            'create policy "update in own scope" on public.%I for update to authenticated
             using (private.can_use(owner_id, household_id))
             with check (private.has_account() and private.can_use(owner_id, household_id))', t);
        execute format('grant select, insert, update on public.%I to authenticated', t);
    end loop;
end;
$$;

-- Konto löschen ---------------------------------------------------------------
-- Wie in 20261213100000_delete_account.sql, mit den drei neuen Tabellen.
create or replace function private.before_account_delete() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
    m record;
    t text;
    keeper uuid;
begin
    perform set_config('private.reassign_owner', 'on', true);

    for m in
        select household_id, role from public.household_members
        where user_id = old.id
    loop
        if m.role = 'owner' then
            select user_id into keeper from public.household_members
            where household_id = m.household_id and user_id <> old.id
            order by created_at, id limit 1;

            if keeper is null then
                delete from public.households where id = m.household_id;
                continue;
            end if;

            delete from public.household_members
            where household_id = m.household_id and user_id = old.id;
            update public.household_members set role = 'owner'
            where household_id = m.household_id and user_id = keeper;
        else
            delete from public.household_members
            where household_id = m.household_id and user_id = old.id;
        end if;
    end loop;

    -- Gemeinsame Zeilen gehen an den Besitzer ihres Haushalts, auch die aus
    -- Haushalten, die die Person längst verlassen hat.
    foreach t in array array[
        'shopping_lists','shopping_list_items','shopping_list_history',
        'todo_lists','todo_tasks',
        'recipes','recipe_books','recipe_book_entries'
    ] loop
        execute format(
            'update public.%I r set owner_id = m.user_id
             from public.household_members m
             where r.owner_id = $1 and m.household_id = r.household_id
               and m.role = ''owner''', t)
        using old.id;
    end loop;

    perform set_config('private.reassign_owner', 'off', true);
    return old;
end;
$$;

-- Gelöschtes leeren -------------------------------------------------------------
-- Wie in 20261202100000_stage1_planning.sql, dazu Rezepte und Bücher.
-- Bucheinträge enthalten nur IDs; da gibt es nichts zu leeren.
create or replace function private.purge_deleted(older interval default interval '30 days')
returns integer
language plpgsql security definer set search_path = '' as $$
declare
    total integer := 0;
    n integer;
begin
    update public.shopping_list_items set
        name = '', quantity = 0, unit = '', note = '', category = '', completed_at = null
    where deleted_at is not null and updated_at <= now() - older
      and (name <> '' or note <> '' or quantity <> 0);
    get diagnostics n = row_count;
    total := total + n;

    update public.shopping_list_history set
        name = '', category = '', staple_quantity = 0, staple_unit = ''
    where deleted_at is not null and updated_at <= now() - older
      and (name <> '' or staple_quantity <> 0);
    get diagnostics n = row_count;
    total := total + n;

    update public.shopping_lists set name = ''
    where deleted_at is not null and updated_at <= now() - older and name <> '';
    get diagnostics n = row_count;
    total := total + n;

    update public.todo_tasks set
        title = '', note = '', due_date = null, completed_at = null
    where deleted_at is not null and updated_at <= now() - older
      and (title <> '' or note <> '');
    get diagnostics n = row_count;
    total := total + n;

    update public.todo_lists set name = ''
    where deleted_at is not null and updated_at <= now() - older and name <> '';
    get diagnostics n = row_count;
    total := total + n;

    update public.recipes set
        title = '', note = '', category = '', image_url = '', source_url = '',
        ingredients = '[]'::jsonb, steps = '[]'::jsonb
    where deleted_at is not null and updated_at <= now() - older
      and (title <> '' or note <> '' or category <> '' or image_url <> '' or source_url <> ''
           or ingredients <> '[]'::jsonb or steps <> '[]'::jsonb);
    get diagnostics n = row_count;
    total := total + n;

    update public.recipe_books set name = ''
    where deleted_at is not null and updated_at <= now() - older and name <> '';
    get diagnostics n = row_count;
    total := total + n;

    return total;
end;
$$;

-- Rechte ------------------------------------------------------------------------
-- Auslöser ruft niemand direkt auf. Die Prüfungen laufen in den Prüfregeln
-- im Namen der angemeldeten Person und brauchen deshalb das Ausführungsrecht.
revoke all on function private.check_recipe_entry_scope() from public, anon, authenticated;
revoke all on function private.recipe_limit() from public, anon, authenticated;
revoke all on function private.purge_deleted(interval) from public, anon, authenticated;
revoke all on function
    private.recipe_book_entry_id(uuid, uuid), private.is_web_address(text),
    private.valid_recipe_ingredients(jsonb), private.valid_recipe_steps(jsonb)
from public, anon;
grant execute on function
    private.recipe_book_entry_id(uuid, uuid), private.is_web_address(text),
    private.valid_recipe_ingredients(jsonb), private.valid_recipe_steps(jsonb)
to authenticated;

commit;
