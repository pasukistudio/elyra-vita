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

    @State private var newItem = ""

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
                HStack {
                    Text(list.name).font(.title3.weight(.bold))
                    Spacer()
                    Text("\(items.filter { !$0.isCompleted }.count) offen")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .swipeActions {
                Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
                Button("Bearbeiten", systemImage: "pencil", action: onEdit)
            }
            .contextMenu {
                Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
            }

            HStack {
                TextField("Neuer Artikel, z. B. 500 g Tomaten", text: $newItem)
                    .submitLabel(.done)
                    .onSubmit(add)
                Button(action: add) {
                    Image(systemName: "plus.circle.fill").font(.title2)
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

            ForEach(groups, id: \.category) { group in
                Label(group.category.title, systemImage: group.category.icon)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .listRowSeparator(.hidden, edges: .bottom)
                ForEach(group.items) { item in
                    row(for: item)
                }
            }

            ForEach(completedItems) { item in
                row(for: item)
            }
        }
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

    private var completedItems: [ShoppingListItem] {
        items.filter(\.isCompleted).sorted {
            ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast)
        }
    }

    // MARK: - Zeile

    private func row(for item: ShoppingListItem) -> some View {
        Button { toggle(item) } label: {
            HStack(spacing: 12) {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isCompleted ? accentColor : .secondary)
                Text(item.name)
                    .strikethrough(item.isCompleted)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                Spacer()
                Text("\(item.quantity.formatted(.number.precision(.fractionLength(0 ... 2)))) \(item.unit)")
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button("Löschen", systemImage: "trash", role: .destructive) {
                modelContext.delete(item)
                PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel löschen")
            }
        }
        .contextMenu {
            ShoppingCategoryMenu(item: item)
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
