import SwiftData
import XCTest
@testable import Elyra_Vita

/// Standardliste „Aufgaben“ beim ersten Öffnen der Aufgaben.
@MainActor
final class TodoDefaultListTests: XCTestCase {
    private var defaults: UserDefaults!
    private var context: ModelContext!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "TodoDefaultListTests-\(UUID().uuidString)")
        context = ModelContext(try TestStore.inMemory())
    }

    private func lists() throws -> [TodoList] {
        try context.fetch(FetchDescriptor<TodoList>())
    }

    // MARK: - Regel

    func testDecision() {
        typealias Rule = TodoDefaultList
        XCTAssertEqual(Rule.decision(alreadyHandled: false, hasLists: false, isSignedIn: false, hasSynced: false), .create)
        XCTAssertEqual(Rule.decision(alreadyHandled: false, hasLists: false, isSignedIn: true, hasSynced: false), .wait)
        XCTAssertEqual(Rule.decision(alreadyHandled: false, hasLists: false, isSignedIn: true, hasSynced: true), .create)
        XCTAssertEqual(Rule.decision(alreadyHandled: false, hasLists: true, isSignedIn: false, hasSynced: false), .skip)
        XCTAssertEqual(Rule.decision(alreadyHandled: true, hasLists: false, isSignedIn: false, hasSynced: true), .skip)
    }

    // MARK: - Anlegen

    func testCreatesOnceWithoutAccount() throws {
        let list = TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: false, hasSynced: false)
        XCTAssertEqual(list?.name, "Aufgaben")
        XCTAssertNil(TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: false, hasSynced: false))
        XCTAssertEqual(try lists().count, 1)
    }

    func testDeletedDefaultDoesNotComeBack() throws {
        let list = try XCTUnwrap(TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: false, hasSynced: false))
        context.delete(list)
        try context.save()
        XCTAssertNil(TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: false, hasSynced: false))
        XCTAssertTrue(try lists().isEmpty)
    }

    func testExistingListMeansNeverAgain() throws {
        let own = TodoList(name: "Haushalt")
        context.insert(own)
        try context.save()
        XCTAssertNil(TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: false, hasSynced: false))

        // Später alle Listen gelöscht: keine Standardliste.
        context.delete(own)
        try context.save()
        XCTAssertNil(TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: false, hasSynced: false))
        XCTAssertTrue(try lists().isEmpty)
    }

    func testWithAccountWaitsForSyncAndTakesItsLists() throws {
        XCTAssertNil(TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: true, hasSynced: false))
        XCTAssertTrue(try lists().isEmpty)
        // Der Abgleich bringt die Liste vom anderen Gerät.
        context.insert(TodoList(name: "Aufgaben"))
        try context.save()
        XCTAssertNil(TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: true, hasSynced: true))
        XCTAssertEqual(try lists().count, 1)
    }

    func testWithAccountCreatesAfterEmptySync() throws {
        XCTAssertNil(TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: true, hasSynced: false))
        XCTAssertNotNil(TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: true, hasSynced: true))
    }

    // MARK: - Doppelte Standardliste

    private func info(_ id: UUID, _ name: String = "Aufgaben", tasks: Bool = false, shared: Bool = false) -> TodoDefaultList.ListInfo {
        .init(id: id, name: name, hasTasks: tasks, isShared: shared, countsPoints: false)
    }

    func testTwoUntouchedDefaultsKeepExactlyOne() throws {
        let first = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let second = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let both = [info(first), info(second)]
        XCTAssertFalse(TodoDefaultList.isRedundant(own: first, lists: both))
        XCTAssertTrue(TodoDefaultList.isRedundant(own: second, lists: both))
    }

    func testUntouchedDefaultYieldsToUsedOne() {
        let mine = UUID(), other = UUID()
        XCTAssertTrue(TodoDefaultList.isRedundant(own: mine, lists: [info(mine), info(other, tasks: true)]))
    }

    func testUsedOrSoleDefaultStays() {
        let mine = UUID(), other = UUID()
        XCTAssertFalse(TodoDefaultList.isRedundant(own: mine, lists: [info(mine, tasks: true), info(other)]))
        XCTAssertFalse(TodoDefaultList.isRedundant(own: mine, lists: [info(mine), info(other, "Einkauf")]))
        XCTAssertFalse(TodoDefaultList.isRedundant(own: mine, lists: [info(mine, shared: true), info(other, tasks: true)]))
        XCTAssertFalse(TodoDefaultList.isRedundant(own: mine, lists: [info(mine)]))
    }

    func testRemoveRedundantAfterSync() throws {
        let mine = try XCTUnwrap(TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: false, hasSynced: false))
        // Vom anderen Gerät: dieselbe Liste, schon mit einer Aufgabe.
        let other = TodoList(name: "Aufgaben")
        context.insert(other)
        context.insert(TodoTask(listID: other.id, title: "Müll"))
        try context.save()

        XCTAssertTrue(TodoDefaultList.removeRedundant(in: context, defaults: defaults, isShared: { _ in false }))
        XCTAssertEqual(try lists().map(\.id), [other.id])
        XCTAssertFalse(try lists().contains { $0.id == mine.id })
        XCTAssertNil(defaults.string(forKey: TodoDefaultList.listIDKey))
    }

    func testUsedDefaultIsNeverRemoved() throws {
        let mine = try XCTUnwrap(TodoDefaultList.createIfNeeded(in: context, defaults: defaults, isSignedIn: false, hasSynced: false))
        context.insert(TodoTask(listID: mine.id, title: "Anrufen"))
        let other = TodoList(name: "Aufgaben")
        context.insert(other)
        context.insert(TodoTask(listID: other.id, title: "Müll"))
        try context.save()

        XCTAssertFalse(TodoDefaultList.removeRedundant(in: context, defaults: defaults, isShared: { _ in false }))
        XCTAssertEqual(try lists().count, 2)
        // Einmal benutzt, gilt sie nicht mehr als Standardliste.
        XCTAssertNil(defaults.string(forKey: TodoDefaultList.listIDKey))
    }
}
