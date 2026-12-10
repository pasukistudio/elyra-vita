// Noch nicht veröffentlicht: gibt es nur im Debug-Build.
#if DEBUG
import Foundation
import SwiftData

/// Die abgeglichenen Tabellen, Listen vor ihren Einträgen.
enum SyncTable: String, CaseIterable, Codable {
    case shoppingLists = "shopping_lists"
    case shoppingItems = "shopping_list_items"
    case shoppingHistory = "shopping_list_history"
    case todoLists = "todo_lists"
    case todoTasks = "todo_tasks"

    /// Die Liste, zu der ein Eintrag gehört; Listen haben keine.
    var parent: SyncTable? {
        switch self {
        case .shoppingItems, .shoppingHistory: .shoppingLists
        case .todoTasks: .todoLists
        case .shoppingLists, .todoLists: nil
        }
    }
}

/// Liest und schreibt die Modelle in SwiftData als Zeilen.
enum SyncLocalStore {
    /// Alle lokalen Zeilen einer Tabelle nach ID (kleingeschrieben).
    static func rows(of table: SyncTable, in context: ModelContext) throws -> [String: SyncRow] {
        var result: [String: SyncRow] = [:]
        switch table {
        case .shoppingLists:
            for model in try context.fetch(FetchDescriptor<ShoppingList>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "name": SyncFormat.value(model.name),
                    "is_archived": SyncFormat.value(model.isArchived),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                ]
            }
        case .shoppingItems:
            for model in try context.fetch(FetchDescriptor<ShoppingListItem>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "list_id": SyncFormat.value(model.listID),
                    "name": SyncFormat.value(model.name),
                    "quantity": SyncFormat.value(model.quantity),
                    "unit": SyncFormat.value(model.unit),
                    "note": SyncFormat.value(model.note),
                    "category": SyncFormat.value(model.categoryRawValue),
                    "is_completed": SyncFormat.value(model.isCompleted),
                    "completed_at": SyncFormat.value(model.completedAt),
                    "sort_order": SyncFormat.value(model.sortOrder),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                ]
            }
        case .shoppingHistory:
            for model in try context.fetch(FetchDescriptor<ShoppingListItemHistory>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "list_id": SyncFormat.value(model.listID),
                    "name": SyncFormat.value(model.name),
                    "category": SyncFormat.value(model.categoryRawValue),
                    "is_staple": SyncFormat.value(model.isStaple),
                    "staple_quantity": SyncFormat.value(model.stapleQuantity),
                    "staple_unit": SyncFormat.value(model.stapleUnit),
                    "last_used_at": SyncFormat.timestamp(model.lastUsedAt),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                ]
            }
        case .todoLists:
            for model in try context.fetch(FetchDescriptor<TodoList>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "name": SyncFormat.value(model.name),
                    "is_archived": SyncFormat.value(model.isArchived),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                ]
            }
        case .todoTasks:
            for model in try context.fetch(FetchDescriptor<TodoTask>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "list_id": SyncFormat.value(model.listID),
                    "title": SyncFormat.value(model.title),
                    "note": SyncFormat.value(model.note),
                    "due_date": SyncFormat.value(model.dueDate),
                    "priority": SyncFormat.value(model.priority),
                    "sort_order": SyncFormat.value(model.sortOrder),
                    "is_completed": SyncFormat.value(model.isCompleted),
                    "completed_at": SyncFormat.value(model.completedAt),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                ]
            }
        }
        return result
    }

    /// Legt die Zeile an oder überschreibt den lokalen Stand mit ihr.
    static func apply(_ row: SyncRow, to table: SyncTable, in context: ModelContext) throws {
        guard let id = row.uuid("id") else { return }
        let created = SyncFormat.date(fromTimestamp: row.string("created_at")) ?? .now
        let updated = SyncFormat.date(fromTimestamp: row.string("updated_at")) ?? .now
        let completedAt = SyncFormat.date(fromTimestamp: row.string("completed_at"))

        switch table {
        case .shoppingLists:
            let model = try context.fetch(FetchDescriptor<ShoppingList>(predicate: #Predicate { $0.id == id })).first
                ?? insert(ShoppingList(name: ""), id: id, into: context) { $0.id = id }
            model.name = row.string("name") ?? ""
            model.isArchived = row.bool("is_archived") ?? false
            model.createdAt = created
            model.updatedAt = updated
        case .shoppingItems:
            let model = try context.fetch(FetchDescriptor<ShoppingListItem>(predicate: #Predicate { $0.id == id })).first
                ?? insert(ShoppingListItem(listID: UUID(), name: ""), id: id, into: context) { $0.id = id }
            model.listID = row.uuid("list_id") ?? model.listID
            model.name = row.string("name") ?? ""
            model.quantity = row.double("quantity") ?? 1
            model.unit = row.string("unit") ?? "Stück"
            model.note = row.string("note") ?? ""
            model.categoryRawValue = row.string("category") ?? ""
            model.isCompleted = row.bool("is_completed") ?? false
            model.completedAt = completedAt
            model.sortOrder = row.int("sort_order") ?? 0
            model.createdAt = created
            model.updatedAt = updated
        case .shoppingHistory:
            let model = try context.fetch(FetchDescriptor<ShoppingListItemHistory>(predicate: #Predicate { $0.id == id })).first
                ?? insert(ShoppingListItemHistory(listID: UUID(), name: ""), id: id, into: context) { $0.id = id }
            model.listID = row.uuid("list_id") ?? model.listID
            model.name = row.string("name") ?? ""
            model.categoryRawValue = row.string("category") ?? ""
            model.isStaple = row.bool("is_staple") ?? false
            model.stapleQuantity = row.double("staple_quantity") ?? 1
            model.stapleUnit = row.string("staple_unit") ?? "Stück"
            model.lastUsedAt = SyncFormat.date(fromTimestamp: row.string("last_used_at")) ?? created
            model.createdAt = created
            model.updatedAt = updated
        case .todoLists:
            let model = try context.fetch(FetchDescriptor<TodoList>(predicate: #Predicate { $0.id == id })).first
                ?? insert(TodoList(name: ""), id: id, into: context) { $0.id = id }
            model.name = row.string("name") ?? ""
            model.isArchived = row.bool("is_archived") ?? false
            model.createdAt = created
            model.updatedAt = updated
        case .todoTasks:
            let model = try context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == id })).first
                ?? insert(TodoTask(listID: UUID(), title: ""), id: id, into: context) { $0.id = id }
            model.listID = row.uuid("list_id") ?? model.listID
            model.title = row.string("title") ?? ""
            model.note = row.string("note") ?? ""
            model.dueDate = SyncFormat.date(fromTimestamp: row.string("due_date"))
            model.priority = row.int("priority") ?? 1
            model.sortOrder = row.int("sort_order") ?? 0
            model.isCompleted = row.bool("is_completed") ?? false
            model.completedAt = completedAt
            model.createdAt = created
            model.updatedAt = updated
        }
    }

    private static func insert<Model: PersistentModel>(
        _ model: Model, id _: UUID, into context: ModelContext, setID: (Model) -> Void
    ) -> Model {
        setID(model)
        context.insert(model)
        return model
    }

    /// Entfernt alle abgeglichenen Daten von diesem Gerät.
    static func removeAll(in context: ModelContext) throws {
        try context.fetch(FetchDescriptor<ShoppingListItem>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<ShoppingListItemHistory>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<ShoppingList>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<TodoTask>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<TodoList>()).forEach(context.delete)
        try context.save()
    }

    /// Entfernt lokale Zeilen. Beim Löschen einer Liste gehen ihre Einträge mit.
    static func delete(ids: [String], from table: SyncTable, in context: ModelContext) throws {
        let uuids = Set(ids.compactMap(UUID.init(uuidString:)))
        guard !uuids.isEmpty else { return }
        switch table {
        case .shoppingLists:
            for model in try context.fetch(FetchDescriptor<ShoppingList>()) where uuids.contains(model.id) {
                try context.fetch(FetchDescriptor<ShoppingListItem>()).filter { $0.listID == model.id }
                    .forEach(context.delete)
                try context.fetch(FetchDescriptor<ShoppingListItemHistory>()).filter { $0.listID == model.id }
                    .forEach(context.delete)
                context.delete(model)
            }
        case .shoppingItems:
            try context.fetch(FetchDescriptor<ShoppingListItem>()).filter { uuids.contains($0.id) }
                .forEach(context.delete)
        case .shoppingHistory:
            try context.fetch(FetchDescriptor<ShoppingListItemHistory>()).filter { uuids.contains($0.id) }
                .forEach(context.delete)
        case .todoLists:
            for model in try context.fetch(FetchDescriptor<TodoList>()) where uuids.contains(model.id) {
                try context.fetch(FetchDescriptor<TodoTask>()).filter { $0.listID == model.id }
                    .forEach(context.delete)
                context.delete(model)
            }
        case .todoTasks:
            try context.fetch(FetchDescriptor<TodoTask>()).filter { uuids.contains($0.id) }
                .forEach(context.delete)
        }
    }
}
#endif
