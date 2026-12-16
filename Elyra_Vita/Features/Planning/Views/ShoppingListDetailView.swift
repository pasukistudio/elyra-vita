import SwiftData
import SwiftUI

// MARK: - ShoppingListDetailView

struct ShoppingListDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var allItems: [ShoppingListItem]
    @Query private var history: [ShoppingListItemHistory]

    let list: ShoppingList
    @State private var showingAddItem = false
    @State private var editingItem: ShoppingListItem?
    @State private var pendingItemDeletion: ShoppingListItem?

    private var items: [ShoppingListItem] {
        allItems.filter { $0.listID == list.id }
    }

    var body: some View {
        let items = items
        let groups = ShoppingListGroups(items: items, history: history)
        List {
            let staples = ShoppingListEditing.missingStaples(listID: list.id, history: history, items: items)
            if !staples.isEmpty {
                Section {
                    ShoppingStapleBar(staples: staples)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                } header: {
                    Label("Dauerartikel", systemImage: "pin.fill")
                }
            }
            if items.isEmpty {
                ContentUnavailableView(
                    "Noch keine Artikel",
                    systemImage: "cart",
                    description: Text("Füge deine ersten Einkäufe hinzu.")
                )
            } else {
                ForEach(groups.open, id: \.category) { group in
                    itemSection(group.category.title, icon: group.category.icon, items: group.items)
                }
                itemSection("Erledigt", icon: "checkmark.circle", items: groups.completed)
            }
        }
        .navigationTitle(list.name)
        .onAppear {
            removeCompletedItemsFromPreviousDays()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                removeCompletedItemsFromPreviousDays()
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAddItem = true
                } label: {
                    Label("Artikel hinzufügen", systemImage: "plus")
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !items.isEmpty {
                Label(
                    "Erledigte Artikel werden am Folgetag automatisch entfernt.",
                    systemImage: "info.circle"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(.thinMaterial)
            }
        }
        .sheet(isPresented: $showingAddItem) {
            ShoppingListItemEditorView(listID: list.id)
                .vitaSheet([.medium, .large])
        }
        .sheet(item: $editingItem) { item in
            ShoppingListItemEditorView(listID: list.id, item: item)
                .vitaSheet([.medium, .large])
        }
        .vitaDeleteConfirmation("Artikel löschen?", item: $pendingItemDeletion, style: .alert) { item in
            Text("\"\(item.name)\" wird dauerhaft aus dieser Liste entfernt.")
        } delete: { item in
            delete(item)
        }
    }

    @ViewBuilder
    private func itemSection(_ title: String, icon: String, items: [ShoppingListItem]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    ShoppingItemRow(
                        item: item,
                        showsDetails: true,
                        onToggle: { ShoppingListEditing.toggle(item, in: list, context: modelContext) },
                        onEdit: { editingItem = item },
                        onDelete: { pendingItemDeletion = item }
                    )
                }
            } header: {
                Label(title, systemImage: icon)
            }
        }
    }

    private func delete(_ item: ShoppingListItem) {
        modelContext.delete(item)
        PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel löschen")
    }

    private func removeCompletedItemsFromPreviousDays() {
        ShoppingListEditing.removeCompletedFromPreviousDays(items, in: modelContext) {
            list.updatedAt = .now
        }
    }
}
