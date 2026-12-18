-- Nach der Migration: Vorhandene Zeilen sind unverändert (keine neue
-- Abgleichnummer, kein neuer Zeitstempel), die gelöschte Aufgabe bleibt auch
-- dann gelöscht, wenn ein Gerät sie ausdrücklich ohne Markierung schickt
-- (nur Bucheinträge dürfen das), und Listen lassen sich wie bisher bearbeiten.
-- Räumt danach auf.
do $$
declare
    wrong integer;
    n integer;
begin
    select count(*) into wrong from public.vorher_recipes v
    where not exists (
        select 1 from public.shopping_lists t where v.tab = 'shopping_lists' and t.id = v.id
          and t.change_seq = v.change_seq and t.updated_at = v.updated_at
        union all
        select 1 from public.shopping_list_items t where v.tab = 'shopping_list_items' and t.id = v.id
          and t.change_seq = v.change_seq and t.updated_at = v.updated_at
        union all
        select 1 from public.todo_lists t where v.tab = 'todo_lists' and t.id = v.id
          and t.change_seq = v.change_seq and t.updated_at = v.updated_at
        union all
        select 1 from public.todo_tasks t where v.tab = 'todo_tasks' and t.id = v.id
          and t.change_seq = v.change_seq and t.updated_at = v.updated_at);
    if wrong <> 0 or (select count(*) from public.vorher_recipes) <> 4 then
        raise exception 'Vorhandene Zeilen verändert (% Zeilen)', wrong;
    end if;

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims',
        '{"sub":"00000000-0000-4000-8000-0000000000a6","role":"authenticated"}', true);
    insert into public.todo_tasks (id, list_id, title, deleted_at)
    values ('00000000-0000-4000-8000-0000000000c7', '00000000-0000-4000-8000-0000000000b7', 'Wieder da?', null)
    on conflict (id) do update set title = excluded.title, deleted_at = excluded.deleted_at;
    if not exists (select 1 from public.todo_tasks
                   where id = '00000000-0000-4000-8000-0000000000c7' and deleted_at is not null) then
        raise exception 'Gelöschte Aufgabe gilt wieder';
    end if;
    update public.shopping_list_items set is_completed = true where id = '00000000-0000-4000-8000-0000000000c6';
    get diagnostics n = row_count;
    if n <> 1 then
        raise exception 'Artikel nicht mehr abhakbar';
    end if;
    perform set_config('role', 'none', true);
    perform set_config('request.jwt.claims', '', true);

    delete from auth.users where id = '00000000-0000-4000-8000-0000000000a6';
    drop table public.vorher_recipes;
end;
$$;
