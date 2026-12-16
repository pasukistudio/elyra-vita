-- Zeilen, wie sie vor „bei Bedarf“ im Projekt liegen: im Haushalt eine Aufgabe
-- mit Wochentagen (heute abgehakt), eine „x-mal pro Woche“ (heute abgehakt)
-- und eine einmalige. Prüfung in 20261220100000_on_demand_tasks.nachher.sql.
insert into auth.users (id) values ('00000000-0000-4000-8000-0000000000a4');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000a4","role":"authenticated"}', false);
begin;
insert into public.households (id, name) values ('00000000-0000-4000-8000-0000000000d4', 'Vorher');
insert into public.todo_lists (id, household_id, name, counts_points)
values ('00000000-0000-4000-8000-0000000000b4', '00000000-0000-4000-8000-0000000000d4', 'Vorher', true);
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, points, next_due) values
    ('00000000-0000-4000-8000-0000000000c8', '00000000-0000-4000-8000-0000000000d4',
     '00000000-0000-4000-8000-0000000000b4', 'Gassi', 'weekly', 127, 2, current_date);
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, times_per_period, points, next_due) values
    ('00000000-0000-4000-8000-0000000000c9', '00000000-0000-4000-8000-0000000000d4',
     '00000000-0000-4000-8000-0000000000b4', 'Saugen', 'per_week', 2, 1,
     current_date - (extract(isodow from current_date)::integer - 1));
insert into public.todo_tasks (id, household_id, list_id, title) values
    ('00000000-0000-4000-8000-0000000000ca', '00000000-0000-4000-8000-0000000000d4',
     '00000000-0000-4000-8000-0000000000b4', 'Einmal');
commit;
select public.complete_task('00000000-0000-4000-8000-0000000000e3',
    '00000000-0000-4000-8000-0000000000c8', current_date, current_date);
select public.complete_task('00000000-0000-4000-8000-0000000000e4',
    '00000000-0000-4000-8000-0000000000c9', current_date - (extract(isodow from current_date)::integer - 1),
    current_date);
reset role;
select set_config('request.jwt.claims', '', false);
create table public.vorher_on_demand_tasks as
select id, change_seq, updated_at, recurrence, next_due, weekdays, times_per_period from public.todo_tasks
where list_id = '00000000-0000-4000-8000-0000000000b4';
create table public.vorher_on_demand_completions as
select id, change_seq, updated_at, points, due_on from public.task_completions
where household_id = '00000000-0000-4000-8000-0000000000d4';
