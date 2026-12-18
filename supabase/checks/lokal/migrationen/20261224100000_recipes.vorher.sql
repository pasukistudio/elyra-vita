-- Zeilen, wie sie vor den Rezepten im Projekt liegen: eine Einkaufsliste mit
-- Artikel, eine Aufgabenliste mit gelöschter Aufgabe. Prüfung in
-- 20261224100000_recipes.nachher.sql.
insert into auth.users (id) values ('00000000-0000-4000-8000-0000000000a6');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000a6","role":"authenticated"}', false);
begin;
insert into public.shopping_lists (id, name) values ('00000000-0000-4000-8000-0000000000b6', 'Vorher');
insert into public.shopping_list_items (id, list_id, name, quantity)
values ('00000000-0000-4000-8000-0000000000c6', '00000000-0000-4000-8000-0000000000b6', 'Milch', 1.5);
insert into public.todo_lists (id, name) values ('00000000-0000-4000-8000-0000000000b7', 'Vorher');
insert into public.todo_tasks (id, list_id, title)
values ('00000000-0000-4000-8000-0000000000c7', '00000000-0000-4000-8000-0000000000b7', 'Geloescht');
commit;
update public.todo_tasks set deleted_at = now() where id = '00000000-0000-4000-8000-0000000000c7';
reset role;
select set_config('request.jwt.claims', '', false);
create table public.vorher_recipes as
select 'shopping_lists' as tab, id, change_seq, updated_at from public.shopping_lists
where id = '00000000-0000-4000-8000-0000000000b6'
union all select 'shopping_list_items', id, change_seq, updated_at from public.shopping_list_items
where id = '00000000-0000-4000-8000-0000000000c6'
union all select 'todo_lists', id, change_seq, updated_at from public.todo_lists
where id = '00000000-0000-4000-8000-0000000000b7'
union all select 'todo_tasks', id, change_seq, updated_at from public.todo_tasks
where id = '00000000-0000-4000-8000-0000000000c7';
