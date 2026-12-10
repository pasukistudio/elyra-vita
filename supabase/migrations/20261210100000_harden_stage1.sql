-- Nachschärfen von Stufe 1 (Issue #43, Prüfbericht vom 10.12.2026, Funde 3, 14,
-- 15, 16 und 19). Baut auf 20261202100000 und 20261202100100 auf, die
-- unverändert bleiben.
--
--  3  Ein Mitglied darf in gemeinsamen Listen anderer Mitglieder anlegen. Die
--     Prüfung "Kind im selben Bereich wie die Liste" verglich auch den
--     Besitzer und lehnte solche Zeilen ab. Jetzt zählt im Haushalt nur die
--     household_id; persönliche Zeilen müssen weiter dem Besitzer der Liste
--     gehören. Der Besitzer einer Zeile bleibt unveränderlich.
-- 14  Konto löschen: Bevor die Kaskaden greifen, regelt ein Auslöser auf
--     auth.users die Besitzerrolle und die gemeinsamen Zeilen.
-- 15  Einladungscode entsteht auf dem Server, Ablauf ist fest, Fehlversuche
--     werden je Konto gezählt.
-- 19  Rechte zuerst entziehen, danach gezielt vergeben; Zugriffsregeln je
--     Befehl statt "for all".

begin;

-- 19: Rechte -------------------------------------------------------------
-- Frisch angelegte Tabellen und Funktionen erben in Supabase Rechte für anon
-- und authenticated. Alles wird zuerst entzogen und dann einzeln vergeben.

revoke all on all tables in schema public from public, anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;
revoke all on all tables in schema private from public, anon, authenticated;
revoke all on all functions in schema private from public, anon, authenticated;

-- Nur diese Hilfsfunktionen werden von den Zugriffsregeln im Namen der
-- angemeldeten Person aufgerufen. Auslöser brauchen kein Ausführungsrecht.
grant execute on function
    private.is_member(uuid), private.is_owner(uuid),
    private.has_account(), private.can_use(uuid, uuid)
to authenticated;

-- 3 und 14: Auslöser -------------------------------------------------------

-- Pro Haushalt höchstens ein Besitzer.
create unique index household_members_one_owner
on public.household_members (household_id) where role = 'owner';

-- Wie zuvor, nur darf der Besitzer einer gemeinsamen Zeile gewechselt werden,
-- wenn der Auslöser auf auth.users das ausdrücklich erlaubt (siehe unten). Die
-- Einstellung gilt nur innerhalb der laufenden Transaktion und lässt sich von
-- Clients nicht setzen, weil sie keine SQL-Befehle absetzen können.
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

-- Im Haushalt zählt nur der Haushalt: Jedes Mitglied darf Kinder in Listen
-- anderer Mitglieder anlegen. Persönliche Zeilen (ohne Haushalt) müssen dem
-- Besitzer der Liste gehören.
create or replace function private.check_same_scope() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
    parent_owner uuid;
    parent_household uuid;
    parent_found boolean;
begin
    execute format(
        'select true, owner_id, household_id from public.%I where id = $1', tg_argv[0])
    into parent_found, parent_owner, parent_household
    using new.list_id;

    -- Fehlt die Liste, fängt der Fremdschlüssel das ab.
    if parent_found is not null then
        if parent_household is distinct from new.household_id
           or (new.household_id is null and parent_owner is distinct from new.owner_id) then
            raise exception 'child must live in the same scope as its list';
        end if;
    end if;
    return null;
end;
$$;

-- 14: Konto löschen --------------------------------------------------------
-- Löscht Supabase ein Konto, entfernen Kaskaden alles mit owner_id. Vorher:
--  * Besitzt die Person einen Haushalt mit weiteren Mitgliedern, wird das
--    dienstälteste Mitglied Besitzer. Ist sie allein, verschwindet der
--    Haushalt samt Inhalt (niemand sonst sieht ihn).
--  * Gemeinsame Zeilen der Person gehen an den Besitzer des Haushalts, statt
--    für die anderen zu verschwinden. Das ist eine normale Änderung mit neuer
--    Nummer, andere Geräte laden sie beim nächsten Abgleich.
--  * Persönliche Zeilen entfallen mit dem Konto; eine Löschmarkierung hilft
--    hier niemandem, weil kein anderes Konto sie je sieht.
create function private.before_account_delete() returns trigger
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
            select user_id into keeper from public.household_members
            where household_id = m.household_id and role = 'owner';
        end if;

        foreach t in array array[
            'shopping_lists','shopping_list_items','shopping_list_history',
            'todo_lists','todo_tasks'
        ] loop
            execute format(
                'update public.%I set owner_id = $1
                 where household_id = $2 and owner_id = $3', t)
            using keeper, m.household_id, old.id;
        end loop;
    end loop;

    perform set_config('private.reassign_owner', 'off', true);
    return old;
end;
$$;

create trigger before_account_delete before delete on auth.users
for each row execute function private.before_account_delete();

-- Besitzerrolle weitergeben ------------------------------------------------
-- Rollen ändern Clients nie direkt (kein update-Recht auf household_members).

create function public.transfer_household_ownership(target_household uuid, new_owner uuid)
returns void
language plpgsql security definer set search_path = '' as $$
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if not private.is_owner(target_household) then
        raise exception 'only owners can transfer ownership';
    end if;
    if new_owner = auth.uid() or not exists (
        select 1 from public.household_members
        where household_id = target_household and user_id = new_owner
    ) then
        raise exception 'new owner must be another member';
    end if;

    update public.household_members set role = 'member'
    where household_id = target_household and user_id = auth.uid();
    update public.household_members set role = 'owner'
    where household_id = target_household and user_id = new_owner;
end;
$$;

-- 15: Einladungen ----------------------------------------------------------

-- Fehlversuche je Konto. Die Zeile wird nur von accept_invitation geschrieben.
create table private.invitation_attempts (
    user_id uuid primary key references auth.users(id) on delete cascade,
    failures integer not null default 0,
    window_started_at timestamptz not null default now(),
    locked_until timestamptz
);
alter table private.invitation_attempts enable row level security;
revoke all on private.invitation_attempts from public, anon, authenticated;

-- Der Code entsteht hier (122 Zufallsbits, 32 Zeichen), gespeichert wird nur der
-- Hash. Er läuft nach 7 Tagen ab; clients können beides nicht beeinflussen.
create function public.create_invitation(target_household uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare code text;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if not private.is_owner(target_household) then
        raise exception 'only owners can invite';
    end if;
    if (select count(*) from public.household_invitations
        where household_id = target_household
          and accepted_at is null and expires_at > now()) >= 10 then
        raise exception 'too many open invitations';
    end if;

    code := replace(gen_random_uuid()::text, '-', '');
    insert into public.household_invitations
        (household_id, code_hash, created_by, expires_at)
    values (
        target_household,
        encode(sha256(convert_to(code, 'UTF8')), 'hex'),
        auth.uid(),
        now() + interval '7 days');
    return code;
end;
$$;

-- Ein falscher Code gibt NULL zurück statt einer Ausnahme: Eine Ausnahme
-- würde die Transaktion und damit den Fehlversuchszähler zurückrollen.
-- Nach 5 Fehlversuchen innerhalb von 15 Minuten ist das Konto 15 Minuten
-- gesperrt (Ausnahme "too many failed attempts"); ein Erfolg setzt den Zähler
-- zurück.
create or replace function public.accept_invitation(code text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
    invitation public.household_invitations;
    attempts private.invitation_attempts;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;

    insert into private.invitation_attempts (user_id) values (auth.uid())
    on conflict (user_id) do nothing;
    select * into attempts from private.invitation_attempts
    where user_id = auth.uid() for update;

    if attempts.locked_until is not null and attempts.locked_until > now() then
        raise exception 'too many failed attempts';
    end if;

    select * into invitation from public.household_invitations
    where code_hash = encode(sha256(convert_to(lower(btrim(code)), 'UTF8')), 'hex')
      and accepted_at is null and expires_at > now()
    for update;

    if not found then
        if attempts.window_started_at < now() - interval '15 minutes' then
            attempts.failures := 0;
            attempts.window_started_at := now();
        end if;
        attempts.failures := attempts.failures + 1;
        update private.invitation_attempts set
            failures = attempts.failures,
            window_started_at = attempts.window_started_at,
            locked_until = case when attempts.failures >= 5
                                then now() + interval '15 minutes' end
        where user_id = auth.uid();
        return null;
    end if;

    update private.invitation_attempts
    set failures = 0, window_started_at = now(), locked_until = null
    where user_id = auth.uid();

    insert into public.household_members (household_id, user_id)
    values (invitation.household_id, auth.uid())
    on conflict (household_id, user_id) do nothing;

    update public.household_invitations
    set accepted_by = auth.uid(), accepted_at = now()
    where id = invitation.id;

    return invitation.household_id;
end;
$$;

-- 19: Zugriffsregeln je Befehl --------------------------------------------

drop policy "own profile" on public.profiles;
drop policy "members see each other" on public.profiles;
create policy "read own profile" on public.profiles for select to authenticated
using (id = auth.uid());
create policy "members see each other" on public.profiles for select to authenticated
using (exists (
    select 1 from public.household_members m
    where m.user_id = profiles.id and private.is_member(m.household_id)
));
create policy "create own profile" on public.profiles for insert to authenticated
with check (id = auth.uid() and private.has_account());
create policy "update own profile" on public.profiles for update to authenticated
using (id = auth.uid()) with check (id = auth.uid() and private.has_account());

-- Haushalte: Umbenennen darf jedes Mitglied, sonst ändert sich nichts.
drop policy "members update household" on public.households;
create policy "members update household" on public.households for update to authenticated
using (private.is_member(id)) with check (private.is_member(id));

drop policy "owners manage invitations" on public.household_invitations;
create policy "owners read invitations" on public.household_invitations
for select to authenticated using (private.is_owner(household_id));
create policy "owners delete invitations" on public.household_invitations
for delete to authenticated using (private.is_owner(household_id));

do $$
declare t text;
begin
    foreach t in array array[
        'shopping_lists','shopping_list_items','shopping_list_history',
        'todo_lists','todo_tasks'
    ] loop
        execute format('drop policy "own scope" on public.%I', t);
        execute format(
            'create policy "read own scope" on public.%I for select to authenticated
             using (private.can_use(owner_id, household_id))', t);
        -- Anlegen: nur im eigenen Namen, im eigenen Bereich oder in einem
        -- Haushalt, dem man angehört.
        execute format(
            'create policy "create in own scope" on public.%I for insert to authenticated
             with check (
                 private.has_account()
                 and owner_id = auth.uid()
                 and private.can_use(owner_id, household_id))', t);
        -- Bearbeiten: jedes Mitglied im Haushalt; Besitzer und Bereich schützt
        -- der Auslöser stamp_change.
        execute format(
            'create policy "update in own scope" on public.%I for update to authenticated
             using (private.can_use(owner_id, household_id))
             with check (private.has_account() and private.can_use(owner_id, household_id))', t);
        -- Kein delete-Recht und keine delete-Regel: Clients setzen deleted_at.
        execute format('grant select, insert, update on public.%I to authenticated', t);
    end loop;
end;
$$;

grant select, insert, update on public.profiles to authenticated;
grant select, insert, delete on public.households to authenticated;
grant update (name) on public.households to authenticated;
grant select, delete on public.household_members to authenticated;
grant select, delete on public.household_invitations to authenticated;

revoke all on function public.accept_invitation(text) from public, anon;
revoke all on function public.create_invitation(uuid) from public, anon;
revoke all on function public.transfer_household_ownership(uuid, uuid) from public, anon;
revoke all on function public.scope_seq(uuid) from public, anon;
grant execute on function public.accept_invitation(text) to authenticated;
grant execute on function public.create_invitation(uuid) to authenticated;
grant execute on function public.transfer_household_ownership(uuid, uuid) to authenticated;
grant execute on function public.scope_seq(uuid) to authenticated;

commit;
