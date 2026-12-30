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
--    die Zustimmung, lehnt der Server mit dem Fehlercode VH001 ab. So lädt ein
--    Gerät, das vom Löschen noch nichts weiß, nichts wieder hoch, auch nicht
--    nach erneutem Einschalten auf einem anderen Gerät.
--  * Hochladen und Löschen zugleich: lock_habit_sync sperrt je Anweisung zuerst
--    die Zeile in habit_sync, erase_habits ebenso. Je Zeile wäre zu spät, dann
--    hielte das Hochladen schon Gewohnheiten und beide könnten aufeinander
--    warten.
--  * Der Zähler (private.change_counters) bleibt stehen, Listen und Rezepte
--    nutzen ihn mit. Andere Geräte erfahren vom Löschen über die Nummer.
--  * Konto löschen: habit_sync geht über "on delete cascade" mit.
--  * Vorhandene Gewohnheiten bleiben unverändert und bekommen die Nummer 1.
--    Eine Zustimmung ist für sie nicht festgehalten; bis zum erneuten
--    Einschalten lassen sie sich lesen und löschen, aber nicht ändern.
--  * Stände der App ohne sync_epoch können Gewohnheiten danach nicht mehr
--    hochladen. Das betrifft nur Entwicklungsversionen, sonst ist der Abgleich
--    der Gewohnheiten noch nirgends eingeschaltet.

begin;

create table public.habit_sync (
    owner_id uuid primary key references auth.users(id) on delete cascade,
    epoch bigint not null default 1 check (epoch >= 1),
    consented_at timestamptz,
    consent_version integer check (consent_version >= 1),
    constraint habit_sync_consent check ((consented_at is null) = (consent_version is null))
);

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

create function private.check_habit_epoch() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    if auth.uid() is not null and not exists (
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
-- Der Name sorgt dafür, dass die Prüfung vor den anderen Auslösern läuft.
create trigger check_epoch before insert or update on public.habits
for each row execute function private.check_habit_epoch();
create trigger check_epoch before insert or update on public.habit_completions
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
    -- Ohne Zeile ist nie etwas hochgeladen worden.
    if not found then return; end if;
    -- coalesce wie in den vorhandenen Indizes, sonst liest es ganze Tabellen.
    if consented is null
       and not exists (select 1 from public.habits where coalesce(household_id, owner_id) = auth.uid())
       and not exists (select 1 from public.habit_completions where coalesce(household_id, owner_id) = auth.uid()) then
        return;
    end if;

    update public.habit_sync
    set epoch = epoch + 1, consented_at = null, consent_version = null
    where owner_id = auth.uid();
    delete from public.habit_completions where coalesce(household_id, owner_id) = auth.uid();
    delete from public.habits where coalesce(household_id, owner_id) = auth.uid();
end;
$$;

revoke all on function private.lock_habit_sync(), private.check_habit_epoch()
from public, anon, authenticated;
revoke all on function public.enable_habit_sync(integer), public.erase_habits()
from public, anon;
grant execute on function public.enable_habit_sync(integer), public.erase_habits()
to authenticated;

commit;
