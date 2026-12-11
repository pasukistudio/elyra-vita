import Foundation
import SwiftData
import XCTest
@testable import Elyra_Vita

@MainActor
final class WatchListTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([ShoppingList.self, ShoppingListItem.self, TodoList.self, TodoTask.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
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
