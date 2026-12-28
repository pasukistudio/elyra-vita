import PasukiUI
import SwiftData
import SwiftUI

// MARK: - ShoppingView

/// Der Tab „Einkauf“ mit allen Einkaufslisten.
struct ShoppingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    // Feste Reihenfolge nach Anlage (neueste oben): Abhaken ändert updatedAt,
    // die Listen sollen dabei nicht springen.
    @Query(sort: [SortDescriptor(\ShoppingList.createdAt, order: .reverse), SortDescriptor(\ShoppingList.name)])
    private var lists: [ShoppingList]
    @Query private var items: [ShoppingListItem]
    @Binding var showingNewList: Bool
    @State private var editingList: ShoppingList?
    @State private var pendingDeletion: ShoppingList?
    @State private var sharingRequest: ListShareRequest?
    /// Blätter und Rückfragen aus den Listenabschnitten.
    @State private var presenter = PlanningPresenter()

    var body: some View {
        Group {
            if lists.isEmpty {
                VitaEmptyState(
                    title: "Noch keine Einkaufsliste",
                    systemImage: "cart.fill",
                    message: "Lege eine Liste an, um deine Einkäufe zu planen.",
                    tint: VitaTone.shopping.text
                ) {
                    Button("Einkaufsliste anlegen") { showingNewList = true }
                        .buttonStyle(.vitaProminent)
                }
            } else {
                listPage
            }
        }
        .vitaPageBackground()
        .sheet(isPresented: $showingNewList) {
            ShoppingListEditorView()
                .vitaSheet([.medium])
        }
        .sheet(item: $editingList) { list in
            ShoppingListEditorView(list: list)
                .vitaSheet([.medium])
        }
        .navigationDestination(for: ShoppingList.self) { ShoppingListDetailView(list: $0) }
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

    private var listPage: some View {
        List {
            ForEach(lists) { list in
                ShoppingListSection(
                    list: list,
                    items: items.filter { $0.listID == list.id },
                    presenter: presenter,
                    onEdit: { editingList = list },
                    onDelete: { pendingDeletion = list },
                    onShare: ListShareRequest.action(id: list.id, name: list.name, isShopping: true) { sharingRequest = $0 }
                )
            }
            .listRowBackground(VitaPalette.card)
        }
        .vitaList()
    }

    /// Es gibt eine geteilte Einkaufsliste, und der Server meldet Neues darauf.
    private var notificationsUseful: Bool {
        PushRegistration.shared.offersListNews && ListNews.shared.isEnabled
            && lists.contains { !$0.isArchived && SharedLists.isShared($0.id) }
    }

    /// Entfernt erledigte Artikel vom Vortag beim Öffnen und beim Zurückkehren
    /// in die App, auch wenn keine Liste geöffnet wurde.
    private func removeCompletedItems() {
        ShoppingListEditing.removeCompletedFromPreviousDays(items, in: modelContext)
    }
}
