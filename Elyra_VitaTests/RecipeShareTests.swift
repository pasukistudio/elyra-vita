#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

extension FakeSyncBackend {
    /// Wie `share_recipe_book`: Buch und seine lebenden Rezepte im Haushalt
    /// neu (neue IDs, Einträge mit neuer fester ID), die persönlichen Zeilen
    /// gelten als gelöscht, auch die Einträge der Rezepte in anderen Büchern.
    @discardableResult
    func shareRecipeBook(_ bookID: UUID, owner: UUID, into household: UUID) -> UUID? {
        let bookKey = SyncFormat.key(bookID)
        guard let book = tables[.recipeBooks]?[bookKey], !book.isDeleted, book.uuid("household_id") == nil,
              owners["\(SyncTable.recipeBooks.rawValue)/\(bookKey)"] == owner, isMember(owner, of: household)
        else { return nil }
        func store(_ table: SyncTable, _ row: SyncRow, id: UUID) {
            var copy = row
            copy["id"] = SyncFormat.value(id)
            copy["household_id"] = SyncFormat.value(household)
            copy["deleted_at"] = .null
            copy["change_seq"] = .int(nextSeq(household))
            copy["updated_at"] = SyncFormat.timestamp(.now)
            tables[table, default: [:]][SyncFormat.key(id)] = copy
            owners["\(table.rawValue)/\(SyncFormat.key(id))"] = owner
        }
        func markDeleted(_ table: SyncTable, _ id: String) {
            guard var row = tables[table]?[id], !row.isDeleted else { return }
            row["deleted_at"] = SyncFormat.timestamp(.now)
            row["change_seq"] = .int(nextSeq(owner))
            tables[table]?[id] = row
        }

        let newBook = UUID()
        store(.recipeBooks, book, id: newBook)
        var shared: Set<UUID> = []
        let entries = (tables[.recipeBookEntries] ?? [:]).values
            .filter { $0.uuid("book_id") == bookID && !$0.isDeleted }
            .sorted { ($0.string("id") ?? "") < ($1.string("id") ?? "") }
        for entry in entries {
            guard let recipeID = entry.uuid("recipe_id"), let recipe = tables[.recipes]?[SyncFormat.key(recipeID)],
                  !recipe.isDeleted, recipe.uuid("household_id") == nil else { continue }
            let newRecipe = UUID()
            store(.recipes, recipe, id: newRecipe)
            store(.recipeBookEntries, ["book_id": SyncFormat.value(newBook), "recipe_id": SyncFormat.value(newRecipe)],
                  id: SyncLocalStore.entryID(book: newBook, recipe: newRecipe))
            shared.insert(recipeID)
        }
        for (id, entry) in tables[.recipeBookEntries] ?? [:] where entry.uuid("household_id") == nil {
            if entry.uuid("book_id") == bookID || entry.uuid("recipe_id").map(shared.contains) == true {
                markDeleted(.recipeBookEntries, id)
            }
        }
        for recipe in shared { markDeleted(.recipes, SyncFormat.key(recipe)) }
        markDeleted(.recipeBooks, bookKey)
        return newBook
    }
}

/// Rezeptbücher im Haushalt teilen (#26, Schritt 5).
@MainActor
final class RecipeShareTests: XCTestCase {
    private let anna = UUID()
    private let ben = UUID()
    private let household = UUID()

    typealias Ingredient = (name: String, amount: String, unit: String)
    private let pancakes: [Ingredient] = [("Mehl", "200", "g"), ("Milch", "0,5", "l")]

    // MARK: Helfer

    private func makeServer() -> FakeSyncBackend {
        let server = FakeSyncBackend()
        server.addMember(anna, to: household)
        server.addMember(ben, to: household)
        return server
    }

    @discardableResult
    private func recipe(
        _ title: String, _ ingredients: [Ingredient] = [], in books: [UUID] = [], favorite: Bool = false,
        on device: Device
    ) throws -> Recipe {
        let recipe = Recipe(title: title)
        recipe.isFavorite = favorite
        device.context.insert(recipe)
        for (index, item) in ingredients.enumerated() {
            device.context.insert(RecipeIngredient(recipeID: recipe.id, name: item.name, amount: item.amount,
                                                   unit: item.unit, position: index))
        }
        for book in books {
            device.context.insert(RecipeBookMembership(recipeID: recipe.id, bookID: book))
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
        try device.context.fetch(FetchDescriptor<RecipeBook>(sortBy: [SortDescriptor(\.name)]))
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

    private func householdOf(_ table: SyncTable, _ id: UUID, on device: Device, user: UUID) -> String? {
        SyncStateStore(user: user, directory: device.stateDirectory).load()
            .householdOf[SyncState.key(table, SyncFormat.key(id))]
    }

    /// Anna mit zwei Geräten, ein Familienbuch (Pfannkuchen als Favorit, Brot)
    /// und ein Backbuch (Brot, Kuchen); geteilt wird das Familienbuch.
    private func sharedFamilyBook(
        server: FakeSyncBackend
    ) async throws -> (phone: Device, tablet: Device, family: UUID) {
        let phone = try Device(backend: server, user: anna)
        let tablet = try Device(backend: server, user: anna)
        let family = try book("Familie", on: phone)
        let baking = try book("Backen", on: phone)
        try recipe("Pfannkuchen", pancakes, in: [family.id], favorite: true, on: phone)
        try recipe("Brot", [("Mehl", "500", "g")], in: [family.id, baking.id], on: phone)
        try recipe("Kuchen", in: [baking.id], on: phone)
        try await phone.sync()
        try await tablet.sync()
        let shared = try XCTUnwrap(server.shareRecipeBook(family.id, owner: anna, into: household))
        return (phone, tablet, shared)
    }

    // MARK: Teilen

    func testSharedBookReplacesThePersonalOneOnEveryDevice() async throws {
        let server = makeServer()
        let (phone, tablet, family) = try await sharedFamilyBook(server: server)

        let report = try await phone.sync()
        XCTAssertEqual(report.deletedOnServer, 0)
        XCTAssertEqual(report.uploaded, 0, "nichts geht doppelt hoch")
        let expected = ["Familie": ["Brot", "Pfannkuchen"], "Backen": ["Kuchen"]]
        XCTAssertEqual(try shelf(on: phone), expected, "Brot fällt aus dem Backbuch heraus")
        XCTAssertEqual(try recipes(on: phone).map(\.title), ["Brot", "Kuchen", "Pfannkuchen"])
        XCTAssertEqual(try recipes(on: phone).first { $0.title == "Pfannkuchen" }?.isFavorite, true)
        XCTAssertEqual(householdOf(.recipeBooks, family, on: phone, user: anna), SyncFormat.key(household))

        try await tablet.sync()
        XCTAssertEqual(try shelf(on: tablet), expected)
        XCTAssertEqual(try recipes(on: tablet).count, 3, "keine Doppelten")

        let ben = try Device(backend: server, user: self.ben)
        try await ben.sync()
        XCTAssertEqual(try shelf(on: ben), ["Familie": ["Brot", "Pfannkuchen"]])

        for device in [phone, tablet, ben] {
            let again = try await device.sync()
            XCTAssertEqual(again, SyncReport())
        }
    }

    func testMembersShareEditsAndTheFavorite() async throws {
        let server = makeServer()
        let (phone, _, _) = try await sharedFamilyBook(server: server)
        try await phone.sync()
        let ben = try Device(backend: server, user: self.ben)
        try await ben.sync()

        let pancake = try XCTUnwrap(recipes(on: ben).first { $0.title == "Pfannkuchen" })
        RecipeStore.toggleFavorite(pancake, in: ben.context)
        pancake.note = "Mit Zimt"
        try ben.context.save()
        let report = try await ben.sync()
        XCTAssertEqual(report.uploaded, 1)

        try await phone.sync()
        let copy = try XCTUnwrap(recipes(on: phone).first { $0.title == "Pfannkuchen" })
        XCTAssertFalse(copy.isFavorite, "Favorit gilt für alle")
        XCTAssertEqual(copy.note, "Mit Zimt")
    }

    func testNewRecipeInASharedBookBelongsToTheHousehold() async throws {
        let server = makeServer()
        let (phone, _, family) = try await sharedFamilyBook(server: server)
        try await phone.sync()
        let ben = try Device(backend: server, user: self.ben)
        try await ben.sync()

        let soup = try recipe("Suppe", [("Wasser", "1", "l")], in: [family], on: ben)
        let report = try await ben.sync()
        XCTAssertEqual(report.uploaded, 2, "Rezept und Eintrag")
        XCTAssertEqual(server.householdLiveIDs(.recipes, household: household).count, 3)
        XCTAssertTrue(server.householdLiveIDs(.recipes, household: household).contains(SyncFormat.key(soup.id)))

        try await phone.sync()
        XCTAssertEqual(try shelf(on: phone)["Familie"], ["Brot", "Pfannkuchen", "Suppe"])
        let again = try await ben.sync()
        XCTAssertEqual(again, SyncReport())
    }

    func testMixedBooksKeepThePersonalEntryHereWithoutStoppingTheSync() async throws {
        let server = makeServer()
        let (phone, _, family) = try await sharedFamilyBook(server: server)
        try await phone.sync()
        let own = try book("Eigenes", on: phone)
        try await phone.sync()

        // Der Editor lässt das nicht zu; der Abgleich verkraftet es trotzdem.
        let mixed = try recipe("Gemischt", in: [family, own.id], on: phone)
        let report = try await phone.sync()
        XCTAssertEqual(report.uploaded, 2, "Rezept und Eintrag im Haushalt")
        XCTAssertTrue(server.householdLiveIDs(.recipes, household: household).contains(SyncFormat.key(mixed.id)))
        XCTAssertEqual(try shelf(on: phone)["Eigenes"], ["Gemischt"], "bleibt hier")
        let again = try await phone.sync()
        XCTAssertEqual(again, SyncReport())
    }

    // MARK: Verlassen

    func testLeavingRemovesTheSharedBooksFromThisDeviceAndKeepsUnsentRecipes() async throws {
        let server = makeServer()
        let (phone, _, family) = try await sharedFamilyBook(server: server)
        try await phone.sync()
        let ben = try Device(backend: server, user: self.ben)
        try recipe("Eigenes von Ben", on: ben)
        try await ben.sync()

        // Offline ins geteilte Buch gelegt, dann ausgetreten.
        try recipe("Noch nicht gesendet", in: [family], on: ben)
        server.removeMember(ben.user, from: household)
        let report = try await ben.sync()
        XCTAssertEqual(report.removedLocally, 5, "Buch, zwei Rezepte, zwei Einträge")
        XCTAssertTrue(try shelf(on: ben).isEmpty)
        XCTAssertEqual(try recipes(on: ben).map(\.title), ["Eigenes von Ben", "Noch nicht gesendet"])
        XCTAssertEqual(server.liveIDs(.recipes, owner: ben.user).count, 2, "nichts verloren, jetzt persönlich")
        XCTAssertEqual(server.householdLiveIDs(.recipes, household: household).count, 2, "im Haushalt bleibt alles")

        let again = try await ben.sync()
        XCTAssertEqual(again, SyncReport())
    }

    // MARK: Regeln der Oberfläche

    func testTogglingABookOfAnotherScopeReplacesTheSelection() {
        let personal = UUID(), alsoPersonal = UUID(), shared = UUID()
        let household: (UUID) -> UUID? = { $0 == shared ? self.household : nil }
        var selection = RecipeBookScopes.toggling(personal, in: [], household: household)
        selection = RecipeBookScopes.toggling(alsoPersonal, in: selection, household: household)
        XCTAssertEqual(selection, [personal, alsoPersonal])
        selection = RecipeBookScopes.toggling(shared, in: selection, household: household)
        XCTAssertEqual(selection, [shared])
        selection = RecipeBookScopes.toggling(personal, in: selection, household: household)
        XCTAssertEqual(selection, [personal])
        XCTAssertEqual(RecipeBookScopes.toggling(personal, in: selection, household: household), [])
    }

    func testExistingRecipesOnlySeeBooksOfTheirScope() {
        let personalBook = RecipeBook(name: "Eigenes")
        let sharedBook = RecipeBook(name: "Familie")
        let sharedRecipe = UUID()
        let household: (UUID) -> UUID? = { [sharedBook.id, sharedRecipe].contains($0) ? self.household : nil }
        let books = [personalBook, sharedBook]
        XCTAssertEqual(RecipeBookScopes.selectable(books, recipe: nil, household: household).count, 2)
        XCTAssertEqual(RecipeBookScopes.selectable(books, recipe: UUID(), household: household).map(\.name), ["Eigenes"])
        XCTAssertEqual(RecipeBookScopes.selectable(books, recipe: sharedRecipe, household: household).map(\.name),
                       ["Familie"])
    }

    func testShareMessageNamesRecipesInOtherBooks() throws {
        let family = UUID(), baking = UUID(), bread = UUID(), pancakes = UUID()
        let memberships = [
            RecipeBookMembership(recipeID: bread, bookID: family),
            RecipeBookMembership(recipeID: pancakes, bookID: family),
            RecipeBookMembership(recipeID: bread, bookID: baking),
        ]
        let count = RecipeBookScopes.recipesAlsoElsewhere(book: family, memberships: memberships)
        XCTAssertEqual(count, 1)
        let one = RecipeBookShareRequest(id: family, name: "Familie", recipeCount: 2, alsoElsewhere: count).message
        XCTAssertTrue(one.contains("mit seinen 2 Rezepten"))
        XCTAssertTrue(one.contains("Ein Rezept daraus liegt auch in einem anderen Buch und fällt dort heraus."))
        XCTAssertTrue(one.contains("Favoriten gelten für alle"))
        let none = RecipeBookShareRequest(id: family, name: "Familie", recipeCount: 1, alsoElsewhere: 0).message
        XCTAssertTrue(none.contains("mit seinem Rezept"))
        XCTAssertFalse(none.contains("fällt dort heraus"))
    }

    func testSharedRecipesComeFromTheSyncState() {
        var state = SyncState()
        let book = UUID(), recipe = UUID(), list = UUID()
        state.householdOf[SyncState.key(.recipeBooks, SyncFormat.key(book))] = SyncFormat.key(household)
        state.householdOf[SyncState.key(.recipes, SyncFormat.key(recipe))] = SyncFormat.key(household)
        state.householdOf[SyncState.key(.shoppingLists, SyncFormat.key(list))] = SyncFormat.key(household)
        XCTAssertEqual(SyncCoordinator.sharedRecipes(in: state), [book: household, recipe: household])
    }
}
#endif
