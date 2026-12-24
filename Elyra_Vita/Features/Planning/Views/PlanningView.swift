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

// MARK: - PlanningRoute

/// Seiten, die Planen auf seinen Verlauf legt. Über Werte statt fester Ziele,
/// damit ContentView den Verlauf leeren kann, wenn es einen Bereich öffnet;
/// sonst blieb eine offene Liste stehen und es sah aus, als passiere nichts.
enum PlanningRoute: Hashable {
    case todoList(TodoList)
    case shoppingList(ShoppingList)
}

// MARK: - PlanningView

/// Einstieg in die Planung: Gewohnheiten, Aufgaben und Einkaufslisten.
struct PlanningView: View {
    @Environment(\.modelContext) var modelContext
    @Environment(\.scenePhase) private var scenePhase
    // Feste Reihenfolge nach Anlage (neueste oben): Abhaken ändert updatedAt,
    // die Listen sollen dabei nicht springen.
    @Query(sort: [SortDescriptor(\ShoppingList.createdAt, order: .reverse), SortDescriptor(\ShoppingList.name)])
    var shoppingLists: [ShoppingList]
    @Query var shoppingItems: [ShoppingListItem]
    @Query(sort: [SortDescriptor(\TodoList.createdAt, order: .reverse), SortDescriptor(\TodoList.name)])
    var todoLists: [TodoList]
    @Query var todoTasks: [TodoTask]
    @Binding var showingNewList: Bool
    @Binding var showingNewTodoList: Bool
    @Binding var showingNewHabit: Bool
    /// Blatt „Listen ordnen“ aus der Kopfzeile.
    @Binding var showingTodoListOrder: Bool
    /// Eigene Reihenfolge und eingeklappte Aufgabenlisten (nur dieses Gerät).
    @AppStorage(TodoListLayout.orderKey) var todoListOrder = ""
    @AppStorage(TodoListLayout.collapsedKey) var collapsedTodoLists = ""
    @State var editingList: ShoppingList?
    @State var editingTodoList: TodoList?
    @State var pendingShoppingListDeletion: ShoppingList?
    @State var sharingRequest: ListShareRequest?
    @State var pendingTodoListDeletion: TodoList?
    /// Blätter und Rückfragen aus den Listenabschnitten.
    @State var presenter = PlanningPresenter()
    @Binding private var selectedArea: PlanningArea

    init(
        selectedArea: Binding<PlanningArea> = .constant(.habits),
        showingNewList: Binding<Bool> = .constant(false),
        showingNewTodoList: Binding<Bool> = .constant(false),
        showingNewHabit: Binding<Bool> = .constant(false),
        showingTodoListOrder: Binding<Bool> = .constant(false)
    ) {
        _selectedArea = selectedArea
        _showingNewList = showingNewList
        _showingNewTodoList = showingNewTodoList
        _showingNewHabit = showingNewHabit
        _showingTodoListOrder = showingTodoListOrder
    }

    var body: some View {
        // Der Umschalter steht in der Kopfzeile des Tabs (ContentView).
        VStack(spacing: 0) {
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
                .vitaSheet([.medium])
        }
        .sheet(item: $editingList) { list in
            ShoppingListEditorView(list: list)
                .vitaSheet([.medium])
        }
        .sheet(isPresented: $showingNewTodoList) {
            TodoListEditorView()
                .vitaSheet([.medium])
        }
        .sheet(item: $editingTodoList) { list in
            TodoListEditorView(list: list)
                .vitaSheet([.medium])
        }
        .sheet(isPresented: $showingTodoListOrder) {
            TodoListOrderView(lists: todoLists)
                .vitaSheet([.medium, .large])
        }
        .navigationDestination(for: PlanningRoute.self) { route in
            switch route {
            case let .todoList(list):
                TodoListDetailView(list: list)
            case let .shoppingList(list):
                ShoppingListDetailView(list: list)
            }
        }
        .householdShareDialog(request: $sharingRequest)
        .planningPresentations(presenter)
        .vitaDeleteConfirmation("Einkaufsliste löschen?", item: $pendingShoppingListDeletion) { list in
            Text("\"\(list.name)\" und alle enthaltenen Artikel werden dauerhaft entfernt."
                + (SharedLists.isShared(list.id) ? " Die Liste ist geteilt: Sie verschwindet damit für alle im Haushalt." : ""))
        } delete: { list in
            delete(list)
        }
        .vitaDeleteConfirmation("Aufgabenliste löschen?", item: $pendingTodoListDeletion) { list in
            Text("\"\(list.name)\" und alle enthaltenen Aufgaben werden dauerhaft entfernt."
                + (SharedLists.isShared(list.id) ? " Die Liste ist geteilt: Sie verschwindet damit für alle im Haushalt." : ""))
        } delete: { list in
            delete(list)
        }
        .appBackground()
        .task {
            removeCompletedShoppingItems()
        }
        // Erstes Öffnen der Aufgaben ohne Liste: Standardliste anlegen. Mit
        // Konto erst nach einem Abgleich, daher auch bei jedem fertigen Lauf.
        .task(id: "\(selectedArea.rawValue)-\(SyncCoordinator.shared.lastSyncAt?.timeIntervalSince1970 ?? 0)") {
            guard selectedArea == .todos else { return }
            TodoDefaultList.createIfNeeded(
                in: modelContext,
                isSignedIn: BackendClient.isConfigured && BackendClient.isSignedIn,
                hasSynced: SyncCoordinator.shared.lastSyncAt != nil
            )
        }
        // Erlaubnis für Mitteilungen erst, wenn sie etwas bringt. Höchstens einmal.
        .task(id: notificationsUseful) {
            guard notificationsUseful else { return }
            await PushRegistration.shared.askPermissionIfSuitable()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                removeCompletedShoppingItems()
            }
        }
    }

    /// Die gezeigte Seite hat eine geteilte Punkteliste oder Einkaufsliste, und
    /// der Server schickt dazu Mitteilungen.
    private var notificationsUseful: Bool {
        let push = PushRegistration.shared
        switch selectedArea {
        case .habits:
            return false
        case .todos:
            return push.isOffered && todoLists.contains { $0.countsPoints && SharedLists.isShared($0.id) }
        case .shopping:
            return push.offersListNews && ListNews.shared.isEnabled
                && shoppingLists.contains { !$0.isArchived && SharedLists.isShared($0.id) }
        }
    }

    /// Entfernt erledigte Artikel beim Öffnen der Planung und beim
    /// Zurückkehren in die App, auch wenn die Detailansicht nicht neu geladen
    /// wurde.
    private func removeCompletedShoppingItems() {
        ShoppingListEditing.removeCompletedFromPreviousDays(shoppingItems, in: modelContext)
    }
}
