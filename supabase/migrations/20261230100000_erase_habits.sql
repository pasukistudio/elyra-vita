-- Gewohnheiten vom Server löschen (Issue #27, Schritt 6).
--
--  * public.habit_sync hat je Konto höchstens eine Zeile: eine Nummer (epoch)
--    und die zuletzt gegebene Zustimmung (Zeitpunkt, Fassung des Textes).
--    Lesen darf nur die Person selbst, ändern nur die beiden Funktionen.
--  * enable_habit_sync(version) hält die Zustimmung fest und liefert die
--    Nummer. Die App merkt sie sich zusammen mit der Zustimmung.
--  * erase_habits() erhöht die Nummer, nimmt die Zustimmung zurück und löscht
--    dann alle Gewohnheiten und Abschlüsse der Person hart, auch gelöscht
--    markierte. Löschmarkierungen reichen nicht: Andere Geräte würden ihre
--    Gewohnheiten entfernen, und Inhalte lägen noch bis zu 30 Tage hier.
--    Ein weiterer Aufruf ohne neue Zustimmung und ohne Zeilen ändert nichts.
--  * Jede Zeile trägt in sync_epoch die Nummer, mit der das Gerät sie
--    schickt, auch beim Setzen der Löschmarkierung. Passt sie nicht oder fehlt
--    die Zustimmung, lehnt der Server mit dem Fehlercode VH001 ab, ebenso eine
--    Änderung, die sync_epoch gar nicht nennt. So lädt ein
--    Gerät, das vom Löschen noch nichts weiß, nichts wieder hoch, auch nicht
--    nach erneutem Einschalten auf einem anderen Gerät.
--  * Hochladen und Löschen zugleich: lock_habit_sync sperrt je Anweisung zuerst
--    die Zeile in habit_sync, erase_habits und delete_account ebenso. Je Zeile wäre zu spät, dann
--    hielte das Hochladen schon Gewohnheiten und beide könnten aufeinander
--    warten.
--  * Der Zähler (private.change_counters) bleibt stehen, Listen und Rezepte
--    nutzen ihn mit. Andere Geräte erfahren vom Löschen über die Nummer.
--  * Wieder einschalten: Ein Gerät kann Gewohnheiten noch haben, die auf einem
--    anderen inzwischen gelöscht sind. Schickt es deleted_at ausdrücklich als
--    null, gilt die Zeile wieder, wie bei den Abschlüssen. Ohne die Spalte
--    bleibt Gelöschtes gelöscht.
--  * habits.changed_at ist der Zeitpunkt der letzten Änderung auf dem Gerät.
--    updated_at sagt nur, wann die Zeile ankam; damit lässt sich nach einer
--    Pause des Abgleichs nicht erkennen, welche Fassung die neuere ist.
--  * Konto löschen: habit_sync geht über "on delete cascade" mit. delete_account
--    sperrt die Zeile jetzt zuerst, damit es sich mit einem laufenden
--    Hochladen nicht verklemmt; sonst bleibt die Funktion gleich.
--  * Vorhandene Gewohnheiten bleiben unverändert und bekommen die Nummer 1.
--    Eine Zustimmung ist für sie nicht festgehalten; bis zum erneuten
--    Einschalten lassen sie sich lesen und löschen, aber nicht ändern.
--  * Stände der App ohne sync_epoch können Gewohnheiten danach nicht mehr
--    hochladen. Das betrifft nur Entwicklungsversionen, sonst ist der Abgleich
--    der Gewohnheiten noch nirgends eingeschaltet.

begin;

-- Läuft gerade etwas länger, bricht das Einspielen ab und lässt sich wiederholen.
set local lock_timeout = '5s';

-- Vor den Sperren unten: Der Verweis sperrt auth.users, und delete_account
-- sperrt ebenfalls erst auth.users und dann die Gewohnheiten.
create table public.habit_sync (
    owner_id uuid primary key references auth.users(id) on delete cascade,
    epoch bigint not null default 1 check (epoch >= 1),
    consented_at timestamptz,
    consent_version integer check (consent_version >= 1),
    constraint habit_sync_consent check ((consented_at is null) = (consent_version is null))
);

-- Keine Übertragung darf dazwischenkommen, sonst fehlt ihrer Person unten die
-- Zeile in habit_sync. Abschlüsse zuerst, wie beim Hochladen.
lock table public.habit_completions in access exclusive mode;
lock table public.habits in access exclusive mode;

alter table public.habit_sync enable row level security;
revoke all on public.habit_sync from public, anon, authenticated;
create policy "read own row" on public.habit_sync for select to authenticated
using (owner_id = (select auth.uid()));
grant select on public.habit_sync to authenticated;

insert into public.habit_sync (owner_id)
select owner_id from public.habits
union
select owner_id from public.habit_completions;

-- Vorhandene Zeilen bekommen 1. Danach gilt 0, das passt nie: Wer die Spalte
-- weglässt, legt nichts an.
alter table public.habits add column sync_epoch bigint not null default 1;
alter table public.habits alter column sync_epoch set default 0;
alter table public.habit_completions add column sync_epoch bigint not null default 1;
alter table public.habit_completions alter column sync_epoch set default 0;

-- Vorhandene Zeilen bleiben ohne Angabe; für sie gilt die Fassung vom Server.
alter table public.habits add column changed_at timestamptz;

create or replace trigger stamp_change before insert or update on public.habits
for each row execute function private.stamp_change('revivable');

-- Ohne angemeldete Person (nächtliches Leeren, Wartung) prüfen beide nichts.
create function private.lock_habit_sync() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    if auth.uid() is not null then
        perform 1 from public.habit_sync where owner_id = auth.uid() for share;
    end if;
    return null;
end;
$$;

-- Lässt eine Änderung sync_epoch weg, steht in new der gespeicherte, also
-- passende Wert. Dieser Auslöser läuft nur, wenn die Spalte genannt ist, und
-- kehrt das Vorzeichen um; check_habit_epoch erkennt daran den Unterschied und
-- dreht es zurück. Gespeichert sind nur Werte ab 1.
create function private.mark_habit_epoch() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    if auth.uid() is not null then
        new.sync_epoch := -new.sync_epoch;
    end if;
    return new;
end;
$$;

create function private.check_habit_epoch() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    if auth.uid() is null then return new; end if;
    if tg_op = 'UPDATE' then
        new.sync_epoch := -new.sync_epoch;
    end if;
    if not exists (
        select 1 from public.habit_sync
        where owner_id = auth.uid() and epoch = new.sync_epoch and consented_at is not null
    ) then
        raise exception 'habit sync is off or outdated' using errcode = 'VH001';
    end if;
    return new;
end;
$$;

create trigger lock_habit_sync before insert or update on public.habits
for each statement execute function private.lock_habit_sync();
create trigger lock_habit_sync before insert or update on public.habit_completions
for each statement execute function private.lock_habit_sync();
-- Zeilenauslöser laufen nach dem Alphabet: a, dann b, dann alle anderen.
create trigger a_mark_epoch before update of sync_epoch on public.habits
for each row execute function private.mark_habit_epoch();
create trigger a_mark_epoch before update of sync_epoch on public.habit_completions
for each row execute function private.mark_habit_epoch();
create trigger b_check_epoch before insert or update on public.habits
for each row execute function private.check_habit_epoch();
create trigger b_check_epoch before insert or update on public.habit_completions
for each row execute function private.check_habit_epoch();

create function public.enable_habit_sync(version integer) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
    current_epoch bigint;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if version is null or version < 1 then
        raise exception 'consent version required';
    end if;
    insert into public.habit_sync as s (owner_id, consented_at, consent_version)
    values (auth.uid(), now(), version)
    on conflict (owner_id) do update
        set consented_at = excluded.consented_at, consent_version = excluded.consent_version
    returning s.epoch into current_epoch;
    return current_epoch;
end;
$$;

create function public.erase_habits() returns void
language plpgsql security definer set search_path = '' as $$
declare
    consented timestamptz;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    -- Wartet auf laufende Übertragungen; die folgenden Anweisungen sehen sie.
    select consented_at into consented from public.habit_sync
    where owner_id = auth.uid() for update;
    -- coalesce wie in den vorhandenen Indizes, sonst liest es ganze Tabellen.
    if consented is null
       and not exists (select 1 from public.habits where coalesce(household_id, owner_id) = auth.uid())
       and not exists (select 1 from public.habit_completions where coalesce(household_id, owner_id) = auth.uid()) then
        return;
    end if;

    insert into public.habit_sync as s (owner_id, epoch) values (auth.uid(), 2)
    on conflict (owner_id) do update
        set epoch = s.epoch + 1, consented_at = null, consent_version = null;
    delete from public.habit_completions where coalesce(household_id, owner_id) = auth.uid();
    delete from public.habits where coalesce(household_id, owner_id) = auth.uid();
end;
$$;

-- Wie in 20261213100000_delete_account.sql, dazu die Sperre am Anfang.
create or replace function public.delete_account() returns void
language plpgsql security definer set search_path = '' as $$
begin
    if auth.uid() is null then
        raise exception 'account required';
    end if;
    perform 1 from public.habit_sync where owner_id = auth.uid() for update;
    delete from auth.users where id = auth.uid();
end;
$$;

revoke all on function
    private.lock_habit_sync(), private.mark_habit_epoch(), private.check_habit_epoch()
from public, anon, authenticated;
revoke all on function public.enable_habit_sync(integer), public.erase_habits()
from public, anon;
grant execute on function public.enable_habit_sync(integer), public.erase_habits()
to authenticated;

commit;
