import SwiftData
import SwiftUI

extension PlanningView {
    func delete(_ list: ShoppingList) {
        try? ListDeletion.delete(list, in: modelContext)
        PersistenceErrorReporter.save(modelContext, operation: "Einkaufsliste löschen")
    }

    func delete(_ list: TodoList) {
        for task in todoTasks where task.listID == list.id {
            modelContext.delete(task)
        }
        modelContext.delete(list)
        PersistenceErrorReporter.save(modelContext, operation: "To-do-Liste löschen")
    }
}

/// Löscht eine Einkaufsliste mit Artikeln und gemerkten Namen (gespeichert wird beim Aufrufer).
enum ListDeletion {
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
