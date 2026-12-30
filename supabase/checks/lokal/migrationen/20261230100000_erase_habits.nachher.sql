-- Nach der Migration: Vorhandene Zeilen sind unverändert und tragen die
-- Nummer 1, ihre Person hat eine Zeile ohne Zustimmung, andere haben keine.
-- Sie lassen sich löschen, auch ohne vorher zuzustimmen. Räumt danach auf.
do $$
declare
    wrong integer;
begin
    select count(*) into wrong from public.vorher_erase_habits v
    left join (
        select id, change_seq, updated_at, deleted_at, sync_epoch from public.habits
        union all select id, change_seq, updated_at, deleted_at, sync_epoch from public.habit_completions
    ) n using (id)
    where n.id is null or n.change_seq <> v.change_seq or n.updated_at <> v.updated_at
       or n.deleted_at is distinct from v.deleted_at or n.sync_epoch <> 1;
    if wrong <> 0 or (select count(*) from public.vorher_erase_habits) <> 3 then
        raise exception 'Vorhandene Gewohnheiten verändert (% Zeilen)', wrong;
    end if;
    if (select count(*) from public.habit_sync) <> 1 or not exists (
        select 1 from public.habit_sync
        where owner_id = '00000000-0000-4000-8000-0000000000f1'
          and epoch = 1 and consented_at is null and consent_version is null) then
        raise exception 'habit_sync nach der Migration falsch';
    end if;
    perform set_config('request.jwt.claims',
        '{"sub":"00000000-0000-4000-8000-0000000000f1","role":"authenticated"}', true);
    perform set_config('role', 'authenticated', true);
    perform public.erase_habits();
    perform set_config('role', 'none', true);
    if exists (select 1 from public.habits) or exists (select 1 from public.habit_completions)
       or not exists (select 1 from public.habit_sync where epoch = 2 and consented_at is null) then
        raise exception 'Vorhandene Gewohnheiten nicht gelöscht';
    end if;
end;
$$;
drop table public.vorher_erase_habits;
delete from auth.users where id in
    ('00000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000f4');
