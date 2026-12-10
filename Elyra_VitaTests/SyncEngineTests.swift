#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

// MARK: - Nachgebildeter Server

/// Verhält sich wie die Datenbank: Zähler je Bereich, Löschmarkierung bleibt,
/// ganze Zeile pro Hochladen.
@MainActor
final class FakeSyncBackend: SyncBackend {
    private var counter = 0
    private var tables: [SyncTable: [String: SyncRow]] = [:]
    var failAfterUpserts: Int?
    private(set) var upsertedRows = 0
    private(set) var deleteCalls = 0

    func sequence(of _: UUID) async throws -> Int {
        counter
    }

    func rows(_ table: SyncTable, scope _: UUID, after: Int, upTo: Int) async throws -> [SyncRow] {
        (tables[table] ?? [:]).values
            .filter { ($0.int("change_seq") ?? 0) > after && ($0.int("change_seq") ?? 0) <= upTo }
            .sorted { ($0.int("change_seq") ?? 0) < ($1.int("change_seq") ?? 0) }
    }

    func upsert(_ rows: [SyncRow], into table: SyncTable) async throws {
        for row in rows {
            if let limit = failAfterUpserts, upsertedRows >= limit {
                struct Offline: Error {}
                throw Offline()
            }
            guard let id = row.string("id") else { continue }
            var stored = tables[table]?[id] ?? [:]
            for (key, value) in row {
                stored[key] = value
            }
            // Gelöscht bleibt gelöscht.
            if case .string = stored["deleted_at"] {} else { stored["deleted_at"] = .null }
            counter += 1
            stored["change_seq"] = .int(counter)
            stored["updated_at"] = SyncFormat.timestamp(.now)
            tables[table, default: [:]][id] = stored
            upsertedRows += 1
        }
    }

    func markDeleted(_ ids: [String], in table: SyncTable) async throws {
        deleteCalls += 1
        for id in ids {
            guard var stored = tables[table]?[id] else { continue }
            counter += 1
            stored["deleted_at"] = SyncFormat.timestamp(.now)
            stored["change_seq"] = .int(counter)
            tables[table]?[id] = stored
        }
    }

    func liveIDs(_ table: SyncTable) -> Set<String> {
        Set((tables[table] ?? [:]).filter { !$0.value.isDeleted }.keys)
    }
}

// MARK: - Gerät

@MainActor
private final class Device {
    let container: ModelContainer
    let context: ModelContext
    let engine: SyncEngine
    let stateDirectory: URL
    let user: UUID

    init(backend: SyncBackend, user: UUID, deletionLimit: Int = 20) throws {
        let schema = Schema([
            ShoppingList.self, ShoppingListItem.self, ShoppingListItemHistory.self,
            TodoList.self, TodoTask.self,
        ])
        container = try ModelContainer(
            for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        context = ModelContext(container)
        stateDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        self.user = user
        engine = SyncEngine(
            backend: backend, store: SyncStateStore(user: user, directory: stateDirectory),
            deletionLimit: deletionLimit
        )
    }

    deinit { try? FileManager.default.removeItem(at: stateDirectory) }

    @discardableResult
    func sync() async throws -> SyncReport {
        try await engine.run(scope: user, context: context)
    }

    func lists() throws -> [ShoppingList] {
        try context.fetch(FetchDescriptor<ShoppingList>())
    }

    func items() throws -> [ShoppingListItem] {
        try context.fetch(FetchDescriptor<ShoppingListItem>())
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

        try a.items().forEach(a.context.delete)
        a.context.delete(list)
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

    func testMassDeletionIsHeldBack() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user, deletionLimit: 5)
        _ = try makeShopping(on: device, items: 10)
        try await device.sync()

        // Der lokale Speicher ist plötzlich leer (zum Beispiel zurückgesetzt).
        try device.items().forEach(device.context.delete)
        try device.lists().forEach(device.context.delete)
        try device.context.save()

        do {
            try await device.sync()
            XCTFail("Das Löschen von 11 Einträgen muss anhalten")
        } catch let error as SyncError {
            XCTAssertEqual(error, .tooManyDeletions(count: 11))
        }
        XCTAssertEqual(server.deleteCalls, 0)
        XCTAssertEqual(server.liveIDs(.shoppingItems).count, 10)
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
