#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

// MARK: - Nachgebildeter Server

/// Verhält sich wie die Datenbank: Zähler je Bereich, jede Zeile gehört einem
/// Konto, fremde Zeilen sind unsichtbar und nicht zu ändern, Löschmarkierung
/// bleibt, ganze Zeile pro Hochladen.
@MainActor
final class FakeSyncBackend {
    struct Offline: Error {}
    struct Forbidden: Error {}

    private var counters: [UUID: Int] = [:]
    private var tables: [SyncTable: [String: SyncRow]] = [:]
    private var owners: [String: UUID] = [:]
    var failAfterUpserts: Int?
    /// Das Herunterladen dieser Tabelle bricht einmal ab.
    var failRowsOnce: SyncTable?
    private(set) var upsertedRows = 0
    private(set) var deleteCalls = 0

    /// Die Sicht eines angemeldeten Kontos auf den Server.
    func backend(for user: UUID) -> SyncBackend {
        Access(server: self, user: user)
    }

    func liveIDs(_ table: SyncTable, owner: UUID? = nil) -> Set<String> {
        Set((tables[table] ?? [:]).filter { id, row in
            !row.isDeleted && (owner == nil || owners["\(table.rawValue)/\(id)"] == owner)
        }.keys)
    }

    fileprivate struct Access: SyncBackend {
        let server: FakeSyncBackend
        let user: UUID

        func sequence(of scope: UUID) async throws -> Int {
            // Wie `scope_seq`: für fremde Bereiche kommt nichts.
            scope == user ? server.counters[scope, default: 0] : 0
        }

        func rows(_ table: SyncTable, scope: UUID, after: Int, upTo: Int) async throws -> [SyncRow] {
            if server.failRowsOnce == table {
                server.failRowsOnce = nil
                throw Offline()
            }
            guard scope == user else { return [] }
            return (server.tables[table] ?? [:]).filter { server.owners["\(table.rawValue)/\($0.key)"] == scope }
                .values
                .filter { ($0.int("change_seq") ?? 0) > after && ($0.int("change_seq") ?? 0) <= upTo }
                .sorted { ($0.int("change_seq") ?? 0) < ($1.int("change_seq") ?? 0) }
        }

        func upsert(_ rows: [SyncRow], into table: SyncTable) async throws {
            for row in rows {
                if let limit = server.failAfterUpserts, server.upsertedRows >= limit { throw Offline() }
                guard let id = row.string("id") else { continue }
                let key = "\(table.rawValue)/\(id)"
                // Zugriffsregel: fremde Zeilen sind tabu.
                if let owner = server.owners[key], owner != user { throw Forbidden() }
                // Ein Eintrag braucht seine Liste im eigenen Bereich.
                if let parent = table.parent, let listID = row.string("list_id"),
                   server.owners["\(parent.rawValue)/\(listID)"] != user { throw Forbidden() }
                var stored = server.tables[table]?[id] ?? [:]
                for (field, value) in row {
                    stored[field] = value
                }
                // Gelöscht bleibt gelöscht.
                if case .string = stored["deleted_at"] {} else { stored["deleted_at"] = .null }
                server.counters[user, default: 0] += 1
                stored["change_seq"] = .int(server.counters[user, default: 0])
                stored["updated_at"] = SyncFormat.timestamp(.now)
                server.tables[table, default: [:]][id] = stored
                server.owners[key] = user
                server.upsertedRows += 1
            }
        }

        func markDeleted(_ ids: [String], in table: SyncTable) async throws {
            server.deleteCalls += 1
            for id in ids {
                // Fremde Zeilen sieht das Konto nicht, das Löschen trifft nichts.
                guard server.owners["\(table.rawValue)/\(id)"] == user, var stored = server.tables[table]?[id] else { continue }
                server.counters[user, default: 0] += 1
                stored["deleted_at"] = SyncFormat.timestamp(.now)
                stored["change_seq"] = .int(server.counters[user, default: 0])
                server.tables[table]?[id] = stored
            }
        }
    }
}

// MARK: - Gerät

@MainActor
private final class Device {
    let container: ModelContainer
    let context: ModelContext
    let server: FakeSyncBackend
    let stateDirectory: URL
    let deletionLimit: Int
    private(set) var user: UUID
    private(set) var engine: SyncEngine

    init(backend: FakeSyncBackend, user: UUID, deletionLimit: Int = 20) throws {
        let schema = Schema([
            ShoppingList.self, ShoppingListItem.self, ShoppingListItemHistory.self,
            TodoList.self, TodoTask.self,
        ])
        container = try ModelContainer(
            for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        context = ModelContext(container)
        stateDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        server = backend
        self.user = user
        self.deletionLimit = deletionLimit
        engine = SyncEngine(
            backend: backend.backend(for: user), store: SyncStateStore(user: user, directory: stateDirectory),
            deletionLimit: deletionLimit
        )
    }

    deinit { try? FileManager.default.removeItem(at: stateDirectory) }

    /// Melden ein anderes Konto an, die lokalen Daten bleiben liegen.
    func signIn(as newUser: UUID) {
        user = newUser
        engine = SyncEngine(
            backend: server.backend(for: newUser), store: SyncStateStore(user: newUser, directory: stateDirectory),
            deletionLimit: deletionLimit
        )
    }

    @discardableResult
    func sync(force: Bool = false) async throws -> SyncReport {
        try await engine.run(scope: user, context: context, force: force)
    }

    func lists() throws -> [ShoppingList] {
        try context.fetch(FetchDescriptor<ShoppingList>())
    }

    func items() throws -> [ShoppingListItem] {
        try context.fetch(FetchDescriptor<ShoppingListItem>())
    }

    func history() throws -> [ShoppingListItemHistory] {
        try context.fetch(FetchDescriptor<ShoppingListItemHistory>())
    }

    func tasks() throws -> [TodoTask] {
        try context.fetch(FetchDescriptor<TodoTask>())
    }
}

// MARK: - Tests

@MainActor
final class SyncEngineTests: XCTestCase {
    private let user = UUID()

    private func makeShopping(on device: Device, items: Int = 2) throws -> ShoppingList {
        let list = ShoppingList(name: "Wocheneinkauf")
        device.context.insert(list)
        for index in 0 ..< items {
            let item = ShoppingListItem(listID: list.id, name: "Artikel \(index)", quantity: 1.5, unit: "kg", sortOrder: index)
            item.update(isCompleted: index == 0)
            device.context.insert(item)
        }
        try device.context.save()
        return list
    }

    func testUploadsOnceAndThenNothingMore() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        _ = try makeShopping(on: device)
        device.context.insert(TodoList(name: "Aufgaben"))
        try device.context.save()

        let first = try await device.sync()
        XCTAssertEqual(first.uploaded, 4)
        let second = try await device.sync()
        XCTAssertEqual(second, SyncReport())
        XCTAssertEqual(server.liveIDs(.shoppingItems).count, 2)
    }

    func testSecondDeviceReceivesEverythingUnchangedAndUploadsNothing() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let source = try makeShopping(on: first)
        let todoList = TodoList(name: "Aufgaben")
        let task = TodoTask(listID: todoList.id, title: "Steuer", note: "Belege", dueDate: .now, priority: 2)
        first.context.insert(todoList)
        first.context.insert(task)
        try first.context.save()
        try await first.sync()

        let second = try Device(backend: server, user: user)
        let report = try await second.sync()
        XCTAssertEqual(report.received, 5)
        XCTAssertEqual(report.uploaded, 0)

        let copy = try XCTUnwrap(second.lists().first)
        XCTAssertEqual(copy.id, source.id)
        XCTAssertEqual(copy.name, "Wocheneinkauf")
        let items = try second.items().sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(items.map(\.quantity), [1.5, 1.5])
        XCTAssertEqual(items.map(\.unit), ["kg", "kg"])
        XCTAssertEqual(items.map(\.isCompleted), [true, false])
        XCTAssertNotNil(items[0].completedAt)
        let copiedTask = try XCTUnwrap(second.tasks().first)
        XCTAssertEqual(copiedTask.priority, 2)
        XCTAssertEqual(copiedTask.note, "Belege")
        XCTAssertNotNil(copiedTask.dueDate)
    }

    func testChangesAndDeletionsTravelToTheOtherDevice() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        _ = try makeShopping(on: a, items: 3)
        try await a.sync()
        try await b.sync()

        let renamed = try XCTUnwrap(a.items().first { $0.name == "Artikel 1" })
        renamed.update(name: "Hafermilch")
        a.context.delete(try XCTUnwrap(a.items().first { $0.name == "Artikel 2" }))
        try a.context.save()
        let upload = try await a.sync()
        XCTAssertEqual(upload.uploaded, 1)
        XCTAssertEqual(upload.deletedOnServer, 1)

        let download = try await b.sync()
        XCTAssertEqual(download.removedLocally, 1)
        XCTAssertEqual(Set(try b.items().map(\.name)), ["Artikel 0", "Hafermilch"])
    }

    func testDeletingAListTakesItsItemsAlong() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        let list = try makeShopping(on: a)
        try await a.sync()
        try await b.sync()
        XCTAssertEqual(try b.items().count, 2)

        try ListDeletion.delete(list, in: a.context)
        try a.context.save()
        try await a.sync()
        try await b.sync()
        XCTAssertTrue(try b.lists().isEmpty)
        XCTAssertTrue(try b.items().isEmpty)
    }

    func testLocalChangeIsNotOverwrittenByDownloadAndWins() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        _ = try makeShopping(on: a, items: 1)
        try await a.sync()
        try await b.sync()

        try XCTUnwrap(a.items().first).update(name: "Von A")
        try a.context.save()
        try await a.sync()
        try XCTUnwrap(b.items().first).update(name: "Von B")
        try b.context.save()
        try await b.sync()

        // B hat zuletzt hochgeladen und gewinnt; A übernimmt es.
        try await a.sync()
        XCTAssertEqual(try a.items().first?.name, "Von B")
        XCTAssertEqual(try b.items().first?.name, "Von B")
    }

    func testDeletedOnTheServerStaysDeletedEvenIfChangedElsewhere() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        _ = try makeShopping(on: a, items: 1)
        try await a.sync()
        try await b.sync()

        a.context.delete(try XCTUnwrap(a.items().first))
        try a.context.save()
        try await a.sync()

        try XCTUnwrap(b.items().first).update(name: "Noch geändert")
        try b.context.save()
        try await b.sync()
        XCTAssertTrue(try b.items().isEmpty)
        XCTAssertTrue(server.liveIDs(.shoppingItems).isEmpty)
    }

    func testInterruptedUploadCanBeRepeatedWithoutDuplicates() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        _ = try makeShopping(on: device, items: 5)
        server.failAfterUpserts = 3

        do {
            try await device.sync()
            XCTFail("Der Abbruch muss gemeldet werden")
        } catch {}
        XCTAssertEqual(server.upsertedRows, 3)

        server.failAfterUpserts = nil
        try await device.sync()
        XCTAssertEqual(server.liveIDs(.shoppingLists).count, 1)
        XCTAssertEqual(server.liveIDs(.shoppingItems).count, 5)
        let again = try await device.sync()
        XCTAssertEqual(again, SyncReport())
    }

    func testMassDeletionIsHeldBackAndGoesThroughOnConfirmation() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user, deletionLimit: 5)
        _ = try makeShopping(on: device, items: 10)
        try await device.sync()

        // Die Artikel sind plötzlich weg, die Liste nicht (zum Beispiel zurückgesetzt).
        try device.items().forEach(device.context.delete)
        try device.context.save()

        do {
            try await device.sync()
            XCTFail("Das Löschen von 10 Einträgen muss anhalten")
        } catch let error as SyncError {
            XCTAssertEqual(error, .tooManyDeletions(count: 10))
        }
        XCTAssertEqual(server.deleteCalls, 0)
        XCTAssertEqual(server.liveIDs(.shoppingItems).count, 10)

        // Ausweg: bestätigt gleicht der Abgleich trotzdem ab.
        let report = try await device.sync(force: true)
        XCTAssertEqual(report.deletedOnServer, 10)
        XCTAssertTrue(server.liveIDs(.shoppingItems).isEmpty)
    }

    func testDeletingABigListIsNotMassDeletion() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        let list = try makeShopping(on: device, items: 25)
        for index in 0 ..< 25 {
            device.context.insert(ShoppingListItemHistory(listID: list.id, name: "Name \(index)"))
        }
        try device.context.save()
        try await device.sync()

        try ListDeletion.delete(list, in: device.context)
        try device.context.save()
        let report = try await device.sync()
        XCTAssertEqual(report.deletedOnServer, 51)
        XCTAssertTrue(server.liveIDs(.shoppingLists).isEmpty)
        XCTAssertTrue(server.liveIDs(.shoppingItems).isEmpty)
        // Auch beim zweiten Mal bleibt nichts hängen.
        let again = try await device.sync()
        XCTAssertEqual(again, SyncReport())
    }

    func testDeletingAListAlsoRemovesItsRememberedNames() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        let list = try makeShopping(on: a, items: 1)
        let other = ShoppingList(name: "Andere")
        a.context.insert(other)
        a.context.insert(ShoppingListItemHistory(listID: list.id, name: "Milch"))
        a.context.insert(ShoppingListItemHistory(listID: other.id, name: "Brot"))
        try a.context.save()
        try await a.sync()
        try await b.sync()

        try ListDeletion.delete(list, in: a.context)
        try a.context.save()
        XCTAssertEqual(try a.history().map(\.name), ["Brot"])
        try await a.sync()
        XCTAssertEqual(server.liveIDs(.shoppingHistory).count, 1)
        try await b.sync()
        XCTAssertEqual(try b.history().map(\.name), ["Brot"])
    }

    func testInterruptedDownloadDoesNotLoseNewerChangeFromAnotherDevice() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        _ = try makeShopping(on: a, items: 1)
        try await a.sync()
        try await b.sync()

        try XCTUnwrap(a.items().first).update(name: "V2")
        try a.context.save()
        try await a.sync()

        // B lädt V2, bricht aber bei einer späteren Tabelle ab.
        server.failRowsOnce = .todoTasks
        do {
            try await b.sync()
            XCTFail("Der Abbruch muss gemeldet werden")
        } catch {}
        XCTAssertEqual(try b.items().first?.name, "V2")

        try XCTUnwrap(a.items().first).update(name: "V3")
        try a.context.save()
        try await a.sync()

        try await b.sync()
        try await a.sync()
        XCTAssertEqual(try a.items().first?.name, "V3")
        XCTAssertEqual(try b.items().first?.name, "V3")
    }

    func testSecondAccountDoesNotReceiveTheFirstAccountsLists() async throws {
        let server = FakeSyncBackend()
        let other = UUID()
        let device = try Device(backend: server, user: user)
        _ = try makeShopping(on: device, items: 3)
        try await device.sync()
        XCTAssertEqual(server.liveIDs(.shoppingItems, owner: user).count, 3)

        // Abmelden ohne Löschen, ein anderes Konto meldet sich an.
        device.signIn(as: other)
        let report = try await device.sync()
        XCTAssertEqual(report, SyncReport())
        XCTAssertTrue(server.liveIDs(.shoppingLists, owner: other).isEmpty)
        XCTAssertTrue(server.liveIDs(.shoppingItems, owner: other).isEmpty)

        // Eigenes des zweiten Kontos geht hoch, Fremdes bleibt liegen.
        device.context.insert(ShoppingList(name: "Neu"))
        try device.context.save()
        let second = try await device.sync()
        XCTAssertEqual(second.uploaded, 1)
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: other).count, 1)
        XCTAssertEqual(try device.lists().count, 2)

        // Das erste Konto kehrt zurück: seine Listen laufen weiter, die fremde bleibt draußen.
        device.signIn(as: user)
        let back = try await device.sync()
        XCTAssertEqual(back.uploaded, 0)
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: user).count, 1)
        XCTAssertEqual(server.liveIDs(.shoppingItems, owner: user).count, 3)
    }

    func testRemovingLocalDataOnSignOutLetsTheAccountComeBackFromTheServer() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        _ = try makeShopping(on: device, items: 3)
        device.context.insert(ShoppingListItemHistory(listID: try XCTUnwrap(device.lists().first).id, name: "Milch"))
        device.context.insert(TodoList(name: "Aufgaben"))
        try device.context.save()
        try await device.sync()

        try SyncLocalStore.removeAll(in: device.context)
        device.engine.store.remove()
        XCTAssertTrue(try device.lists().isEmpty)
        XCTAssertTrue(try device.items().isEmpty)
        XCTAssertTrue(try device.history().isEmpty)

        // Dasselbe Konto später wieder: alles kommt zurück, nichts wird auf dem Server gelöscht.
        let report = try await device.sync()
        XCTAssertEqual(report.deletedOnServer, 0)
        XCTAssertEqual(try device.items().count, 3)
        XCTAssertEqual(server.liveIDs(.shoppingItems).count, 3)
    }

    func testItemWithoutItsListStaysLocalAndDoesNotBreakTheUpload() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        device.context.insert(ShoppingListItem(listID: UUID(), name: "Verwaist"))
        device.context.insert(ShoppingList(name: "Echt"))
        try device.context.save()

        let report = try await device.sync()
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertTrue(server.liveIDs(.shoppingItems).isEmpty)
        XCTAssertEqual(try device.items().count, 1)
    }

    func testQuantitiesSurviveTheRoundTripWithoutRoundingErrors() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        let list = ShoppingList(name: "Menge")
        a.context.insert(list)
        for quantity in [0.1, 0.25, 1.2, 1000, 0.333] {
            a.context.insert(ShoppingListItem(listID: list.id, name: "q\(quantity)", quantity: quantity))
        }
        try a.context.save()
        try await a.sync()
        try await b.sync()
        let received = try b.items().map(\.quantity).sorted()
        XCTAssertEqual(received, [0.1, 0.25, 0.333, 1.2, 1000])
        let second = try await b.sync()
        XCTAssertEqual(second.uploaded, 0)
    }
}
#endif
