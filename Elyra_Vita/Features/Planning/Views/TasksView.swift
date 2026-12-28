import PasukiUI
import SwiftData
import SwiftUI

// MARK: - TasksView

/// Der Tab „Aufgaben“ mit allen Aufgabenlisten.
struct TasksView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: [SortDescriptor(\TodoList.createdAt, order: .reverse), SortDescriptor(\TodoList.name)])
    private var lists: [TodoList]
    @Query private var tasks: [TodoTask]
    @Binding var showingNewList: Bool
    /// Blatt „Listen ordnen“ aus der Kopfzeile.
    @Binding var showingListOrder: Bool
    /// Eigene Reihenfolge und eingeklappte Listen (nur dieses Gerät).
    @AppStorage(TodoListLayout.orderKey) private var storedOrder = ""
    @AppStorage(TodoListLayout.collapsedKey) private var storedCollapsed = ""
    @State private var editingList: TodoList?
    @State private var pendingDeletion: TodoList?
    @State private var sharingRequest: ListShareRequest?
    /// Blätter und Rückfragen aus den Listenabschnitten.
    @State private var presenter = PlanningPresenter()

    var body: some View {
        Group {
            if lists.isEmpty {
                VitaEmptyState(
                    title: "Noch keine Aufgabenliste",
                    systemImage: "checklist",
                    message: "Lege eine Liste für deine Aufgaben an.",
                    tint: VitaTone.tasks.text
                ) {
                    Button("Aufgabenliste anlegen") { showingNewList = true }
                        .buttonStyle(.vitaProminent)
                }
            } else {
                listPage
            }
        }
        .vitaPageBackground()
        .choreUndoToast()
        .sheet(isPresented: $showingNewList) {
            TodoListEditorView()
                .vitaSheet([.medium])
        }
        .sheet(item: $editingList) { list in
            TodoListEditorView(list: list)
                .vitaSheet([.medium])
        }
        .sheet(isPresented: $showingListOrder) {
            TodoListOrderView(lists: lists)
                .vitaSheet([.medium, .large])
        }
        .navigationDestination(for: TodoList.self) { TodoListDetailView(list: $0) }
        .householdShareDialog(request: $sharingRequest)
        .planningPresentations(presenter)
        .vitaDeleteConfirmation("Aufgabenliste löschen?", item: $pendingDeletion) { list in
            Text("\"\(list.name)\" und alle enthaltenen Aufgaben werden dauerhaft entfernt."
                + (SharedLists.isShared(list.id) ? " Die Liste ist geteilt: Sie verschwindet damit für alle im Haushalt." : ""))
        } delete: { list in
            delete(list)
        }
        // Erstes Öffnen ohne Liste: Standardliste anlegen. Mit Konto erst nach
        // einem Abgleich, daher auch bei jedem fertigen Lauf.
        .task(id: SyncCoordinator.shared.lastSyncAt) {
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
    }

    private var listPage: some View {
        List {
            let ordered = orderedLists
            let collapsed = Set(TodoListLayout.decode(storedCollapsed))
            ForEach(Array(ordered.enumerated()), id: \.element.id) { index, list in
                TodoListSection(
                    list: list,
                    tasks: tasks.filter { $0.listID == list.id },
                    presenter: presenter,
                    isCollapsed: collapsed.contains(list.id),
                    onToggleCollapse: { toggleCollapse(list) },
                    onMoveUp: index > 0 ? { move(list, by: -1) } : nil,
                    onMoveDown: index < ordered.count - 1 ? { move(list, by: 1) } : nil,
                    onEdit: { editingList = list },
                    onDelete: { pendingDeletion = list },
                    onShare: ListShareRequest.action(id: list.id, name: list.name, isShopping: false) { sharingRequest = $0 }
                )
            }
            .listRowBackground(VitaPalette.card)
        }
        .vitaList()
    }

    /// Es gibt eine geteilte Punkteliste, und der Server schickt dazu Mitteilungen.
    private var notificationsUseful: Bool {
        PushRegistration.shared.isOffered && lists.contains { $0.countsPoints && SharedLists.isShared($0.id) }
    }

    /// Listen in der eigenen Reihenfolge dieses Geräts.
    private var orderedLists: [TodoList] {
        TodoListLayout.ordered(lists, order: TodoListLayout.decode(storedOrder), id: \.id)
    }

    private func toggleCollapse(_ list: TodoList) {
        let current = Set(TodoListLayout.decode(storedCollapsed))
        let next = TodoListLayout.toggling(list.id, in: current, existing: lists.map(\.id))
        withAnimation(.snappy) {
            storedCollapsed = TodoListLayout.encode(next.sorted { $0.uuidString < $1.uuidString })
        }
    }

    private func move(_ list: TodoList, by offset: Int) {
        let ids = orderedLists.map(\.id)
        withAnimation(.snappy) {
            storedOrder = TodoListLayout.encode(TodoListLayout.moving(ids, id: list.id, by: offset))
        }
    }

    private func delete(_ list: TodoList) {
        for task in tasks where task.listID == list.id {
            modelContext.delete(task)
        }
        modelContext.delete(list)
        PersistenceErrorReporter.save(modelContext, operation: "To-do-Liste löschen")
    }
}
