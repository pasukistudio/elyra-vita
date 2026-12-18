#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Erster Abgleich der Rezepte ohne Duplikate (#26, Schritt 4): zwei Geräte
/// desselben Kontos, auf denen vorher getrennt Rezepte angelegt wurden.
@MainActor
final class RecipeFirstMergeTests: XCTestCase {
    private let user = UUID()

    // MARK: Helfer

    typealias Ingredient = (name: String, amount: String, unit: String)

    private let pancakes: [Ingredient] = [("Mehl", "200", "g"), ("Milch", "0,5", "l"), ("Eier", "2", "")]
    private let waffles: [Ingredient] = [("Mehl", "250", "g"), ("Butter", "125", "g")]

    @discardableResult
    private func recipe(
        _ title: String, _ ingredients: [Ingredient], books: [RecipeBook] = [], favorite: Bool = false,
        note: String = "", on device: Device
    ) throws -> Recipe {
        let recipe = Recipe(title: title)
        recipe.title = title
        recipe.isFavorite = favorite
        recipe.note = note
        device.context.insert(recipe)
        for (index, item) in ingredients.enumerated() {
            device.context.insert(RecipeIngredient(recipeID: recipe.id, name: item.name, amount: item.amount,
                                                   unit: item.unit, position: index))
        }
        device.context.insert(RecipeStep(recipeID: recipe.id, instruction: "Zubereiten", position: 0))
        for book in books {
            device.context.insert(RecipeBookMembership(recipeID: recipe.id, bookID: book.id))
        }
        try device.context.save()
        return recipe
    }

    private func book(_ name: String, on device: Device) throws -> RecipeBook {
        let book = RecipeBook(name: name)
        device.context.insert(book)
        try device.context.save()
        return book
    }

    private func recipes(on device: Device) throws -> [Recipe] {
        try device.context.fetch(FetchDescriptor<Recipe>(sortBy: [SortDescriptor(\.title)]))
    }

    private func books(on device: Device) throws -> [RecipeBook] {
        try device.context.fetch(FetchDescriptor<RecipeBook>())
    }

    /// Buchname zu den Rezepttiteln darin, sortiert.
    private func shelf(on device: Device) throws -> [String: [String]] {
        let titles = Dictionary(uniqueKeysWithValues: try recipes(on: device).map { ($0.id, $0.title) })
        let names = Dictionary(uniqueKeysWithValues: try books(on: device).map { ($0.id, $0.name) })
        var result: [String: [String]] = [:]
        for membership in try device.context.fetch(FetchDescriptor<RecipeBookMembership>()) {
            result[names[membership.bookID] ?? "?", default: []].append(titles[membership.recipeID] ?? "?")
        }
        return result.mapValues { $0.sorted() }
    }

    private func state(of device: Device) -> SyncState {
        SyncStateStore(user: user, directory: device.stateDirectory).load()
    }

    private func orphans(on device: Device) throws -> Int {
        let ids = Set(try recipes(on: device).map(\.id))
        let ingredients = try device.context.fetch(FetchDescriptor<RecipeIngredient>()).filter { !ids.contains($0.recipeID) }
        let steps = try device.context.fetch(FetchDescriptor<RecipeStep>()).filter { !ids.contains($0.recipeID) }
        return ingredients.count + steps.count
    }

    // MARK: Gleich und abweichend

    func testSameRecipesOnTwoDevicesBecomeOne() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)

        let breakfast = try book("Frühstück", on: first)
        let original = try recipe("Pfannkuchen", pancakes, books: [breakfast], on: first)
        try recipe("Waffeln", waffles, on: first)

        // Auf dem zweiten Gerät getrennt angelegt: andere Schreibweise, andere
        // Reihenfolge der Zutaten, als Favorit, und ein Rezept, das es nur hier gibt.
        let morning = try book(" frühstück", on: second)
        let copy = try recipe("  PFANN kuchen ", [("eier", "2", ""), ("Mehl", "200", "G"), ("Milch", "0,5 ", "l")],
                              books: [morning], favorite: true, on: second)
        try recipe("Waffeln", waffles, books: [morning], on: second)
        try recipe("Rührei", [("Eier", "3", "")], books: [morning], on: second)
        second.context.insert(NutritionEntry.eaten(copy, portions: 1, date: .now))
        try second.context.save()

        try await first.sync()
        let report = try await second.sync()
        XCTAssertEqual(report.merged, 3, "zwei Rezepte und ein Buch")
        XCTAssertEqual(report.deletedOnServer, 0)

        XCTAssertEqual(server.liveIDs(.recipes).count, 3, "Pfannkuchen, Waffeln, Rührei")
        XCTAssertEqual(server.liveIDs(.recipeBooks).count, 1)
        XCTAssertEqual(try recipes(on: second).map(\.title), ["Pfannkuchen", "Rührei", "Waffeln"])
        XCTAssertEqual(try recipes(on: second).first { $0.title == "Pfannkuchen" }?.id, original.id)
        XCTAssertEqual(try books(on: second).map(\.id), [breakfast.id])
        XCTAssertEqual(try shelf(on: second), ["Frühstück": ["Pfannkuchen", "Rührei", "Waffeln"]])
        XCTAssertEqual(try orphans(on: second), 0, "keine verwaisten Zutaten oder Schritte")
        XCTAssertEqual(try second.context.fetch(FetchDescriptor<NutritionEntry>()).first?.externalFoodID,
                       original.id.uuidString, "„Gekocht“ zeigt auf das Rezept vom Server")
        XCTAssertEqual(server.liveIDs(.recipeBookEntries).count, 3)

        // Das erste Gerät bekommt die Zuordnungen und den Favoriten.
        try await first.sync()
        XCTAssertEqual(try shelf(on: first), ["Frühstück": ["Pfannkuchen", "Rührei", "Waffeln"]])
        XCTAssertEqual(try recipes(on: first).first { $0.title == "Pfannkuchen" }?.isFavorite, true)

        // Zweiter Lauf ändert nichts mehr, hier wie dort.
        let again = try await second.sync()
        XCTAssertEqual(again, SyncReport())
        let againFirst = try await first.sync()
        XCTAssertEqual(againFirst, SyncReport())
    }

    func testFavoriteFromTheServerStays() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        try recipe("Pfannkuchen", pancakes, favorite: true, on: first)
        try recipe("Pfannkuchen", pancakes, on: second)
        try await first.sync()
        let report = try await second.sync()
        XCTAssertEqual(report.uploaded, 0, "nichts Neues")
        XCTAssertEqual(try recipes(on: second).map(\.isFavorite), [true])
    }

    func testSimilarRecipesStayBoth() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        try recipe("Pfannkuchen", pancakes, on: first)
        try recipe("Waffeln", waffles, on: first)

        try recipe("Pfannkuchen", pancakes + [("Zucker", "1", "EL")], on: second)
        try recipe("Pfannkuchen", [("Mehl", "250", "g"), ("Milch", "0,5", "l"), ("Eier", "2", "")], on: second)
        try recipe("Pfannkuchen süß", pancakes, on: second)
        try recipe("Waffel", waffles, on: second)

        try await first.sync()
        let report = try await second.sync()
        XCTAssertEqual(report.merged, 0)
        XCTAssertEqual(report.uploaded, 4)
        XCTAssertEqual(server.liveIDs(.recipes).count, 6, "lieber doppelt als verloren")
        XCTAssertEqual(try recipes(on: second).count, 6)
    }

    func testCopiesOnOneDeviceAreMatchedOneByOne() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        try recipe("Brot", [("Mehl", "500", "g")], on: first)
        try recipe("Brot", [("Mehl", "500", "g")], on: first)
        for _ in 0 ..< 3 {
            try recipe("Brot", [("Mehl", "500", "g")], on: second)
        }
        try await first.sync()
        let report = try await second.sync()
        XCTAssertEqual(report.merged, 2)
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertEqual(server.liveIDs(.recipes).count, 3)
    }

    func testDifferentRecipesOnBothDevicesAreAllKept() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        try recipe("Pfannkuchen", pancakes, books: [try book("Süß", on: first)], on: first)
        try recipe("Waffeln", waffles, books: [try book("Gebäck", on: second)], on: second)
        try await first.sync()
        try await second.sync()
        try await first.sync()
        XCTAssertEqual(try shelf(on: first), ["Süß": ["Pfannkuchen"], "Gebäck": ["Waffeln"]])
        XCTAssertEqual(try shelf(on: second), try shelf(on: first))
        XCTAssertEqual(server.liveIDs(.recipes).count, 2)
    }

    // MARK: Nur einmal, wiederholbar

    func testRunsOnlyOncePerAccountAndDevice() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        try recipe("Pfannkuchen", pancakes, on: first)
        try await first.sync()
        try await second.sync()
        XCTAssertTrue(state(of: second).recipesMerged)

        // Danach bewusst ein zweites Mal angelegt: bleibt zwei.
        try recipe("Pfannkuchen", pancakes, on: second)
        let report = try await second.sync()
        XCTAssertEqual(report.merged, 0)
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertEqual(server.liveIDs(.recipes).count, 2)
    }

    func testMergingTwiceChangesNothing() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        try recipe("Pfannkuchen", pancakes, books: [try book("Frühstück", on: first)], on: first)
        try await first.sync()
        try recipe("Pfannkuchen", pancakes, books: [try book("Frühstück", on: second)], on: second)

        // Wie ein Abbruch nach dem lokalen Zusammenlegen, bevor der Merker gesichert ist.
        try await second.sync()
        var state = state(of: second)
        state.recipesMerged = false
        let again = try RecipeFirstMerge.merge(state: state, in: second.context)
        XCTAssertTrue(again.isEmpty)
        XCTAssertEqual(try recipes(on: second).count, 1)
        XCTAssertEqual(try books(on: second).count, 1)
    }

    func testAbortWhileDownloadingMergesOnTheNextRun() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        try recipe("Pfannkuchen", pancakes, books: [try book("Frühstück", on: first)], on: first)
        try await first.sync()
        try recipe("Pfannkuchen", pancakes, books: [try book("Frühstück", on: second)], on: second)

        server.failRowsOnce = .recipeBookEntries
        do {
            try await second.sync()
            XCTFail("Abbruch erwartet")
        } catch {}
        XCTAssertFalse(state(of: second).recipesMerged, "nicht vor dem vollständigen Herunterladen")
        XCTAssertEqual(server.liveIDs(.recipes).count, 1, "nichts hochgeladen")

        let report = try await second.sync()
        XCTAssertEqual(report.merged, 2)
        XCTAssertEqual(server.liveIDs(.recipes).count, 1)
        XCTAssertEqual(server.liveIDs(.recipeBooks).count, 1)
        XCTAssertEqual(try shelf(on: second), ["Frühstück": ["Pfannkuchen"]])
        let again = try await second.sync()
        XCTAssertEqual(again, SyncReport())
    }

    func testAbortWhileUploadingLosesNothingAndAddsNoDuplicates() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let second = try Device(backend: server, user: user)
        try recipe("Pfannkuchen", pancakes, on: first)
        try await first.sync()
        try recipe("Pfannkuchen", pancakes, favorite: true, on: second)
        try recipe("Rührei", [("Eier", "3", "")], on: second)
        try recipe("Toast", [("Brot", "2", "Scheiben")], on: second)

        server.failAfterUpserts = server.upsertedRows + 1
        do {
            try await second.sync()
            XCTFail("Abbruch erwartet")
        } catch {}
        XCTAssertTrue(state(of: second).recipesMerged)
        server.failAfterUpserts = nil

        try await second.sync()
        XCTAssertEqual(server.liveIDs(.recipes).count, 3)
        XCTAssertEqual(try recipes(on: second).map(\.title), ["Pfannkuchen", "Rührei", "Toast"])
        try await first.sync()
        XCTAssertEqual(try recipes(on: first).map(\.title), ["Pfannkuchen", "Rührei", "Toast"])
        XCTAssertEqual(try recipes(on: first).first?.isFavorite, true)
        let again = try await second.sync()
        XCTAssertEqual(again, SyncReport())
    }

    // MARK: Neuinstallation, früherer App-Stand

    func testReinstallGetsEverythingWithoutDuplicates() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let breakfast = try book("Frühstück", on: first)
        try recipe("Pfannkuchen", pancakes, books: [breakfast], on: first)
        try recipe("Waffeln", waffles, books: [breakfast], on: first)
        try await first.sync()

        // Neu installiert: leere Datenbank, kein Zustand.
        let reinstalled = try Device(backend: server, user: user)
        let report = try await reinstalled.sync()
        XCTAssertEqual(report.received, 5)
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(report.merged, 0)
        XCTAssertEqual(try shelf(on: reinstalled), ["Frühstück": ["Pfannkuchen", "Waffeln"]])
        let again = try await reinstalled.sync()
        XCTAssertEqual(again, SyncReport())
    }

    func testRecipesSyncedBeforeStayUntouched() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        try recipe("Pfannkuchen", pancakes, on: first)
        try recipe("Pfannkuchen", pancakes, on: first)
        try await first.sync()

        // Stand vor diesem Schritt: Rezepte schon abgeglichen, Merker fehlt.
        var state = state(of: first)
        state.recipesMerged = false
        try SyncStateStore(user: user, directory: first.stateDirectory).save(state)
        let report = try await first.sync(localChanges: false)
        XCTAssertEqual(report, SyncReport())
        XCTAssertEqual(server.liveIDs(.recipes).count, 2)
        XCTAssertTrue(self.state(of: first).recipesMerged)
    }

    func testServerWithoutRecipesDoesNotMergeYet() async throws {
        let server = FakeSyncBackend()
        server.supportsRecipes = false
        let first = try Device(backend: server, user: user)
        try recipe("Pfannkuchen", pancakes, on: first)
        try await first.sync()
        XCTAssertFalse(state(of: first).recipesMerged)
    }

    func testNormalizedIgnoresCaseAndSpaces() {
        XCTAssertEqual(RecipeFirstMerge.normalized(" Grüner\tTee\n"), "grünertee")
        XCTAssertEqual(RecipeFirstMerge.normalized("Gru\u{308}ner Tee"), "grünertee")
        XCTAssertNotEqual(RecipeFirstMerge.normalized("Grüner Tee"), RecipeFirstMerge.normalized("Grüne Tee"))
    }
}
#endif
