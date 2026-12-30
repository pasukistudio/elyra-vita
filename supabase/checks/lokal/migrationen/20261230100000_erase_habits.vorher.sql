-- Gewohnheiten, wie sie vor dem Löschen vom Server im Projekt liegen können:
-- eine lebende mit Abschluss, eine gelöscht markierte. Prüfung in
-- 20261230100000_erase_habits.nachher.sql.
insert into auth.users (id) values
    ('00000000-0000-4000-8000-0000000000f1'), ('00000000-0000-4000-8000-0000000000f4');
select set_config('role', 'authenticated', false);
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000f1","role":"authenticated"}', false);
insert into public.habits (id, name) values
    ('00000000-0000-4000-8000-0000000000f2', 'Vorher'), ('00000000-0000-4000-8000-0000000000f3', 'Weg');
insert into public.habit_completions (id, habit_id, day) values
    (private.habit_completion_id('00000000-0000-4000-8000-0000000000f2', '2026-12-01'),
     '00000000-0000-4000-8000-0000000000f2', '2026-12-01');
update public.habits set deleted_at = now() where id = '00000000-0000-4000-8000-0000000000f3';
reset role;
select set_config('request.jwt.claims', '', false);
create table public.vorher_erase_habits as
select id, change_seq, updated_at, deleted_at from public.habits
union all select id, change_seq, updated_at, deleted_at from public.habit_completions;
