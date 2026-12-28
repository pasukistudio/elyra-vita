import SwiftData
import SwiftUI

// MARK: - ShoppingListPage

/// Eine Einkaufsliste als Seite: wie viel schon im Wagen ist, das Eingabefeld,
/// die Abteilungen in der Reihenfolge des Markts und unten der Wagen.
struct ShoppingListPage<Switcher: View>: View {
    @Environment(\.modelContext) private var modelContext
    let list: ShoppingList
    let items: [ShoppingListItem]
    let history: [ShoppingListItemHistory]
    let isEditing: Bool
    let presenter: PlanningPresenter
    @Binding var hasDraft: Bool
    @ViewBuilder var switcher: Switcher

    @State private var newItem = ""
    @State private var showsCart = false
    /// Gerade abgehakt: leuchtet kurz grün, bevor es in den Wagen rutscht.
    @State private var staying: Set<UUID> = []
    @FocusState private var fieldFocused: Bool

    var body: some View {
        let groups = ShoppingListGroups(items: items, history: history, staying: staying)
        List {
            switcher
            header
            entrySection
            ForEach(groups.open, id: \.category) { group in
                Section {
                    ForEach(group.items) { row($0) }
                } header: {
                    HStack(spacing: 10) {
                        ShoppingCategoryIcon(category: group.category)
                        VitaListTitle(title: group.category.title)
                    }
                }
                .listRowBackground(VitaPalette.card)
            }
            cart(groups.completed)
        }
        .vitaList()
        .animation(.snappy, value: staying)
        .onChange(of: newItem.isEmpty, initial: true) { hasDraft = !newItem.isEmpty }
    }

    // MARK: Kopf

    private var header: some View {
        let inCart = items.filter(\.isCompleted).count
        return VitaHeaderCard(tone: .shopping) {
            VStack(alignment: .leading, spacing: VitaSpacing.medium) {
                HStack(spacing: VitaSpacing.medium) {
                    Text(ShoppingListGroups.headline(inCart: inCart, total: items.count))
                        .font(.title3.bold())
                        .contentTransition(.numericText())
                        .animation(.snappy, value: inCart)
                    Spacer(minLength: 0)
                    Image(systemName: "cart.fill")
                        .font(.title3)
                        .foregroundStyle(VitaTone.shopping.text)
                        .accessibilityHidden(true)
                }
                if !items.isEmpty {
                    VitaSegmentBar(
                        segments: items.count, filled: Double(inCart), tone: .done, track: VitaPalette.card
                    )
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("shopping.header")
        }
    }

    // MARK: Hinzufügen

    @ViewBuilder
    private var entrySection: some View {
        let entry = QuickShoppingEntry(newItem)
        let suggestions = ShoppingSuggestions.names(matching: entry.name, listID: list.id, history: history, items: items)
        let staples = ShoppingListEditing.missingStaples(listID: list.id, history: history, items: items)
        Section {
            VitaEntryRow(
                prompt: "Artikel hinzufügen",
                text: $newItem,
                isFocused: $fieldFocused,
                addLabel: "Artikel zu \(list.name) hinzufügen",
                detailsLabel: "Mit Notiz und Einheit anlegen",
                onDetails: openEditor,
                onAdd: { add(QuickShoppingEntry(newItem)) }
            )
            .autocorrectionDisabled()
            if fieldFocused, newItem.isEmpty {
                Text("Die Menge kannst du davor schreiben, zum Beispiel 500 g Tomaten.")
                    .font(.footnote)
                    .foregroundStyle(VitaPalette.quietText)
            }
            ForEach(suggestions, id: \.self) { suggestion in
                Button {
                    add(QuickShoppingEntry(name: suggestion, quantity: entry.quantity, unit: entry.unit))
                } label: {
                    Label(suggestion, systemImage: "clock.arrow.circlepath")
                        .foregroundStyle(VitaPalette.quietText)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(suggestion) hinzufügen")
            }
            if !staples.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "pin.fill").accessibilityHidden(true)
                        Text("Dauerartikel")
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(VitaPalette.quietText)
                    ShoppingStapleBar(staples: staples)
                }
            }
        }
        .listRowBackground(VitaPalette.card)
    }

    private func add(_ entry: QuickShoppingEntry) {
        guard !entry.name.isEmpty else { return }
        ShoppingListEditing.add(
            name: entry.name, quantity: entry.quantity, unit: entry.unit, to: list.id, in: modelContext
        )
        list.updatedAt = .now
        if PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel speichern") {
            newItem = ""
        }
        fieldFocused = true
    }

    private func openEditor() {
        let text = newItem
        presenter.sheet = .newItem(list, ShoppingItemDraft(entry: QuickShoppingEntry(text)) { [$newItem] in
            if $newItem.wrappedValue == text { $newItem.wrappedValue = "" }
        })
        fieldFocused = false
    }

    // MARK: Im Wagen

    @ViewBuilder
    private func cart(_ completed: [ShoppingListItem]) -> some View {
        if !completed.isEmpty {
            // Zuletzt abgehakte zuerst.
            let rows = completed.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            Section {
                DisclosureGroup(isExpanded: $showsCart) {
                    ForEach(rows) { row($0) }
                } label: {
                    Text("Im Wagen (\(completed.count))")
                        .font(.headline)
                        .frame(minHeight: 32)
                }
                .accessibilityIdentifier("shopping.cart")
            } footer: {
                Text("Was im Wagen liegt, verschwindet am nächsten Tag von der Liste.")
            }
            .listRowBackground(VitaPalette.card)
        }
    }

    // MARK: Zeile

    private func row(_ item: ShoppingListItem) -> some View {
        ShoppingItemRow(
            item: item,
            isEditing: isEditing,
            onToggle: { toggle(item) },
            onEdit: { presenter.sheet = .editItem(item) },
            onDelete: { presenter.pendingItemDeletion = item }
        )
        // Niedrige Zeilen: Im Laden soll möglichst viel auf den Schirm.
        .listRowInsets(.vertical, item.note.isEmpty ? 4 : 8)
        .listRowBackground(item.isCompleted && staying.contains(item.id) ? VitaTone.done.field : VitaPalette.card)
    }

    private func toggle(_ item: ShoppingListItem) {
        let id = item.id
        if !item.isCompleted { staying.insert(id) }
        withAnimation(.snappy) { ShoppingListEditing.toggle(item, in: list, context: modelContext) }
        guard item.isCompleted else {
            staying.remove(id)
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(1))
            staying.remove(id)
        }
        let (list, context) = (list, modelContext)
        VitaUndoToast.shared.show("\(item.name) im Wagen", systemImage: "cart.fill") {
            guard item.modelContext != nil, !item.isDeleted, item.isCompleted else { return }
            ShoppingListEditing.toggle(item, in: list, context: context)
        }
    }
}

// MARK: - ShoppingCategoryIcon

/// Weißes Symbol auf der vollen Farbe der Abteilung, damit man sie im Laden
/// auf einen Blick findet.
private struct ShoppingCategoryIcon: View {
    let category: ShoppingCategory
    @ScaledMetric(relativeTo: .title3) private var scale = 1.0

    var body: some View {
        let side = 32 * min(scale, 1.5)
        Image(systemName: category.icon)
            .font(.system(size: side * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(category.tone.solid, in: RoundedRectangle(cornerRadius: side * 0.29, style: .continuous))
            .accessibilityHidden(true)
    }
}

private extension ShoppingCategory {
    var tone: VitaTone {
        switch self {
        case .produce: .green
        case .bakery, .pantry: .amber
        case .dairy, .frozen: .blue
        case .meat: .coral
        case .drinks: .petrol
        case .sweets: .berry
        case .household, .other: .indigo
        }
    }
}
