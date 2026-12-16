-- Zeilen, wie sie vor den mehreren Wochentagen im Projekt liegen: eine
-- Aufgabe mit Wochentag, eine im Abstand, eine einmalige. Prüfung in
-- 20261217100000_multiple_weekdays.nachher.sql.
insert into auth.users (id) values ('00000000-0000-4000-8000-0000000000a1');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000a1","role":"authenticated"}', false);
insert into public.todo_lists (id, name, counts_points)
values ('00000000-0000-4000-8000-0000000000b1', 'Vorher', true);
insert into public.todo_tasks (id, list_id, title, recurrence, weekday, next_due) values
    ('00000000-0000-4000-8000-0000000000c1', '00000000-0000-4000-8000-0000000000b1', 'Samstag', 'weekly', 6, current_date);
insert into public.todo_tasks (id, list_id, title, recurrence, interval_days, next_due) values
    ('00000000-0000-4000-8000-0000000000c2', '00000000-0000-4000-8000-0000000000b1', 'Abstand', 'interval', 3, current_date);
insert into public.todo_tasks (id, list_id, title) values
    ('00000000-0000-4000-8000-0000000000c3', '00000000-0000-4000-8000-0000000000b1', 'Einmal');
reset role;
select set_config('request.jwt.claims', '', false);
create table public.vorher_weekdays as
select id, change_seq, updated_at from public.todo_tasks;
