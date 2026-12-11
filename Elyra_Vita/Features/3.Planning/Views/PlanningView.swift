import PasukiUI
import SwiftData
import SwiftUI

enum PlanningArea: String, CaseIterable, Identifiable {
    case habits
    case todos
    case shopping

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .habits: "Gewohnheiten"
        case .todos: "Aufgaben"
        case .shopping: "Einkauf"
        }
    }
}

// MARK: - PlanningView

/// Einstieg in die Planung. Die Listenstruktur kann später für To-dos,
/// Gewohnheiten und geteilte Bereiche erweitert werden.
struct PlanningView: View {
    @Environment(\.elyraAccentColor) var accentColor
    @Environment(\.modelContext) var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \ShoppingList.updatedAt, order: .reverse) var shoppingLists: [ShoppingList]
    @Query var shoppingItems: [ShoppingListItem]
    @Query(sort: \TodoList.updatedAt, order: .reverse) var todoLists: [TodoList]
    @Query var todoTasks: [TodoTask]
    @Binding var showingNewList: Bool
    @Binding var showingNewTodoList: Bool
    @Binding var showingNewHabit: Bool
    @State var editingList: ShoppingList?
    @State var editingTodoList: TodoList?
    @State var pendingShoppingListDeletion: ShoppingList?
    @State var sharingRequest: ListShareRequest?
    @State var pendingTodoListDeletion: TodoList?
    @Binding private var selectedArea: PlanningArea

    init(
        selectedArea: Binding<PlanningArea> = .constant(.habits),
        showingNewList: Binding<Bool> = .constant(false),
        showingNewTodoList: Binding<Bool> = .constant(false),
        showingNewHabit: Binding<Bool> = .constant(false)
    ) {
        _selectedArea = selectedArea
        _showingNewList = showingNewList
        _showingNewTodoList = showingNewTodoList
        _showingNewHabit = showingNewHabit
    }

    var body: some View {
        VStack(spacing: 0) {
            areaPicker

            switch selectedArea {
            case .habits:
                HabitsView(showingNewHabit: $showingNewHabit)
            case .todos:
                todoPage
            case .shopping:
                shoppingPage
            }
        }
        .sheet(isPresented: $showingNewList) {
            ShoppingListEditorView()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingList) { list in
            ShoppingListEditorView(list: list)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingNewTodoList) {
            TodoListEditorView()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingTodoList) { list in
            TodoListEditorView(list: list)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .householdShareDialog(request: $sharingRequest)
        .confirmationDialog(
            "Einkaufsliste löschen?",
            isPresented: shoppingListDeletionAlertIsPresented,
            titleVisibility: .visible,
            presenting: pendingShoppingListDeletion
        ) { list in
            Button("Löschen", role: .destructive) {
                delete(list)
                pendingShoppingListDeletion = nil
            }
            Button("Abbrechen", role: .cancel) {
                pendingShoppingListDeletion = nil
            }
        } message: { list in
            Text("\"\(list.name)\" und alle enthaltenen Artikel werden dauerhaft entfernt."
                + (SharedLists.isShared(list.id) ? " Die Liste ist geteilt: Sie verschwindet damit für alle im Haushalt." : ""))
        }
        .confirmationDialog(
            "To-do-Liste löschen?",
            isPresented: todoListDeletionAlertIsPresented,
            titleVisibility: .visible,
            presenting: pendingTodoListDeletion
        ) { list in
            Button("Löschen", role: .destructive) {
                delete(list)
                pendingTodoListDeletion = nil
            }
            Button("Abbrechen", role: .cancel) {
                pendingTodoListDeletion = nil
            }
        } message: { list in
            Text("\"\(list.name)\" und alle enthaltenen Aufgaben werden dauerhaft entfernt."
                + (SharedLists.isShared(list.id) ? " Die Liste ist geteilt: Sie verschwindet damit für alle im Haushalt." : ""))
        }
        .appBackground()
        .task {
            removeCompletedShoppingItems()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                removeCompletedShoppingItems()
            }
        }
    }

    /// Entfernt erledigte Artikel beim Öffnen der Planung und beim
    /// Zurückkehren in die App, auch wenn die Detailansicht nicht neu geladen
    /// wurde.
    private func removeCompletedShoppingItems() {
        let itemsToRemove = shoppingItems.filter {
            $0.shouldBeRemoved(on: .now)
        }

        guard !itemsToRemove.isEmpty else { return }

        itemsToRemove.forEach(modelContext.delete)
        PersistenceErrorReporter.save(modelContext, operation: "Erledigte Einkaufsartikel entfernen")
    }

    private var areaPicker: some View {
        Picker("Planungsbereich", selection: $selectedArea) {
            ForEach(PlanningArea.allCases) { area in
                Text(area.title).tag(area)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .accessibilityLabel("Planungsbereich auswählen")
    }

    private var todoListDeletionAlertIsPresented: Binding<Bool> {
        Binding(
            get: { pendingTodoListDeletion != nil },
            set: {
                if !$0 {
                    pendingTodoListDeletion = nil
                }
            }
        )
    }

    private var shoppingListDeletionAlertIsPresented: Binding<Bool> {
        Binding(
            get: { pendingShoppingListDeletion != nil },
            set: {
                if !$0 {
                    pendingShoppingListDeletion = nil
                }
            }
        )
    }
}
