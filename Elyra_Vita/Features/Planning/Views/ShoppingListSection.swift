import SwiftData
import SwiftUI

// MARK: - ShoppingListSection

/// Eine Einkaufsliste direkt auf der Planungsseite, nach Abteilungen sortiert:
/// abhaken und eintippen, ohne die Liste erst zu öffnen.
struct ShoppingListSection: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.elyraAccentColor) private var accentColor
    @Query private var history: [ShoppingListItemHistory]

    let list: ShoppingList
    let items: [ShoppingListItem]
    let onEdit: () -> Void
    let onDelete: () -> Void
    /// Nur wenn Teilen verfügbar ist (derzeit Debug-Build mit Konto).
    var onShare: (() -> Void)?

    @State private var newItem = ""
    @State private var editingItem: ShoppingListItem?
    @State private var pendingItemDeletion: ShoppingListItem?
    @FocusState private var fieldFocused: Bool

    private var suggestions: [String] {
        ShoppingSuggestions.names(matching: entryName, listID: list.id, history: history, items: items)
    }

    /// Der Name ohne vorangestellte Menge („500 g Tomaten“ → „Tomaten“).
    private var entryName: String {
        QuickShoppingEntry(newItem).name
    }

    var body: some View {
        Section {
            NavigationLink {
                ShoppingListDetailView(list: list)
            } label: {
                VitaListHeader(
                    title: list.name,
                    systemImage: "cart.fill",
                    color: VitaPalette.shopping,
                    detail: headerDetail,
                    listID: list.id,
                    progress: items.isEmpty ? nil : Double(completedItems.count) / Double(items.count)
                )
            }
            .swipeActions {
                Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
                Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                if let onShare, !SharedLists.isShared(list.id) {
                    Button("Teilen", systemImage: "person.2", action: onShare).tint(.indigo)
                }
            }
            .contextMenu {
                Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                if let onShare, !SharedLists.isShared(list.id) {
                    Button("Im Haushalt teilen", systemImage: "person.2", action: onShare)
                }
                Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
            }

            HStack {
                TextField("Neuer Artikel, z. B. 500 g Tomaten", text: $newItem)
                    .submitLabel(.done)
                    .focused($fieldFocused)
                    .autocorrectionDisabled()
                    .onSubmit {
                        add()
                        fieldFocused = true
                    }
                Button(action: add) {
                    Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(accentColor)
                }
                .buttonStyle(.borderless)
                .disabled(entryName.isEmpty)
                .accessibilityLabel("Artikel zu \(list.name) hinzufügen")
            }

            ForEach(suggestions, id: \.self) { suggestion in
                Button {
                    newItem = suggestion
                } label: {
                    Label(suggestion, systemImage: "clock.arrow.circlepath")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }

            if !missingStaples.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Dauerartikel", systemImage: "pin.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ShoppingStapleBar(staples: missingStaples)
                }
            }

            ForEach(groups, id: \.category) { group in
                Label(group.category.title, systemImage: group.category.icon)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(VitaPalette.shopping.vitaReadable)
                    .accessibilityAddTraits(.isHeader)
                    .listRowSeparator(.hidden, edges: .bottom)
                ForEach(group.items) { item in
                    row(for: item)
                }
            }

            ForEach(completedItems) { item in
                row(for: item)
            }
        }
        .sheet(item: $editingItem) { item in
            ShoppingListItemEditorView(listID: list.id, item: item)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert("Artikel löschen?", isPresented: deletionAlertIsPresented, presenting: pendingItemDeletion) { item in
            Button("Löschen", role: .destructive) {
                modelContext.delete(item)
                PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel löschen")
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

    // MARK: - Gruppen

    private var groups: [(category: ShoppingCategory, items: [ShoppingListItem])] {
        let open = items.filter { !$0.isCompleted }
        let grouped = Dictionary(grouping: open) { $0.category(history: history) }
        return ShoppingCategory.allCases.compactMap { category in
            guard let members = grouped[category], !members.isEmpty else { return nil }
            return (category, members.sorted(by: ShoppingListItem.isInDisplayOrder))
        }
    }

    private var missingStaples: [ShoppingListItemHistory] {
        ShoppingListEditing.missingStaples(listID: list.id, history: history, items: items)
    }

    /// „3 offen“, „Alles im Wagen“ oder „Leer“.
    private var headerDetail: String {
        let open = items.count - completedItems.count
        if items.isEmpty { return "Leer" }
        return open == 0 ? "Alles im Wagen" : "\(open) offen"
    }

    private var completedItems: [ShoppingListItem] {
        items.filter(\.isCompleted).sorted {
            ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast)
        }
    }

    // MARK: - Zeile

    /// Wie bei den Aufgaben: Kreis hakt ab, Tipp auf den Text öffnet das Bearbeiten.
    private func row(for item: ShoppingListItem) -> some View {
        HStack(spacing: VitaSpacing.medium) {
            Button { toggle(item) } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .vitaCheck(isOn: item.isCompleted)
                    .font(.title3)
                    .foregroundStyle(item.isCompleted ? accentColor : .secondary)
                    .frame(minWidth: 32, minHeight: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.name)
            .accessibilityValue(item.isCompleted ? "erledigt" : "offen")

            Text(item.name)
                .fixedSize(horizontal: false, vertical: true)
                .strikethrough(item.isCompleted)
                .foregroundStyle(item.isCompleted ? .secondary : .primary)
            Spacer()
            Text("\(VitaFormat.decimal(item.quantity, upTo: 2)) \(item.unit)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture { editingItem = item }
        .swipeActions {
            Button("Löschen", systemImage: "trash", role: .destructive) {
                pendingItemDeletion = item
            }
            Button("Bearbeiten", systemImage: "pencil") { editingItem = item }
                .tint(.blue)
        }
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil") { editingItem = item }
            ShoppingCategoryMenu(item: item)
            ShoppingStapleButton(item: item)
        }
    }

    private func toggle(_ item: ShoppingListItem) {
        item.update(isCompleted: !item.isCompleted)
        PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel aktualisieren")
    }

    private func add() {
        let entry = QuickShoppingEntry(newItem)
        guard !entry.name.isEmpty else { return }

        ShoppingListEditing.add(
            name: entry.name,
            quantity: entry.quantity,
            unit: entry.unit,
            to: list.id,
            in: modelContext
        )
        list.updatedAt = .now
        if PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel speichern") {
            newItem = ""
        }
    }
}

// MARK: - ShoppingCategoryMenu

/// Lässt die erkannte Abteilung eines Artikels ändern; die Wahl gilt künftig
/// auch für Artikel mit demselben Namen.
struct ShoppingCategoryMenu: View {
    @Environment(\.modelContext) private var modelContext
    let item: ShoppingListItem

    var body: some View {
        Menu("Abteilung ändern", systemImage: "arrow.left.arrow.right") {
            ForEach(ShoppingCategory.allCases) { category in
                Button {
                    set(category)
                } label: {
                    Label(category.title, systemImage: category.icon)
                }
            }
            Divider()
            Button("Automatisch erkennen", systemImage: "wand.and.stars") {
                set(nil)
            }
        }
    }

    private func set(_ category: ShoppingCategory?) {
        ShoppingListEditing.setCategory(category, for: item, in: modelContext)
        PersistenceErrorReporter.save(modelContext, operation: "Abteilung ändern")
    }
}

// MARK: - ShoppingStapleButton

/// Merkt einen Artikel als Dauerartikel oder nimmt ihn wieder zurück.
struct ShoppingStapleButton: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var history: [ShoppingListItemHistory]
    let item: ShoppingListItem

    private var isStaple: Bool {
        let key = ShoppingText.key(item.name)
        return history.contains { $0.listID == item.listID && ShoppingText.key($0.name) == key && $0.isStaple }
    }

    var body: some View {
        Button(
            isStaple ? "Nicht mehr als Dauerartikel" : "Als Dauerartikel merken",
            systemImage: isStaple ? "pin.slash" : "pin"
        ) {
            ShoppingListEditing.setStaple(!isStaple, for: item, in: modelContext)
            PersistenceErrorReporter.save(modelContext, operation: "Dauerartikel ändern")
        }
    }
}

// MARK: - ShoppingStapleBar

/// Dauerartikel, die gerade nicht auf der Liste stehen, zum Antippen.
struct ShoppingStapleBar: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.elyraAccentColor) private var accentColor
    let staples: [ShoppingListItemHistory]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(staples) { staple in
                    Button {
                        ShoppingListEditing.addStaple(staple, in: modelContext)
                        PersistenceErrorReporter.save(modelContext, operation: "Dauerartikel hinzufügen")
                    } label: {
                        Label(staple.name, systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(accentColor)
                    }
                    .buttonStyle(.borderless)
                    .contextMenu {
                        Button("Nicht mehr als Dauerartikel", systemImage: "pin.slash") {
                            ShoppingListEditing.setStaple(false, on: staple, quantity: 1, unit: "Stück")
                            PersistenceErrorReporter.save(modelContext, operation: "Dauerartikel ändern")
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }
}

// MARK: - QuickShoppingEntry

/// Liest „500 g Tomaten“ oder „2 Zwiebeln“; ohne Zahl gilt ein Stück.
struct QuickShoppingEntry {
    let name: String
    let quantity: Double
    let unit: String

    init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = /^(\d+(?:[.,]\d+)*)\s*(?:(g|kg|ml|l|Stück|Packung)\s+)?(.+)$/
        if let match = trimmed.wholeMatch(of: pattern),
           let value = NutritionNumberParser.parse(String(match.1)) {
            quantity = value
            unit = match.2.map(String.init) ?? "Stück"
            name = String(match.3).trimmingCharacters(in: .whitespaces)
        } else {
            quantity = 1
            unit = "Stück"
            name = trimmed
        }
    }
}
