import PasukiUI
import SwiftData
import SwiftUI

// MARK: - TasksView

/// Der Tab „Aufgaben“: eine Liste je Seite, oben der Wechsel zu den anderen.
struct TasksView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: TodoList.pageOrder) private var lists: [TodoList]
    @Query private var tasks: [TodoTask]
    @Query(sort: \TaskCompletion.createdAt, order: .reverse) private var completions: [TaskCompletion]
    /// Eigene Reihenfolge und gezeigte Liste (nur dieses Gerät).
    @AppStorage(TodoListLayout.orderKey) private var storedOrder = ""
    @AppStorage(ListSelection.tasksKey) private var storedSelection = ""
    @State private var showingNewList = false
    @State private var showingListOrder = false
    @State private var showingHousehold = false
    @State private var editingList: TodoList?
    @State private var pendingDeletion: TodoList?
    @State private var sharingRequest: ListShareRequest?
    /// Blätter und Rückfragen zu einzelnen Aufgaben.
    @State private var presenter = PlanningPresenter()

    var body: some View {
        let ordered = TodoListLayout.ordered(lists, order: TodoListLayout.decode(storedOrder), id: \.id)
        Group {
            if let list = ListSelection.current(ordered, stored: storedSelection, id: \.id) {
                page(list, ordered: ordered)
            } else {
                VitaEmptyState(
                    title: "Noch keine Aufgabenliste",
                    systemImage: "checklist",
                    message: "Lege eine Liste für deine Aufgaben an.",
                    tint: VitaTone.tasks.text
                ) {
                    Button("Aufgabenliste anlegen") { showingNewList = true }
                        .buttonStyle(.vitaProminent)
                }
            }
        }
        .vitaPageBackground()
        .choreUndoToast()
        .onChange(of: ordered.map(\.id), initial: true) { before, after in
            storedSelection = ListSelection.remembered(stored: storedSelection, before: before, after: after)
        }
        .sheet(isPresented: $showingNewList) {
            TodoListEditorView { storedSelection = $0.uuidString }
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
        .sheet(isPresented: $showingHousehold) { HouseholdSheet() }
        .householdShareDialog(request: $sharingRequest)
        .planningPresentations(presenter)
        .vitaDeleteConfirmation("Aufgabenliste löschen?", item: $pendingDeletion) { list in
            Text("\"\(list.name)\" und alle enthaltenen Aufgaben werden dauerhaft entfernt."
                + (SharedLists.isShared(list.id) ? " Die Liste ist geteilt: Sie verschwindet damit für alle im Haushalt." : ""))
        } delete: { list in
            try? ListDeletion.delete(list, in: modelContext)
            PersistenceErrorReporter.save(modelContext, operation: "To-do-Liste löschen")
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

    private func page(_ list: TodoList, ordered: [TodoList]) -> some View {
        let index = TaskCompletionIndex(completions)
        let byList = Dictionary(grouping: tasks, by: \.listID)
        let entries = ordered.map { list in
            let content = TodoListContent(list: list, tasks: byList[list.id] ?? [], index: index)
            return ListSwitcher.Entry(id: list.id, name: list.name, openCount: content.groups.openCount)
        }
        return TodoListPage(
            list: list,
            tasks: byList[list.id] ?? [],
            completions: completions,
            index: index,
            presenter: presenter,
            onInvite: { showingHousehold = true }
        ) {
            if let current = entries.first(where: { $0.id == list.id }) {
                ListSwitcher(
                    entries: entries, current: current, identifier: "tasks.lists",
                    onSelect: { storedSelection = $0.uuidString },
                    actions: .init(
                        new: { showingNewList = true },
                        order: { showingListOrder = true },
                        edit: { editingList = list },
                        share: ListShareRequest.action(id: list.id, name: list.name, isShopping: false) { sharingRequest = $0 },
                        history: list.countsPoints ? { presenter.sheet = .history(list, ChoreHistoryRequest(task: nil)) } : nil,
                        household: { showingHousehold = true },
                        delete: { pendingDeletion = list }
                    )
                )
            }
        }
        // Eingetipptes und „Bearbeiten“ gehören zur Liste.
        .id(list.id)
    }

    /// Es gibt eine geteilte Punkteliste, und der Server schickt dazu Mitteilungen.
    private var notificationsUseful: Bool {
        PushRegistration.shared.isOffered && lists.contains { $0.countsPoints && SharedLists.isShared($0.id) }
    }
}
