import PasukiUI
import SwiftData
import SwiftUI

// MARK: - ShoppingView

/// Der Tab „Einkauf“: eine Liste je Seite, oben der Wechsel zu den anderen.
struct ShoppingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: ShoppingList.pageOrder) private var lists: [ShoppingList]
    @Query private var items: [ShoppingListItem]
    @Query private var history: [ShoppingListItemHistory]
    @AppStorage(ListSelection.shoppingKey) private var storedSelection = ""
    @State private var showingNewList = false
    @State private var showingHousehold = false
    @State private var editingList: ShoppingList?
    @State private var pendingDeletion: ShoppingList?
    @State private var sharingRequest: ListShareRequest?
    @State private var isEditing = false
    /// Blätter und Rückfragen zu einzelnen Artikeln.
    @State private var presenter = PlanningPresenter()
    /// Im Eingabefeld steht noch Text.
    @Binding var hasDraft: Bool
    /// Öffnet Profil und Einstellungen; der Knopf steht wie auf allen Tabs ganz rechts.
    let onProfile: () -> Void

    var body: some View {
        let list = ListSelection.current(lists, stored: storedSelection, id: \.id)
        let shownItems = items.filter { $0.listID == list?.id }
        Group {
            if let list {
                page(list, items: shownItems)
            } else {
                VitaEmptyState(
                    title: "Noch keine Einkaufsliste",
                    systemImage: "cart.fill",
                    message: "Lege eine Liste an, um deine Einkäufe zu planen.",
                    tint: VitaTone.shopping.text
                ) {
                    Button("Einkaufsliste anlegen") { showingNewList = true }
                        .buttonStyle(.vitaProminent)
                }
            }
        }
        .vitaPageBackground()
        .toolbar {
            // Gilt für alle Abteilungen, deshalb oben und nicht neben der ersten.
            if !shownItems.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isEditing ? "Fertig" : "Bearbeiten") {
                        withAnimation(.snappy) { isEditing.toggle() }
                    }
                    .accessibilityIdentifier("toolbar.shopping.edit")
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ProfileToolbarItem(action: onProfile)
        }
        .onChange(of: list?.id) { isEditing = false }
        .onChange(of: shownItems.isEmpty) { isEditing = false }
        .onChange(of: lists.map(\.id), initial: true) { _, ids in
            storedSelection = ListSelection.remembered(stored: storedSelection, lists: ids)
        }
        .sheet(isPresented: $showingNewList) {
            ShoppingListEditorView { storedSelection = $0.uuidString }
                .vitaSheet([.medium])
        }
        .sheet(item: $editingList) { list in
            ShoppingListEditorView(list: list)
                .vitaSheet([.medium])
        }
        .sheet(isPresented: $showingHousehold) { HouseholdSheet() }
        .householdShareDialog(request: $sharingRequest)
        .planningPresentations(presenter)
        .vitaDeleteConfirmation("Einkaufsliste löschen?", item: $pendingDeletion) { list in
            Text("\"\(list.name)\" und alle enthaltenen Artikel werden dauerhaft entfernt."
                + (SharedLists.isShared(list.id) ? " Die Liste ist geteilt: Sie verschwindet damit für alle im Haushalt." : ""))
        } delete: { list in
            try? ListDeletion.delete(list, in: modelContext)
            PersistenceErrorReporter.save(modelContext, operation: "Einkaufsliste löschen")
        }
        .task {
            removeCompletedItems()
        }
        // Erlaubnis für Mitteilungen erst, wenn sie etwas bringt. Höchstens einmal.
        .task(id: notificationsUseful) {
            guard notificationsUseful else { return }
            await PushRegistration.shared.askPermissionIfSuitable()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active { removeCompletedItems() }
        }
    }

    private func page(_ list: ShoppingList, items shownItems: [ShoppingListItem]) -> some View {
        let open = Dictionary(grouping: items.filter { !$0.isCompleted }, by: \.listID)
        let entries = lists.map { ListSwitcher.Entry(id: $0.id, name: $0.name, openCount: open[$0.id]?.count ?? 0) }
        return ShoppingListPage(
            list: list, items: shownItems, history: history, isEditing: isEditing, presenter: presenter,
            hasDraft: $hasDraft
        ) {
            if let current = entries.first(where: { $0.id == list.id }) {
                ListSwitcher(
                    entries: entries, current: current, identifier: "shopping.lists",
                    onSelect: { storedSelection = $0.uuidString },
                    actions: .init(
                        new: { showingNewList = true },
                        edit: { editingList = list },
                        share: ListShareRequest.action(id: list.id, name: list.name, isShopping: true) { sharingRequest = $0 },
                        household: { showingHousehold = true },
                        delete: { pendingDeletion = list }
                    )
                )
            }
        }
        // Eingetipptes gehört zur Liste.
        .id(list.id)
    }

    /// Es gibt eine geteilte Einkaufsliste, und der Server meldet Neues darauf.
    private var notificationsUseful: Bool {
        PushRegistration.shared.offersListNews && ListNews.shared.isEnabled
            && lists.contains { !$0.isArchived && SharedLists.isShared($0.id) }
    }

    /// Entfernt erledigte Artikel vom Vortag in allen Listen, beim Öffnen und
    /// beim Zurückkehren in die App.
    private func removeCompletedItems() {
        ShoppingListEditing.removeCompletedFromPreviousDays(items, in: modelContext)
    }
}
