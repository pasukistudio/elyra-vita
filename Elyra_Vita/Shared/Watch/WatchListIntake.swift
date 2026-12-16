import Foundation
import OSLog
import SwiftData

/// Hakt Artikel und Aufgaben nach einer Nachricht der Uhr ab und liefert die
/// Listen für die Uhr.
@MainActor
enum WatchListIntake {
    private static let logger = Logger.vita("WatchList")

    /// Höchstzahlen, damit der Stand für die Übertragung klein bleibt.
    static let maxLists = 6
    static let maxOpenItems = 40
    static let maxDoneItems = 8

    /// `true`, wenn der Eintrag existiert und der Zustand jetzt stimmt.
    @discardableResult
    static func apply(_ request: WatchListToggle, in context: ModelContext) -> Bool {
        let itemID = request.itemID
        switch request.kind {
        case .shopping:
            let items = (try? context.fetch(FetchDescriptor<ShoppingListItem>(predicate: #Predicate { $0.id == itemID }))) ?? []
            guard let item = items.first else { return false }
            if item.isCompleted != request.isDone { item.update(isCompleted: request.isDone) }
        case .todo:
            let tasks = (try? context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == itemID }))) ?? []
            guard let task = tasks.first else { return false }
            // Aufgaben mit Punkten hakt nur der Server ab; die Uhr zeigt sie nicht.
            let listID = task.listID
            let list = try? context.fetch(FetchDescriptor<TodoList>(predicate: #Predicate { $0.id == listID })).first
            guard !task.isChore(in: list) else { return false }
            if task.isCompleted != request.isDone { task.update(isCompleted: request.isDone) }
        }
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            logger.error("Liste von der Uhr nicht gespeichert: \(error.localizedDescription)")
            return false
        }
    }

    static func state(in context: ModelContext) -> WatchListState {
        WatchListState(shopping: shoppingGroups(in: context), todos: todoGroups(in: context))
    }

    private static func shoppingGroups(in context: ModelContext) -> [WatchListGroup] {
        let lists = (try? context.fetch(FetchDescriptor<ShoppingList>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        ))) ?? []
        let items = (try? context.fetch(FetchDescriptor<ShoppingListItem>())) ?? []
        return lists.filter { !$0.isArchived }.prefix(maxLists).map { list in
            let mine = items.filter { $0.listID == list.id }
            let open = mine.filter { !$0.isCompleted }.sorted(by: order)
            let done = mine.filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            return WatchListGroup(
                id: list.id,
                name: list.name,
                items: open.prefix(maxOpenItems).map { watchItem($0, isDone: false) }
                    + done.prefix(maxDoneItems).map { watchItem($0, isDone: true) }
            )
        }
    }

    private static func order(_ a: ShoppingListItem, _ b: ShoppingListItem) -> Bool {
        a.sortOrder != b.sortOrder ? a.sortOrder < b.sortOrder : a.createdAt < b.createdAt
    }

    private static func watchItem(_ item: ShoppingListItem, isDone: Bool) -> WatchListItem {
        var detail: String?
        if item.quantity != 1 || (item.unit != "Stück" && !item.unit.isEmpty) {
            let amount = item.quantity.formatted(.number.precision(.fractionLength(0 ... 2)).locale(Locale(identifier: "de_DE")))
            detail = item.unit.isEmpty ? amount : "\(amount) \(item.unit)"
        }
        return WatchListItem(id: item.id, title: item.name, detail: detail, isDone: isDone)
    }

    private static func todoGroups(in context: ModelContext) -> [WatchListGroup] {
        let lists = (try? context.fetch(FetchDescriptor<TodoList>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        ))) ?? []
        let tasks = (try? context.fetch(FetchDescriptor<TodoTask>())) ?? []
        return lists.filter { !$0.isArchived }.prefix(maxLists).map { list in
            let mine = tasks.filter { $0.listID == list.id && !$0.isChore(in: list) }
            let open = mine.filter { !$0.isCompleted }.sorted {
                $0.sortOrder != $1.sortOrder ? $0.sortOrder < $1.sortOrder : $0.createdAt < $1.createdAt
            }
            let done = mine.filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            func item(_ task: TodoTask, isDone: Bool) -> WatchListItem {
                let due = isDone ? nil : task.dueDate.map {
                    $0.formatted(.dateTime.day().month().locale(Locale(identifier: "de_DE")))
                }
                return WatchListItem(id: task.id, title: task.title, detail: due, isDone: isDone)
            }
            return WatchListGroup(
                id: list.id,
                name: list.name,
                items: open.prefix(maxOpenItems).map { item($0, isDone: false) }
                    + done.prefix(maxDoneItems).map { item($0, isDone: true) }
            )
        }
    }
}
