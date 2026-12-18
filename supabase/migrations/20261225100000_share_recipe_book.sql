-- Ein persönliches Rezeptbuch in einen Haushalt teilen (Issue #26, Plan
-- Ablage/Plan-Rezepte-Abgleich.md, Schritt 5). Wie share_list
-- (20261211100000_share_lists.sql):
--
--  * household_id lässt sich nachträglich nicht ändern (stamp_change).
--    Teilen heißt deshalb: Buch und seine Rezepte im Haushalt neu anlegen
--    (neue IDs, Bucheinträge mit neuer fester ID), die persönlichen als
--    gelöscht markieren. Alles in einer Transaktion.
--  * Nur ganze Bücher. Ein Rezept, das zusätzlich in anderen persönlichen
--    Büchern liegt, fällt dort heraus: Es gibt danach nur noch die Kopie im
--    Haushalt. Die App sagt das vorher an.
--  * Der Favorit geht mit und gilt im Haushalt für alle.
--  * Die Grenzen des Haushalts (5.000 Rezepte, 200 Bücher) prüft wie sonst
--    der Auslöser within_limit; dann geschieht gar nichts.
--  * Läuft mit den Rechten der aufrufenden Person (kein security definer):
--    Die Zugriffsregeln der Tabellen gelten weiter.
--  * Vorhandene Tabellen und Zeilen ändern sich nicht.

begin;

create function public.share_recipe_book(source_book uuid, target_household uuid)
returns uuid
language plpgsql set search_path = '' as $$
declare
    new_book uuid := gen_random_uuid();
    new_recipe uuid;
    found_id uuid;
    shared uuid[] := '{}';
    item record;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    if not private.is_member(target_household) then
        raise exception 'not a member of this household';
    end if;

    select id into found_id from public.recipe_books
    where id = source_book and owner_id = auth.uid()
      and household_id is null and deleted_at is null
    for update;
    if found_id is null then raise exception 'recipe book not found'; end if;

    insert into public.recipe_books (id, household_id, name, created_at)
    select new_book, target_household, name, created_at
    from public.recipe_books where id = source_book;

    -- Jedes lebende Rezept des Buchs einmal, in fester Reihenfolge.
    for item in
        select r.id from public.recipe_book_entries e
        join public.recipes r on r.id = e.recipe_id
        where e.book_id = source_book and e.deleted_at is null
          and r.deleted_at is null and r.household_id is null and r.owner_id = auth.uid()
        order by r.created_at, r.id
        for update of r
    loop
        new_recipe := gen_random_uuid();
        insert into public.recipes
            (id, household_id, title, note, servings, prep_minutes, category, image_url, source_url,
             is_favorite, calories_per_serving, protein_per_serving, carbohydrates_per_serving,
             fat_per_serving, ingredients, steps, created_at)
        select new_recipe, target_household, title, note, servings, prep_minutes, category, image_url,
               source_url, is_favorite, calories_per_serving, protein_per_serving,
               carbohydrates_per_serving, fat_per_serving, ingredients, steps, created_at
        from public.recipes where id = item.id;
        insert into public.recipe_book_entries (id, household_id, book_id, recipe_id)
        values (private.recipe_book_entry_id(new_book, new_recipe), target_household, new_book, new_recipe);
        shared := shared || item.id;
    end loop;

    -- Die persönlichen Zeilen gelten als gelöscht: die Einträge des Buchs,
    -- die Einträge der geteilten Rezepte in anderen persönlichen Büchern, die
    -- Rezepte und das Buch.
    update public.recipe_book_entries set deleted_at = now()
    where deleted_at is null and household_id is null
      and (book_id = source_book or recipe_id = any (shared));
    update public.recipes set deleted_at = now()
    where id = any (shared) and deleted_at is null;
    update public.recipe_books set deleted_at = now() where id = source_book;

    return new_book;
end;
$$;

revoke all on function public.share_recipe_book(uuid, uuid) from public, anon;
grant execute on function public.share_recipe_book(uuid, uuid) to authenticated;

commit;
