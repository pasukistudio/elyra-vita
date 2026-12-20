-- Gewohnheiten und ihre Abschlüsse im Abgleich (Issue #27, Plan
-- Ablage/Plan-Gewohnheiten-Abgleich.md, Abschnitt 2, Schritt 2).
--
--  * Gewohnheiten gehören der Person, nie dem Haushalt. household_id gibt es
--    nur, weil stamp_change, scope_seq und der Abgleich die Spalte erwarten;
--    sie muss immer leer sein. Lesen und ändern darf nur die Person selbst,
--    auch Haushaltsmitglieder sehen nichts (nicht private.can_use).
--  * Zwei Tabellen: habits und habit_completions. Zähler, Zeitstempel und
--    Löschmarkierung wie bei Listen und Rezepten; Clients löschen nie hart.
--  * Feste Werte (recurrence, time_preset, auto_metric) stehen so da wie in
--    der App (HabitRecurrence, HabitTimePreset, HabitAutoMetric), ohne
--    Übersetzung. Der Health-Tageszustand der App (autoCheckedDay,
--    autoPausedDay) bleibt auf dem Gerät.
--  * Ein Abschluss hat eine feste ID aus Gewohnheit und Kalendertag
--    (private.habit_completion_id): die ersten 16 Bytes von
--    sha256('<gewohnheit-id>/<JJJJ-MM-TT>'), die ID klein geschrieben. Haken
--    zwei Geräte denselben Tag ab, ist es dieselbe Zeile. Zurücknehmen setzt
--    die Löschmarkierung; wieder Abhaken schickt die Zeile ausdrücklich ohne
--    Markierung und sie gilt wieder (stamp_change('revivable')).
--  * Der Tag ist ein reiner Kalendertag (date), zwischen 2000-01-01 und
--    „heute in UTC plus ein Tag“ (deckt UTC+14 ab).
--  * Ein Abschluss gehört derselben Person wie seine Gewohnheit.
--  * Höchstens 500 lebende Gewohnheiten je Person.
--  * Konto löschen: before_account_delete bleibt unverändert. Es überträgt
--    nur Zeilen mit Haushalt; Gewohnheiten gehen über "on delete cascade"
--    mit dem Konto weg.
--  * Das nächtliche Leeren kennt Gewohnheiten.
--  * Vorhandene Tabellen und Zeilen ändern sich nicht.

begin;

-- Prüfungen ---------------------------------------------------------------

-- Feste ID eines Abschlusses. Der Tag mit to_char, nicht day::text: Das
-- hängt von DateStyle ab. Dieselbe Rechnung wie HabitCompletion.stableID in
-- der App (Testwerte in HabitCompletionIDTests und check-habits.sql).
create function private.habit_completion_id(habit uuid, day date) returns uuid
language sql immutable set search_path = '' as $$
    select encode(substring(sha256(convert_to(
        habit::text || '/' || to_char(day, 'YYYY-MM-DD'), 'UTF8')) from 1 for 16), 'hex')::uuid;
$$;

-- Zielwert der Health-Automatik: ohne Kennzahl 0, sonst 0 (kein Ziel) oder
-- im Bereich der Kennzahl wie HabitAutoMetric.range.
create function private.valid_habit_auto_target(metric text, target numeric) returns boolean
language sql immutable set search_path = '' as $$
    select case metric
        when '' then target = 0
        when 'steps' then target = 0 or target between 500 and 50000
        when 'activeEnergy' then target = 0 or target between 50 and 5000
        when 'workoutMinutes' then target = 0 or target between 5 and 600
        when 'sleepHours' then target = 0 or target between 1 and 14
        else false
    end;
$$;

-- Tabellen ----------------------------------------------------------------

create table public.habits (
    id uuid primary key,
    owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    household_id uuid references public.households(id) on delete cascade
        constraint habits_personal check (household_id is null),
    name text not null default '' check (char_length(name) <= 200),
    note text not null default '' check (char_length(note) <= 10000),
    recurrence text not null default 'daily'
        check (recurrence in ('daily', 'weekly', 'monthly', 'selectedDays', 'monthDay')),
    weekdays_mask integer not null default 0 check (weekdays_mask between 0 and 127),
    target_count integer not null default 1 check (target_count between 1 and 31),
    start_day date not null default current_date,
    time_preset text not null default 'morning'
        check (time_preset in ('morning', 'noon', 'evening', 'custom', 'noReminder')),
    reminder_hour integer not null default 8 check (reminder_hour between 0 and 23),
    reminder_minute integer not null default 0 check (reminder_minute between 0 and 59),
    -- Eigene Uhrzeiten je Wochentag, Form wie in der App ("2=07:30,6=13:00").
    weekday_times text not null default '' check (char_length(weekday_times) <= 200),
    -- 1 bis 31, 0 = letzter Tag im Monat.
    month_day integer not null default 0 check (month_day between 0 and 31),
    is_archived boolean not null default false,
    sort_order integer not null default 0,
    symbol_name text not null default '' check (char_length(symbol_name) <= 100),
    color_name text not null default '' check (char_length(color_name) <= 50),
    auto_metric text not null default ''
        check (auto_metric in ('', 'steps', 'activeEnergy', 'workoutMinutes', 'sleepHours')),
    -- Drei Nachkommastellen wie die App: Was hochgeht, kommt unverändert zurück.
    auto_target numeric(12,3) not null default 0,
    -- Pausen als Text, Form wie in der App ("2026-12-20/2027-01-16;2027-03-01/").
    pauses text not null default '' check (char_length(pauses) <= 2000),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz,
    constraint habits_auto_target check (private.valid_habit_auto_target(auto_metric, auto_target))
);

create table public.habit_completions (
    id uuid primary key,
    owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    household_id uuid references public.households(id) on delete cascade
        constraint habit_completions_personal check (household_id is null),
    habit_id uuid not null references public.habits(id)
        on delete cascade deferrable initially deferred,
    day date not null,
    completed_at timestamptz not null default now(),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz,
    -- Die feste ID macht Gewohnheit und Tag eindeutig.
    constraint habit_completions_fixed_id check (id = private.habit_completion_id(habit_id, day))
);

create index on public.habits (coalesce(household_id, owner_id), change_seq);
create index on public.habit_completions (coalesce(household_id, owner_id), change_seq);
create index on public.habit_completions (habit_id);

-- Zähler und Löschmarkierung -------------------------------------------------
-- stamp_change wie seit den Rezepten; Abschlüsse dürfen wieder gelten.

create trigger touch_updated_at before insert or update on public.habits
for each row execute function private.touch_updated_at();
create trigger touch_updated_at before insert or update on public.habit_completions
for each row execute function private.touch_updated_at();

create trigger stamp_change before insert or update on public.habits
for each row execute function private.stamp_change();
create trigger stamp_change before insert or update on public.habit_completions
for each row execute function private.stamp_change('revivable');

create trigger within_limit before insert on public.habits
for each row execute function private.recipe_limit('500', 'too many habits');

-- Tag eines Abschlusses: nicht vor 2000, höchstens „heute in UTC“ plus einen
-- Tag. Ein Auslöser statt einer Prüfregel, weil er now() braucht.
create function private.check_habit_completion_day() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    if new.day < date '2000-01-01'
       or new.day > (now() at time zone 'UTC')::date + 1 then
        raise exception 'completion day out of range';
    end if;
    return new;
end;
$$;

create trigger day_in_range before insert or update of day on public.habit_completions
for each row execute function private.check_habit_completion_day();

-- Ein Abschluss gehört derselben Person wie seine Gewohnheit. Geprüft am
-- Ende der Übertragung, wie bei den Bucheinträgen.
create function private.check_habit_completion_scope() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
    habit_owner uuid;
    habit_found boolean;
begin
    select true, owner_id into habit_found, habit_owner
    from public.habits where id = new.habit_id;
    -- Fehlt die Gewohnheit, fängt der Fremdschlüssel das ab.
    if habit_found and habit_owner is distinct from new.owner_id then
        raise exception 'completion must belong to the owner of its habit';
    end if;
    return null;
end;
$$;

create constraint trigger same_owner after insert or update on public.habit_completions
deferrable initially deferred
for each row execute function private.check_habit_completion_scope();

-- Zugriffsregeln ------------------------------------------------------------
-- Nur die Person selbst: lesen und ändern eigener Zeilen, anlegen nur im
-- eigenen Namen und ohne Haushalt, kein Löschrecht (Clients setzen
-- deleted_at), nichts für anon.

do $$
declare t text;
begin
    foreach t in array array['habits', 'habit_completions'] loop
        execute format('alter table public.%I enable row level security', t);
        execute format('revoke all on public.%I from public, anon, authenticated', t);
        execute format(
            'create policy "read own rows" on public.%I for select to authenticated
             using (owner_id = auth.uid())', t);
        execute format(
            'create policy "create own rows" on public.%I for insert to authenticated
             with check (
                 private.has_account()
                 and owner_id = auth.uid()
                 and household_id is null)', t);
        execute format(
            'create policy "update own rows" on public.%I for update to authenticated
             using (owner_id = auth.uid())
             with check (private.has_account() and owner_id = auth.uid())', t);
        execute format('grant select, insert, update on public.%I to authenticated', t);
    end loop;
end;
$$;

-- Gelöschtes leeren -------------------------------------------------------------
-- Wie in 20261224100000_recipes.sql, dazu Gewohnheiten. Abschlüsse enthalten
-- nur IDs und den Tag; da gibt es nichts zu leeren.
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

    update public.habits set
        name = '', note = '', weekday_times = '', pauses = '', auto_metric = '', auto_target = 0
    where deleted_at is not null and updated_at <= now() - older
      and (name <> '' or note <> '' or weekday_times <> '' or pauses <> ''
           or auto_metric <> '' or auto_target <> 0);
    get diagnostics n = row_count;
    total := total + n;

    return total;
end;
$$;

-- Rechte ------------------------------------------------------------------------
-- Auslöser ruft niemand direkt auf. Die Prüfungen laufen in den Prüfregeln
-- im Namen der angemeldeten Person und brauchen deshalb das Ausführungsrecht.
revoke all on function private.check_habit_completion_day() from public, anon, authenticated;
revoke all on function private.check_habit_completion_scope() from public, anon, authenticated;
revoke all on function private.purge_deleted(interval) from public, anon, authenticated;
revoke all on function
    private.habit_completion_id(uuid, date), private.valid_habit_auto_target(text, numeric)
from public, anon;
grant execute on function
    private.habit_completion_id(uuid, date), private.valid_habit_auto_target(text, numeric)
to authenticated;

commit;
