-- Zeilen, wie sie vor „einmalig“ im Projekt liegen: in einer Punkte-Liste eine
-- gewöhnliche Aufgabe (erledigt, mit Datum), eine offene gewöhnliche und eine
-- „bei Bedarf“. Prüfung in 20261223100000_once_tasks.nachher.sql.
insert into auth.users (id) values ('00000000-0000-4000-8000-0000000000a5');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000a5","role":"authenticated"}', false);
begin;
insert into public.households (id, name) values ('00000000-0000-4000-8000-0000000000d5', 'Vorher');
insert into public.todo_lists (id, household_id, name, counts_points)
values ('00000000-0000-4000-8000-0000000000b5', '00000000-0000-4000-8000-0000000000d5', 'Vorher', true);
insert into public.todo_tasks (id, household_id, list_id, title, due_date, is_completed, completed_at) values
    ('00000000-0000-4000-8000-0000000000cb', '00000000-0000-4000-8000-0000000000d5',
     '00000000-0000-4000-8000-0000000000b5', 'Erledigt', now(), true, now());
insert into public.todo_tasks (id, household_id, list_id, title) values
    ('00000000-0000-4000-8000-0000000000cc', '00000000-0000-4000-8000-0000000000d5',
     '00000000-0000-4000-8000-0000000000b5', 'Offen');
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, cooldown_minutes, next_due) values
    ('00000000-0000-4000-8000-0000000000cd', '00000000-0000-4000-8000-0000000000d5',
     '00000000-0000-4000-8000-0000000000b5', 'Waschmaschine', 'on_demand', 30, current_date);
commit;
reset role;
select set_config('request.jwt.claims', '', false);
create table public.vorher_once_tasks as
select id, change_seq, updated_at, recurrence, is_completed, completed_at, due_date from public.todo_tasks
where list_id = '00000000-0000-4000-8000-0000000000b5';
