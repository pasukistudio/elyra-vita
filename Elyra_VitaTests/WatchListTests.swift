import Foundation
import SwiftData
import XCTest
@testable import Elyra_Vita

@MainActor
final class WatchListTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let container = try TestStore.inMemory()
        return ModelContext(container)
    }

    func testStateListsOpenItemsFirstWithQuantity() throws {
        let context = try makeContext()
        let list = ShoppingList(name: "Wocheneinkauf")
        context.insert(list)
        let milk = ShoppingListItem(listID: list.id, name: "Milch", quantity: 2, unit: "l")
        let bread = ShoppingListItem(listID: list.id, name: "Brot")
        bread.update(isCompleted: true)
        context.insert(milk)
        context.insert(bread)
        try context.save()

        let group = try XCTUnwrap(WatchListIntake.state(in: context).shopping.first)
        XCTAssertEqual(group.items.map(\.title), ["Milch", "Brot"])
        XCTAssertEqual(group.items.first?.detail, "2 l")
        XCTAssertEqual(group.items.last?.isDone, true)
    }

    func testApplyTogglesShoppingAndTodo() throws {
        let context = try makeContext()
        let list = ShoppingList(name: "Einkauf")
        let item = ShoppingListItem(listID: list.id, name: "Käse")
        let todoList = TodoList(name: "Haushalt")
        let task = TodoTask(listID: todoList.id, title: "Müll raus")
        context.insert(list)
        context.insert(todoList)
        context.insert(item)
        context.insert(task)
        try context.save()

        XCTAssertTrue(WatchListIntake.apply(WatchListToggle(kind: .shopping, itemID: item.id, isDone: true), in: context))
        XCTAssertTrue(WatchListIntake.apply(WatchListToggle(kind: .shopping, itemID: item.id, isDone: true), in: context))
        XCTAssertTrue(item.isCompleted)
        XCTAssertTrue(WatchListIntake.apply(WatchListToggle(kind: .todo, itemID: task.id, isDone: true), in: context))
        XCTAssertTrue(task.isCompleted)
        XCTAssertTrue(WatchListIntake.apply(WatchListToggle(kind: .todo, itemID: task.id, isDone: false), in: context))
        XCTAssertFalse(task.isCompleted)
    }

    func testUnknownItemIsRejected() throws {
        let context = try makeContext()
        XCTAssertFalse(WatchListIntake.apply(WatchListToggle(kind: .todo, itemID: UUID(), isDone: true), in: context))
    }
}

// MARK: - Verworfene Haken und Tageswechsel

@MainActor
final class WatchListSettlingTests: XCTestCase {
    /// Das iPhone verwirft einen Haken, der nach dem Tippen anders geändert
    /// wurde. Der Stand zeigt dann nie den Wert der Uhr; erst die bearbeitete
    /// ID beendet das Warten auf der Uhr.
    func testRejectedToggleIsSettledByHandledID() async throws {
        let context = ModelContext(try TestStore.inMemory())
        let list = ShoppingList(name: "Einkauf")
        let milk = ShoppingListItem(listID: list.id, name: "Milch")
        context.insert(list)
        context.insert(milk)
        try context.save()
        // Auf der Uhr um 10:00 abgehakt, auf dem iPhone danach umbenannt.
        let toggle = WatchListToggle(kind: .shopping, itemID: milk.id, isDone: true, changedAt: .now.addingTimeInterval(-60))
        milk.updatedAt = .now
        try context.save()

        let transport = FakeWatchTransport()
        let connector = WatchConnector(transport: transport, syncLists: {})
        connector.attach(context: context)
        await connector.process(toggle)

        XCTAssertFalse(milk.isCompleted, "die neuere Änderung auf dem iPhone gilt")
        let sent = try XCTUnwrap(transport.contexts.last.flatMap(WatchListMessage.state(from:)))
        XCTAssertEqual(sent.handled, [toggle.id])
        XCTAssertTrue(sent.settles(toggle), "die Uhr nimmt den verworfenen Haken zurück")

        // Ohne bearbeitete ID (älteres iPhone) wartet er weiter wie bisher.
        var old = sent
        old.handled = nil
        XCTAssertFalse(old.settles(toggle))
    }

    /// Nach Mitternacht stehen die Haken von gestern nicht mehr unter „Erledigt heute“.
    func testTicksOfYesterdayAreNotShownToday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 0, minute: 5))!
        let yesterday = today.addingTimeInterval(-20 * 60)
        let old = WatchChoreTick(id: UUID(), at: yesterday, name: "Du", points: 1, canUndo: true)
        let fresh = WatchChoreTick(id: UUID(), at: today, name: "Anna", points: 1, canUndo: false)
        let own = WatchChoreTick(id: UUID(), at: today.addingTimeInterval(60), name: "Du", points: 1, canUndo: true)
        let undone = WatchChoreTick(id: UUID(), at: today, name: "Du", points: 1, canUndo: true)

        let shown = WatchChoreTick.shown(
            known: [old, fresh, undone], own: [own, fresh], undone: [undone.id], today: "2026-12-17", calendar: calendar
        )
        XCTAssertEqual(shown.map(\.id), [own.id, fresh.id])
    }
}
