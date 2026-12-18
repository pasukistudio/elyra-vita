#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Persönlicher Abgleich der Rezepte und Rezeptbücher (#26, Schritt 3).
@MainActor
final class RecipeSyncTests: XCTestCase {
    private let user = UUID()

    // MARK: Helfer

    typealias Ingredient = (name: String, amount: String, unit: String)

    /// Speichert wie `RecipeEditorView+Persistence`: Zutaten, Schritte und
    /// Buchzuordnungen werden gelöscht und mit neuen IDs neu angelegt.
    @discardableResult
    private func saveLikeEditor(
        _ existing: Recipe? = nil, title: String, ingredients: [Ingredient], steps: [(String, Int)] = [],
        books: [UUID] = [], imageURL: String = "", calories: Double = 0, on device: Device
    ) throws -> Recipe {
        let context = device.context
        let recipe: Recipe
        if let existing {
            try RecipeStore.deleteRelatedData(of: existing.id, in: context)
            recipe = existing
        } else {
            recipe = Recipe(title: title)
            context.insert(recipe)
        }
        recipe.title = title
        recipe.imageURL = imageURL
        recipe.caloriesPerServing = calories
        recipe.updatedAt = .now
        for (index, item) in ingredients.enumerated() {
            context.insert(RecipeIngredient(recipeID: recipe.id, name: item.name, amount: item.amount, unit: item.unit,
                                            position: index))
        }
        for (index, step) in steps.enumerated() {
            context.insert(RecipeStep(recipeID: recipe.id, instruction: step.0, position: index, durationSeconds: step.1))
        }
        for book in books {
            context.insert(RecipeBookMembership(recipeID: recipe.id, bookID: book))
        }
        try context.save()
        return recipe
    }

    private func makeBook(_ name: String, on device: Device) throws -> RecipeBook {
        let book = RecipeBook(name: name)
        device.context.insert(book)
        try device.context.save()
        return book
    }

    private func recipes(on device: Device) throws -> [Recipe] {
        try device.context.fetch(FetchDescriptor<Recipe>(sortBy: [SortDescriptor(\.title)]))
    }

    private func ingredients(of recipe: UUID, on device: Device) throws -> [String] {
        try device.context.fetch(FetchDescriptor<RecipeIngredient>(
            predicate: #Predicate { $0.recipeID == recipe }, sortBy: [SortDescriptor(\.position)]
        )).map { "\($0.amount) \($0.unit) \($0.name)" }
    }

    private func steps(of recipe: UUID, on device: Device) throws -> [String] {
        try device.context.fetch(FetchDescriptor<RecipeStep>(
            predicate: #Predicate { $0.recipeID == recipe }, sortBy: [SortDescriptor(\.position)]
        )).map { "\($0.instruction)/\($0.durationSeconds)" }
    }

    private func memberships(on device: Device) throws -> [RecipeBookMembership] {
        try device.context.fetch(FetchDescriptor<RecipeBookMembership>())
    }

    private let pancakes: [Ingredient] = [("Mehl", "200", "g"), ("Milch", "0,5", "l"), ("Eier", "2", "")]

    // MARK: Hin und zurück

    func testRecipeTravelsToTheOtherDeviceUnchanged() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let book = try makeBook("Frühstück", on: first)
        let recipe = try saveLikeEditor(title: "Pfannkuchen", ingredients: pancakes,
                                        steps: [("Rühren", 60), ("Backen", 0)], books: [book.id],
                                        imageURL: "http://bilder.example/p.jpg", calories: 523.457, on: first)
        recipe.note = "Mit „Zucker“ & Zimt"
        recipe.servings = 4
        recipe.isFavorite = true
        try first.context.save()

        let report = try await first.sync()
        XCTAssertEqual(report.uploaded, 3)
        XCTAssertEqual(try recipes(on: first).first?.caloriesPerServing, 523.457, "nichts gerundet")
        let run1 = try await first.sync()
        XCTAssertEqual(run1, SyncReport(), "zweiter Lauf: nichts mehr")
        XCTAssertEqual(server.liveIDs(.recipeBookEntries),
                       [SyncFormat.key(SyncLocalStore.entryID(book: book.id, recipe: recipe.id))])

        let second = try Device(backend: server, user: user)
        let received = try await second.sync()
        XCTAssertEqual(received.received, 3)
        XCTAssertEqual(received.uploaded, 0)
        let copy = try XCTUnwrap(recipes(on: second).first)
        XCTAssertEqual(copy.id, recipe.id)
        XCTAssertEqual(copy.title, "Pfannkuchen")
        XCTAssertEqual(copy.note, "Mit „Zucker“ & Zimt")
        XCTAssertEqual(copy.servings, 4)
        XCTAssertTrue(copy.isFavorite)
        XCTAssertEqual(copy.imageURL, "http://bilder.example/p.jpg")
        XCTAssertEqual(copy.caloriesPerServing, 523.457)
        XCTAssertEqual(try ingredients(of: recipe.id, on: second), ["200 g Mehl", "0,5 l Milch", "2  Eier"])
        XCTAssertEqual(try steps(of: recipe.id, on: second), ["Rühren/60", "Backen/0"])
        XCTAssertEqual(try memberships(on: second).map(\.bookID), [book.id])
        // Nach dem Weg über den Server gleicher Fingerabdruck: nichts geht zurück.
        let run2 = try await second.sync()
        XCTAssertEqual(run2, SyncReport())
        let run3 = try await first.sync()
        XCTAssertEqual(run3, SyncReport())
    }

    func testEntryIDIsTheSameAsOnTheServer() throws {
        // Testwert auch in supabase/checks/check-recipes.sql (Punkt 1).
        let book = try XCTUnwrap(UUID(uuidString: "00000000-0000-4000-8000-000000000001"))
        let recipe = try XCTUnwrap(UUID(uuidString: "00000000-0000-4000-8000-000000000002"))
        XCTAssertEqual(SyncFormat.key(SyncLocalStore.entryID(book: book, recipe: recipe)),
                       "85eebe80-d0eb-88f6-099e-7e5074849428")
        XCTAssertNotEqual(SyncLocalStore.entryID(book: book, recipe: recipe), SyncLocalStore.entryID(book: recipe, recipe: book))
    }

    // MARK: Editor

    func testSavingInTheEditorCausesNoDeletionsAndNoDuplicates() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        let book = try makeBook("Frühstück", on: first)
        let recipe = try saveLikeEditor(title: "Pfannkuchen", ingredients: pancakes, books: [book.id], on: first)
        try await first.sync()
        try await second.sync()

        // Unverändert gespeichert: nichts geht hoch, nichts wird gelöscht.
        try saveLikeEditor(recipe, title: "Pfannkuchen", ingredients: pancakes, books: [book.id], on: first)
        let run4 = try await first.sync()
        XCTAssertEqual(run4, SyncReport())

        // Eine Zutat geändert: nur das Rezept geht hoch.
        var changed = pancakes
        changed[1] = ("Hafermilch", "0,5", "l")
        try saveLikeEditor(recipe, title: "Pfannkuchen", ingredients: changed, books: [book.id], on: first)
        let report = try await first.sync()
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertEqual(report.deletedOnServer, 0)
        XCTAssertEqual(server.deleteCalls, 0)

        try await second.sync()
        XCTAssertEqual(try ingredients(of: recipe.id, on: second), ["200 g Mehl", "0,5 l Hafermilch", "2  Eier"])
        XCTAssertEqual(try memberships(on: second).count, 1)
    }

    func testRemovingFromABookAndAddingAgainWorks() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        let book = try makeBook("Frühstück", on: first)
        let recipe = try saveLikeEditor(title: "Pfannkuchen", ingredients: pancakes, books: [book.id], on: first)
        try await first.sync()
        try await second.sync()
        XCTAssertEqual(try memberships(on: second).count, 1)

        try saveLikeEditor(recipe, title: "Pfannkuchen", ingredients: pancakes, books: [], on: first)
        let run5 = try await first.sync()
        XCTAssertEqual(run5.deletedOnServer, 1)
        try await second.sync()
        XCTAssertTrue(try memberships(on: second).isEmpty)

        // Wieder ins Buch: dieselbe feste ID, auf dem Server wieder gültig.
        try saveLikeEditor(recipe, title: "Pfannkuchen", ingredients: pancakes, books: [book.id], on: first)
        let run6 = try await first.sync()
        XCTAssertEqual(run6.uploaded, 1)
        XCTAssertEqual(server.liveIDs(.recipeBookEntries).count, 1)
        try await second.sync()
        XCTAssertEqual(try memberships(on: second).map(\.recipeID), [recipe.id])
        let run7 = try await first.sync()
        XCTAssertEqual(run7, SyncReport())
    }

    func testFavoriteTravels() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        let recipe = try saveLikeEditor(title: "Suppe", ingredients: [("Wasser", "1", "l")], on: first)
        try await first.sync()
        try await second.sync()
        RecipeStore.toggleFavorite(recipe, in: first.context)
        try await first.sync()
        try await second.sync()
        XCTAssertEqual(try recipes(on: second).first?.isFavorite, true)
    }

    // MARK: Löschen

    func testDeletingARecipeTravelsAndTakesItsEntriesAlong() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        let book = try makeBook("Frühstück", on: first)
        let recipe = try saveLikeEditor(title: "Pfannkuchen", ingredients: pancakes, steps: [("Rühren", 60)],
                                        books: [book.id], on: first)
        try saveLikeEditor(title: "Waffeln", ingredients: pancakes, books: [book.id], on: first)
        try await first.sync()
        try await second.sync()

        let copy = try XCTUnwrap(recipes(on: second).first { $0.id == recipe.id })
        XCTAssertTrue(RecipeStore.delete(copy, in: second.context))
        let report = try await second.sync()
        XCTAssertEqual(report.deletedOnServer, 2, "Rezept und sein Bucheintrag")

        try await first.sync()
        XCTAssertEqual(try recipes(on: first).map(\.title), ["Waffeln"])
        XCTAssertTrue(try ingredients(of: recipe.id, on: first).isEmpty)
        XCTAssertTrue(try steps(of: recipe.id, on: first).isEmpty)
        XCTAssertEqual(try memberships(on: first).count, 1)
        XCTAssertEqual(try first.context.fetch(FetchDescriptor<RecipeBook>()).count, 1)
    }

    func testDeletingABookKeepsItsRecipesAndIsNoMassDeletion() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let book = try makeBook("Sammlung", on: first)
        for number in 0 ..< 30 {
            try saveLikeEditor(title: "Rezept \(number)", ingredients: [("Salz", "1", "Prise")], books: [book.id], on: first)
        }
        try await first.sync()

        // Wie RecipeBooksView: Zuordnungen und Buch löschen.
        try memberships(on: first).forEach(first.context.delete)
        first.context.delete(book)
        try first.context.save()
        let report = try await first.sync()
        XCTAssertEqual(report.deletedOnServer, 31)
        XCTAssertEqual(server.liveIDs(.recipes).count, 30)

        let second = try Device(backend: server, user: user)
        try await second.sync()
        XCTAssertEqual(try recipes(on: second).count, 30)
        XCTAssertTrue(try memberships(on: second).isEmpty)
    }

    func testLosingManyRecipesIsStillHeldBack() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        for number in 0 ..< 25 {
            try saveLikeEditor(title: "Rezept \(number)", ingredients: [], on: first)
        }
        try await first.sync()
        for recipe in try recipes(on: first) { RecipeStore.delete(recipe, in: first.context) }
        do {
            try await first.sync()
            XCTFail("Löschschutz greift nicht")
        } catch let SyncError.tooManyDeletions(count) {
            XCTAssertEqual(count, 25)
        }
        XCTAssertEqual(server.liveIDs(.recipes).count, 25)
    }

    // MARK: Gleichzeitig

    func testConcurrentEditsLetTheWholeLastRecipeWin() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        let recipe = try saveLikeEditor(title: "Pfannkuchen", ingredients: pancakes, on: first)
        try await first.sync()
        try await second.sync()

        let copy = try XCTUnwrap(recipes(on: second).first)
        try saveLikeEditor(recipe, title: "Pfannkuchen", ingredients: [("Mehl", "250", "g")], on: first)
        try saveLikeEditor(copy, title: "Pfannkuchen", ingredients: [("Dinkelmehl", "200", "g"), ("Ei", "1", "")],
                           on: second)
        try await first.sync()
        // Hier geändert, noch nicht hochgeladen: der lokale Stand gewinnt und geht hoch.
        try await second.sync()
        try await first.sync()
        let expected = ["200 g Dinkelmehl", "1  Ei"]
        XCTAssertEqual(try ingredients(of: recipe.id, on: first), expected, "kein Gemisch, keine Doppelten")
        XCTAssertEqual(try ingredients(of: recipe.id, on: second), expected)
    }

    // MARK: Server ohne Rezepte, alter Zählerstand

    func testServerWithoutRecipesKeepsThemLocalAndListsWorkAsBefore() async throws {
        let server = FakeSyncBackend()
        server.supportsRecipes = false
        let first = try Device(backend: server, user: user)
        try saveLikeEditor(title: "Pfannkuchen", ingredients: pancakes, on: first)
        first.context.insert(ShoppingList(name: "Einkauf"))
        try first.context.save()

        // Der nachgebildete Server wirft, sobald jemand die Rezept-Tabellen anfasst.
        let report = try await first.sync()
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertEqual(try recipes(on: first).map(\.title), ["Pfannkuchen"])
        XCTAssertEqual(try ingredients(of: try recipes(on: first)[0].id, on: first).count, 3)
        XCTAssertFalse(SyncStateStore(user: user, directory: first.stateDirectory).load().recipesAvailable)
        let run8 = try await first.sync(localChanges: false)
        XCTAssertEqual(run8, SyncReport())

        // Migration eingespielt: Beim nächsten Lauf gehen die Rezepte hoch, auch
        // ohne lokale Änderung.
        server.supportsRecipes = true
        let run9 = try await first.sync(localChanges: false)
        XCTAssertEqual(run9.uploaded, 1)
        XCTAssertEqual(server.liveIDs(.recipes).count, 1)
    }

    func testDeviceWithAdvancedCounterStillGetsAllRecipes() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        try saveLikeEditor(title: "Pfannkuchen", ingredients: pancakes, on: first)
        first.context.insert(ShoppingList(name: "Einkauf"))
        try first.context.save()
        try await first.sync()

        // Das zweite Gerät gleicht ab, bevor es Rezepte kennt: Der Zähler steht
        // danach schon hinter den Rezepten.
        server.supportsRecipes = false
        try await second.sync()
        XCTAssertEqual(try second.lists().count, 1)
        XCTAssertTrue(try recipes(on: second).isEmpty)

        server.supportsRecipes = true
        let report = try await second.sync(localChanges: false)
        XCTAssertEqual(report.received, 1)
        XCTAssertEqual(try recipes(on: second).map(\.title), ["Pfannkuchen"])
        XCTAssertEqual(try ingredients(of: try recipes(on: second)[0].id, on: second).count, 3)
        XCTAssertEqual(try second.lists().count, 1, "Listen nicht doppelt")
    }

    // MARK: Grenzen

    func testInvalidRecipeStaysLocalAndDoesNotStopTheSync() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let book = try makeBook("Frühstück", on: first)
        try saveLikeEditor(title: "Gut", ingredients: pancakes, books: [book.id], on: first)
        let bad = try saveLikeEditor(title: "Schlecht", ingredients: pancakes, books: [book.id],
                                     imageURL: "javascript:alert(1)", on: first)
        try saveLikeEditor(title: String(repeating: "x", count: 201), ingredients: [], on: first)

        let report = try await first.sync()
        XCTAssertEqual(report.uploaded, 3, "Buch, gutes Rezept und sein Eintrag")
        XCTAssertEqual(server.liveIDs(.recipes).count, 1)
        XCTAssertEqual(try recipes(on: first).count, 3, "nichts verloren")

        // Korrigiert geht es mit seinem Eintrag hoch.
        bad.imageURL = "https://bilder.example/w.jpg"
        try first.context.save()
        let run10 = try await first.sync()
        XCTAssertEqual(run10.uploaded, 2)
        XCTAssertEqual(server.liveIDs(.recipeBookEntries).count, 2)
    }

    func testRulesMatchTheDatabase() {
        let valid: SyncRow = [
            "title": .string("Kuchen"), "note": .string(""), "category": .string(""),
            "image_url": .string("HTTPS://x"), "source_url": .string(""), "servings": .int(1), "prep_minutes": .int(0),
            "calories_per_serving": .number(0), "protein_per_serving": .number(0),
            "carbohydrates_per_serving": .number(0), "fat_per_serving": .number(100_000),
            "ingredients": .array([.object(["name": .string("Mehl"), "amount": .string(""), "unit": .string("")])]),
            "steps": .array([.object(["instruction": .string("x"), "duration_seconds": .int(86400)])]),
        ]
        XCTAssertTrue(RecipeSyncRules.isValidRecipe(valid))
        func with(_ key: String, _ value: SyncValue) -> SyncRow {
            var row = valid
            row[key] = value
            return row
        }
        let invalid: [(String, SyncValue)] = [
            ("title", .string(String(repeating: "ä", count: 201))),
            ("note", .string(String(repeating: "x", count: 10001))),
            ("category", .string(String(repeating: "x", count: 101))),
            ("image_url", .string("ftp://x")),
            ("source_url", .string("https://" + String(repeating: "x", count: 1993))),
            ("servings", .int(0)), ("servings", .int(101)), ("prep_minutes", .int(10001)),
            ("fat_per_serving", .number(-1)), ("calories_per_serving", .number(100_001)),
            ("ingredients", .array(Array(repeating: .object(["name": .string("Z"), "amount": .string(""),
                                                             "unit": .string("")]), count: 201))),
            ("ingredients", .array(Array(repeating: .object(["name": .string(String(repeating: "x", count: 450)),
                                                             "amount": .string(""), "unit": .string("")]), count: 150))),
            ("ingredients", .array([.object(["name": .string(String(repeating: "x", count: 501)), "amount": .string(""),
                                             "unit": .string("")])])),
            ("steps", .array([.object(["instruction": .string("x"), "duration_seconds": .int(86401)])])),
            ("steps", .array(Array(repeating: .object(["instruction": .string("x"), "duration_seconds": .int(0)]),
                                   count: 101))),
            ("title", .string("Null\u{0}zeichen")),
        ]
        for (key, value) in invalid {
            XCTAssertFalse(RecipeSyncRules.isValidRecipe(with(key, value)), key)
        }
        XCTAssertTrue(RecipeSyncRules.isValidRecipe(with("title", .string(String(repeating: "ä", count: 200)))))
        XCTAssertTrue(RecipeSyncRules.isValid(["name": .string("Buch")], in: .recipeBooks))
        XCTAssertFalse(RecipeSyncRules.isValid(["name": .string(String(repeating: "x", count: 201))], in: .recipeBooks))
    }

    func testBooksAboveTheLimitStayLocal() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        for number in 0 ..< 201 {
            first.context.insert(RecipeBook(name: "Buch \(number)"))
        }
        try first.context.save()
        let report = try await first.sync()
        XCTAssertEqual(report.uploaded, 200)
        XCTAssertEqual(server.liveIDs(.recipeBooks).count, 200)
        XCTAssertEqual(try first.context.fetch(FetchDescriptor<RecipeBook>()).count, 201)
        let run11 = try await first.sync()
        XCTAssertEqual(run11, SyncReport(), "kein Fehler beim nächsten Lauf")
    }

    // MARK: Abmelden

    func testSignOutRemovesOnlyRecipesTheServerHas() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let book = try makeBook("Frühstück", on: first)
        try saveLikeEditor(title: "Abgeglichen", ingredients: pancakes, books: [book.id], on: first)
        try await first.sync()
        try saveLikeEditor(title: "Nur hier", ingredients: pancakes,
                           imageURL: "javascript:alert(1)", on: first)

        let state = SyncStateStore(user: user, directory: first.stateDirectory).load()
        try SyncLocalStore.removeSyncedRecipes(known: state, in: first.context)
        try first.context.save()
        XCTAssertEqual(try recipes(on: first).map(\.title), ["Nur hier"])
        XCTAssertEqual(try ingredients(of: try recipes(on: first)[0].id, on: first).count, 3)
        XCTAssertTrue(try first.context.fetch(FetchDescriptor<RecipeBook>()).isEmpty)
        XCTAssertTrue(try memberships(on: first).isEmpty)
        XCTAssertEqual(try first.context.fetch(FetchDescriptor<RecipeIngredient>()).count, 3)

        // Server ohne Rezepte: nichts wird entfernt.
        var without = state
        without.recipesAvailable = false
        try SyncLocalStore.removeSyncedRecipes(known: without, in: first.context)
        XCTAssertEqual(try recipes(on: first).count, 1)
    }

    // MARK: Messung

    func testReadingManyRecipesStaysFast() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let book = try makeBook("Alle", on: first)
        for number in 0 ..< 1000 {
            let recipe = Recipe(title: "Rezept \(number)")
            first.context.insert(recipe)
            for index in 0 ..< 10 {
                first.context.insert(RecipeIngredient(recipeID: recipe.id, name: "Zutat \(index)", amount: "1", unit: "g",
                                                      position: index))
            }
            for index in 0 ..< 6 {
                first.context.insert(RecipeStep(recipeID: recipe.id, instruction: "Schritt \(index)", position: index))
            }
            first.context.insert(RecipeBookMembership(recipeID: recipe.id, bookID: book.id))
        }
        try first.context.save()
        let clock = ContinuousClock()
        let upload = try await clock.measure { try await first.sync() }
        // Die eigenen Zeilen kommen einmal zurück.
        let echo = try await clock.measure { _ = try await first.sync() }
        let again = try await clock.measure { _ = try await first.sync() }
        let quiet = try await clock.measure { _ = try await first.sync(localChanges: false) }
        print("Messung Rezepte (1000 mit je 10 Zutaten und 6 Schritten): hochladen \(upload), "
            + "eigene zurück \(echo), vergleichen ohne Änderung \(again), ruhiger Lauf \(quiet)")
        XCTAssertEqual(server.liveIDs(.recipes).count, 1000)
        XCTAssertEqual(server.liveIDs(.recipeBookEntries).count, 1000)
    }
}
#endif
