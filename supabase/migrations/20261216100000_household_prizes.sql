-- Preis für die Monatswertung der Haushaltspunkte (#185), freiwillig.
--
--  * Je Liste mit Punkten und Monat höchstens ein freier Text, zum Beispiel
--    „Pizza ausgeben“. Niemand muss einen eintragen.
--  * Jedes Mitglied des Haushalts darf ihn für den laufenden und den
--    kommenden Monat setzen, ändern oder leeren, nur über set_household_prize().
--  * Vergangene Monate bleiben, wie sie sind. Der Monatswechsel gilt erst
--    14 Stunden nach Mitternacht UTC als vollzogen, damit auch Geräte weit
--    westlich von UTC am letzten Tag ihres Monats noch ändern können.
--  * Die Tabelle gehört nicht zum Abgleich der App: Sie liest sie direkt.

begin;

create table public.household_prizes (
    household_id uuid not null references public.households(id) on delete cascade,
    list_id uuid not null references public.todo_lists(id) on delete cascade,
    -- Erster Tag des Monats.
    month date not null check (month = date_trunc('month', month)::date),
    prize text not null check (char_length(prize) between 1 and 80),
    -- Nach dem Löschen eines Kontos bleibt der Preis ohne Person stehen.
    updated_by uuid references auth.users(id) on delete set null,
    updated_at timestamptz not null default now(),
    primary key (list_id, month)
);
create index on public.household_prizes (household_id);
create index on public.household_prizes (updated_by);

-- Lesen dürfen Mitglieder; geschrieben wird nur über die Funktion unten.
alter table public.household_prizes enable row level security;
revoke all on public.household_prizes from public, anon, authenticated;
grant select on public.household_prizes to authenticated;
create policy "members read prizes" on public.household_prizes
for select to authenticated using (private.is_member(household_id));

-- Eine gelöschte Liste nimmt ihre Preise mit (Listen werden meist nur markiert).
create function private.drop_prizes_of_deleted_list() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    if new.deleted_at is not null and old.deleted_at is null then
        delete from public.household_prizes where list_id = new.id;
    end if;
    return null;
end;
$$;

create trigger drop_prizes after update of deleted_at on public.todo_lists
for each row execute function private.drop_prizes_of_deleted_list();

-- Setzt den Preis einer Liste für einen Monat; ein leerer Text entfernt ihn.
-- target_month ist ein beliebiger Tag des Monats, gespeichert wird der erste.
create function public.set_household_prize(list uuid, target_month date, prize text)
returns void
language plpgsql security definer set search_path = '' set timezone = 'UTC' as $$
declare
    l public.todo_lists;
    month_start date;
    text_value text := btrim(coalesce(prize, ''));
    earliest date := date_trunc('month', now() - interval '14 hours')::date;
    latest date := (date_trunc('month', now() + interval '14 hours') + interval '1 month')::date;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if list is null or target_month is null then
        raise exception 'missing argument';
    end if;

    select * into l from public.todo_lists where id = list;
    if l.id is null or l.household_id is null or l.deleted_at is not null
       or not private.is_member(l.household_id) then
        raise exception 'list not found';
    end if;
    if not l.counts_points then
        raise exception 'list does not count points';
    end if;

    month_start := date_trunc('month', target_month)::date;
    if month_start < earliest then
        raise exception 'month closed';
    end if;
    if month_start > latest then
        raise exception 'month too far ahead';
    end if;
    if char_length(text_value) > 80 then
        raise exception 'prize too long';
    end if;

    if text_value = '' then
        delete from public.household_prizes p
        where p.list_id = l.id and p.month = month_start;
    else
        insert into public.household_prizes as p (household_id, list_id, month, prize, updated_by)
        values (l.household_id, l.id, month_start, text_value, auth.uid())
        on conflict (list_id, month) do update
        set prize = excluded.prize, updated_by = excluded.updated_by, updated_at = now();
    end if;
end;
$$;

revoke all on function private.drop_prizes_of_deleted_list() from public, anon, authenticated;
revoke all on function public.set_household_prize(uuid, date, text) from public, anon;
grant execute on function public.set_household_prize(uuid, date, text) to authenticated;

commit;
