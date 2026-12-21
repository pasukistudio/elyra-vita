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
                let lists = orderedTodoLists
                let collapsed = Set(TodoListLayout.decode(collapsedTodoLists))
                ForEach(Array(lists.enumerated()), id: \.element.id) { index, list in
                    TodoListSection(
                        list: list,
                        tasks: todoTasks.filter { $0.listID == list.id },
                        presenter: presenter,
                        isCollapsed: collapsed.contains(list.id),
                        onToggleCollapse: { toggleCollapse(list) },
                        onMoveUp: index > 0 ? { moveTodoList(list, by: -1) } : nil,
                        onMoveDown: index < lists.count - 1 ? { moveTodoList(list, by: 1) } : nil,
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

    /// Aufgabenlisten in der eigenen Reihenfolge dieses Geräts.
    var orderedTodoLists: [TodoList] {
        TodoListLayout.ordered(todoLists, order: TodoListLayout.decode(todoListOrder), id: \.id)
    }

    func toggleCollapse(_ list: TodoList) {
        let current = Set(TodoListLayout.decode(collapsedTodoLists))
        let next = TodoListLayout.toggling(list.id, in: current, existing: todoLists.map(\.id))
        withAnimation(.snappy) {
            collapsedTodoLists = TodoListLayout.encode(next.sorted { $0.uuidString < $1.uuidString })
        }
    }

    func moveTodoList(_ list: TodoList, by offset: Int) {
        let ids = orderedTodoLists.map(\.id)
        withAnimation(.snappy) {
            todoListOrder = TodoListLayout.encode(TodoListLayout.moving(ids, id: list.id, by: offset))
        }
    }
}
