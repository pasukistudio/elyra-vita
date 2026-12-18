#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Meldung, wenn Grenzen Rezepte auf dem Gerät halten, und Anzeige der Quelle (#26, Schritt 6).
@MainActor
final class RecipeKeptLocalTests: XCTestCase {
    private let user = UUID()

    private func keptLocal(on device: Device) -> [String: Int] {
        SyncStateStore(user: user, directory: device.stateDirectory).load().keptLocal
    }

    func testBooksOverTheLimitAreCountedAndNamed() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        for number in 0 ..< 202 {
            device.context.insert(RecipeBook(name: "Buch \(number)"))
        }
        try device.context.save()
        try await device.sync()
        let counts = keptLocal(on: device)
        XCTAssertEqual(counts, [SyncKeptLocal.key(scope: SyncState.personalScope, table: .recipeBooks, reason: .limit): 2])
        XCTAssertEqual(SyncKeptLocal.message(for: counts),
                       "Es lassen sich höchstens 200 Rezeptbücher abgleichen. 2 weitere bleiben nur auf diesem Gerät.")

        // Ein ruhiger Lauf behält die Meldung, nach dem Aufräumen verschwindet sie.
        try await device.sync(localChanges: false)
        XCTAssertEqual(keptLocal(on: device).count, 1)
        let extra = try device.context.fetch(FetchDescriptor<RecipeBook>()).filter {
            !server.liveIDs(.recipeBooks).contains(SyncFormat.key($0.id))
        }
        extra.forEach(device.context.delete)
        try device.context.save()
        try await device.sync()
        XCTAssertTrue(keptLocal(on: device).isEmpty)
        XCTAssertNil(SyncKeptLocal.message(for: keptLocal(on: device)))
    }

    func testInvalidRecipesAreCounted() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        let bad = Recipe(title: "Bild")
        bad.imageURL = "javascript:alert(1)"
        device.context.insert(bad)
        device.context.insert(Recipe(title: String(repeating: "x", count: 201)))
        device.context.insert(Recipe(title: "Gut"))
        try device.context.save()
        try await device.sync()
        let counts = keptLocal(on: device)
        XCTAssertEqual(counts.values.reduce(0, +), 2)
        let message = try XCTUnwrap(SyncKeptLocal.message(for: counts))
        XCTAssertTrue(message.hasPrefix("2 Rezepte passen nicht in den Abgleich"))
        XCTAssertTrue(message.hasSuffix("und bleiben nur auf diesem Gerät."))
    }

    func testMessagesAddUpOverScopesAndUseTheSingular() {
        let household = UUID().uuidString.lowercased()
        let counts = [
            SyncKeptLocal.key(scope: SyncState.personalScope, table: .recipes, reason: .limit): 1,
            SyncKeptLocal.key(scope: household, table: .recipes, reason: .invalid): 1,
            SyncKeptLocal.key(scope: household, table: .recipeBooks, reason: .invalid): 1,
            SyncKeptLocal.key(scope: household, table: .recipeBooks, reason: .limit): 0,
        ]
        XCTAssertEqual(SyncKeptLocal.message(for: counts), [
            "Es lassen sich höchstens 5.000 Rezepte abgleichen. Ein weiteres bleibt nur auf diesem Gerät.",
            "Ein Rezept passt nicht in den Abgleich (zum Beispiel sehr lange Texte, mehr als 200 Zutaten oder eine "
                + "Adresse, die nicht mit http beginnt) und bleibt nur auf diesem Gerät.",
            "Ein Rezeptbuch hat einen Namen mit mehr als 200 Zeichen und bleibt nur auf diesem Gerät.",
        ].joined(separator: " "))
        XCTAssertNil(SyncKeptLocal.message(for: [:]))
    }

    func testLeavingAHouseholdForgetsItsCounts() async throws {
        let server = FakeSyncBackend()
        let household = UUID()
        server.addMember(user, to: household)
        let device = try Device(backend: server, user: user)
        try await device.sync()
        var state = SyncStateStore(user: user, directory: device.stateDirectory).load()
        state.keptLocal[SyncKeptLocal.key(scope: SyncFormat.key(household), table: .recipes, reason: .limit)] = 3
        state.householdCursors[SyncFormat.key(household)] = 0
        try SyncStateStore(user: user, directory: device.stateDirectory).save(state)
        server.removeMember(user, from: household)
        try await device.sync()
        XCTAssertTrue(keptLocal(on: device).isEmpty)
    }

    func testSourceShowsTheWebsite() {
        XCTAssertEqual(RecipeSource("https://www.example.org/rezept/1")?.name, "example.org")
        XCTAssertEqual(RecipeSource(" http://Kochen.example.com/a ")?.name, "kochen.example.com")
        XCTAssertNil(RecipeSource(""))
        XCTAssertNil(RecipeSource("javascript:alert(1)"))
        XCTAssertNil(RecipeSource("ftp://example.org/x"))
        XCTAssertNil(RecipeSource("Omas Kochbuch"))
    }
}
#endif
