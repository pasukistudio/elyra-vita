import SwiftData
import XCTest
@testable import Elyra_Vita

/// Abmelden und Kontowechsel auf einem Gerät (#262): Auf dem Server
/// verschwindet dadurch nichts, und nichts landet im falschen Konto.
@MainActor
final class SignOutTests: XCTestCase {
    private let anna = UUID()
    private let ben = UUID()
    private let cleo = UUID()

    @discardableResult
    private func makeList(_ name: String, items: Int = 2, on device: Device) throws -> ShoppingList {
        let list = ShoppingList(name: name)
        device.context.insert(list)
        for index in 0 ..< items {
            device.context.insert(ShoppingListItem(listID: list.id, name: "\(name) \(index)"))
        }
        let todo = TodoList(name: "Aufgaben \(name)")
        device.context.insert(todo)
        device.context.insert(TodoTask(listID: todo.id, title: "Aufgabe \(name)"))
        try device.context.save()
        return list
    }

    @discardableResult
    private func makeRecipe(_ title: String, on device: Device) throws -> Recipe {
        let recipe = Recipe(title: title)
        device.context.insert(recipe)
        try device.context.save()
        return recipe
    }

    private func names(on device: Device) throws -> [String] {
        try device.lists().map(\.name).sorted()
    }

    private func recipes(on device: Device) throws -> [String] {
        try device.context.fetch(FetchDescriptor<Recipe>()).map(\.title).sorted()
    }

    private func state(of device: Device) -> SyncState { device.engine.store.load() }

    // MARK: Zwei Konten

    func testRemovingTheSecondAccountLeavesTheListsOfTheFirstAlone() async throws {
        for secondRuns in [true, false] {
            let server = FakeSyncBackend()
            let device = try Device(backend: server, user: anna)
            try makeList("Anna", on: device)
            try await device.sync()
            try device.signOut(keepingData: true)

            device.signIn(as: ben)
            if secondRuns {
                try makeList("Ben", on: device)
                try await device.sync()
                XCTAssertEqual(server.liveIDs(.shoppingLists, owner: ben).count, 1)
            }
            try device.signOut(keepingData: false)
            XCTAssertEqual(try names(on: device), ["Anna"])
            XCTAssertEqual(try device.items().count, 2)

            device.signIn(as: anna)
            let report = try await device.sync()
            XCTAssertEqual(report.deletedOnServer, 0)
            XCTAssertEqual(server.liveIDs(.shoppingLists, owner: anna).count, 1)
            XCTAssertEqual(server.liveIDs(.shoppingItems, owner: anna).count, 2)
            XCTAssertEqual(server.liveIDs(.todoTasks, owner: anna).count, 1)
            XCTAssertEqual(server.liveIDs(.shoppingLists, owner: ben).count, secondRuns ? 1 : 0)
        }
    }

    /// Eine frühere Version hat beim Abmelden des zweiten Kontos alle Listen
    /// entfernt, aber den Stand des ersten liegen lassen.
    func testListsRemovedByAnotherAccountComeBackInsteadOfBeingDeleted() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: anna)
        try makeList("Anna", items: 3, on: device)
        try await device.sync()
        try device.signOut(keepingData: true)
        device.signIn(as: ben)
        try await device.sync()
        try SyncLocalStore.removeLists(except: [], in: device.context)
        try device.context.save()
        try device.engine.store.remove()

        device.signIn(as: anna)
        let report = try await device.sync()
        XCTAssertEqual(report.deletedOnServer, 0)
        XCTAssertEqual(try names(on: device), ["Anna"])
        XCTAssertEqual(try device.items().count, 3)
        XCTAssertEqual(try device.tasks().count, 1)
        let quiet = try await device.sync()
        XCTAssertEqual(quiet, SyncReport())
    }

    func testSharedListSurvivesWhenOneOfTwoMembersLeavesTheDevice() async throws {
        let server = FakeSyncBackend()
        let household = UUID()
        server.addMember(anna, to: household)
        server.addMember(ben, to: household)
        let device = try Device(backend: server, user: anna)
        let list = try makeList("Gemeinsam", on: device)
        try await device.sync()
        server.shareShoppingList(list.id, owner: anna, into: household)
        try await device.sync()
        try device.signOut(keepingData: true)

        device.signIn(as: ben)
        try await device.sync()
        XCTAssertEqual(try names(on: device), ["Gemeinsam"])
        try device.signOut(keepingData: false)
        XCTAssertTrue(try names(on: device).isEmpty)

        device.signIn(as: anna)
        let report = try await device.sync()
        XCTAssertEqual(report.deletedOnServer, 0)
        XCTAssertEqual(server.householdLiveIDs(.shoppingLists, household: household).count, 1)
        XCTAssertEqual(server.householdLiveIDs(.shoppingItems, household: household).count, 2)
        XCTAssertEqual(try names(on: device), ["Gemeinsam"])
        XCTAssertEqual(try device.items().count, 2)
    }

    /// Wer hier selbst löscht, ohne dass jemand anders dazwischen war, meint es so.
    func testOwnDeletionWhileSignedOutStillCounts() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: anna)
        try makeList("Alt", on: device)
        try makeList("Neu", on: device)
        try await device.sync()
        try device.signOut(keepingData: true)
        let old = try XCTUnwrap(device.lists().first { $0.name == "Alt" })
        try SyncLocalStore.delete(ids: [SyncFormat.key(old.id)], from: .shoppingLists, in: device.context)
        try device.context.save()
        try await device.sync()
        XCTAssertEqual(server.liveIDs(.shoppingLists).count, 1)
    }

    // MARK: Drei Konten

    func testThirdAccountGetsNothingOfTheFirstAndKeepsSyncing() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: anna)
        try makeRecipe("Abgeglichen", on: device)
        try makeList("Anna", on: device)
        try await device.sync()
        // Noch nicht oben.
        let unsent = try makeRecipe("Neu von Anna", on: device)
        try device.signOut(keepingData: true)
        device.signIn(as: ben)
        try makeRecipe("Ben", on: device)
        try await device.sync()
        try device.signOut(keepingData: false)
        XCTAssertEqual(try recipes(on: device), ["Abgeglichen", "Neu von Anna"])

        device.signIn(as: cleo)
        try makeList("Cleo", on: device)
        try await device.sync()
        try await device.sync()
        XCTAssertTrue(server.liveIDs(.recipes, owner: cleo).isEmpty)
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: cleo).count, 1)
        try device.signOut(keepingData: true)

        device.signIn(as: anna)
        try await device.sync()
        XCTAssertEqual(server.owners["recipes/\(SyncFormat.key(unsent.id))"], anna)
        XCTAssertEqual(server.liveIDs(.recipes, owner: anna).count, 2)
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: anna).count, 1)
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: cleo).count, 1)
    }

    func testListCreatedRightAfterSwitchingBelongsToTheNewAccount() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: anna)
        try makeList("Anna", on: device)
        try await device.sync()
        try device.signOut(keepingData: true)
        device.signIn(as: ben)
        try makeList("Ben", on: device)
        try await device.sync()
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: ben).count, 1)
        XCTAssertEqual(server.liveIDs(.shoppingItems, owner: ben).count, 2)
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: anna).count, 1)
    }

    func testChangedRecipeLeftBehindDoesNotBlockTheNextAccount() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: anna)
        try makeRecipe("Abgeglichen", on: device)
        try await device.sync()
        // Ein gescheitertes Entfernen: Das Rezept bleibt, der Stand ist weg.
        let store = device.engine.store
        try store.updateRowOwners { $0.add(Set(store.load().fingerprints.keys), to: anna) }
        try store.remove()
        device.signIn(as: ben)
        try makeList("Ben", on: device)
        let report = try await device.sync()
        XCTAssertGreaterThan(report.uploaded, 0)
        XCTAssertTrue(server.liveIDs(.recipes, owner: ben).isEmpty)
    }

    // MARK: Dasselbe Konto

    func testSameAccountComesBackCompletelyAfterEitherAnswer() async throws {
        for keeping in [true, false] {
            let server = FakeSyncBackend()
            let device = try Device(backend: server, user: anna)
            try makeList("Anna", on: device)
            try makeRecipe("Rezept", on: device)
            try await device.sync()
            try device.signOut(keepingData: keeping)
            XCTAssertEqual(try device.lists().count, keeping ? 1 : 0)
            XCTAssertEqual(state(of: device).fingerprints.isEmpty, !keeping)
            let report = try await device.sync()
            XCTAssertEqual(report.deletedOnServer, 0)
            XCTAssertEqual(try names(on: device), ["Anna"])
            XCTAssertEqual(try recipes(on: device), ["Rezept"])
            let quiet = try await device.sync()
            XCTAssertEqual(quiet, SyncReport())
            // Nach der Rückkehr steht nichts Eigenes mehr in der Liste der Besitzer.
            XCTAssertTrue(device.engine.store.rowOwners().ids.isEmpty)
        }
    }

    // MARK: Stände früherer Versionen, Fehler, gemeinsame Listen

    /// Fehler 1 in einer früheren Version: Listen weg, Stand und Besitzer noch da.
    func testStateLeftBehindByAnOlderVersionDeletesNothing() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: anna)
        try makeList("Anna", on: device)
        try await device.sync()
        var old = state(of: device)
        old.isReconciled = false
        try device.engine.store.save(old)
        try SyncLocalStore.removeLists(except: [], in: device.context)
        try device.context.save()

        let report = try await device.sync()
        XCTAssertEqual(report.deletedOnServer, 0)
        XCTAssertEqual(try names(on: device), ["Anna"])
        XCTAssertEqual(try device.items().count, 2)

        // Danach zählt Löschen wieder.
        try SyncLocalStore.removeLists(except: [], in: device.context)
        try device.context.save()
        try await device.sync()
        XCTAssertTrue(server.liveIDs(.shoppingLists).isEmpty)
    }

    /// Bricht das Entfernen vor dem Speichern ab, liegen die Zeilen ohne Stand da.
    func testInterruptedRemovalLeavesNothingForTheNextAccount() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: anna)
        try makeList("Anna", on: device)
        try makeRecipe("Rezept", on: device)
        try await device.sync()
        let ownership = SyncOwnership(store: device.engine.store, user: anna, defaults: device.defaults) { _ in
            throw CocoaError(.fileWriteOutOfSpace)
        }
        XCTAssertThrowsError(try ownership.signOutRemovingData(habitsAreOnServer: true, in: device.context))
        device.context.rollback()
        XCTAssertEqual(try names(on: device), ["Anna"])

        device.signIn(as: ben)
        try makeList("Ben", on: device)
        try await device.sync()
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: ben).count, 1)
        XCTAssertTrue(server.liveIDs(.recipes, owner: ben).isEmpty)
        try device.signOut(keepingData: true)

        device.signIn(as: anna)
        let report = try await device.sync()
        XCTAssertEqual(report.deletedOnServer, 0)
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: anna).count, 1)
    }

    /// Ben hat hier Fassung 2 geholt, woanders entstand Fassung 3: Anna hat
    /// nichts geändert, also gilt Fassung 3.
    func testReturningMemberDoesNotOverwriteNewerSharedChanges() async throws {
        let server = FakeSyncBackend()
        let household = UUID()
        server.addMember(anna, to: household)
        server.addMember(ben, to: household)
        let device = try Device(backend: server, user: anna)
        let elsewhere = try Device(backend: server, user: ben)
        let list = try makeList("Gemeinsam", items: 1, on: device)
        try await device.sync()
        server.shareShoppingList(list.id, owner: anna, into: household)
        try await device.sync()
        try await elsewhere.sync()
        try device.signOut(keepingData: true)

        try XCTUnwrap(elsewhere.items().first).name = "Fassung 2"
        try elsewhere.context.save()
        try await elsewhere.sync()
        device.signIn(as: ben)
        try await device.sync()
        XCTAssertEqual(try device.items().map(\.name), ["Fassung 2"])
        try device.signOut(keepingData: true)

        try XCTUnwrap(elsewhere.items().first).name = "Fassung 3"
        try elsewhere.context.save()
        try await elsewhere.sync()
        device.signIn(as: anna)
        try await device.sync()
        XCTAssertEqual(try device.items().map(\.name), ["Fassung 3"])
        try await elsewhere.sync()
        XCTAssertEqual(try elsewhere.items().map(\.name), ["Fassung 3"])
    }

    /// Dasselbe bei Aufgaben, auch wenn der Server Symbol und Farbe nicht kennt.
    func testReturningMemberDoesNotOverwriteNewerSharedTasks() async throws {
        for supportsStyle in [true, false] {
            let (server, device, elsewhere) = try await sharedTasks(supportsStyle: supportsStyle)
            try device.signOut(keepingData: true)
            try XCTUnwrap(elsewhere.tasks().first).title = "Fassung 2"
            try elsewhere.context.save()
            try await elsewhere.sync()
            device.signIn(as: ben)
            try await device.sync()
            XCTAssertEqual(try device.tasks().map(\.title), ["Fassung 2"])
            try device.signOut(keepingData: true)
            try XCTUnwrap(elsewhere.tasks().first).title = "Fassung 3"
            try elsewhere.context.save()
            try await elsewhere.sync()
            device.signIn(as: anna)
            try await device.sync()
            XCTAssertEqual(try device.tasks().map(\.title), ["Fassung 3"])
            XCTAssertEqual(server.tables[.todoTasks]?.values.first?.string("title"), "Fassung 3")
        }
    }

    /// Eine Aufgabe in einer Liste des Haushalts von Anna und Ben, auf zwei Geräten.
    private func sharedTasks(supportsStyle: Bool) async throws -> (FakeSyncBackend, Device, Device) {
        let server = FakeSyncBackend()
        server.supportsStyle = supportsStyle
        let household = UUID()
        server.addMember(anna, to: household)
        server.addMember(ben, to: household)
        let list = TodoList(name: "Haushalt")
        let task = TodoTask(listID: list.id, title: "Fassung 1")
        for (table, row) in [(SyncTable.todoLists, try XCTUnwrap(SyncLocalStore.rowsInMemory(list))),
                             (SyncTable.todoTasks, try XCTUnwrap(SyncLocalStore.rowsInMemory(task)))] {
            var stored = row
            stored["household_id"] = .string(SyncFormat.key(household))
            stored["deleted_at"] = .null
            stored["change_seq"] = .int(server.nextSeq(household))
            let id = try XCTUnwrap(row.string("id"))
            server.tables[table, default: [:]][id] = stored
            server.owners["\(table.rawValue)/\(id)"] = anna
        }
        let device = try Device(backend: server, user: anna)
        let elsewhere = try Device(backend: server, user: ben)
        try await device.sync()
        try await elsewhere.sync()
        return (server, device, elsewhere)
    }

    /// Bricht das Entfernen ab, behalten geteilte Zeilen ihren Haushalt: Neueres
    /// anderer gilt weiter, und Neues geht in den Haushalt.
    func testInterruptedRemovalKeepsSharedRowsInTheirHousehold() async throws {
        let server = FakeSyncBackend()
        let household = UUID()
        server.addMember(anna, to: household)
        server.addMember(ben, to: household)
        let device = try Device(backend: server, user: anna)
        let elsewhere = try Device(backend: server, user: ben)
        let old = try makeList("Gemeinsam", items: 1, on: device)
        try await device.sync()
        server.shareShoppingList(old.id, owner: anna, into: household)
        try await device.sync()
        try await elsewhere.sync()
        let list = try XCTUnwrap(device.lists().first)
        device.context.insert(ShoppingListItem(listID: list.id, name: "Neu"))
        try device.context.save()

        // Vor dem Speichern gescheitert.
        let failing = SyncOwnership(store: device.engine.store, user: anna, defaults: device.defaults) { _ in
            throw CocoaError(.fileWriteOutOfSpace)
        }
        XCTAssertThrowsError(try failing.signOutRemovingData(habitsAreOnServer: true, in: device.context))
        device.context.rollback()
        try XCTUnwrap(elsewhere.items().first).name = "Neuere Fassung"
        try elsewhere.context.save()
        try await elsewhere.sync()
        let report = try await device.sync()
        XCTAssertEqual(report.deletedOnServer, 0)
        XCTAssertEqual(try device.items().map(\.name).sorted(), ["Neu", "Neuere Fassung"])
        XCTAssertEqual(server.householdLiveIDs(.shoppingItems, household: household).count, 2)

        // Nach dem Speichern beendet: Die Zeilen sind weg, der Stand liegt noch da.
        let killed = SyncOwnership(store: device.engine.store, user: anna, defaults: device.defaults) { context in
            try context.save()
            throw CocoaError(.userCancelled)
        }
        XCTAssertThrowsError(try killed.signOutRemovingData(habitsAreOnServer: true, in: device.context))
        XCTAssertTrue(try device.lists().isEmpty)
        let again = try await device.sync()
        XCTAssertEqual(again.deletedOnServer, 0)
        XCTAssertEqual(try device.items().count, 2)
        XCTAssertEqual(server.householdLiveIDs(.shoppingLists, household: household).count, 1)
    }

    func testEntryAddedToTheListOfAnotherAccountGoesUpWithThatAccount() async throws {
        for keeping in [true, false] {
            let server = FakeSyncBackend()
            let device = try Device(backend: server, user: anna)
            let list = try makeList("Anna", on: device)
            try await device.sync()
            try device.signOut(keepingData: true)
            device.signIn(as: ben)
            device.context.insert(ShoppingListItem(listID: list.id, name: "Milch"))
            try device.context.save()
            try await device.sync()
            XCTAssertTrue(server.liveIDs(.shoppingItems, owner: ben).isEmpty)
            try device.signOut(keepingData: keeping)
            device.signIn(as: anna)
            try await device.sync()
            XCTAssertEqual(server.liveIDs(.shoppingItems, owner: anna).count, 3)
        }
    }
}
