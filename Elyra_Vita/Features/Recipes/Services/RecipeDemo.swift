#if DEBUG
import Foundation
import SwiftData

/// Beispieldaten für Bildschirmfotos und UI-Tests der Rezepte. Nur mit Speicher
/// im Arbeitsspeicher (`--uitest-in-memory`) und `--demo-recipes`; in
/// Release-Builds gibt es das nicht.
@MainActor
enum RecipeDemo {
    static let launchArgument = "--demo-recipes"
    /// Dazu: `-demoRecipePhoto <Adresse>` gibt zwei Rezepten ein Foto.
    static let photoKey = "demoRecipePhoto"

    static func seedIfRequested(_ result: Result<ModelContainer, Error>) {
        guard AppModelContainer.usesInMemoryStore,
              ProcessInfo.processInfo.arguments.contains(launchArgument),
              case let .success(container) = result else { return }
        seed(in: container.mainContext, photo: UserDefaults.standard.string(forKey: photoKey) ?? "")
    }

    private struct Dish {
        let title: String
        let minutes: Int
        let servings: Int
        let calories: Double
        let books: [Int]
        let ingredients: [(name: String, amount: String, unit: String)]
        /// Anweisung und Minuten für den Timer.
        let steps: [(text: String, minutes: Int)]
    }

    static func seed(in context: ModelContext, photo: String = "") {
        let books = ["Schnell gemacht", "Suppen"].map(RecipeBook.init)
        for (offset, book) in books.enumerated() {
            book.createdAt = Date.now.addingTimeInterval(Double(offset) - 60)
            context.insert(book)
        }
        for (offset, dish) in dishes.enumerated() {
            let recipe = Recipe(title: dish.title, servings: dish.servings, prepMinutes: dish.minutes)
            // Feste Reihenfolge: „Zuletzt geändert“ zeigt die Liste von oben.
            recipe.updatedAt = Date.now.addingTimeInterval(-Double(offset) * 60)
            recipe.caloriesPerServing = dish.calories
            recipe.proteinPerServing = (dish.calories * 0.05).rounded()
            recipe.carbohydratesPerServing = (dish.calories * 0.11).rounded()
            recipe.fatPerServing = (dish.calories * 0.04).rounded()
            recipe.isFavorite = offset == 0 || offset == 3
            if offset == 1 || offset == 3 { recipe.imageURL = photo }
            context.insert(recipe)
            for (position, ingredient) in dish.ingredients.enumerated() {
                context.insert(RecipeIngredient(
                    recipeID: recipe.id, name: ingredient.name, amount: ingredient.amount, unit: ingredient.unit,
                    position: position
                ))
            }
            for (position, step) in dish.steps.enumerated() {
                context.insert(RecipeStep(
                    recipeID: recipe.id, instruction: step.text, position: position, durationSeconds: step.minutes * 60
                ))
            }
            for book in dish.books {
                context.insert(RecipeBookMembership(recipeID: recipe.id, bookID: books[book].id))
            }
        }
        try? context.save()
    }

    private static let dishes: [Dish] = [
        Dish(title: "Möhrensuppe", minutes: 35, servings: 4, calories: 290, books: [1], ingredients: [
            ("Möhren", "800", "g"), ("Kartoffeln", "200", "g"), ("Zwiebeln", "1", "Stück"), ("Gemüsebrühe", "1", "l"),
            ("Sahne", "100", "ml"),
        ], steps: [
            ("Möhren, Kartoffeln und Zwiebel schälen und klein schneiden.", 0), ("Alles in etwas Öl anbraten.", 5),
            ("Die Brühe dazugeben und kochen.", 20), ("Fein pürieren, Sahne einrühren und mit Salz abschmecken.", 0),
        ]),
        Dish(title: "Ofengemüse mit Kräuterquark", minutes: 45, servings: 2, calories: 420, books: [], ingredients: [
            ("Kartoffeln", "400", "g"), ("Zucchini", "1", "Stück"), ("Paprika", "1", "Stück"), ("Quark", "250", "g"),
            ("Kräuter", "1", "Bund"),
        ], steps: [
            ("Den Ofen auf 200 Grad vorheizen.", 0),
            ("Gemüse in Stücke schneiden, mit Öl und Salz mischen und auf ein Blech geben.", 0),
            ("Backen und nach der Hälfte wenden.", 30), ("Kräuter hacken und mit dem Quark verrühren.", 0),
        ]),
        Dish(title: "Haferbrei mit Banane", minutes: 10, servings: 1, calories: 380, books: [0], ingredients: [
            ("Haferflocken", "50", "g"), ("Milch", "250", "ml"), ("Bananen", "1", "Stück"),
        ], steps: [
            ("Haferflocken und Milch unter Rühren aufkochen.", 5), ("Banane in Scheiben schneiden und darauf legen.", 0),
        ]),
        Dish(title: "Lachs mit Kartoffelpüree", minutes: 40, servings: 2, calories: 610, books: [], ingredients: [
            ("Lachsfilet", "2", "Stück"), ("Kartoffeln", "500", "g"), ("Milch", "100", "ml"), ("Butter", "30", "g"),
            ("Zitronen", "1/2", "Stück"),
        ], steps: [
            ("Kartoffeln schälen, in Stücke schneiden und in Salzwasser kochen.", 20),
            ("Lachs salzen und in etwas Öl von jeder Seite braten.", 4),
            ("Kartoffeln abgießen und mit warmer Milch und Butter zerstampfen.", 0),
        ]),
        Dish(title: "Hühnersuppe mit Reis", minutes: 60, servings: 4, calories: 450, books: [1], ingredients: [
            ("Hähnchenschenkel", "3", "Stück"), ("Möhren", "300", "g"), ("Lauch", "1", "Stange"), ("Reis", "150", "g"),
        ], steps: [
            ("Hähnchen in 2 Litern Salzwasser kochen, bis es ganz gar ist.", 40),
            ("Gemüse schneiden und mit dem Reis in der Suppe kochen.", 15),
        ]),
        Dish(title: "Rührei mit Toast", minutes: 10, servings: 1, calories: 340, books: [0], ingredients: [
            ("Eier", "3", "Stück"), ("Butter", "10", "g"), ("Toast", "2", "Scheiben"),
        ], steps: [
            ("Eier mit einer Prise Salz verquirlen.", 0), ("Bei kleiner Hitze rühren, bis das Ei fest ist.", 0),
        ]),
        Dish(title: "Nudeln mit Roter Bete", minutes: 20, servings: 2, calories: 520, books: [0], ingredients: [
            ("Nudeln", "200", "g"), ("Rote Bete, gekocht", "250", "g"), ("Frischkäse", "100", "g"),
        ], steps: [
            ("Nudeln in Salzwasser kochen.", 10), ("Rote Bete würfeln und mit dem Frischkäse erwärmen.", 0),
        ]),
        Dish(title: "Omas Eintopf", minutes: 0, servings: 4, calories: 0, books: [], ingredients: [], steps: []),
    ]
}
#endif
