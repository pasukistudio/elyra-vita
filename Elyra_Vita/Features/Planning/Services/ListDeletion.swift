import Foundation
import SwiftData

/// Löscht eine Liste mit allem, was dazugehört (gespeichert wird beim Aufrufer).
enum ListDeletion {
    /// Aufgabenliste mit ihren Aufgaben.
    static func delete(_ list: TodoList, in context: ModelContext) throws {
        let id = list.id
        for task in try context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.listID == id })) {
            context.delete(task)
        }
        context.delete(list)
    }

    /// Einkaufsliste mit Artikeln und gemerkten Namen.
    static func delete(_ list: ShoppingList, in context: ModelContext) throws {
        let id = list.id
        for item in try context.fetch(FetchDescriptor<ShoppingListItem>(predicate: #Predicate { $0.listID == id })) {
            context.delete(item)
        }
        for name in try context.fetch(FetchDescriptor<ShoppingListItemHistory>(predicate: #Predicate { $0.listID == id })) {
            context.delete(name)
        }
        context.delete(list)
    }
}
