-- Zeilen, wie sie vor der Anzahl je Zeitraum im Projekt liegen: im Haushalt
-- eine Aufgabe mit Wochentagen, eine im Abstand (schon einmal abgehakt) und
-- eine einmalige. Prüfung in 20261218100000_times_per_period.nachher.sql.
insert into auth.users (id) values ('00000000-0000-4000-8000-0000000000a2');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000a2","role":"authenticated"}', false);
begin;
insert into public.households (id, name) values ('00000000-0000-4000-8000-0000000000d2', 'Vorher');
insert into public.todo_lists (id, household_id, name, counts_points)
values ('00000000-0000-4000-8000-0000000000b2', '00000000-0000-4000-8000-0000000000d2', 'Vorher', true);
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, weekdays, next_due) values
    ('00000000-0000-4000-8000-0000000000c4', '00000000-0000-4000-8000-0000000000d2',
     '00000000-0000-4000-8000-0000000000b2', 'Wochentage', 'weekly', 1 + 32, current_date + 1);
insert into public.todo_tasks (id, household_id, list_id, title, recurrence, interval_days, next_due) values
    ('00000000-0000-4000-8000-0000000000c5', '00000000-0000-4000-8000-0000000000d2',
     '00000000-0000-4000-8000-0000000000b2', 'Abstand', 'interval', 3, current_date);
insert into public.todo_tasks (id, household_id, list_id, title) values
    ('00000000-0000-4000-8000-0000000000c6', '00000000-0000-4000-8000-0000000000d2',
     '00000000-0000-4000-8000-0000000000b2', 'Einmal');
commit;
select public.complete_task('00000000-0000-4000-8000-0000000000e1',
    '00000000-0000-4000-8000-0000000000c5', current_date, current_date);
reset role;
select set_config('request.jwt.claims', '', false);
create table public.vorher_times as
select id, change_seq, updated_at, recurrence, next_due, weekday, weekdays from public.todo_tasks
where list_id = '00000000-0000-4000-8000-0000000000b2';
