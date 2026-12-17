-- Zeilen, wie sie vor dem Auslassen im Projekt liegen: eine Aufgabe jeden Tag,
-- gestern fällig und heute abgehakt (die Erledigung von vor der Migration).
-- Prüfung in 20261219100000_skip_task.nachher.sql.
insert into auth.users (id) values ('00000000-0000-4000-8000-0000000000a3');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000a3","role":"authenticated"}', false);
begin;
insert into public.households (id, name) values ('00000000-0000-4000-8000-0000000000d3', 'Vorher');
insert into public.todo_lists (id, household_id, name, counts_points)
values ('00000000-0000-4000-8000-0000000000b3', '00000000-0000-4000-8000-0000000000d3', 'Vorher', true);
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, points, next_due) values
    ('00000000-0000-4000-8000-0000000000c7', '00000000-0000-4000-8000-0000000000d3',
     '00000000-0000-4000-8000-0000000000b3', 'Gassi', 'weekly', 127, 2, current_date - 1);
commit;
select public.complete_task('00000000-0000-4000-8000-0000000000e2',
    '00000000-0000-4000-8000-0000000000c7', current_date - 1, current_date);
reset role;
select set_config('request.jwt.claims', '', false);
create table public.vorher_skip as
select id, change_seq, updated_at, points from public.task_completions
where household_id = '00000000-0000-4000-8000-0000000000d3';
