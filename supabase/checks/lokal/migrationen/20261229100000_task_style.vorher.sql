-- Zeilen, wie sie vor Symbol und Farbe im Projekt liegen: in einer
-- Punkte-Liste eine gewöhnliche Aufgabe (erledigt, mit Datum), eine offene
-- gewöhnliche und eine „bei Bedarf“. Prüfung in 20261229100000_task_style.nachher.sql.
insert into auth.users (id) values ('00000000-0000-4000-8000-0000000000a8');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000a8","role":"authenticated"}', false);
begin;
insert into public.households (id, name) values ('00000000-0000-4000-8000-0000000000d8', 'Vorher');
insert into public.todo_lists (id, household_id, name, counts_points)
values ('00000000-0000-4000-8000-0000000000b8', '00000000-0000-4000-8000-0000000000d8', 'Vorher', true);
insert into public.todo_tasks (id, household_id, list_id, title, due_date, is_completed, completed_at) values
    ('00000000-0000-4000-8000-0000000000d9', '00000000-0000-4000-8000-0000000000d8',
     '00000000-0000-4000-8000-0000000000b8', 'Erledigt', now(), true, now());
insert into public.todo_tasks (id, household_id, list_id, title) values
    ('00000000-0000-4000-8000-0000000000da', '00000000-0000-4000-8000-0000000000d8',
     '00000000-0000-4000-8000-0000000000b8', 'Offen');
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, cooldown_minutes, next_due) values
    ('00000000-0000-4000-8000-0000000000db', '00000000-0000-4000-8000-0000000000d8',
     '00000000-0000-4000-8000-0000000000b8', 'Waschmaschine', 'on_demand', 30, current_date);
commit;
reset role;
select set_config('request.jwt.claims', '', false);
create table public.vorher_task_style as
select id, change_seq, updated_at, recurrence, is_completed, completed_at, due_date, points, next_due from public.todo_tasks
where list_id = '00000000-0000-4000-8000-0000000000b8';
