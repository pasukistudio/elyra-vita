import SwiftUI

extension PlanningView {
    @ViewBuilder
    var shoppingPage: some View {
        if shoppingLists.isEmpty {
            VitaRootHeader()
                .padding(.horizontal, VitaSpacing.page)
                .padding(.top, VitaSpacing.emptyPageTop)
            VitaEmptyState(
                title: "Noch keine Einkaufsliste",
                systemImage: "cart.fill",
                message: "Lege eine Liste an, um deine Einkäufe zu planen.",
                tint: VitaPalette.shopping
            ) {
                Button("Einkaufsliste anlegen") { showingNewList = true }
                    .buttonStyle(.vitaProminent)
            }
        } else {
            List {
                VitaRootHeaderSection()
                ForEach(shoppingLists) { list in
                    ShoppingListSection(
                        list: list,
                        items: shoppingItems.filter { $0.listID == list.id },
                        presenter: presenter,
                        onEdit: { editingList = list },
                        onDelete: { pendingShoppingListDeletion = list },
                        onShare: shareAction(id: list.id, name: list.name, isShopping: true)
                    )
                }
            }
            .vitaList()
        }
    }

    @ViewBuilder
    var todoPage: some View {
        if todoLists.isEmpty {
            VitaRootHeader()
                .padding(.horizontal, VitaSpacing.page)
                .padding(.top, VitaSpacing.emptyPageTop)
            VitaEmptyState(
                title: "Noch keine Aufgabenliste",
                systemImage: "checklist",
                message: "Lege eine Liste für deine Aufgaben an.",
                tint: VitaPalette.tasks
            ) {
                Button("Aufgabenliste anlegen") { showingNewTodoList = true }
                    .buttonStyle(.vitaProminent)
            }
        } else {
            List {
                VitaRootHeaderSection()
                ForEach(todoLists) { list in
                    TodoListSection(
                        list: list,
                        tasks: todoTasks.filter { $0.listID == list.id },
                        presenter: presenter,
                        onEdit: { editingTodoList = list },
                        onDelete: { pendingTodoListDeletion = list },
                        onShare: shareAction(id: list.id, name: list.name, isShopping: false)
                    )
                }
            }
            .vitaList()
            .choreUndoToast()
        }
    }
}
