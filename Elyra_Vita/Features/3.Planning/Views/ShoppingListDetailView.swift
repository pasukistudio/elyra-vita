import SwiftData
import SwiftUI

// MARK: - ShoppingListDetailView

struct ShoppingListDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.elyraAccentColor) private var accentColor
    @Query private var allItems: [ShoppingListItem]
    @Query private var history: [ShoppingListItemHistory]

    let list: ShoppingList
    @State private var showingAddItem = false
    @State private var editingItem: ShoppingListItem?
    @State private var pendingItemDeletion: ShoppingListItem?

    private var items: [ShoppingListItem] {
        allItems
            .filter { $0.listID == list.id }
            .sorted(by: ShoppingListItem.isInDisplayOrder)
    }

    private var openItems: [ShoppingListItem] {
        items.filter { !$0.isCompleted }
    }

    private var completedItems: [ShoppingListItem] {
        items.filter(\.isCompleted)
    }

    var body: some View {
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
                ForEach(ShoppingCategory.allCases) { category in
                    itemSection(
                        category.title,
                        icon: category.icon,
                        items: openItems.filter { $0.category(history: history) == category }
                    )
                }
                itemSection("Erledigt", icon: "checkmark.circle", items: completedItems)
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
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingItem) { item in
            ShoppingListItemEditorView(listID: list.id, item: item)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert("Artikel löschen?", isPresented: deletionAlertIsPresented, presenting: pendingItemDeletion) { item in
            Button("Löschen", role: .destructive) {
                delete(item)
                pendingItemDeletion = nil
            }
            Button("Abbrechen", role: .cancel) { pendingItemDeletion = nil }
        } message: { item in
            Text("\"\(item.name)\" wird dauerhaft aus dieser Liste entfernt.")
        }
    }

    private var deletionAlertIsPresented: Binding<Bool> {
        Binding(
            get: { pendingItemDeletion != nil },
            set: { if !$0 { pendingItemDeletion = nil } }
        )
    }

    @ViewBuilder
    private func itemSection(_ title: String, icon: String, items: [ShoppingListItem]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    itemRow(item)
                        .contentShape(Rectangle())
                        .onTapGesture { editingItem = item }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            toggleCompletion(for: item)
                        } label: {
                            Label(
                                item.isCompleted ? "Offen" : "Erledigt",
                                systemImage: item.isCompleted ? "arrow.uturn.backward" : "checkmark"
                            )
                        }
                        .tint(.green)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            pendingItemDeletion = item
                        } label: {
                            Label("Löschen", systemImage: "trash")
                        }
                        Button("Bearbeiten", systemImage: "pencil") { editingItem = item }
                            .tint(.blue)
                    }
                    .contextMenu {
                        Button("Bearbeiten", systemImage: "pencil") {
                            editingItem = item
                        }
                        Button(
                            item.isCompleted ? "Als offen markieren" : "Als erledigt markieren",
                            systemImage: item.isCompleted ? "arrow.uturn.backward" : "checkmark"
                        ) {
                            toggleCompletion(for: item)
                        }
                        ShoppingCategoryMenu(item: item)
                        ShoppingStapleButton(item: item)
                        Button("Löschen", systemImage: "trash", role: .destructive) {
                            pendingItemDeletion = item
                        }
                    }
                }
            } header: {
                Label(title, systemImage: icon)
            }
        }
    }

    private func toggleCompletion(for item: ShoppingListItem) {
        item.update(isCompleted: !item.isCompleted)
        list.updatedAt = .now
        PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel aktualisieren")
    }

    private func delete(_ item: ShoppingListItem) {
        modelContext.delete(item)
        PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel löschen")
    }

    private func itemRow(_ item: ShoppingListItem) -> some View {
        HStack(spacing: 12) {
            Button {
                toggleCompletion(for: item)
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .vitaCheck(isOn: item.isCompleted)
                    .font(.title3)
                    .foregroundStyle(item.isCompleted ? accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.name)
            .accessibilityValue(item.isCompleted ? "erledigt" : "offen")

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .strikethrough(item.isCompleted)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                if !item.note.isEmpty {
                    Text(item.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()
            Text("\(item.quantity.formatted(.number.precision(.fractionLength(0 ... 2)))) \(item.unit)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func removeCompletedItemsFromPreviousDays() {
        let previousDayItems = allItems.filter {
            $0.listID == list.id && $0.shouldBeRemoved(on: .now)
        }

        guard !previousDayItems.isEmpty else { return }

        previousDayItems.forEach(modelContext.delete)
        list.updatedAt = .now
        PersistenceErrorReporter.save(modelContext, operation: "Erledigte Einkaufsartikel entfernen")
    }
}
