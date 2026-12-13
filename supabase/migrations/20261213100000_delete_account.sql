-- Konto löschen (#34). Die App ruft diese Funktion für das eigene Konto auf.
-- Was mit den Daten passiert, regelt der Auslöser before_account_delete aus
-- 20261210100000_harden_stage1.sql: geteilte Haushalte gehen an das
-- dienstälteste Mitglied, alles Persönliche entfällt mit dem Konto.
begin;

create function public.delete_account() returns void
language plpgsql security definer set search_path = '' as $$
begin
    if auth.uid() is null then
        raise exception 'account required';
    end if;
    delete from auth.users where id = auth.uid();
end;
$$;

revoke all on function public.delete_account() from public, anon;
grant execute on function public.delete_account() to authenticated;

commit;
