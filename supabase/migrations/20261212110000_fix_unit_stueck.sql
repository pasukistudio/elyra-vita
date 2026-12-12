-- Die Vorgabewerte der Einheit waren auf dem echten Projekt falsch kodiert
-- ("St√ºck" statt "Stück", beim ersten Einspielen von Stufe 1 entstanden).
-- Die App schickt die Einheit selbst mit; Einträge ohne Angabe (Home
-- Assistant) bekamen den falschen Wert. Mehrfach ausführbar.

alter table public.shopping_list_items alter column unit set default 'Stück';
alter table public.shopping_list_history alter column staple_unit set default 'Stück';
update public.shopping_list_items set unit = 'Stück' where unit = 'St√ºck';
update public.shopping_list_history set staple_unit = 'Stück' where staple_unit = 'St√ºck';
