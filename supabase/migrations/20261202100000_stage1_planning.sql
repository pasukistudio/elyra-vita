-- Stufe 1 von Elyra Vita: Konten, Haushalte und die Planungsdaten
-- (Einkaufslisten, To-do-Listen). Siehe docs/supabase-umzug-plan.md.
--
-- Bereiche: Jeder Datensatz gehört entweder einer Person (household_id ist
-- leer, nur der Besitzer sieht ihn) oder einem Haushalt (alle Mitglieder
-- dürfen lesen und schreiben). Eine Liste zu teilen heißt später: Kopie im
-- Haushalt anlegen und die persönliche löschen. Besitzer und Haushalt eines
-- Datensatzes ändern sich deshalb nie.
--
-- Abgleich: Jede Änderung bekommt eine fortlaufende Nummer je Bereich
-- (change_seq). Gelöschtes bleibt als Löschmarkierung (deleted_at) stehen.

begin;

create schema if not exists private;

-- Konten ----------------------------------------------------------------

create table public.profiles (
    id uuid primary key references auth.users(id) on delete cascade,
    display_name text not null default '',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

-- Haushalte -------------------------------------------------------------

create table public.households (
    id uuid primary key,
    name text not null,
    created_by uuid default auth.uid() references auth.users(id) on delete set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.household_members (
    id uuid primary key default gen_random_uuid(),
    household_id uuid not null references public.households(id) on delete cascade,
    user_id uuid not null references auth.users(id) on delete cascade,
    role text not null default 'member' check (role in ('owner', 'member')),
    created_at timestamptz not null default now(),
    unique (household_id, user_id)
);
create index on public.household_members (user_id);

create table public.household_invitations (
    id uuid primary key default gen_random_uuid(),
    household_id uuid not null references public.households(id) on delete cascade,
    -- Nur der Hash des Einladungscodes wird gespeichert.
    code_hash text not null unique,
    created_by uuid not null default auth.uid() references auth.users(id) on delete cascade,
    expires_at timestamptz not null default now() + interval '7 days',
    accepted_by uuid references auth.users(id) on delete set null,
    accepted_at timestamptz,
    created_at timestamptz not null default now()
);

-- Planungsdaten ---------------------------------------------------------
-- Jede Tabelle trägt owner_id und household_id, auch Kindtabellen: Die
-- Zugriffsregeln und der Abgleich filtern danach.

create table public.shopping_lists (
    id uuid primary key,
    owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    household_id uuid references public.households(id) on delete cascade,
    name text not null default '',
    is_archived boolean not null default false,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz
);

create table public.shopping_list_items (
    id uuid primary key,
    owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    household_id uuid references public.households(id) on delete cascade,
    list_id uuid not null references public.shopping_lists(id)
        on delete cascade deferrable initially deferred,
    name text not null default '',
    quantity numeric(12,3) not null default 1,
    unit text not null default 'Stück',
    note text not null default '',
    category text not null default '',
    is_completed boolean not null default false,
    completed_at timestamptz,
    sort_order integer not null default 0,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz
);

-- Gemerkte Namen mit Abteilung und Dauerartikel.
create table public.shopping_list_history (
    id uuid primary key,
    owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    household_id uuid references public.households(id) on delete cascade,
    list_id uuid not null references public.shopping_lists(id)
        on delete cascade deferrable initially deferred,
    name text not null default '',
    category text not null default '',
    is_staple boolean not null default false,
    staple_quantity numeric(12,3) not null default 1,
    staple_unit text not null default 'Stück',
    last_used_at timestamptz not null default now(),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz
);

create table public.todo_lists (
    id uuid primary key,
    owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    household_id uuid references public.households(id) on delete cascade,
    name text not null default '',
    is_archived boolean not null default false,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz
);

create table public.todo_tasks (
    id uuid primary key,
    owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    household_id uuid references public.households(id) on delete cascade,
    list_id uuid not null references public.todo_lists(id)
        on delete cascade deferrable initially deferred,
    title text not null default '',
    note text not null default '',
    due_date timestamptz,
    priority integer not null default 1,
    sort_order integer not null default 0,
    is_completed boolean not null default false,
    completed_at timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz
);

create index on public.shopping_lists (coalesce(household_id, owner_id), change_seq);
create index on public.shopping_list_items (coalesce(household_id, owner_id), change_seq);
create index on public.shopping_list_items (list_id);
create index on public.shopping_list_history (coalesce(household_id, owner_id), change_seq);
create index on public.shopping_list_history (list_id);
create index on public.todo_lists (coalesce(household_id, owner_id), change_seq);
create index on public.todo_tasks (coalesce(household_id, owner_id), change_seq);
create index on public.todo_tasks (list_id);

-- Hilfsfunktionen -------------------------------------------------------

-- security definer, damit die Regel auf household_members sich nicht selbst
-- aufruft.
create function private.is_member(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select exists (
        select 1 from public.household_members
        where household_id = target and user_id = auth.uid()
    );
$$;

create function private.is_owner(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select exists (
        select 1 from public.household_members
        where household_id = target and user_id = auth.uid() and role = 'owner'
    );
$$;

-- Anonyme Sitzungen dürfen nichts anlegen.
create function private.has_account() returns boolean
language sql stable set search_path = '' as $$
    select auth.uid() is not null
       and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false);
$$;

-- Darf die angemeldete Person diesen Bereich nutzen?
create function private.can_use(owner uuid, household uuid) returns boolean
language sql stable set search_path = '' as $$
    select case
        when household is null then owner = auth.uid()
        else private.is_member(household)
    end;
$$;

create function private.add_creator_as_owner() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    insert into public.household_members (household_id, user_id, role)
    values (new.id, auth.uid(), 'owner');
    return new;
end;
$$;

create trigger add_creator_as_owner after insert on public.households
for each row execute function private.add_creator_as_owner();

-- Serverzeit statt Gerätezeit, Zähler und Löschmarkierung ---------------

create function private.touch_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
    new.updated_at := now();
    return new;
end;
$$;

create table private.change_counters (
    scope_id uuid primary key,
    seq bigint not null default 0
);
-- Ohne Regeln: Zugriff nur über die Funktionen mit "security definer".
alter table private.change_counters enable row level security;

create function private.stamp_change() returns trigger
language plpgsql security definer set search_path = '' as $$
declare scope uuid := coalesce(new.household_id, new.owner_id);
begin
    if tg_op = 'UPDATE' then
        -- Besitzer und Bereich bleiben, wie sie angelegt wurden.
        if new.owner_id is distinct from old.owner_id
           or new.household_id is distinct from old.household_id then
            raise exception 'owner and household cannot be changed';
        end if;
        -- Gelöschtes bleibt gelöscht.
        if old.deleted_at is not null then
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

-- Ein Kind muss im selben Bereich liegen wie seine Liste. Geprüft wird am
-- Ende der Übertragung, damit Liste und Kind in beliebiger Reihenfolge
-- ankommen dürfen.
create function private.check_same_scope() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
    parent_owner uuid;
    parent_household uuid;
begin
    execute format(
        'select owner_id, household_id from public.%I where id = $1', tg_argv[0])
    into parent_owner, parent_household
    using new.list_id;

    -- EXECUTE ändert FOUND nicht; ein fehlender Elternsatz ergibt leere Werte
    -- und wird vom Fremdschlüssel abgefangen.
    if parent_owner is not null
       and (parent_owner is distinct from new.owner_id
            or parent_household is distinct from new.household_id) then
        raise exception 'child must live in the same scope as its list';
    end if;
    return null;
end;
$$;

do $$
declare t text;
begin
    foreach t in array array[
        'profiles','households','shopping_lists','shopping_list_items',
        'shopping_list_history','todo_lists','todo_tasks'
    ] loop
        execute format(
            'create trigger touch_updated_at before insert or update on public.%I
             for each row execute function private.touch_updated_at()', t);
    end loop;

    foreach t in array array[
        'shopping_lists','shopping_list_items','shopping_list_history',
        'todo_lists','todo_tasks'
    ] loop
        execute format(
            'create trigger stamp_change before insert or update on public.%I
             for each row execute function private.stamp_change()', t);
    end loop;
end;
$$;

create constraint trigger same_scope after insert or update on public.shopping_list_items
deferrable initially deferred
for each row execute function private.check_same_scope('shopping_lists');
create constraint trigger same_scope after insert or update on public.shopping_list_history
deferrable initially deferred
for each row execute function private.check_same_scope('shopping_lists');
create constraint trigger same_scope after insert or update on public.todo_tasks
deferrable initially deferred
for each row execute function private.check_same_scope('todo_lists');

-- Zugriffsregeln --------------------------------------------------------

grant usage on schema private to authenticated;

alter table public.profiles enable row level security;
alter table public.households enable row level security;
alter table public.household_members enable row level security;
alter table public.household_invitations enable row level security;

create policy "own profile" on public.profiles for all to authenticated
using (id = auth.uid()) with check (id = auth.uid() and private.has_account());

create policy "members see each other" on public.profiles for select to authenticated
using (exists (
    select 1 from public.household_members m
    where m.user_id = profiles.id and private.is_member(m.household_id)
));

create policy "members read household" on public.households for select to authenticated
using (private.is_member(id));
create policy "accounts create households" on public.households for insert to authenticated
with check (private.has_account() and created_by = auth.uid());
create policy "members update household" on public.households for update to authenticated
using (private.is_member(id)) with check (private.is_member(id));
create policy "owners delete household" on public.households for delete to authenticated
using (private.is_owner(id));

create policy "members read members" on public.household_members for select to authenticated
using (private.is_member(household_id));
-- Beitreten nur über accept_invitation(). Entfernen: der Besitzer andere,
-- jedes Mitglied sich selbst. Der Besitzer löscht stattdessen den Haushalt.
create policy "leave or remove" on public.household_members for delete to authenticated
using (
    role <> 'owner' and (user_id = auth.uid() or private.is_owner(household_id))
);

create policy "owners manage invitations" on public.household_invitations
for all to authenticated
using (private.is_owner(household_id))
with check (private.is_owner(household_id) and created_by = auth.uid());

do $$
declare t text;
begin
    foreach t in array array[
        'shopping_lists','shopping_list_items','shopping_list_history',
        'todo_lists','todo_tasks'
    ] loop
        execute format('alter table public.%I enable row level security', t);
        execute format(
            'create policy "own scope" on public.%I for all to authenticated
             using (private.can_use(owner_id, household_id))
             with check (
                 private.has_account()
                 and owner_id = auth.uid()
                 and private.can_use(owner_id, household_id))', t);
        -- Clients löschen nicht hart, sondern setzen deleted_at.
        execute format('grant select, insert, update on public.%I to authenticated', t);
    end loop;
end;
$$;

grant select, insert, update on public.profiles to authenticated;
grant select, insert, update, delete on public.households to authenticated;
grant select, delete on public.household_members to authenticated;
grant select, insert, delete on public.household_invitations to authenticated;

-- Einladung annehmen ----------------------------------------------------

create function public.accept_invitation(code text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare invitation public.household_invitations;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;

    select * into invitation from public.household_invitations
    where code_hash = encode(sha256(convert_to(code, 'UTF8')), 'hex')
      and accepted_at is null and expires_at > now()
    for update;

    if not found then
        raise exception 'invitation invalid or expired';
    end if;

    insert into public.household_members (household_id, user_id)
    values (invitation.household_id, auth.uid())
    on conflict (household_id, user_id) do nothing;

    update public.household_invitations
    set accepted_by = auth.uid(), accepted_at = now()
    where id = invitation.id;

    return invitation.household_id;
end;
$$;

revoke all on function public.accept_invitation(text) from public, anon;
grant execute on function public.accept_invitation(text) to authenticated;

-- Aktueller Stand eines Bereichs: Haushalt-ID oder die eigene Konto-ID.
create function public.scope_seq(scope uuid) returns bigint
language sql stable security definer set search_path = '' as $$
    select coalesce(
        (select seq from private.change_counters where scope_id = scope), 0)
    where scope = auth.uid() or private.is_member(scope);
$$;

revoke all on function public.scope_seq(uuid) from public, anon;
grant execute on function public.scope_seq(uuid) to authenticated;

-- Gelöschtes leeren -----------------------------------------------------
-- Nach 30 Tagen wird der Inhalt gelöschter Einträge geleert. Die Zeile selbst
-- bleibt als Löschmarkierung, damit auch ein lange ausgeschaltetes Gerät von
-- der Löschung erfährt.

create function private.purge_deleted(older interval default interval '30 days')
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

    return total;
end;
$$;

revoke all on function private.purge_deleted(interval) from public, anon, authenticated;

-- Jede Nacht um 3:17 Uhr (UTC). Pausiert das Projekt, holt der nächste Lauf
-- alles nach.
create extension if not exists pg_cron;
select cron.schedule('purge-deleted', '17 3 * * *', 'select private.purge_deleted()');

commit;
