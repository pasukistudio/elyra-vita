import SwiftData
import SwiftUI

/// Blätter und Rückfragen aus den Listen der Planungsseite.
///
/// Sie hängen an der Planungsseite und nicht an den Listenabschnitten: Ein
/// Modifier an einer `Section` landet auf jeder ihrer Zeilen, und das Blatt
/// ging dann sofort wieder zu.
@MainActor @Observable
final class PlanningPresenter {
    enum Sheet: Identifiable {
        case newTask(TodoList, TodoTaskDraft)
        case editTask(TodoList, TodoTask)
        case history(TodoList, ChoreHistoryRequest)
        case editItem(ShoppingListItem)

        var id: UUID {
            switch self {
            case let .newTask(_, draft): draft.id
            case let .editTask(_, task): task.id
            case let .history(_, request): request.id
            case let .editItem(item): item.id
            }
        }
    }

    var sheet: Sheet?
    var pendingUndo: TaskCompletion?
    var pendingTaskDeletion: TodoTask?
    var pendingItemDeletion: ShoppingListItem?
    let chores = ChoreActions()
}

private struct PlanningPresentations: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Bindable var presenter: PlanningPresenter

    func body(content: Content) -> some View {
        content
            .sheet(item: $presenter.sheet) { sheet in
                switch sheet {
                case let .newTask(list, draft):
                    TodoTaskEditorView(list: list, initialTitle: draft.title, onSaved: draft.onSaved)
                        .presentationDetents([.large])
                        .vitaSheetBackground()
                        .presentationDragIndicator(.visible)
                case let .editTask(list, task):
                    TodoTaskEditorView(list: list, task: task)
                        .presentationDetents([.medium, .large])
                        .vitaSheetBackground()
                        .presentationDragIndicator(.visible)
                case let .history(list, request):
                    ChoreHistoryView(list: list, task: request.task)
                        .presentationDetents([.medium, .large])
                        .vitaSheetBackground()
                        .presentationDragIndicator(.visible)
                case let .editItem(item):
                    ShoppingListItemEditorView(listID: item.listID, item: item)
                        .presentationDetents([.medium, .large])
                        .vitaSheetBackground()
                        .presentationDragIndicator(.visible)
                }
            }
            .choreAlerts(actions: presenter.chores, pendingUndo: $presenter.pendingUndo)
            .vitaDeleteConfirmation("Aufgabe löschen?", item: $presenter.pendingTaskDeletion, style: .alert) { task in
                Text("\"\(task.title)\" wird dauerhaft aus dieser Liste entfernt.")
            } delete: { task in
                modelContext.delete(task)
                PersistenceErrorReporter.save(modelContext, operation: "To-do löschen")
            }
            .vitaDeleteConfirmation("Artikel löschen?", item: $presenter.pendingItemDeletion, style: .alert) { item in
                Text("\"\(item.name)\" wird dauerhaft aus dieser Liste entfernt.")
            } delete: { item in
                modelContext.delete(item)
                PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel löschen")
            }
    }
}

extension View {
    func planningPresentations(_ presenter: PlanningPresenter) -> some View {
        modifier(PlanningPresentations(presenter: presenter))
    }
}
