import SwiftUI

extension PlanningView {
    var shoppingPage: some View {
        List {
            if shoppingLists.isEmpty {
                emptyPlanningCard(PlanningEmptyState(
                    title: "Noch keine Einkaufsliste",
                    description: "Lege eine Liste an, um deine Einkäufe zu planen.",
                    actionTitle: "Einkaufsliste anlegen",
                    systemImage: "cart.fill",
                    color: .blue,
                    action: { showingNewList = true }
                ))
            } else {
                ForEach(shoppingLists) { list in
                    ShoppingListSection(
                        list: list,
                        items: shoppingItems.filter { $0.listID == list.id },
                        onEdit: { editingList = list },
                        onDelete: { pendingShoppingListDeletion = list }
                    )
                }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.bottom, 80, for: .scrollContent)
    }

    var todoPage: some View {
        List {
            if todoLists.isEmpty {
                emptyPlanningCard(PlanningEmptyState(
                    title: "Noch keine To-do-Liste",
                    description: "Lege eine Liste für deine Aufgaben an.",
                    actionTitle: "To-do-Liste anlegen",
                    systemImage: "checklist",
                    color: .purple,
                    action: { showingNewTodoList = true }
                ))
            } else {
                ForEach(todoLists) { list in
                    TodoListSection(
                        list: list,
                        tasks: todoTasks.filter { $0.listID == list.id },
                        onEdit: { editingTodoList = list },
                        onDelete: { pendingTodoListDeletion = list }
                    )
                }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.bottom, 80, for: .scrollContent)
    }
}
